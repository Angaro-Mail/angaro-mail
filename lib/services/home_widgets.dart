// Widgets am Home-Bildschirm (iPhone/iPad: WidgetKit, Android: AppWidget).
//
// Die App schreibt kleine JSON-Pakete in den gemeinsamen Speicher des Geräts (iOS: App Group
// group.io.angaro.angaro, Android: SharedPreferences von home_widget); die Widgets lesen nur.
// Nichts davon verlässt das Gerät. Texte (Überschriften) kommen fertig übersetzt mit, Wochentage
// und Uhrzeiten formatieren die Widgets selbst in der App-Sprache.
//
// Einstellung „Inhalte in Widgets ausblenden“ (kv widgets.hide): dann nur Zahlen, keine Betreffe/Termine.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';

import '../calendar/calendar_data.dart';
import '../l10n/tr.dart';
import 'live_activity.dart';
import '../state/app_controller.dart';
import '../ui/format.dart';
import '../ui/style.dart';

class HomeWidgets {
  HomeWidgets._();

  static const appGroup = 'group.io.angaro.angaro';
  static const mailKey = 'angaro.mail';
  static const calendarKey = 'angaro.calendar';
  static const hideKey = 'widgets.hide';

  /// Früher: Schriftdatei für iPhone/iPad/Mac (wird nur noch geleert)
  static const fontKey = 'angaro.font';

  /// Design der Android-Widgets (iPhone: pro Widget über „Widget bearbeiten“): standard, light, dark, system
  static const themeKey = 'widgets.theme';

  /// Namen der Widgets: iOS = kind in AngaroWidgets.swift, Android = Klassen in io.angaro.angaro
  static const iosMail = 'AngaroMailWidget';
  static const iosCalendar = 'AngaroCalendarWidget';
  static const iosMonth = 'AngaroMonthWidget';
  static const androidMail = 'io.angaro.angaro.MailWidgetProvider';
  static const androidCalendar = 'io.angaro.angaro.CalendarWidgetProvider';
  static const androidMonth = 'io.angaro.angaro.MonthWidgetProvider';

  static bool get supported => !kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isMacOS);

  /// Mac: eigener Kanal (MainFlutterWindow.swift → WidgetBridge), home_widget gibt es dort nicht
  static bool get _mac => !kIsWeb && Platform.isMacOS;
  static const _channel = MethodChannel('angaro/widgets');
  static final _macTaps = StreamController<Uri?>.broadcast();

  static Future<void> _save(String key, String json) async {
    if (_mac) {
      await _channel.invokeMethod('save', {'key': key, 'value': json});
    } else {
      await HomeWidget.saveWidgetData<String>(key, json);
    }
  }

  /// Apple Watch (nur iPhone): gleiches Paket per WatchConnectivity an die Uhr (AppDelegate → WatchBridge)
  static const _watchChannel = MethodChannel('angaro/watch');
  static Future<void> _watch(String key, String json) async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _watchChannel.invokeMethod('update', {'key': key, 'value': json});
    } catch (_) {
      // Ältere Builds ohne Uhr-Kanal
    }
  }

  static Future<void> _update(String ios, String android) async {
    if (_mac) {
      await _channel.invokeMethod('reload');
    } else {
      await HomeWidget.updateWidget(iOSName: ios, qualifiedAndroidName: android);
    }
  }

  static Timer? _mailTimer;
  static String? _lastMail;
  static String? _lastCalendar;
  static DateTime? _calendarAt;
  static bool _calendarBusy = false;

  static Future<void> init() async {
    if (!supported) return;
    if (_mac) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'tap') _macTaps.add(Uri.tryParse('${call.arguments}'));
        return null;
      });
      return;
    }
    try {
      await HomeWidget.setAppGroupId(appGroup);
    } catch (_) {}
  }

  /// Inhalte ausblenden: eingestellt – oder vom Server abgemeldet (z. B. „Alle Geräte abmelden“ wegen eines
  /// verlorenen Geräts): dann zeigen Widgets und Uhr keine Absender und Betreffe mehr
  static bool hidden(AppController c) => c.store.kvGet(hideKey) == '1' || c.sessionLost;

  static String theme(AppController c) => c.store.kvGet(themeKey) ?? 'standard';

  static void setTheme(AppController c, String v) {
    c.store.kvSet(themeKey, v == 'standard' ? null : v);
    _lastMail = null;
    _lastCalendar = null;
    mailChanged(c, now: true);
    unawaited(calendarChanged(c, force: true));
  }

  static void setHidden(AppController c, bool on) {
    c.store.kvSet(hideKey, on ? '1' : null);
    _lastMail = null;
    _lastCalendar = null;
    mailChanged(c, now: true);
    unawaited(calendarChanged(c, force: true));
  }

  // ------------------------------------------------------------------ Mail

  /// Nach jeder Änderung im Posteingang (gebündelt, höchstens alle 2 Sekunden)
  static void mailChanged(AppController c, {bool now = false}) {
    LiveActivity.retire(c); // frühere Dynamic-Island-Anzeige abmelden (einmalig)
    if (!supported) return;
    _mailTimer?.cancel();
    _mailTimer = Timer(now ? Duration.zero : const Duration(seconds: 2), () => unawaited(_writeMail(c)));
  }

  /// Daten für die Mail-Widgets (öffentlich für Tests)
  static Map<String, Object?> mailPayload(AppController c, {DateTime? now}) {
    final hide = hidden(c);
    final inbox = c.store.unifiedInbox(limit: 60);
    final danger = ProtectStats(c.cloud.store).dangerKeys();
    final weekAgo = (now ?? DateTime.now()).subtract(const Duration(days: 7));
    final warn = inbox.where((m) => m.date.isAfter(weekAgo) && danger.contains(MessageRef(m.accountId, m.folderPath, m.uid).toString())).length;
    return {
      'v': 1,
      'hide': hide,
      'theme': theme(c),
      'style': style(c),
      'unread': c.unifiedUnread,
      'warn': warn,
      'items': hide
          ? const []
          : [
              for (final m in inbox.take(4))
                {
                  'from': m.from.label,
                  'subject': m.subject.trim().isEmpty ? tr('(kein Betreff)') : m.subject.trim(),
                  'time': shortDate(m.date, now: now),
                  'unread': !m.isSeen,
                  'danger': danger.contains(MessageRef(m.accountId, m.folderPath, m.uid).toString()),
                  'url': link('mail', {'a': m.accountId, 'f': m.folderPath, 'u': '${m.uid}'}),
                },
            ],
      'links': {'inbox': link('inbox'), 'compose': link('compose')},
      't': {
        'inbox': tr('Posteingang'),
        'unread': tr('ungelesen'),
        'all': tr('Alle Posteingänge'),
        'new': tr('{n} neu', {'n': c.unifiedUnread}),
        'warn': warn == 1 ? tr('1 Warnung vom Safety Check') : tr('{n} Warnungen vom Safety Check', {'n': warn}),
        'caution': tr('Vorsicht'),
        'empty': tr('Alles gelesen'),
        'hidden': tr('Inhalte ausgeblendet'),
      },
    };
  }

  static Future<void> _writeMail(AppController c) async {
    // nicht mitten im Scrollen (läuft im Oberflächen-Thread)
    await (SyncEngine.gate?.call() ?? Future<void>.value());
    try {
      final payload = mailPayload(c);
      final json = jsonEncode(payload);
      if (json == _lastMail) return;
      _lastMail = json;
      await _clearOldFont();
      await _save(mailKey, json);
      await _update(iosMail, androidMail);
      await _watch(mailKey, json);
    } catch (e) {
      debugPrint('Widgets (Mail): $e');
    }
  }

  // -------------------------------------------------------------- Kalender

  /// Termine der nächsten 7 Tage (beim Start, nach dem Abgleich höchstens alle 20 Minuten, nach Änderungen sofort)
  static Future<void> calendarChanged(AppController c, {bool force = false}) async {
    if (!supported || _calendarBusy) return;
    final at = _calendarAt;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(minutes: 20)) return;
    _calendarBusy = true;
    _calendarAt = DateTime.now();
    try {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // Monats-Widget: 6 Wochen ab dem Montag vor dem Monatsersten; Liste: die nächsten 8 Tage
      final grid = monthGridStart(now);
      final gridEnd = DateTime(grid.year, grid.month, grid.day + 42);
      final soon = DateTime(today.year, today.month, today.day + 8);
      final from = grid.isBefore(today) ? grid : today;
      final to = gridEnd.isAfter(soon) ? gridEnd : soon;
      final repo = CalendarRepo(c);
      final (events, _) = await repo.loadRange(from, to);
      final all = [...repo.birthdaysFor(from, to), ...events];
      final holidays = repo.holidaysFor(grid, gridEnd, Tr.lang, PlatformDispatcher.instance.locale.countryCode);
      final json = jsonEncode(calendarPayload(c, all, now: now, holidays: holidays.keys.toSet()));
      if (json == _lastCalendar) return;
      _lastCalendar = json;
      await _save(calendarKey, json);
      await _update(iosCalendar, androidCalendar);
      await _watch(calendarKey, json);
      if (!_mac) await _update(iosMonth, androidMonth);
    } catch (e) {
      debugPrint('Widgets (Kalender): $e');
    } finally {
      _calendarBusy = false;
    }
  }

  /// Montag vor (oder am) Monatsersten
  static DateTime monthGridStart(DateTime now) {
    final first = DateTime(now.year, now.month, 1);
    return DateTime(first.year, first.month, first.day - (first.weekday - 1));
  }

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  /// Schriftdateien der Überschrift-Schriften (Einstellungen → Design)
  static const fontFiles = {
    'fraunces': 'assets/fonts/Fraunces-600.ttf', 'roboto': 'assets/fonts/Roboto-600.ttf',
    'opensans': 'assets/fonts/OpenSans-600.ttf', 'notosans': 'assets/fonts/NotoSans-600.ttf',
    'ubuntu': 'assets/fonts/Ubuntu-600.ttf', 'quicksand': 'assets/fonts/Quicksand-600.ttf',
    'titillium': 'assets/fonts/TitilliumWeb-600.ttf', 'comfortaa': 'assets/fonts/Comfortaa-600.ttf',
    'manrope': 'assets/fonts/Manrope-600.ttf',
  };

  /// Schrift der Widgets wie in der App: Fraunces hat kein Kyrillisch → Ukrainisch Manrope
  static String fontOf(AppearanceSettings a) =>
      a.font == 'fraunces' && Tr.lang == 'uk' ? 'manrope' : (fontFiles.containsKey(a.font) ? a.font : 'fraunces');

  /// Farben und Schrift aus Einstellungen → Design (ohne Pro: Standard). Standard ergibt genau die bisherigen Widget-Farben.
  static Map<String, Object?> style(AppController c) => styleOf(c.appearance);

  static Map<String, Object?> styleOf(AppearanceSettings a) {
    final custom = a.palette == 'custom';
    final accent = custom
        ? Color(hexToArgb(readableAccent(a.accent ?? '#6247ff')))
        : AngaroColors.accents[a.palette] ?? AngaroColors.accents['angaro']!;
    final side = custom
        ? Color(hexToArgb(readableSide(a.side ?? '#13233a')))
        : AngaroColors.sides[a.palette] ?? AngaroColors.sides['angaro']!;
    final standard = a.palette == 'gold'; // klassisch: Creme mit Gold
    // neues Design: kühles Lavendel-Weiß statt Creme (klassisch „Gold“ bleibt Creme)
    final cream = standard ? const Color(0xFFFBF7EF) : const Color(0xFFF7F6FD);
    // Dunkel: Farbe der linken Spalte (helle eigene Spalte → Navy, leicht getönt), reines Schwarz wie in der App
    final bgDark = a.pureBlack
        ? const Color(0xFF000000)
        : (custom ? sideIsLight(a.side ?? '#13233a') : side.computeLuminance() > .5) // helle Spalte → Navy, getönt
            ? Color.lerp(const Color(0xFF16133A), accent, .18)!
            : side;
    final font = fontOf(a);
    return {
      'accent': _hex(accent),
      'accentDark': standard ? '#e7b65c' : _hex(Color.lerp(accent, const Color(0xFFFFFFFF), .28)!),
      'bgLight': standard ? '#fbf7ef' : _hex(Color.lerp(cream, accent, .07)!),
      'bgDark': _hex(bgDark),
      'lineLight': standard ? '#eee5d5' : _hex(Color.lerp(cream, accent, .16)!),
      'font': font,
      'fontFile': fontFiles[font],
    };
  }

  static bool _fontCleared = false;

  /// Frühere Builds legten die Schriftdatei in die App Group – heute liegt sie im Widget. Alten Eintrag einmal leeren.
  static Future<void> _clearOldFont() async {
    if (_fontCleared || (!_mac && !Platform.isIOS)) return;
    _fontCleared = true;
    try {
      await _save(fontKey, '');
    } catch (_) {}
  }

  /// Daten für die Kalender-Widgets (öffentlich für Tests). Ganztägig: Beginn/Ende als Mitternacht Ortszeit.
  static Map<String, Object?> calendarPayload(AppController c, List<UiEvent> events, {DateTime? now, Set<String> holidays = const {}}) {
    final hide = hidden(c);
    final n = now ?? DateTime.now();
    final soon = DateTime(n.year, n.month, n.day + 8).millisecondsSinceEpoch;
    // Monat: je Tag bis zu 3 Farben der Termine (mehrtägige an jedem Tag)
    final grid = monthGridStart(n);
    final marks = <String, List<String>>{};
    for (final e in events) {
      final s = e.ev.allDay && e.ev.startDate != null ? DateTime.parse(e.ev.startDate!) : DateTime.fromMillisecondsSinceEpoch(e.ev.start);
      final endMs = e.ev.allDay && e.ev.endDate != null ? DateTime.parse(e.ev.endDate!).millisecondsSinceEpoch : e.ev.end;
      for (var d = DateTime(s.year, s.month, s.day), i = 0; i < 42 && (d.millisecondsSinceEpoch < endMs || i == 0); d = DateTime(d.year, d.month, d.day + 1), i++) {
        final k = _ymd(d);
        final list = marks.putIfAbsent(k, () => []);
        final col = _hex(e.color);
        if (list.length < 3 && !list.contains(col)) list.add(col);
      }
    }
    int dayStart(String ymd) {
      final p = ymd.split('-').map(int.parse).toList();
      return DateTime(p[0], p[1], p[2]).millisecondsSinceEpoch;
    }

    final list = [
      for (final e in events)
        (
          start: e.ev.allDay && e.ev.startDate != null ? dayStart(e.ev.startDate!) : e.ev.start,
          end: e.ev.allDay && e.ev.endDate != null ? dayStart(e.ev.endDate!) : e.ev.end,
          e: e,
        ),
    ]
      ..removeWhere((x) => x.end <= n.millisecondsSinceEpoch || x.start >= soon) // vorbei oder später als 8 Tage
      ..sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : (b.e.ev.allDay ? 1 : 0) - (a.e.ev.allDay ? 1 : 0));
    return {
      'v': 1,
      'hide': hide,
      'theme': theme(c),
      'style': style(c),
      'locale': Tr.lang == 'pt' ? 'pt_BR' : Tr.lang,
      'month': {
        'start': grid.millisecondsSinceEpoch,
        'year': n.year,
        'month': n.month,
        'days': {
          for (var i = 0; i < 42; i++)
            if (marks[_ymd(DateTime(grid.year, grid.month, grid.day + i))] case final m?) _ymd(DateTime(grid.year, grid.month, grid.day + i)): m,
        },
        'holidays': [for (final h in holidays) h],
      },
      'events': [
        for (final x in list.take(40))
          {
            'title': hide ? tr('Termin') : (x.e.ev.summary.trim().isEmpty ? tr('(ohne Titel)') : x.e.ev.summary.trim()),
            'start': x.start,
            'end': x.end,
            'allDay': x.e.ev.allDay,
            'color': _hex(x.e.color),
            'cal': hide ? '' : x.e.calName,
          },
      ],
      'links': {'calendar': link('calendar'), 'newEvent': link('new-event')},
      't': {
        'today': tr('Heute'),
        'tomorrow': tr('Morgen'),
        'week': tr('Diese Woche'),
        'next': tr('Nächster Termin'),
        'allDay': tr('ganztägig'),
        'more': tr('+ {n} weitere'),
        'none': tr('Keine Termine'),
        'newEvent': tr('Neuer Termin'),
        'inMin': tr('in {n} Min.'),
        'now': tr('jetzt'),
        'events': tr('{n} Termine'),
        'oneEvent': tr('1 Termin'),
      },
    };
  }

  // ------------------------------------------------------------ Antippen

  /// Adresse, die ein Widget beim Antippen öffnet (homeWidget = Erkennung durch das Plugin)
  static String link(String what, [Map<String, String> q = const {}]) =>
      Uri(scheme: 'angaro', host: 'widget', path: '/$what', queryParameters: {'homeWidget': '1', ...q}).toString();

  /// Was ein angetipptes Widget will
  static WidgetTap? parse(Uri? uri) {
    if (uri == null || uri.scheme != 'angaro' || uri.host != 'widget') return null;
    final what = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
    final q = uri.queryParameters;
    switch (what) {
      case 'mail':
        final uid = int.tryParse(q['u'] ?? '');
        if (q['a'] == null || q['f'] == null || uid == null) return const WidgetTap.inbox();
        return WidgetTap.mail(MessageRef(q['a']!, q['f']!, uid));
      case 'inbox':
        return const WidgetTap.inbox();
      case 'compose':
        return const WidgetTap(WidgetAction.compose);
      case 'calendar':
        return const WidgetTap(WidgetAction.calendar);
      case 'new-event':
        return const WidgetTap(WidgetAction.newEvent);
    }
    return null;
  }

  /// Angetippte Widgets: beim Kaltstart einmal, danach als Strom
  static Future<Uri?> initialTap() async {
    if (!supported) return null;
    try {
      if (_mac) {
        final s = await _channel.invokeMethod<String>('initialTap');
        return s == null ? null : Uri.tryParse(s);
      }
      return await HomeWidget.initiallyLaunchedFromHomeWidget();
    } catch (_) {
      return null;
    }
  }

  static Stream<Uri?> get taps => !supported
      ? const Stream.empty()
      : _mac
          ? _macTaps.stream
          : HomeWidget.widgetClicked;
}

enum WidgetAction { mail, inbox, compose, calendar, newEvent }

class WidgetTap {
  const WidgetTap(this.action, [this.ref]);
  const WidgetTap.inbox() : this(WidgetAction.inbox);
  const WidgetTap.mail(MessageRef r) : this(WidgetAction.mail, r);

  final WidgetAction action;
  final MessageRef? ref;
}
