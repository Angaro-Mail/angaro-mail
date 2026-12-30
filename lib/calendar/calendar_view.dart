// Kalender in der App – wie im Webmailer: Monat und Liste, Tagesleiste rechts,
// Termine anlegen/ändern/löschen, Einladungen beantworten, Feiertage rot.
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, LogicalKeyboardKey;
import '../ui/stripe_border.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/microsoft.dart';
import '../services/zoom.dart';
import '../services/google_meet.dart';
import '../services/oauth_signin.dart';
import '../services/errors.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../ui/composer_screen.dart';
import '../ui/format.dart';
import '../ui/kit.dart';
import '../ui/message_view.dart' show mailRoute;
import '../ui/settings_screen.dart';
import '../ui/style.dart';
import 'cal_time_grid.dart';
import 'cal_widgets.dart';
import 'calendar_data.dart';
import 'holidays.dart';
import 'place.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:angaro_core/angaro_core.dart'
    show
        Account,
        Address,
        AuthMethod,
        CloudException,
        CloudService,
        Extension,
        MailStore,
        findMeetings,
        classifyMeeting,
        MeetingLink,
        GraphException,
        ZoomException,
        GoogleMeetException;

import '../ui/ai.dart';
import '../ui/pro_screen.dart';

String _two(int v) => v.toString().padLeft(2, '0');
String _time(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

DateTime _addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// Termin über mehrere Tage: an jedem Tag der ganze Zeitraum (Beginn mit Datum, wenn er nicht an diesem Tag liegt;
/// Ende immer mit Datum) – sonst stand auf jedem Tag „09:00 – 10:00“, als wären es zwei Termine
({String? from, String? to, bool allDay}) _spanOnDay(CalEvent ev, String? day) {
  if (ev.allDay) return (from: null, to: null, allDay: true);
  final sd = dayKey(DateTime.fromMillisecondsSinceEpoch(ev.start));
  final ed = dayKey(DateTime.fromMillisecondsSinceEpoch(ev.end > ev.start ? ev.end - 1 : ev.start));
  if (sd == ed) return (from: _time(ev.start), to: _time(ev.end), allDay: false);
  String date(int ms) { final d = DateTime.fromMillisecondsSinceEpoch(ms); return '${d.day}.${d.month}.'; }
  final from = (day ?? sd) == sd ? _time(ev.start) : '${date(ev.start)} ${_time(ev.start)}';
  return (from: from, to: '${date(ev.end)} ${_time(ev.end)}', allDay: false);
}

/// Vorschau-Karte beim Darüberfahren (Desktop) – wie im Webmailer: Rand links in der Kalenderfarbe,
/// Titel, Tag + Uhrzeit, Ort, Kalender als Pille
Widget _hoverTip(BuildContext context, UiEvent e, String? day, Widget child) {
  if (!{TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}.contains(Theme.of(context).platform)) return child;
  final a = AngaroColors.of(context);
  final span = _spanOnDay(e.ev, day);
  final title = e.ev.summary.isEmpty ? tr('(ohne Titel)') : e.ev.summary;
  final first = e.ev.days().first;
  final place = e.ev.location.trim().replaceFirst(RegExp(r',\s*(?=\d{4,5}\s)'), '\n');
  Widget ic(IconData i, Color c) => a.calm
      ? const SizedBox.shrink()
      : Container(
          width: 20, height: 20, margin: const EdgeInsets.only(right: 8, top: 1),
          decoration: BoxDecoration(color: c.withValues(alpha: .14), shape: BoxShape.circle),
          child: Icon(i, size: 12, color: c));
  final card = Container(
    constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: a.pane,
      borderRadius: BorderRadius.circular(a.calm ? 8 : 12),
      border: Border(left: BorderSide(color: e.color, width: 4), top: BorderSide(color: a.border), right: BorderSide(color: a.border), bottom: BorderSide(color: a.border)),
      boxShadow: [BoxShadow(color: const Color(0xFF1C0D33).withValues(alpha: a.calm ? .10 : .16), blurRadius: a.calm ? 14 : 32, offset: Offset(0, a.calm ? 4 : 12))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: a.text)),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ic(Icons.schedule_rounded, a.accent),
        Flexible(child: Text.rich(TextSpan(children: [
          TextSpan(text: longDay(parseDay(first))),
          const TextSpan(text: '\n'),
          TextSpan(text: span.allDay ? tr('ganztägig') : '${span.from} – ${span.to}', style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
        ]), style: TextStyle(fontSize: 12.5, height: 1.4, color: a.sub))),
      ]),
      if (place.isNotEmpty) ...[
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ic(Icons.place_outlined, const Color(0xFFD8333F)),
          Flexible(child: Text(place, style: TextStyle(fontSize: 12.5, height: 1.4, color: a.sub))),
        ]),
      ],
      if (e.calName.isNotEmpty) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(7, 2, 9, 2),
          decoration: BoxDecoration(color: e.color.withValues(alpha: .16), borderRadius: BorderRadius.circular(a.calm ? 6 : 999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 7, height: 7, decoration: BoxDecoration(color: e.color, shape: BoxShape.circle)),
            const SizedBox(width: 5),
            Text(e.calName, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color.lerp(e.color, a.text, .3))),
          ]),
        ),
      ],
    ]),
  );
  return _HoverTip(card: card, child: child);
}

/// Zeigt [card] nach kurzer Pause genau beim Mauszeiger (nicht am Termin ausgerichtet)
class _HoverTip extends StatefulWidget {
  const _HoverTip({required this.card, required this.child});
  final Widget card;
  final Widget child;
  @override
  State<_HoverTip> createState() => _HoverTipState();
}

class _HoverTipState extends State<_HoverTip> {
  final _portal = OverlayPortalController();
  Timer? _timer;
  Offset _pos = Offset.zero;
  Offset _shown = Offset.zero;

  void _hide() {
    _timer?.cancel();
    _timer = null;
    if (_portal.isShowing) _portal.hide();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (e) {
        _pos = e.position;
        _timer?.cancel();
        _timer = Timer(const Duration(milliseconds: 350), () {
          if (!mounted) return;
          setState(() => _shown = _pos);
          _portal.show();
        });
      },
      onHover: (e) => _pos = e.position,
      onExit: (_) => _hide(),
      child: Listener(
        onPointerDown: (_) => _hide(),
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (ctx) {
            final size = MediaQuery.sizeOf(ctx);
            final below = _shown.dy + 200 < size.height;
            // zentriert unter dem Mauszeiger (Karte höchstens 300 px breit, bleibt im Fenster)
            final cx = math.max(158.0, math.min(_shown.dx, size.width - 158));
            return Positioned(
              left: cx,
              top: below ? _shown.dy + 16 : null,
              bottom: below ? null : size.height - _shown.dy + 10,
              child: FractionalTranslation(
                translation: const Offset(-.5, 0),
                child: IgnorePointer(child: Material(color: Colors.transparent, child: widget.card)),
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

/// Text der kleinen Chips (Monat/Woche): Uhrzeit nur am ersten Tag, „– Ende“ am letzten
String _chipLabel(CalEvent ev, String? day) {
  final title = ev.summary.isEmpty ? tr('(ohne Titel)') : ev.summary;
  if (ev.allDay) return title;
  final sd = dayKey(DateTime.fromMillisecondsSinceEpoch(ev.start));
  final ed = dayKey(DateTime.fromMillisecondsSinceEpoch(ev.end > ev.start ? ev.end - 1 : ev.start));
  final d = day ?? sd;
  if (sd == ed || d == sd) return '${_time(ev.start)} $title';
  if (d == ed) return '– ${_time(ev.end)} $title';
  return title;
}

/// „16. Nov. – 22. Nov. 2026“
String _weekTitle(DateTime start) {
  final end = _addDays(start, 6);
  return '${dayMonth(start)} – ${dayMonth(end)} ${end.year}';
}

/// Montag vor dem Ersten (Englisch: Sonntag)
DateTime _gridStart(DateTime month) {
  final first = DateTime(month.year, month.month, 1);
  final startDow = Tr.lang == 'en' ? DateTime.sunday : DateTime.monday;
  return _addDays(first, -((first.weekday - startDow + 7) % 7));
}

String whenText(CalEvent e) {
  if (e.allDay && e.startDate != null) {
    final s = parseDay(e.startDate!);
    final last = _addDays(parseDay(e.endDate ?? e.startDate!), -1);
    return dayKey(last).compareTo(dayKey(s)) > 0 ? '${dayWithYear(s)} – ${dayWithYear(last)} · ${tr('ganztägig')}' : '${dayWithYear(s)} · ${tr('ganztägig')}';
  }
  final s = DateTime.fromMillisecondsSinceEpoch(e.start);
  final en = DateTime.fromMillisecondsSinceEpoch(e.end);
  return dayKey(s) == dayKey(en) || e.end <= e.start
      ? '${dayWithYear(s)}, ${clockTime(s)} – ${clockTime(en)}'
      : '${dayWithYear(s)}, ${clockTime(s)} – ${dayMonth(en)}, ${clockTime(en)}';
}

/// Öffnet den Kalender als eigene Seite (Handy/Tablet); am Desktop zeigt ihn die Hauptansicht.
/// „15 Minuten vorher“, „1 Tag vorher“ … (ganztägig: bezogen auf 9:00 am Tag)
String alarmLabel(int m, {bool allDay = false}) {
  if (m == 0) return allDay ? tr('Am Tag (9:00)') : tr('Zu Beginn');
  if (m % 10080 == 0) return trN(m ~/ 10080, '{n} Woche vorher', '{n} Wochen vorher');
  if (m % 1440 == 0) return trN(m ~/ 1440, '{n} Tag vorher', '{n} Tage vorher');
  if (m % 60 == 0) return trN(m ~/ 60, '{n} Stunde vorher', '{n} Stunden vorher');
  return trN(m, '{n} Minute vorher', '{n} Minuten vorher');
}

class CalendarScreen extends StatelessWidget {
  const CalendarScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CalendarScreen()));

  @override
  Widget build(BuildContext context) => AngaroBackdrop(
          child: Scaffold(
        backgroundColor: Colors.transparent,
        body: const SafeArea(bottom: false, child: CalendarView(standalone: true)),
      ));
}

class CalendarView extends StatefulWidget {
  const CalendarView({super.key, this.standalone = false, this.onMenu});

  final bool standalone;
  final VoidCallback? onMenu;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _Edit {
  _Edit(this.ev, this.calId, this.prev);

  final CalEvent ev;
  final String calId;
  final UiEvent? prev;
}

class _CalendarViewState extends State<CalendarView> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  /// Montag der angezeigten Woche (Wochenansicht)
  late DateTime _week = _weekStart(DateTime.now());
  String _view = 'month';
  String _day = dayKey(DateTime.now());
  List<UiEvent> _events = [];
  List<String> _errors = [];
  bool _loading = true;
  UiEvent? _selected;

  /// breit: Tagesliste als Fenster („+N“ in der Monatsansicht)
  bool _dayPopup = false;

  /// verfügbare Breite des Hauptbereichs (für den Kopf)
  double? _mainWidth;
  _Edit? _edit;
  bool _busy = false;
  bool _connecting = false;

  /// „Kalender verbinden“: direkt die Kalender aller Mail-Konten suchen (ohne Umweg über die Einstellungen)
  Future<void> _connectAll() async {
    final c = AppScope.read(context);
    if (!c.cloud.isSignedIn) {
      await SettingsScreen.open(context, initial: 'calendar');
      _load();
      return;
    }
    setState(() => _connecting = true);
    final errs = <String>[];
    var ok = 0;
    for (final acc in c.allAccounts.where((x) => !x.isPop)) {
      try {
        await connectAccountCalendar(context, _repo, acc);
        ok++;
      } catch (e) {
        errs.add('${acc.email}: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _errors = errs;
    });
    if (ok > 0) _load();
  }

  String _err = '';
  int _gen = 0;

  /// Agenda: blättern in 30-Tage-Schritten (wie Webmailer)
  int _listOff = 0;

  CalendarRepo get _repo => CalendarRepo(AppScope.read(context));

  (DateTime, DateTime) get _range {
    if (_view == 'list') {
      final n = DateTime.now();
      final s = _addDays(DateTime(n.year, n.month, n.day), _listOff);
      return (s, _addDays(s, 90));
    }
    if (_view == 'week' || _view == 'workweek') return (_week, _addDays(_week, 7));
    if (_view == 'day') {
      final d = parseDay(_day);
      return (d, _addDays(d, 1));
    }
    final s = _gridStart(_month);
    return (s, _addDays(s, 42));
  }

  static DateTime _weekStart(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));

  /// Zurück/Vor: Monat oder Woche
  void _step(int dir) {
    setState(() {
      if (_view == 'list') {
        _listOff += 30 * dir;
      } else if (_view == 'day') {
        final d = _addDays(parseDay(_day), dir);
        _day = dayKey(d);
        _week = _weekStart(d);
        _month = DateTime(d.year, d.month);
      } else if (_view == 'week' || _view == 'workweek') {
        _week = _addDays(_week, 7 * dir);
        _day = dayKey(_week);
      } else {
        _month = DateTime(_month.year, _month.month + dir);
        // gewählter Tag wandert mit: heute, wenn im Monat, sonst der Erste
        final n = DateTime.now();
        _day = n.year == _month.year && n.month == _month.month ? dayKey(n) : dayKey(_month);
      }
    });
    _load();
  }

  /// Ansicht wechseln: Woche/Arbeitswoche zeigen die Woche des gewählten Tags, Monat den Monat der Woche
  void _setView(String v) {
    setState(() {
      if (v == 'week' || v == 'workweek') {
        final d = parseDay(_day);
        _week = _weekStart(_view == 'month' && d.month != _month.month ? _month : d);
      } else if (v == 'month' && (_view == 'week' || _view == 'workweek')) {
        _month = DateTime(_week.year, _week.month);
      } else if (v == 'day' && _view == 'month' && parseDay(_day).month != _month.month) {
        _day = dayKey(_month);
      }
      _view = v;
    });
    _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    // kann nach einem await (Einstellungen, Papierkorb …) aufgerufen werden, wenn die Ansicht schon weg ist
    if (!mounted) return;
    final gen = ++_gen;
    setState(() => _loading = true);
    final (from, to) = _range;
    try {
      // sofort der zuletzt geladene Stand (vom Gerät), dann frisch vom Server
      final (cached, _) = await _repo.loadRange(from, to, cachedOnly: true);
      if (!mounted || gen != _gen) return;
      if (cached.isNotEmpty) setState(() => _events = cached);
      final (ev, errs) = await _repo.loadRange(from, to);
      if (!mounted || gen != _gen) return;
      setState(() {
        _events = ev;
        _errors = errs;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _errors = ['$e']);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  /// Termine plus Geburtstage aus den Kontakten (Einstellung „Geburtstage im Kalender anzeigen“)
  List<UiEvent> get _shown {
    final (from, to) = _range;
    final b = _repo.birthdaysFor(from, to);
    return b.isEmpty ? _events : [...b, ..._events];
  }

  Map<String, List<UiEvent>> get _byDay {
    final m = <String, List<UiEvent>>{};
    for (final e in _shown) {
      for (final k in e.ev.days()) {
        (m[k] ??= []).add(e);
      }
    }
    return m;
  }

  Map<String, String> _holidays(DateTime from, DateTime to) => _repo.holidaysFor(from, to, Tr.lang, PlatformDispatcher.instance.locale.countryCode);

  /// Ansicht wählen (schmal): Pille mit Menü direkt darunter
  Widget _viewPill(AngaroColors a) {
    final views = [('day', tr('Tag')), ('week', tr('Woche')), ('workweek', tr('Arbeitswoche')), ('month', tr('Monat')), ('list', tr('Agenda'))];
    final cur = views.firstWhere((v) => v.$1 == _view, orElse: () => views[3]).$2;
    return PopupMenuButton<String>(
      tooltip: tr('Monat'),
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: a.pane,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: a.border)),
      onSelected: _setView,
      itemBuilder: (_) => [
        for (final (v, l) in views)
          PopupMenuItem(
            value: v,
            height: 44,
            child: Row(children: [
              SizedBox(width: 26, child: v == _view ? Icon(Icons.check_rounded, size: 18, color: a.accent) : null),
              Text(l, style: TextStyle(color: a.text, fontWeight: v == _view ? FontWeight.w700 : FontWeight.w500)),
            ]),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(a.calm ? 8 : 999), border: Border.all(color: a.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(cur, style: TextStyle(color: a.text, fontWeight: FontWeight.w600, fontSize: 14)),
          const SizedBox(width: 4),
          Icon(Icons.expand_more_rounded, size: 18, color: a.sub),
        ]),
      ),
    );
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= 900;

  bool _canMove(UiEvent e) => !e.readOnly && e.ev.rrule == null && e.ev.recurrenceId == null && !e.calId.startsWith('birthdays');

  /// Termin auf einen anderen Tag verschieben (Uhrzeit und Dauer bleiben)
  Future<void> _moveTo(UiEvent e, String k) async {
    final from = e.ev.days().first;
    if (from == k) return;
    final diff = parseDay(k).difference(parseDay(from)).inDays;
    final ev = e.ev.copy()..sequence = e.ev.sequence + 1;
    if (ev.allDay && ev.startDate != null) {
      ev.startDate = dayKey(_addDays(parseDay(ev.startDate!), diff));
      ev.endDate = dayKey(_addDays(parseDay(ev.endDate ?? ev.startDate!), diff));
    } else {
      final s0 = ev.startLocal, e0 = ev.endLocal;
      ev.start = DateTime(s0.year, s0.month, s0.day + diff, s0.hour, s0.minute).millisecondsSinceEpoch;
      ev.end = DateTime(e0.year, e0.month, e0.day + diff, e0.hour, e0.minute).millisecondsSinceEpoch;
    }
    if (await _act(() => _repo.save(e.calId, ev, e))) {
      setState(() => _day = k);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Termin verschoben'))));
      if (ev.attendees.isNotEmpty && ev.organizer != null) unawaited(_invite(ev.organizer!.email, ev, e.ev));
    }
  }

  /// Tageszelle, auf die man einen Termin ziehen kann
  Widget _drop(String k, Widget child) => DragTarget<UiEvent>(
        onWillAcceptWithDetails: (d) => d.data.ev.days().first != k,
        onAcceptWithDetails: (d) => _moveTo(d.data, k),
        builder: (ctx, cand, _) => cand.isEmpty
            ? child
            : DecoratedBox(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: AngaroColors.of(ctx).accent, width: 2)),
                child: child,
              ),
      );

  /// Aussehen eines Termins im Monat/in der Woche
  Widget _chipBox(UiEvent e, bool declined, AngaroColors a, [String? day]) => Container(
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: e.color.withValues(alpha: e.ev.show == 'free' ? .06 : .14),
          borderRadius: BorderRadius.circular(5),
          border: Border(left: BorderSide(color: e.color, width: 3)),
        ),
        child: Text(
          _chipLabel(e.ev, day),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            color: a.text,
            decoration: declined ? TextDecoration.lineThrough : null,
            fontStyle: e.mine == 'NEEDS-ACTION' || e.ev.show == 'tentative' ? FontStyle.italic : null,
          ),
        ),
      );

  void _newEvent([String? k]) {
    final key = k ?? _day;
    final d = parseDay(key);
    final now = DateTime.now();
    final startH = key == dayKey(now) ? (now.hour + 1).clamp(0, 22) : 9;
    final start = DateTime(d.year, d.month, d.day, startH).millisecondsSinceEpoch;
    final cfg = _repo.settings();
    final cals = _repo.writable();
    _openSide(() {
      _selected = null;
      _edit =
          _Edit(CalEvent(uid: newEventUid(), start: start, end: start + 3600000), CalendarRepo.pickNewCal(cals, cfg.defaultCal, angaroCal), null);
    });
  }

  /// Termin-Entwurf (aus einer Mail) im Editor öffnen – Tag dorthin springen
  void _newEventFrom(CalEvent ev) {
    final cfg = _repo.settings();
    final cals = _repo.writable();
    final d = DateTime.fromMillisecondsSinceEpoch(ev.start);
    setState(() {
      _day = dayKey(d);
      _month = DateTime(d.year, d.month);
      _week = _weekStart(d);
    });
    _openSide(() {
      _selected = null;
      _edit = _Edit(ev, CalendarRepo.pickNewCal(cals, cfg.defaultCal, angaroCal), null);
    });
  }

  /// Seitenleiste öffnen – am Handy als eigene Seite
  void _openSide(VoidCallback change) {
    setState(change);
    if (!_wide) {
      // wie beim Öffnen einer Mail: kurz einblenden mit leichtem Heranzoomen
      Navigator.of(context)
          .push(mailRoute(Builder(
        builder: (ctx) => AngaroBackdrop(
            child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
              child: StatefulBuilder(
                  builder: (ctx, set) => _side(ctx, close: () {
                        // nach dem Speichern (async) kann die Seite schon geschlossen sein
                        if (ctx.mounted) Navigator.of(ctx).maybePop();
                      }, rebuild: set))),
        )),
      )))
          .then((_) {
        if (mounted) {
          setState(() {
            _edit = null;
            _selected = null;
          });
        }
      });
    }
  }

  /// „Heute“/„Morgen“ über dem Datum
  String? _badge(String k) {
    final n = DateTime.now();
    if (k == dayKey(n)) return tr('Heute');
    if (k == dayKey(DateTime(n.year, n.month, n.day + 1))) return tr('Morgen');
    return null;
  }

  void _openEdit(UiEvent u) {
    CalEvent ev = u.ev.copy()..recurrenceId = null;
    if (isAngaroCal(u.calId) && u.ev.rrule != null && u.id != null) {
      final master = AppScope.read(context).store.doc('events', u.id!);
      if (master != null) ev = CalEvent.fromJson(master);
    }
    setState(() => _edit = _Edit(ev, u.calId, u));
  }

  /// Einladungen/Absagen an Teilnehmende – Rückmeldung als kurzer Hinweis unten
  Future<void> _invite(String? from, CalEvent? ev, CalEvent? prev) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final n = await _repo.sendInvites(from, ev, prev, whenText);
      if (n > 0)
        messenger?.showSnackBar(SnackBar(content: Text(ev == null ? tr('Absage an {n} gesendet', {'n': n}) : tr('Einladung an {n} gesendet', {'n': n}))));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(tr('Termin gespeichert, aber die Einladung konnte nicht gesendet werden: {v}', {'v': friendlyError(e)}))));
    }
  }

  Future<bool> _act(Future<void> Function() fn) async {
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      await fn();
      await _load();
      return true;
    } catch (e) {
      if (mounted) setState(() => _err = e is Exception ? e.toString().replaceFirst('Exception: ', '') : '$e');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final c = AppScope.of(context); // bei Änderungen (Abgleich) neu zeichnen
    // Widget „Neuer Termin“ angetippt
    if (c.pendingNewEvent) {
      c.pendingNewEvent = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _newEvent();
      });
    }
    // „Im Kalender eintragen“ aus einer Mail: Termin zum Prüfen im Editor öffnen
    final draft = c.pendingEventDraft;
    if (draft is CalEvent) {
      c.pendingEventDraft = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _newEventFrom(draft);
      });
    }
    final main = LayoutBuilder(builder: (ctx, box) {
      _mainWidth = box.maxWidth;
      return _main(ctx);
    });
    // als eigene Seite liefert die Seite den Hintergrund – ein zweiter darunter ergäbe eine Kante unter der Statusleiste
    if (!_wide) return widget.standalone ? main : AngaroBackdrop(child: main);
    // breit: keine Seitenleiste – Termin, Tagesliste und Editor als Fenster über dem Kalender
    bool popup() => _edit != null || _selected != null || _dayPopup;
    final want = popup();
    if (want != _editorPortal.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final w = popup() && _wide;
        if (w && !_editorPortal.isShowing) _editorPortal.show();
        if (!w && _editorPortal.isShowing) _editorPortal.hide();
      });
    }
    return OverlayPortal(
      controller: _editorPortal,
      overlayChildBuilder: (ctx) => _editorWindow(ctx),
      child: ColoredBox(color: a.pane, child: main),
    );
  }

  final _editorPortal = OverlayPortalController();

  /// Fenster „Neuer Termin“/„Bearbeiten“ wie im Webmailer: abgedunkelter Hintergrund, Karte mit Farbstreifen,
  /// Überschrift mittig, Schaltflächen unten fest; Esc oder Klick daneben schließt
  Widget _editorWindow(BuildContext ctx) {
    final edit = _edit;
    if (edit == null && _selected == null && !_dayPopup) return const SizedBox.shrink();
    final a = AngaroColors.of(ctx);
    final size = MediaQuery.sizeOf(ctx);
    void back() => setState(() {
          _selected = null;
          _edit = null;
          _dayPopup = false;
        });
    // Esc/Klick daneben: im Editor nur den Editor schließen (zurück zum Termin), sonst das ganze Fenster
    void cancel() => setState(() {
          if (_edit != null) {
            _edit = null;
            _err = '';
            if (_selected == null) _dayPopup = false;
          } else {
            _selected = null;
            _dayPopup = false;
          }
        });
    final content = edit != null
        ? _editorFor(edit, back, (fn) => setState(fn), dialog: true)
        : SizedBox(height: math.min(size.height * .8, 620), child: _side(ctx, close: back, rebuild: (fn) => setState(fn)));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): cancel},
      child: Stack(children: [
        Positioned.fill(
          child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
            onTap: _busy ? null : cancel,
            child: const ColoredBox(color: Color(0x8C0B0616)),
          )),
        ),
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: edit != null ? 580 : 480, maxHeight: size.height * .92),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: DecoratedBox(
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 40, offset: Offset(0, 18))]),
                child: Material(
                  color: a.pane,
                  clipBehavior: Clip.antiAlias,
                  shape: StripeBorder(borderRadius: BorderRadius.circular(24), from: const Color(0xFFFF4FD8), to: a.accent),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  // ---------------------------------------------------------------- Hauptbereich

  Widget _main(BuildContext context) {
    final a = AngaroColors.of(context);
    final (from, to) = _range;
    final hol = _holidays(from, to);
    final byDay = _byDay;
    final today = dayKey(DateTime.now());
    final cfg = _repo.settings();
    final title = switch (_view) {
      'month' => monthYear(_month),
      'week' || 'workweek' => '${_weekTitle(_week)} · ${tr('KW {n}', {'n': isoWeek(_week)})}',
      'day' => longDay(parseDay(_day)),
      _ => _listOff == 0 ? tr('Demnächst') : '${dayWithYear(from)} – ${dayWithYear(_addDays(to, -1))}',
    };

    final more = PopupMenuButton<String>(
      tooltip: tr('Mehr'),
      icon: Icon(Icons.more_horiz_rounded, color: a.text),
      onSelected: (v) async {
        if (v == 'settings') {
          await SettingsScreen.open(context, initial: 'calendar');
          _load();
        } else if (v == 'trash') {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const _CalTrashScreen()));
          _load();
        } else if (v == 'connect') {
          await _connectAll();
        }
      },
      itemBuilder: (_) => [
        // statt des früheren Tipp-Hinweises oben: Kalender der Mail-Konten verbinden, solange keiner verbunden ist
        if (!cfg.accounts.values.any((x) => x.enabled)) PopupMenuItem(value: 'connect', enabled: !_connecting, child: Text(tr('Kalender verbinden'))),
        PopupMenuItem(value: 'trash', child: Text(tr('Papierkorb'))),
        PopupMenuItem(value: 'settings', child: Text(tr('Kalender-Einstellungen'))),
      ],
    );
    // Suche in Titel, Ort, Personen und Notizen (ein Jahr zurück und voraus)
    final search = IconButton(
      tooltip: tr('Termine durchsuchen'),
      icon: Icon(Icons.search_rounded, color: a.text),
      onPressed: () async {
        final u = await Navigator.of(context).push<UiEvent>(MaterialPageRoute(builder: (_) => const _CalSearchScreen()));
        if (u == null || !mounted) return;
        final d = u.ev.startLocal;
        setState(() {
          _day = dayKey(d);
          _month = DateTime(d.year, d.month);
          _week = _weekStart(d);
        });
        _load();
        _openSide(() {
          _selected = u;
          _edit = null;
        });
      },
    );
    // Unterkalender ein-/ausblenden (eigene, Konten, Abos, Geburtstage, Feiertage)
    final layers = IconButton(
      tooltip: tr('Kalender'),
      icon: Icon(Icons.layers_outlined, color: a.text),
      onPressed: () async {
        await showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const _SubCalendarsSheet());
        if (mounted) _load();
      },
    );
    // Ansicht als Auswahl, wenn Tag … Agenda nicht in die Zeile passen (iPad hochkant, Handy)
    final narrowHead = (_mainWidth ?? MediaQuery.sizeOf(context).width) < 640;
    // Kopf: oben Titel mit „Neuer Termin“ und Menü rechts daneben, darunter Heute-Navigation links und Ansicht rechts
    final headPadded = Padding(
      padding: EdgeInsets.fromLTRB(12, widget.standalone ? 0 : 8, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // als eigene Seite: Kopf wie bei Kontakte (Zurück links, Monat mittig, Neuer Termin + Menü rechts)
        if (!widget.standalone)
          Row(children: [
            if (widget.onMenu != null) IconButton(icon: Icon(Icons.menu_rounded, color: a.text), onPressed: widget.onMenu) else const SizedBox(width: 4),
            // Monatsname bekommt den ganzen freien Platz (nicht mit einem Abstandhalter teilen)
            Expanded(
                child: Row(children: [
              Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: serif(26, color: a.text))),
              if (_loading)
                const Padding(padding: EdgeInsets.only(left: 10), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
            ])),
            // schmal: „Neuer Termin“ und Suche stehen unten neben der Ansicht – der Monatsname bleibt lesbar
            if (!narrowHead) ...[
              PillButton(label: tr('Neuer Termin'), icon: Icons.add_rounded, kind: PillKind.primary, small: true, onPressed: () => _newEvent()),
              search,
            ],
            layers,
            more,
          ]),
        const SizedBox(height: 8),
        Row(children: [
          ...[
            IconButton(
              tooltip: _view == 'week' ? tr('Vorherige Woche') : tr('Vorheriger Monat'),
              icon: Icon(Icons.chevron_left_rounded, color: a.sub),
              onPressed: () => _step(-1),
            ),
            PillButton(
              label: tr('Heute'),
              small: true,
              onPressed: () {
                final n = DateTime.now();
                setState(() {
                  _listOff = 0;
                  _month = DateTime(n.year, n.month);
                  _week = _weekStart(n);
                  _day = dayKey(n);
                });
                _load();
              },
            ),
            IconButton(
              tooltip: _view == 'week' ? tr('Nächste Woche') : tr('Nächster Monat'),
              icon: Icon(Icons.chevron_right_rounded, color: a.sub),
              onPressed: () => _step(1),
            ),
          ],
          const Spacer(),
          // Ansicht: Tag, Woche, Arbeitswoche, Monat, Liste (schmal als Auswahl)
          if (narrowHead) ...[
            _viewPill(a),
            search,
            IconButton.filled(
              tooltip: tr('Neuer Termin'),
              style: IconButton.styleFrom(backgroundColor: a.accent, foregroundColor: a.onAccent),
              icon: const Icon(Icons.add_rounded),
              onPressed: () => _newEvent(),
            ),
          ] else
            Segmented<String>(
              items: [('day', tr('Tag')), ('week', tr('Woche')), ('workweek', tr('Arbeitswoche')), ('month', tr('Monat')), ('list', tr('Agenda'))],
              value: _view,
              onChanged: _setView,
            ),
        ]),
      ]),
    );
    // Kopf am selben Platz wie auf allen Seiten (ohne zusätzlichen Innenabstand)
    final head = widget.standalone
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            PageHead(
              title: title,
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                if (_loading)
                  const Padding(padding: EdgeInsets.only(right: 6), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
                if (!narrowHead) ...[
                  IconButton(tooltip: tr('Neuer Termin'), icon: const Icon(Icons.add_rounded), onPressed: () => _newEvent()),
                  search,
                ],
                layers,
                more,
              ],
            ),
            headPadded,
          ])
        : headPadded;

    final hints = <Widget>[
      if (_errors.isNotEmpty)
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFFBEAE6), borderRadius: BorderRadius.circular(10)),
          child: Text(_errors.join(' · '), style: const TextStyle(color: Color(0xFF8A2F1F), fontSize: 13)),
        ),
    ];

    Widget chip(UiEvent e, [String? day]) {
      final declined = e.mine == 'DECLINED' || e.ev.status == 'CANCELLED';
      final raw = _chipBox(e, declined, a, day);
      final box = _hoverTip(context, e, day, raw);
      // Ziehen auf einen anderen Tag verschiebt den Termin (gleiche Uhrzeit) – nicht bei Serien und schreibgeschützten
      if (_canMove(e)) {
        return LongPressDraggable<UiEvent>(
          data: e,
          delay: const Duration(milliseconds: 250),
          feedback: Material(color: Colors.transparent, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 180), child: raw)),
          childWhenDragging: Opacity(opacity: .35, child: raw),
          child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
            onTap: () => _openSide(() {
              _selected = e;
              _edit = null;
              _day = e.ev.days().first;
            }),
            child: box,
          )),
        );
      }
      return MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
        onTap: () => _openSide(() {
          _selected = e;
          _edit = null;
          _day = e.ev.days().first;
        }),
        child: box,
      ));
    }

    // Termin in der Zeitachse: Titel fett + Uhrzeit mit Uhr-Symbol (unter 34 px eine Zeile), Ort nur im Hinweis (Desktop)
    Widget gridChip(UiEvent e, String k, double? h) {
      if (h == null) return chip(e, k);
      final declined = e.mine == 'DECLINED' || e.ev.status == 'CANCELLED';
      final span = _spanOnDay(e.ev, k);
      final time = '${span.from} – ${span.to}';
      final title = e.ev.summary.isEmpty ? tr('(ohne Titel)') : e.ev.summary;
      final deco = TextStyle(
        decoration: declined ? TextDecoration.lineThrough : null,
        fontStyle: e.mine == 'NEEDS-ACTION' || e.ev.show == 'tentative' ? FontStyle.italic : null,
      );
      Widget box = Container(
        padding: const EdgeInsets.fromLTRB(6, 3, 4, 2),
        decoration: BoxDecoration(
          color: Color.alphaBlend(e.color.withValues(alpha: e.ev.show == 'free' ? .08 : .20), a.pane),
          borderRadius: BorderRadius.circular(6),
          border: Border(left: BorderSide(color: e.color, width: 3)),
        ),
        clipBehavior: Clip.hardEdge,
        child: h < 34
            ? Text.rich(
                TextSpan(children: [
                  TextSpan(text: '$title ', style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: span.from, style: TextStyle(color: a.sub)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: deco.copyWith(fontSize: 11.5, color: a.text),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Flexible(
                  child: Text(title,
                      maxLines: math.max(1, ((h - 24) / 15).floor()),
                      overflow: TextOverflow.ellipsis,
                      style: deco.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: a.text, height: 1.2)),
                ),
                Row(children: [
                  Icon(Icons.schedule_rounded, size: 11, color: a.sub),
                  const SizedBox(width: 3),
                  Expanded(child: Text(time, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: a.sub))),
                ]),
              ]),
      );
      final raw = box;
      box = _hoverTip(context, e, k, box);
      void open() => _openSide(() {
            _selected = e;
            _edit = null;
            _day = e.ev.days().first;
          });
      final tap = MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(onTap: open, child: box));
      if (!_canMove(e)) return tap;
      return LongPressDraggable<UiEvent>(
        data: e,
        delay: const Duration(milliseconds: 250),
        feedback: Material(color: Colors.transparent, child: SizedBox(width: 160, height: math.min(h, 80), child: raw)),
        childWhenDragging: Opacity(opacity: .35, child: raw),
        child: tap,
      );
    }

    Widget body;
    if (_view == 'month' && !_wide && MediaQuery.sizeOf(context).width < 600) {
      // Handy: Monat als Karte, darunter die Termine des gewählten Tags (ohne Seitenwechsel)
      final list = byDay[_day] ?? const <UiEvent>[];
      body = ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 28), children: [
        CalMonthCard(
          month: _month,
          gridStart: _gridStart(_month),
          today: today,
          selected: _day,
          dots: {
            for (final e in byDay.entries) e.key: [for (final u in e.value) u.color]
          },
          holidays: hol,
          onTap: (k) {
            final d = parseDay(k);
            final other = d.month != _month.month || d.year != _month.year;
            setState(() {
              _day = k;
              if (other) _month = DateTime(d.year, d.month);
            });
            if (other) _load();
          },
          onDoubleTap: (k) => _newEvent(k),
        ),
        _drop(_day, CalDayHeader(badge: _badge(_day), title: longDay(parseDay(_day)), holiday: hol[_day], count: list.length)),
        if (list.isEmpty)
          CalEmptyDay(onAdd: () => _newEvent(_day))
        else
          for (final e in list)
            _EventRow(
                day: _day,
                e: e,
                onTap: () => _openSide(() {
                      _selected = e;
                      _edit = null;
                    })),
      ]);
    } else if (_view == 'month') {
      final start = _gridStart(_month);
      final compact = !_wide && MediaQuery.sizeOf(context).width < 600;
      // Termine über mehrere Tage als durchgehender Balken – je Woche eine feste Spur, damit der Balken an jedem Tag
      // auf gleicher Höhe liegt (wie im Webmailer)
      final laneOf = <String, int>{}; // '$Woche|$key' → Spur
      for (var r = 0; r < 6; r++) {
        final seen = <String, ({UiEvent e, List<int> cols, String first, int len})>{};
        for (var col = 0; col < 7; col++) {
          for (final e in byDay[dayKey(_addDays(start, r * 7 + col))] ?? const <UiEvent>[]) {
            final all = e.ev.days();
            if (all.length < 2) continue;
            final x = seen[e.key] ?? (e: e, cols: <int>[], first: all.first, len: all.length);
            x.cols.add(col);
            seen[e.key] = x;
          }
        }
        final used = <Set<int>>[];
        final sorted = seen.values.toList()..sort((a, b) => a.first != b.first ? a.first.compareTo(b.first) : b.len.compareTo(a.len));
        for (final x in sorted) {
          var l = 0;
          while (l < used.length && x.cols.any(used[l].contains)) {
            l++;
          }
          if (l == used.length) used.add(<int>{});
          used[l].addAll(x.cols);
          laneOf['$r|${x.e.key}'] = l;
        }
      }
      Widget spanBar(UiEvent e, String k, int col) {
        final all = e.ev.days();
        final first = all.first == k, last = all.last == k;
        final declined = e.mine == 'DECLINED' || e.ev.status == 'CANCELLED';
        final label = first || col == 0
            ? (!e.ev.allDay && first ? '${_time(e.ev.start)} ' : '') + (e.ev.summary.isEmpty ? tr('(ohne Titel)') : e.ev.summary)
            : '';
        return MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
          onTap: () => _openSide(() {
            _selected = e;
            _edit = null;
            _day = all.first;
          }),
          child: _hoverTip(context, e, all.first, Container(
            height: 18,
            margin: EdgeInsets.only(top: 2, left: first ? 5 : 0, right: last ? 5 : 0),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: e.color.withValues(alpha: .22),
              borderRadius: BorderRadius.horizontal(left: Radius.circular(first ? 5 : 0), right: Radius.circular(last ? 5 : 0)),
            ),
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                style: TextStyle(fontSize: 11.5, color: a.text, decoration: declined ? TextDecoration.lineThrough : null)),
          )),
        ));
      }

      body = Column(children: [
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(weekdayShort(_addDays(start, i).weekday - 1),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: a.sub)),
              ),
            ),
        ]),
        Expanded(
          child: Column(children: [
            for (var w = 0; w < 6; w++)
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < 7; i++)
                    () {
                      final d = _addDays(start, w * 7 + i);
                      final k = dayKey(d);
                      final list = byDay[k] ?? const <UiEvent>[];
                      final out = d.month != _month.month;
                      final sel = k == _day;
                      final isHol = hol.containsKey(k);
                      return Expanded(
                        child: _drop(
                            k,
                            InkWell(
                              // breit: Klick ins Leere zeigt die Termine des Tages als Fenster
                              onTap: () => _openSide(() {
                                _day = k;
                                _selected = null;
                                _edit = null;
                                if (_wide) _dayPopup = true;
                              }),
                              onDoubleTap: () => _newEvent(k),
                              child: Container(
                                margin: const EdgeInsets.all(1),
                                padding: EdgeInsets.fromLTRB(compact ? 5 : 0, 4, compact ? 5 : 0, 2),
                                decoration: BoxDecoration(
                                  color: sel ? a.accent.withValues(alpha: .05) : (out ? a.bg.withValues(alpha: .5) : Colors.transparent),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: a.border.withValues(alpha: .6)),
                                ),
                                clipBehavior: Clip.hardEdge,
                                // Kalenderwoche (ISO) unten links in der ersten Zelle jeder Zeile
                                child: Stack(children: [
                                  if (!compact && i == 0)
                                    Positioned(
                                      left: 7,
                                      bottom: 3,
                                      child: Text(tr('KW {n}', {'n': isoWeek(d)}),
                                          style: TextStyle(fontSize: 10, color: a.sub.withValues(alpha: .7), fontWeight: FontWeight.w600)),
                                    ),
                                  Positioned.fill(child: LayoutBuilder(builder: (ctx, box) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Padding(padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 5), child: Row(children: [
                                    // heute nur als Kreis; Nachbarmonat blass (wie Webmailer)
                                    Container(
                                      width: 22,
                                      height: 22,
                                      alignment: Alignment.center,
                                      decoration: k == today
                                          ? BoxDecoration(color: a.calm ? a.accent : null, gradient: a.calm ? null : LinearGradient(colors: [a.strong, a.accent]), shape: BoxShape.circle)
                                          : null,
                                      child: Text('${d.day}',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: k == today
                                                ? Colors.white
                                                : (isHol ? holidayRed : a.text).withValues(alpha: out ? .4 : 1),
                                          )),
                                    ),
                                    if (isHol && !compact) ...[
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(hol[k]!,
                                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: Color(0xFFB3412E))),
                                      ),
                                    ],
                                  ])),
                                  if (compact)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Wrap(spacing: 3, runSpacing: 3, children: [
                                        for (final e in list.take(4))
                                          Container(width: 6, height: 6, decoration: BoxDecoration(color: e.color, shape: BoxShape.circle)),
                                      ]),
                                    )
                                  else
                                    ...() {
                                      // so viele Zeilen, wie in die Zelle passen (Datumszeile ~22 px, Zeile ~20 px), erst dann „+N“;
                                      // zuerst die Spuren der mehrtägigen Termine (Balken oder Lücke), dann die übrigen
                                      final fit = math.max(1, ((box.maxHeight - 24) / 20).floor());
                                      final r = w, col = i;
                                      final multi = list.where((e) => laneOf.containsKey('$r|${e.key}')).toList();
                                      final single = list.where((e) => !laneOf.containsKey('$r|${e.key}')).toList();
                                      final used = multi.fold<int>(0, (m, e) => math.max(m, laneOf['$r|${e.key}']! + 1));
                                      final total = used + single.length;
                                      final cap = total <= fit ? total : math.max(1, fit - 1);
                                      final rows = <Widget>[];
                                      for (var l = 0; l < math.min(used, cap); l++) {
                                        final e = multi.where((x) => laneOf['$r|${x.key}'] == l).firstOrNull;
                                        rows.add(e == null ? const SizedBox(height: 20) : spanBar(e, k, col));
                                      }
                                      final room = math.max(0, cap - rows.length);
                                      final shownMulti = multi.where((e) => laneOf['$r|${e.key}']! < rows.length).length;
                                      final hidden = (multi.length - shownMulti) + math.max(0, single.length - room);
                                      return [
                                        ...rows,
                                        for (final e in single.take(room)) Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: chip(e, k)),
                                        if (hidden > 0)
                                          MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () => _wide
                                                ? setState(() {
                                                    _day = k;
                                                    _selected = null;
                                                    _edit = null;
                                                    _dayPopup = true;
                                                  })
                                                : _openSide(() {
                                                    _day = k;
                                                    _selected = null;
                                                    _edit = null;
                                                  }),
                                            child: Padding(
                                              padding: const EdgeInsets.only(left: 6, top: 1),
                                              child: Text('+$hidden', style: TextStyle(fontSize: 11, color: a.sub)),
                                            ),
                                          )),
                                      ];
                                    }(),
                                ]))),
                                ]),
                              ),
                            )),
                      );
                    }(),
                ]),
              ),
          ]),
        ),
      ]);
      body = Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: body);
    } else if (_view == 'week' || _view == 'workweek') {
      // Wochenansicht: breit sieben Spalten, am Handy die Tage untereinander (jeder Tag eine Karte);
      // Arbeitswoche: nur die Arbeitstage aus den Einstellungen
      final work = cfg.workDays;
      final days = [for (var i = 0; i < 7; i++) _addDays(_week, i)].where((d) => _view == 'week' || work.contains(d.weekday)).toList();
      void openDay(String k) => _openSide(() {
            _day = k;
            _selected = null;
            _edit = null;
            if (_wide) _dayPopup = true;
          });
      Widget dayHead(DateTime d, {bool big = false, bool grid = false}) {
        final k = dayKey(d);
        final isToday = k == today;
        return Row(children: [
          Container(
            width: big ? 34 : 28,
            height: big ? 34 : 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: isToday ? a.accent : a.accent.withValues(alpha: .10), shape: BoxShape.circle),
            child: Text('${d.day}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: big ? 14 : 12.5, color: isToday ? a.onAccent : (grid && hol.containsKey(k) ? holidayRed : a.text))),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: weekdayShort(d.weekday - 1), style: TextStyle(fontWeight: FontWeight.w800, color: isToday ? a.accent : a.text)),
                if (!grid && hol.containsKey(k)) TextSpan(text: ' · ${hol[k]}', style: const TextStyle(color: Color(0xFFB3412E), fontSize: 12)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]);
      }

      if (_wide || MediaQuery.sizeOf(context).width >= 760) {
        body = Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
          child: CalTimeGrid(
            key: ValueKey('tg-${dayKey(_week)}-$_view'),
            days: days,
            today: today,
            selected: _day,
            byDay: byDay,
            header: (d, k) => dayHead(d, grid: true),
            chip: gridChip,
            drop: _drop,
            onPickDay: openDay,
            onNew: _newEvent,
            current: dayKey(_week).compareTo(today) <= 0 && today.compareTo(dayKey(_addDays(_week, 7))) < 0,
            holidays: hol,
            allDayLabel: tr('ganztägig'),
          ),
        );
      } else {
        body = ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
          for (final d in days)
            _drop(
                dayKey(d),
                ListCard(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  selected: dayKey(d) == _day,
                  onTap: () => openDay(dayKey(d)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    dayHead(d, big: true),
                    if ((byDay[dayKey(d)] ?? const []).isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 42, top: 2),
                        child: Text(tr('Keine Termine'), style: TextStyle(color: a.sub, fontSize: 13)),
                      )
                    else ...[
                      const SizedBox(height: 8),
                      for (final e in byDay[dayKey(d)]!)
                        _canMove(e)
                            ? LongPressDraggable<UiEvent>(
                                data: e,
                                feedback:
                                    Material(color: Colors.transparent, child: SizedBox(width: 260, child: _EventRow(day: dayKey(d), e: e, onTap: () {}))),
                                childWhenDragging: Opacity(opacity: .35, child: _EventRow(day: dayKey(d), e: e, onTap: () {})),
                                child: _EventRow(
                                    day: dayKey(d),
                                    e: e,
                                    onTap: () => _openSide(() {
                                          _selected = e;
                                          _edit = null;
                                          _day = dayKey(d);
                                        })),
                              )
                            : _EventRow(
                                day: dayKey(d),
                                e: e,
                                onTap: () => _openSide(() {
                                      _selected = e;
                                      _edit = null;
                                      _day = dayKey(d);
                                    })),
                    ],
                  ]),
                )),
        ]);
      }
    } else if (_view == 'day') {
      // Tagesansicht als Zeitachse (wie Woche), Feiertag im Kopf
      final d = parseDay(_day);
      final h = hol[_day];
      body = Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
        child: CalTimeGrid(
          key: ValueKey('tg-$_day'),
          days: [d],
          today: today,
          selected: _day,
          byDay: byDay,
          header: (d, k) => Text.rich(
            TextSpan(children: [
              TextSpan(text: longDay(d), style: TextStyle(fontWeight: FontWeight.w800, color: k == today ? a.accent : a.text)),
              if (h != null) TextSpan(text: ' · $h', style: const TextStyle(color: Color(0xFFB3412E), fontSize: 12.5)),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          chip: gridChip,
          drop: _drop,
          onPickDay: (_) {},
          onNew: _newEvent,
          allDayLabel: tr('ganztägig'),
        ),
      );
    } else {
      final keys = <String>{
        for (final e in _shown)
          for (final k in e.ev.days())
            if (k.compareTo(dayKey(from)) >= 0 && k.compareTo(dayKey(to)) < 0) k,
        for (final k in hol.keys)
          if (k.compareTo(dayKey(from)) >= 0 && k.compareTo(dayKey(to)) < 0) k,
      }.toList()
        ..sort();
      body = keys.isEmpty && !_loading
          ? Padding(padding: const EdgeInsets.all(20), child: Text(tr('Keine Termine in den nächsten 90 Tagen.'), style: TextStyle(color: a.sub)))
          : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
              for (final k in keys.take(120)) ...[
                CalDayHeader(badge: _badge(k), title: longDay(parseDay(k)), holiday: hol[k], count: (byDay[k] ?? const []).length),
                for (final e in byDay[k] ?? const <UiEvent>[])
                  _EventRow(
                      day: k,
                      e: e,
                      onTap: () => _openSide(() {
                            _selected = e;
                            _edit = null;
                            _day = k;
                          })),
              ],
            ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, ...hints, Expanded(child: body)]);
  }

  // ---------------------------------------------------------------- Seitenleiste

  Widget _side(BuildContext context, {VoidCallback? close, StateSetter? rebuild}) {
    final refresh = rebuild ?? setState;
    void back() {
      if (close != null) {
        close();
      } else {
        refresh(() {
          _selected = null;
          _edit = null;
        });
      }
    }

    final edit = _edit;
    // breit (iPad, Mac, Windows, Linux): Editor als Fenster über allem, Seitenleiste zeigt weiter die Details
    if (edit != null && !(_wide && close == null)) return _editorFor(edit, back, refresh);
    return _sideInfo(context, back, refresh, close);
  }

  /// Termin bearbeiten/anlegen – am Handy als Seite, breit als Fenster ([dialog])
  Widget _editorFor(_Edit edit, VoidCallback back, StateSetter refresh, {bool dialog = false}) {
    // Nach „Speichern“/„Löschen“ ist das Fenster (und damit sein StatefulBuilder) oft schon zu –
    // refresh() auf ein entferntes Element ergab „Null check operator used on a null value“ (1.0.62)
    void refreshSafe() {
      if (!mounted) return;
      try {
        refresh(() {});
      } catch (_) {}
    }
    return _EventEditor(
      key: ValueKey(edit),
      dialog: dialog,
      draft: edit,
      others: _events,
      onDeleteOne: edit.prev != null && isAngaroCal(edit.prev!.calId) && edit.prev!.ev.recurrenceId != null
          ? () async {
              if (await _act(() => _repo.deleteOccurrence(edit.prev!)) && mounted) {
                setState(() {
                  _edit = null;
                  _selected = null;
                });
                back();
              }
              refreshSafe();
            }
          : null,
      cals: _repo.writable(),
      busy: _busy,
      err: _err,
      onCancel: () {
        setState(() {
          _edit = null;
          _err = '';
        });
        if (_selected == null) back();
        refreshSafe();
      },
      onSave: (ev, calId, from) async {
        ev.sequence = ev.sequence + (edit.prev != null ? 1 : 0);
        final prevEv = edit.prev?.ev;
        if (await _act(() => _repo.save(calId, ev, edit.prev)) && mounted) {
          setState(() {
            _edit = null;
            _selected = null;
            _day = ev.days().first;
          });
          back();
          // Einladungen nach dem Speichern – ein Fehler lässt den Termin bestehen
          if (from != null) unawaited(_invite(from, ev, prevEv));
        }
        refreshSafe();
      },
      onDelete: edit.prev == null
          ? null
          : () async {
              final prevEv = edit.prev!.ev;
              if (await _act(() => _repo.delete(edit.prev!)) && mounted) {
                setState(() {
                  _edit = null;
                  _selected = null;
                });
                back();
                unawaited(_invite(null, null, prevEv));
              }
              refreshSafe();
            },
    );
  }

  Widget _sideInfo(BuildContext context, VoidCallback back, StateSetter refresh, VoidCallback? close) {
    final sel = _selected;
    if (sel != null) {
      return _EventDetails(
        window: _wide,
        u: sel,
        busy: _busy,
        err: _err,
        onBack: back,
        onEdit: sel.readOnly ? null : () => refresh(() => _openEdit(sel)),
        onDuplicate: sel.calId.startsWith('birthdays')
            ? null
            : () => refresh(() {
                  // gleiche Angaben, neue UID, ohne Antworten – in einen beschreibbaren Kalender
                  final copy = CalEvent.fromJson({...sel.ev.toJson(), 'uid': newEventUid()})
                    ..recurrenceId = null
                    ..sequence = 0
                    ..attendees = [for (final p in sel.ev.attendees) CalPerson(p.name, p.email, 'NEEDS-ACTION')];
                  final cals = _repo.writable();
                  _selected = null;
                  _edit = _Edit(copy, cals.any((c) => c.id == sel.calId) ? sel.calId : angaroCal, null);
                }),
        onAnswer: (ps) async {
          await _act(() => _repo.answer(sel, ps));
          refresh(() {});
        },
      );
    }
    final a = AngaroColors.of(context);
    final list = _byDay[_day] ?? const <UiEvent>[];
    final d = parseDay(_day);
    final hol = _holidays(d, d)[_day];
    final dayList = ListView(padding: EdgeInsets.fromLTRB(18, close != null ? 4 : 16, 18, 24), children: [
      // als eigene Seite steht der Tag im Kopf (wie bei Kontakte), sonst als Überschrift
      if (close == null) Text(longDay(d), style: serif(25, color: a.text, weight: FontWeight.w700)),
      if (hol != null)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(hol, style: const TextStyle(color: Color(0xFFB3412E), fontWeight: FontWeight.w600))),
      const SizedBox(height: 12),
      if (list.isEmpty) Text(tr('Keine Termine.'), style: TextStyle(color: a.sub)),
      for (final e in list) _EventRow(day: _day, e: e, onTap: () => refresh(() => _selected = e)),
      const SizedBox(height: 12),
      Align(
          alignment: Alignment.centerLeft,
          child: PillButton(
              label: '+ ${tr('Neuer Termin')}',
              small: true,
              onPressed: () {
                final cals = _repo.writable();
                final cfg = _repo.settings();
                final now = DateTime.now();
                final startH = _day == dayKey(now) ? (now.hour + 1).clamp(0, 22) : 9;
                final start = DateTime(d.year, d.month, d.day, startH).millisecondsSinceEpoch;
                refresh(() => _edit = _Edit(CalEvent(uid: newEventUid(), start: start, end: start + 3600000),
                    CalendarRepo.pickNewCal(cals, cfg.defaultCal, angaroCal), null));
              })),
    ]);
    return close == null
        ? dayList
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageHead(title: longDay(d), onBack: close),
            Expanded(child: dayList),
          ]);
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.e, required this.onTap, this.day});

  final UiEvent e;

  /// Tag, an dem die Zeile steht (für Termine über mehrere Tage)
  final String? day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final span = _spanOnDay(e.ev, day);
    return CalEventCard(
      title: e.ev.summary,
      color: e.color,
      onTap: onTap,
      allDay: span.allDay,
      from: span.from,
      to: span.to,
      location: e.ev.location,
      calendar: e.calName,
      running: !e.ev.allDay && e.ev.start <= now && now < e.ev.end,
      declined: e.mine == 'DECLINED' || e.ev.status == 'CANCELLED',
      open: e.mine == 'NEEDS-ACTION',
    );
  }
}

class _EventDetails extends StatelessWidget {
  const _EventDetails(
      {required this.u, required this.busy, required this.err, required this.onBack, required this.onAnswer, this.onEdit, this.onDuplicate, this.window = false});

  /// als Fenster (iPad, Mac …): ✕ im Kopf statt Zurück-Leiste
  final bool window;

  /// Kopie als neuer Termin (Editor öffnet sich)
  final VoidCallback? onDuplicate;

  final UiEvent u;
  final bool busy;
  final String err;
  final VoidCallback onBack;
  final VoidCallback? onEdit;
  final void Function(String partstat) onAnswer;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final e = u.ev;
    final canAnswer = u.mine != null && e.organizer != null;
    final meeting = findMeetings([e.url, e.location, e.description]).firstOrNull;
    final psLabel = {'ACCEPTED': tr('Zugesagt'), 'DECLINED': tr('Abgelehnt'), 'TENTATIVE': tr('Vielleicht'), 'NEEDS-ACTION': tr('Keine Antwort')};
    final psIcon = {'ACCEPTED': '✓', 'DECLINED': '✕', 'TENTATIVE': '?', 'NEEDS-ACTION': '·'};
    void compose(String email) => ComposerScreen.open(context, prefillTo: [Address(email)]);
    final declined = u.mine == 'DECLINED' || e.status == 'CANCELLED';
    final s0 = DateTime.fromMillisecondsSinceEpoch(e.start), e0 = DateTime.fromMillisecondsSinceEpoch(e.end);
    final sameDay = dayKey(s0) == dayKey(e0) || e.end <= e.start;
    final dayLabel = e.allDay && e.startDate != null ? longDay(parseDay(e.startDate!)) : longDay(s0);
    // Zeit-Pillen im Kopf: Uhrzeit (oder ganztägig/Zeitraum) und Dauer
    final chips = <String>[
      if (e.allDay) whenText(e).split(' · ').length > 1 && whenText(e).contains(' – ') ? whenText(e) : tr('ganztägig')
      else if (sameDay) '${clockTime(s0)} – ${clockTime(e0)}'
      else whenText(e),
      if (!e.allDay && sameDay && e.end > e.start)
        () {
          final m = (e.end - e.start) ~/ 60000;
          final h = m ~/ 60, r = m % 60;
          return [if (h > 0) '$h ${tr('Std.')}', if (r > 0) '$r ${tr('Min.')}'].join(' ');
        }(),
    ];
    final repeat = switch (RegExp(r'FREQ=(\w+)').firstMatch(e.rrule ?? '')?.group(1)) {
      null => null,
      'DAILY' => tr('Täglich'),
      'WEEKLY' => tr('Wöchentlich'),
      'MONTHLY' => tr('Monatlich'),
      'YEARLY' => tr('Jährlich'),
      _ => tr('Wiederholt sich'),
    };
    // Kopf in der Kalenderfarbe (mit Verlauf); helle Farben (z. B. Gelb) mit dunkler Schrift
    final calC = u.color;
    final lightCal = calC.computeLuminance() > .5;
    final ink = lightCal ? const Color(0xFF1D1D1F) : Colors.white;
    final glass = lightCal ? Colors.black.withValues(alpha: .10) : Colors.white.withValues(alpha: .16);
    Widget pill(String t, {IconData? icon}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(color: glass, borderRadius: BorderRadius.circular(a.calm ? 6 : 99), border: Border.all(color: ink.withValues(alpha: .25))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null && !a.calm) ...[Icon(icon, size: 15, color: ink), const SizedBox(width: 5)],
            Text(t, style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 13)),
          ]),
        );
    final hero = Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 14, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(a.calm ? 14 : 22),
        // Ruhig: einfarbig in der Kalenderfarbe
        color: a.calm ? calC : null,
        gradient: a.calm ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [calC, Color.lerp(calC, lightCal ? Colors.white : const Color(0xFF1C0D33), lightCal ? .3 : .45)!]),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(dayLabel.toUpperCase(),
                style: TextStyle(color: ink.withValues(alpha: .82), fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: .4)),
            const SizedBox(height: 4),
            SelectableText(e.summary.isEmpty ? tr('(ohne Titel)') : e.summary,
                style: serif(27, color: ink, weight: FontWeight.w700).copyWith(decoration: declined ? TextDecoration.lineThrough : null)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (i, c) in chips.indexed) pill(c, icon: i == 0 ? (e.allDay ? Icons.wb_sunny_outlined : Icons.schedule_rounded) : null),
            ]),
          ]),
        ),
        if (window)
          Material(
            color: glass,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: tr('Zurück'),
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close_rounded, color: ink, size: 20),
              onPressed: onBack,
            ),
          ),
      ]),
    );
    Widget row(IconData icon, String label, Widget value, {Color? color, Widget? below, VoidCallback? onTap}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                IconTile(icon, size: 32, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: TextStyle(color: a.sub, fontSize: 12, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 1),
                    DefaultTextStyle.merge(style: TextStyle(color: a.text, fontSize: 14.5), child: value),
                  ]),
                ),
              ]),
              if (below != null) below,
            ]),
          ),
        );
    final rows = <Widget>[
      if (e.location.isNotEmpty)
        row(Icons.place_outlined, tr('Ort'),
            isLinkLocation(e.location) ? Text(e.location, style: TextStyle(color: a.accent)) : SelectableText(e.location),
            color: const Color(0xFFE2595F),
            onTap: isLinkLocation(e.location) ? () => launchUrl(Uri.parse(e.location), mode: LaunchMode.externalApplication) : null,
            // Karte und Wetter zum Beginn am Ort
            below: u.calId != 'birthdays' ? EventPlace(location: e.location, start: s0, allDay: e.allDay) : null),
      row(Icons.circle, tr('Kalender'), Text(u.calName), color: u.color),
      if (e.alarms.isNotEmpty)
        row(Icons.notifications_none_rounded, tr('Erinnerung'), Text([for (final m in e.alarms) alarmLabel(m, allDay: e.allDay)].join(', ')),
            color: const Color(0xFF8B5CF6)),
      if (repeat != null) row(Icons.repeat_rounded, tr('Wiederholen'), Text(repeat), color: const Color(0xFF3B82F6)),
      // Termin in einer anderen Zeitzone: dortige Uhrzeit dazu
      if (!e.allDay && zoneOf(e.tz) != null && zonedWall(e.start, e.tz!).hour != s0.hour)
        row(Icons.public_rounded, zoneName(e.tz!, Tr.lang), Text('${clockTime(zonedWall(e.start, e.tz!))} – ${clockTime(zonedWall(e.end, e.tz!))}'),
            color: const Color(0xFF0EA5A4)),
      if (e.organizer != null)
        row(Icons.person_outline_rounded, tr('Organisator'), Text(e.organizer!.name.isEmpty ? e.organizer!.email : e.organizer!.name, style: TextStyle(color: a.accent)),
            color: const Color(0xFFF59E0B), onTap: () => compose(e.organizer!.email)),
    ];
    Widget card(List<Widget> children) => Container(
          margin: const EdgeInsets.only(top: 12),
          decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(18), border: Border.all(color: a.border)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, c) in children.indexed) ...[if (i > 0) Divider(height: 1, color: a.border), c],
          ]),
        );
    final list = ListView(padding: EdgeInsets.fromLTRB(window ? 12 : 16, window ? 12 : 4, window ? 12 : 16, 16), children: [
      hero,
      if (e.status == 'CANCELLED')
        Padding(padding: const EdgeInsets.only(top: 10), child: Text(tr('Dieser Termin wurde abgesagt.'), style: const TextStyle(color: Color(0xFF8A2F1F)))),
      // Online-Besprechung: Link aus URL, Ort oder Beschreibung (Teams, Zoom, Meet …)
      if (meeting != null || e.url != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: PillButton(
              label: meeting != null ? tr('Mit {v} beitreten', {'v': meeting.name}) : tr('Online beitreten'),
              icon: Icons.videocam_outlined,
              kind: PillKind.gold,
              onPressed: () => launchUrl(Uri.parse(meeting?.url ?? e.url!), mode: LaunchMode.externalApplication)),
        ),
      card(rows),
      if (canAnswer)
        Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(18), border: Border.all(color: a.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(u.mine == 'NEEDS-ACTION' ? tr('Nimmst du teil?') : tr('Deine Antwort: {a}', {'a': psLabel[u.mine] ?? ''}),
                style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (ps, label) in [('ACCEPTED', tr('Zusagen|Termin')), ('TENTATIVE', tr('Vielleicht|Termin')), ('DECLINED', tr('Absagen'))])
                PillButton(label: label, small: true, kind: u.mine == ps ? PillKind.primary : PillKind.ghost, onPressed: busy ? null : () => onAnswer(ps)),
            ]),
          ]),
        ),
      if (err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err, style: const TextStyle(color: Color(0xFF8A2F1F)))),
      if (e.description.isNotEmpty)
        card([
          row(Icons.notes_rounded, tr('Notizen'), SelectableText(e.description, style: const TextStyle(height: 1.45)), color: const Color(0xFF64748B)),
        ]),
      if (e.attendees.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 16, 6, 0),
          child: Text(tr('Teilnehmende ({n})', {'n': e.attendees.length}).toUpperCase(),
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: .8, color: a.sub)),
        ),
        card([
          for (final p in e.attendees)
            InkWell(
              onTap: () => compose(p.email),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(children: [
                  SizedBox(width: 22, child: Text(psIcon[p.partstat ?? 'NEEDS-ACTION'] ?? '·', style: TextStyle(color: a.sub, fontWeight: FontWeight.w800))),
                  Expanded(child: Text(p.name.isEmpty ? p.email : p.name, style: TextStyle(color: a.text))),
                ]),
              ),
            ),
        ]),
      ],
      // Geburtstage brauchen keine Besprechungsnotizen
      if (u.calId != 'birthdays') _MeetingNotes(key: ValueKey('${e.uid}-${e.start}'), e: e),
    ]);
    // Schaltflächen unten wie im Fenster „Neuer Termin“: gleich breit, Bearbeiten in Akzentfarbe
    final buttons = onEdit == null && onDuplicate == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(window ? 18 : 16, 4, window ? 18 : 16, window ? 18 : 12),
            child: Row(children: [
              if (onDuplicate != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onDuplicate,
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), side: BorderSide(color: a.border), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(a.calm ? 8 : 14))),
                    // Ruhig: ohne Symbol
                    icon: a.calm ? null : Icon(Icons.copy_all_outlined, size: 18, color: a.text),
                    label: Text(tr('Duplizieren'), style: TextStyle(color: a.text, fontWeight: FontWeight.w800)),
                  ),
                ),
              if (onDuplicate != null && onEdit != null) const SizedBox(width: 10),
              if (onEdit != null)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onEdit,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46), backgroundColor: a.accent, foregroundColor: a.onAccent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(a.calm ? 8 : 14))),
                    icon: a.calm ? null : const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tr('Bearbeiten'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
            ]),
          );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // als eigene Seite (Handy): Zurück oben, im Fenster schließt das ✕ im Kopf
      if (!window) PageHead(title: tr('Termin'), onBack: onBack),
      Expanded(child: list),
      if (buttons != null) buttons,
    ]);
  }
}

/// Eigene Besprechungsnotizen zu einem Termin (verschlüsselt synchronisiert, nur für dich) + PEYK-Auswertung
class _MeetingNotes extends StatefulWidget {
  const _MeetingNotes({super.key, required this.e});

  final CalEvent e;

  @override
  State<_MeetingNotes> createState() => _MeetingNotesState();
}

class _MeetingNotesState extends State<_MeetingNotes> {
  late final String _id = CloudService.meetingNoteId(widget.e.uid, widget.e.start);
  final _text = TextEditingController();
  Timer? _timer;
  String _state = '';
  bool _busy = false;
  String _error = '';
  ({String summary, List<String> todos, String mail})? _res;

  late final MailStore _store = AppScope.read(context).store;

  @override
  void initState() {
    super.initState();
    _text.text = _store.doc('meeting_notes', _id)?['text'] as String? ?? '';
  }

  @override
  void dispose() {
    if (_timer?.isActive ?? false) {
      _timer!.cancel();
      _save();
    }
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final store = _store;
    final v = _text.text.trim();
    if (v.isEmpty) {
      store.deleteDoc('meeting_notes', _id);
    } else {
      store.putDoc('meeting_notes', _id, {
        'uid': widget.e.uid,
        'start': widget.e.start,
        'title': widget.e.summary,
        'text': _text.text,
        'updated': DateTime.now().millisecondsSinceEpoch,
      });
    }
    if (mounted) setState(() => _state = tr('Gespeichert – auf allen Geräten'));
  }

  List<CalPerson> _people() {
    final own = {for (final a in AppScope.read(context).allAccounts) a.email.toLowerCase()};
    return [
      if (widget.e.organizer != null) widget.e.organizer!,
      ...widget.e.attendees,
    ].where((p) => !own.contains(p.email.toLowerCase())).toList();
  }

  Future<void> _evaluate() async {
    final c = AppScope.read(context);
    if (_text.text.trim().isEmpty || !await requirePro(context, Extension.ai) || !mounted) return;
    if (!await AiConsent.ensure(context) || !mounted) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final r = await c.cloud.meeting(
        notes: _text.text,
        title: widget.e.summary,
        date: whenText(widget.e),
        attendees: [for (final p in _people()) p.name.isEmpty ? p.email : p.name],
        lang: Tr.lang,
        senderName: c.allAccounts.firstOrNull?.displayName,
      );
      if (mounted) setState(() => _res = r);
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final people = _people();
    final res = _res;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Notizen zum Termin').toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .6, color: a.sub)),
        const SizedBox(height: 8),
        TextField(
          controller: _text,
          minLines: 4,
          maxLines: 12,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: tr('Stichworte während oder nach dem Termin …')),
          onChanged: (_) {
            setState(() => _state = tr('Wird gespeichert …'));
            _timer?.cancel();
            _timer = Timer(const Duration(milliseconds: 900), _save);
          },
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: Text(_state.isEmpty ? tr('Nur für dich sichtbar, verschlüsselt') : _state, style: TextStyle(fontSize: 12.5, color: a.sub))),
          PillButton(
            label: tr('Auswerten'),
            icon: Icons.auto_awesome_rounded,
            small: true,
            busy: _busy,
            onPressed: _busy || _text.text.trim().isEmpty ? null : _evaluate,
          ),
        ]),
        if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error, style: const TextStyle(color: Color(0xFF8A2F1F)))),
        if (res != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Color.alphaBlend(a.accent.withValues(alpha: .05), a.pane),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Color.alphaBlend(a.accent.withValues(alpha: .30), a.border)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SelectableText(res.summary, style: TextStyle(height: 1.5, color: a.text)),
              if (res.todos.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(tr('Aufgaben'), style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
                for (final t in res.todos) Padding(padding: const EdgeInsets.only(top: 4), child: Text('•  $t', style: TextStyle(color: a.text, height: 1.4))),
              ],
              if (res.mail.isNotEmpty) ...[
                const SizedBox(height: 12),
                PillButton(
                  label: people.isEmpty ? tr('Als Mail schreiben') : tr('Mail an Teilnehmende ({n})', {'n': people.length}),
                  kind: PillKind.gold,
                  small: true,
                  onPressed: () => ComposerScreen.open(
                    context,
                    prefillTo: [for (final p in people) Address(p.email, p.name)],
                    prefillSubject: tr('Notizen: {title}', {'title': widget.e.summary.isEmpty ? tr('(ohne Titel)') : widget.e.summary}),
                    prefillBody: '${res.mail}\n',
                  ),
                ),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}

class _EventEditor extends StatefulWidget {
  const _EventEditor(
      {super.key,
      required this.draft,
      required this.cals,
      required this.busy,
      required this.err,
      required this.onCancel,
      required this.onSave,
      this.onDelete,
      this.onDeleteOne,
      this.others = const [],
      this.dialog = false});

  /// als Fenster (breit): Überschrift mittig, Schaltflächen unten fest, Erinnerung als Auswahlliste
  final bool dialog;

  /// Geladene Termine (Hinweis auf Überschneidungen)
  final List<UiEvent> others;

  /// Serie im Angaro-Kalender: nur dieses Vorkommen löschen
  final VoidCallback? onDeleteOne;

  final _Edit draft;
  final List<WritableCal> cals;
  final bool busy;
  final String err;
  final VoidCallback onCancel;

  /// [from]: Konto, von dem Einladungen gehen (null = keine Personen möglich)
  final void Function(CalEvent ev, String calId, String? from) onSave;
  final VoidCallback? onDelete;

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> {
  late final CalEvent e0 = widget.draft.ev;
  late final _summary = TextEditingController(text: e0.summary);
  late final _location = TextEditingController(text: e0.location);
  late final _notes = TextEditingController(text: e0.description);
  late final Set<String> _own = {for (final a in AppScope.read(context).allAccounts) a.email.toLowerCase()};
  // Personen einladen nur bei eigenen Terminen (nicht bei Einladungen anderer)
  late final bool _canInvite = AppScope.read(context).allAccounts.isNotEmpty && (e0.organizer == null || _own.contains(e0.organizer!.email));
  // Eingeladene Personen als Liste unter dem Feld; das Feld dient nur zum Hinzufügen
  late final List<CalPerson> _guests = [
    for (final p in e0.attendees)
      if (!_own.contains(p.email)) p
  ];
  late final _people = TextEditingController()..addListener(_takePeople);
  bool _taking = false;

  /// Fertige Adressen (vor einem Komma) in die Liste übernehmen; [all] = auch den Rest
  bool _takePeople({bool all = false}) {
    if (_taking) return true;
    final text = _people.text;
    if (!all && !RegExp(r'[,;\n]').hasMatch(text)) return true;
    final parts = text.split(RegExp(r'[,;\n]'));
    final rest = all ? '' : parts.removeLast();
    final bad = <String>[];
    for (final raw in parts) {
      if (raw.trim().isEmpty) continue;
      final list = ComposerScreen.parseAddresses(raw);
      if (list == null || list.isEmpty) {
        bad.add(raw.trim());
        continue;
      }
      final a = list.first;
      final email = a.email.toLowerCase();
      if (_own.contains(email) || _guests.any((g) => g.email == email)) continue;
      _guests.add(CalPerson(a.name ?? '', email, 'NEEDS-ACTION'));
    }
    _taking = true;
    final next = [...bad, if (rest.trim().isNotEmpty) rest.trimLeft()].join(', ');
    _people.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
    _taking = false;
    if (mounted) setState(() {});
    return bad.isEmpty;
  }

  late String _from = AppScope.read(context).allAccounts.where((a) => a.email.toLowerCase() == e0.organizer?.email).firstOrNull?.email ??
      AppScope.read(context).allAccounts.first.email;
  late bool _allDay = e0.allDay;

  /// Zeitzone des Termins ('' = Gerätezeit); Beginn/Ende sind dann Wanduhrzeiten in dieser Zone
  late String _tz = zoneOf(e0.tz) != null ? e0.tz! : '';
  late DateTime _start = e0.allDay && e0.startDate != null
      ? parseDay(e0.startDate!).add(const Duration(hours: 9))
      : (_tz.isEmpty ? DateTime.fromMillisecondsSinceEpoch(e0.start) : zonedWall(e0.start, _tz));
  late DateTime _end = e0.allDay && e0.endDate != null
      ? _addDays(parseDay(e0.endDate!), -1).add(const Duration(hours: 10))
      : (_tz.isEmpty ? DateTime.fromMillisecondsSinceEpoch(e0.end) : zonedWall(e0.end, _tz));
  int _ms(DateTime wall) => _tz.isEmpty ? wall.millisecondsSinceEpoch : zonedMs(wall, _tz);

  /// Individuelle Wiederholung
  late RRule _rule = RRule.parse(e0.rrule) ?? RRule(freq: 'WEEKLY');
  late String _calId = widget.cals.any((c) => c.id == widget.draft.calId) ? widget.draft.calId : angaroCal;
  late String _repeat = () {
    final r = RRule.parse(e0.rrule);
    if (r == null) return '';
    return r.simpleFor(_start) ? r.freq : 'CUSTOM';
  }();

  /// Erinnerungen (Minuten vorher); neue Termine mit Uhrzeit: 15 Minuten vorher
  late List<int> _alarms = widget.draft.prev == null && e0.alarms.isEmpty && !e0.allDay ? [15] : [...e0.alarms];

  /// Anzeigen als: '' (beschäftigt), free, tentative, oof
  late String _show = e0.show ?? '';
  String _localErr = '';
  bool _confirmDel = false;
  bool _teamsBusy = false;
  bool _zoomBusy = false;
  bool _meetBusy = false;

  /// Nur eine Online-Besprechung je Termin: Link in „Ort oder Link“, bei einem echten Ort in die Notizen
  MeetingLink? get _currentMeeting => findMeetings([_location.text, _notes.text]).firstOrNull;

  void _putLink(String url, String name) {
    final loc = _location.text.trim();
    if (loc.isEmpty || classifyMeeting(loc) != null) {
      _location.text = url;
    } else {
      _notes.text = '${_notes.text.trim()}\n\n$name: $url'.trim();
    }
  }

  void _removeLink(String url) => setState(() {
        if (_location.text.contains(url)) _location.text = _location.text.replaceFirst(url, '').trim();
        _notes.text = _notes.text.split('\n').where((l) => !l.contains(url)).join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
      });

  /// Erweiterung Google Meet: Besprechungsraum anlegen, Link landet im Termin
  Future<void> _addMeet() async {
    final c = AppScope.read(context);
    setState(() => _meetBusy = true);
    try {
      final url = await GoogleMeet.of(c).createMeeting();
      if (!mounted) return;
      setState(() {
        _putLink(url, 'Google Meet');
        _localErr = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _localErr = e is GoogleMeetException && e.code == 'reconnect'
            ? tr('Die Verbindung zu Google ist abgelaufen. Bitte unter Einstellungen → Erweiterungen neu verbinden.')
            : tr('Meet-Besprechung konnte nicht angelegt werden ({v})', {'v': e is GoogleMeetException ? e.code : '$e'}));
      }
    } finally {
      if (mounted) setState(() => _meetBusy = false);
    }
  }

  /// Erweiterung Zoom: Besprechung anlegen, Beitreten-Link landet im Termin
  Future<void> _addZoom() async {
    final c = AppScope.read(context);
    setState(() => _zoomBusy = true);
    try {
      final title = _summary.text.trim().isEmpty ? tr('Besprechung') : _summary.text.trim();
      final end = _end.isAfter(_start) ? _end : _start.add(const Duration(hours: 1));
      final url = await Zoom.of(c).createMeeting(topic: title, start: _start, minutes: end.difference(_start).inMinutes.clamp(1, 1440));
      if (!mounted) return;
      setState(() {
        _putLink(url, tr('Zoom-Besprechung'));
        _localErr = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _localErr = e is ZoomException && e.code == 'reconnect'
            ? tr('Die Verbindung zu Zoom ist abgelaufen. Bitte unter Einstellungen → Erweiterungen neu verbinden.')
            : tr('Zoom-Besprechung konnte nicht angelegt werden ({v})', {'v': e is ZoomException ? e.code : '$e'}));
      }
    } finally {
      if (mounted) setState(() => _zoomBusy = false);
    }
  }

  Future<void> _addTeams() async {
    final c = AppScope.read(context);
    setState(() => _teamsBusy = true);
    try {
      final g = Microsoft.of(c);
      if (g.load()?['teams'] != true) await Microsoft.connect(c, teams: true);
      final title = _summary.text.trim().isEmpty ? tr('Besprechung') : _summary.text.trim();
      final url = await g.createTeamsMeeting(subject: title, start: _start, end: _end.isAfter(_start) ? _end : _start.add(const Duration(hours: 1)));
      if (url == null) throw const GraphException('teams');
      if (!mounted) return;
      setState(() {
        _putLink(url, tr('Microsoft Teams-Besprechung'));
        _localErr = '';
      });
    } on GraphException catch (e) {
      if (mounted) {
        setState(() => _localErr =
            e.status == 401 || e.status == 403 || e.code.contains('Forbidden') || e.code.contains('MSA') || e.code.contains('Authentication')
                ? tr('Teams-Besprechungen gehen nur mit Firmen- oder Schulkonten von Microsoft.')
                : tr('Teams-Besprechung konnte nicht angelegt werden ({v})', {'v': e.code}));
      }
    } catch (e) {
      if (mounted) setState(() => _localErr = tr('Teams-Besprechung konnte nicht angelegt werden ({v})', {'v': '$e'}));
    } finally {
      if (mounted) setState(() => _teamsBusy = false);
    }
  }

  bool get _recurringRemote => widget.draft.prev != null && !isAngaroCal(widget.draft.prev!.calId) && widget.draft.prev!.ev.rrule != null;

  @override
  void dispose() {
    _summary.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate(bool start) async {
    final cur = start ? _start : _end;
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d == null) return;
    setState(() {
      final next = DateTime(d.year, d.month, d.day, cur.hour, cur.minute);
      if (start) {
        final dur = _end.difference(_start);
        _start = next;
        _end = next.add(dur.isNegative ? Duration.zero : dur);
      } else {
        _end = next;
      }
    });
  }

  Future<void> _pickTime(bool start) async {
    final cur = start ? _start : _end;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(cur));
    if (t == null) return;
    setState(() {
      final next = DateTime(cur.year, cur.month, cur.day, t.hour, t.minute);
      if (start) {
        final dur = _end.difference(_start);
        _start = next;
        _end = next.add(dur.isNegative ? Duration.zero : dur);
      } else {
        _end = next;
      }
    });
  }

  void _submit() {
    final ev = e0.copy();
    if (_allDay) {
      final endD = _end.isBefore(_start) ? _start : _end;
      final ex = _addDays(DateTime(endD.year, endD.month, endD.day), 1);
      ev
        ..allDay = true
        ..startDate = dayKey(_start)
        ..endDate = dayKey(ex)
        ..start = DateTime.utc(_start.year, _start.month, _start.day).millisecondsSinceEpoch
        ..end = DateTime.utc(ex.year, ex.month, ex.day).millisecondsSinceEpoch;
    } else {
      if (_end.isBefore(_start)) {
        setState(() => _localErr = tr('Das Ende liegt vor dem Beginn.'));
        return;
      }
      ev
        ..allDay = false
        ..startDate = null
        ..endDate = null
        ..start = _ms(_start)
        ..end = _ms(_end)
        ..tz = _tz.isEmpty ? null : _tz;
    }
    final oldFreq = RegExp(r'FREQ=(\w+)').firstMatch(e0.rrule ?? '')?.group(1);
    String? rule() {
      if (_repeat.isEmpty) return null;
      if (_repeat != 'CUSTOM') return oldFreq == _repeat && RRule.parse(e0.rrule)!.simpleFor(_start) ? e0.rrule : 'FREQ=$_repeat';
      final r = _rule;
      if (r.freq == 'WEEKLY' && r.byDay.isEmpty) r.byDay = [_start.weekday];
      if (r.freq != 'WEEKLY' && r.nth == null) r.byDay = [];
      if (r.freq == 'MONTHLY' && r.nth != null) {
        r.nth = RRule.nthOf(_start);
        r.byDay = [_start.weekday];
      }
      if (r.freq != 'MONTHLY') r.nth = null;
      return r.build(allDay: _allDay);
    }

    ev
      ..summary = _summary.text.trim()
      ..location = _location.text.trim()
      ..description = _notes.text.trim()
      ..rrule = rule()
      ..alarms = ([..._alarms]..sort())
      ..show = _show.isEmpty ? null : _show;
    if (_canInvite) {
      if (_people.text.trim().isNotEmpty && !_takePeople(all: true)) {
        setState(() => _localErr = tr('Bitte gültige Adressen bei „Personen einladen“ eingeben.'));
        return;
      }
      final acc = AppScope.read(context).allAccounts.firstWhere((a) => a.email == _from, orElse: () => AppScope.read(context).allAccounts.first);
      ev
        ..attendees = [
          for (final g in _guests) CalPerson(g.name, g.email, e0.attendees.where((x) => x.email == g.email).firstOrNull?.partstat ?? 'NEEDS-ACTION'),
        ]
        ..organizer = _guests.isEmpty ? null : CalPerson(acc.displayName, acc.email.toLowerCase());
    }
    widget.onSave(ev, _calId, _canInvite ? _from : null);
  }

  /// Individuelle Wiederholung: alle n Tage/Wochen/Monate/Jahre, Wochentage, n-ter Wochentag, Ende
  Widget _customRule(AngaroColors a) {
    final r = _rule;
    final sub = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.text);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tr('Alle'), style: sub),
          const SizedBox(width: 10),
          SizedBox(
            width: 90,
            child: AngaroSelect<int>(
              value: r.interval,
              items: [for (var n = 1; n <= 30; n++) SelectItem(n, '$n')],
              onChanged: (v) => setState(() => r.interval = v),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: AngaroSelect<String>(
              value: r.freq,
              items: [
                SelectItem('DAILY', tr('Tage')),
                SelectItem('WEEKLY', tr('Wochen')),
                SelectItem('MONTHLY', tr('Monate')),
                SelectItem('YEARLY', tr('Jahre')),
              ],
              onChanged: (v) => setState(() => r.freq = v),
            ),
          ),
        ]),
        if (r.freq == 'WEEKLY') ...[
          const SizedBox(height: 10),
          Text(tr('An diesen Tagen'), style: sub),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(weekdayShort(d - 1)),
                selected: r.byDay.isEmpty ? d == _start.weekday : r.byDay.contains(d),
                onSelected: (on) => setState(() {
                  final next = {
                    ...(r.byDay.isEmpty ? [_start.weekday] : r.byDay)
                  };
                  on ? next.add(d) : next.remove(d);
                  if (next.isNotEmpty) r.byDay = next.toList()..sort();
                }),
              ),
          ]),
        ],
        if (r.freq == 'MONTHLY')
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: r.nth != null,
            title: Text(tr('Am gleichen Wochentag (z. B. 2. Dienstag)')),
            onChanged: (v) => setState(() {
              r.nth = v == true ? RRule.nthOf(_start) : null;
              r.byDay = v == true ? [_start.weekday] : [];
            }),
          ),
        const SizedBox(height: 10),
        Text(tr('Endet'), style: sub),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: AngaroSelect<String>(
              value: r.count != null
                  ? 'count'
                  : r.until != null
                      ? 'until'
                      : 'never',
              items: [SelectItem('never', tr('Nie')), SelectItem('count', tr('Nach … Mal')), SelectItem('until', tr('Am Datum'))],
              onChanged: (v) => setState(() {
                r.count = v == 'count' ? 10 : null;
                r.until = v == 'until' ? DateTime(_start.year, _start.month + 3, _start.day) : null;
              }),
            ),
          ),
          if (r.count != null) ...[
            const SizedBox(width: 10),
            SizedBox(
              width: 120,
              child: AngaroSelect<int>(
                value: r.count!,
                items: [
                  for (final n in {r.count!, for (var k = 2; k <= 60; k++) k}.toList()..sort()) SelectItem(n, '$n ${tr('Mal')}')
                ],
                onChanged: (v) => setState(() => r.count = v),
              ),
            ),
          ],
          if (r.until != null) ...[
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: r.until!, firstDate: _start, lastDate: DateTime(_start.year + 20));
                if (d != null) setState(() => r.until = d);
              },
              child: Text(dayWithYear(r.until!)),
            ),
          ],
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.text)),
        );
    Widget dateBtn(String text, VoidCallback onTap) => OutlinedButton(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
          child: Text(text, style: TextStyle(color: a.text)),
        );
    // Kopf wie bei Kontakte: Abbrechen links, Titel mittig, Speichern rechts
    // neuer Termin: sobald ein Titel getippt ist, steht er oben statt „Neuer Termin“
    final head = ListenableBuilder(
        listenable: _summary,
        builder: (_, __) => PageHead(
              title: widget.draft.prev != null ? tr('Bearbeiten') : (_summary.text.trim().isEmpty ? tr('Neuer Termin') : _summary.text.trim()),
              // „Abbrechen“ als runder Schließen-Knopf (Platz wie „Zurück“)
              leading: CloseButton(onPressed: widget.onCancel),
              actions: [
                ListenableBuilder(
                  listenable: Listenable.merge([_summary, _people]),
                  builder: (_, __) => PillButton(
                    label: _canInvite && (_guests.isNotEmpty || _people.text.trim().isNotEmpty) ? tr('Speichern und einladen') : tr('Speichern'),
                    small: true,
                    kind: PillKind.primary,
                    busy: widget.busy,
                    onPressed: _summary.text.trim().isEmpty || _recurringRemote ? null : _submit,
                  ),
                ),
              ],
            ));
    final title = ListenableBuilder(
        listenable: _summary,
        builder: (_, __) => Padding(
              padding: const EdgeInsets.fromLTRB(24, 26, 24, 6),
              child: Text(
                textAlign: TextAlign.center,
                widget.draft.prev != null ? tr('Bearbeiten') : (_summary.text.trim().isEmpty ? tr('Neuer Termin') : _summary.text.trim()),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: serif(21, color: a.text, weight: FontWeight.w800),
              ),
            ));
    // Fenster: Abbrechen und Speichern gleich breit, unten fest (Inhalt scrollt darüber)
    final bar = Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      decoration: BoxDecoration(color: a.pane, border: Border(top: BorderSide(color: a.border))),
      child: Row(children: [
        Expanded(child: PillButton(label: tr('Abbrechen'), onPressed: widget.busy ? null : widget.onCancel)),
        const SizedBox(width: 10),
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([_summary, _people]),
            builder: (_, __) => PillButton(
              label: _canInvite && (_guests.isNotEmpty || _people.text.trim().isNotEmpty) ? tr('Speichern und einladen') : tr('Speichern'),
              kind: PillKind.primary,
              busy: widget.busy,
              onPressed: _summary.text.trim().isEmpty || _recurringRemote ? null : _submit,
            ),
          ),
        ),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: widget.dialog ? MainAxisSize.min : MainAxisSize.max, children: [
      widget.dialog ? title : head,
      Flexible(
          child: ListView(shrinkWrap: widget.dialog, padding: EdgeInsets.fromLTRB(widget.dialog ? 24 : 18, 4, widget.dialog ? 24 : 18, 28), children: [
        if (_recurringRemote)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: CalWarn(icon: Icons.repeat_rounded, text: tr('Terminserien aus dem Kalender deines Anbieters bitte dort bearbeiten. Löschen geht hier.'))),
        if (_localErr.isNotEmpty || widget.err.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_localErr.isNotEmpty ? _localErr : widget.err, style: const TextStyle(color: Color(0xFF8A2F1F)))),
        label(tr('Titel')),
        TextField(controller: _summary, autofocus: widget.draft.prev == null),
        const SizedBox(height: 6),
        ToggleRow(title: tr('ganztägig'), value: _allDay, onChanged: (v) => setState(() => _allDay = v)),
        label(tr('Beginn')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          dateBtn(dayWithYear(_start), () => _pickDate(true)),
          if (!_allDay) dateBtn(clockTime(_start), () => _pickTime(true)),
        ]),
        label(tr('Ende')),
        Wrap(spacing: 8, runSpacing: 8, children: [
          dateBtn(dayWithYear(_end), () => _pickDate(false)),
          if (!_allDay) dateBtn(clockTime(_end), () => _pickTime(false)),
        ]),
        label(tr('Ort oder Link')),
        // angelegter Besprechungslink ist fest – ändern nur über „Entfernen“
        ListenableBuilder(
          listenable: _location,
          builder: (context, _) {
            final m = classifyMeeting(_location.text.trim());
            return m != null
                ? TextField(controller: _location, readOnly: true, enableInteractiveSelection: true, style: TextStyle(color: AngaroColors.of(context).sub))
                : PlaceField(controller: _location);
          },
        ),
        // Erweiterungen Microsoft und Zoom: Besprechung anlegen, Link landet im Termin
        if (AppScope.of(context).isPro &&
            (Microsoft.connected(AppScope.of(context)) || Zoom.connected(AppScope.of(context)) || GoogleMeet.connected(AppScope.of(context))))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ListenableBuilder(
              listenable: Listenable.merge([_location, _notes]),
              builder: (context, _) => _currentMeeting != null
                  ? Row(children: [
                      Icon(Icons.videocam_outlined, size: 18, color: AngaroColors.of(context).sub),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_currentMeeting!.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                      PillButton(label: tr('Entfernen'), small: true, kind: PillKind.ghost, onPressed: () => _removeLink(_currentMeeting!.url)),
                    ])
                  : Wrap(spacing: 8, runSpacing: 8, children: [
                      if (Microsoft.connected(AppScope.of(context)))
                        PillButton(label: tr('Teams-Besprechung hinzufügen'), icon: Icons.groups_outlined, small: true, busy: _teamsBusy, onPressed: _addTeams),
                      if (Zoom.connected(AppScope.of(context)))
                        PillButton(label: tr('Zoom-Besprechung hinzufügen'), icon: Icons.videocam_outlined, small: true, busy: _zoomBusy, onPressed: _addZoom),
                      if (GoogleMeet.connected(AppScope.of(context)))
                        PillButton(
                            label: tr('Meet-Besprechung hinzufügen'), icon: Icons.video_call_outlined, small: true, busy: _meetBusy, onPressed: _addMeet),
                    ]),
            ),
          ),
        if (_canInvite) ...[
          label(tr('Personen einladen')),
          _PeopleField(controller: _people, onDone: () => _takePeople(all: true)),
          for (final g in _guests) _GuestRow(person: g, onRemove: () => setState(() => _guests.removeWhere((x) => x.email == g.email))),
          ListenableBuilder(
            listenable: _people,
            builder: (context, _) {
              final accounts = AppScope.of(context).allAccounts;
              if ((_guests.isEmpty && _people.text.trim().isEmpty) || accounts.length < 2) return const SizedBox.shrink();
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                label(tr('Einladung senden von')),
                AngaroSelect<String>(
                  value: _from,
                  items: [
                    for (final acc in accounts)
                      SelectItem(acc.email, acc.displayName.isEmpty ? acc.email : '${acc.displayName} · ${acc.email}',
                          leading: Container(width: 10, height: 10, decoration: BoxDecoration(color: Color(acc.colorValue), shape: BoxShape.circle))),
                  ],
                  onChanged: (v) => setState(() => _from = v),
                ),
              ]);
            },
          ),
        ],
        if (!_allDay) ...[
          label(tr('Zeitzone')),
          AngaroSelect<String>(
            value: _tz,
            items: [
              SelectItem('', tr('Gerätezeit')),
              for (final z in ({...commonZones, if (_tz.isNotEmpty) _tz}.toList()..sort((x, y) => zoneName(x, Tr.lang).compareTo(zoneName(y, Tr.lang)))))
                SelectItem(z, zoneName(z, Tr.lang)),
            ],
            onChanged: (v) => setState(() {
              // gleiche Wanduhrzeit, neue Zone
              _tz = v;
            }),
          ),
          if (_tz.isNotEmpty && _ms(_start) != _start.millisecondsSinceEpoch)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  tr('Bei dir: {v}', {
                    'v':
                        '${dayWithYear(DateTime.fromMillisecondsSinceEpoch(_ms(_start)))}, ${clockTime(DateTime.fromMillisecondsSinceEpoch(_ms(_start)))} – ${clockTime(DateTime.fromMillisecondsSinceEpoch(_ms(_end)))}'
                  }),
                  style: TextStyle(color: a.sub, fontSize: 13)),
            ),
        ],
        // Überschneidung mit einem anderen Termin: nur Hinweis, Speichern bleibt möglich
        () {
          if (_allDay || _end.isBefore(_start)) return const SizedBox.shrink();
          final probe = CalEvent(uid: e0.uid, start: _ms(_start), end: _ms(_end), show: _show.isEmpty ? null : _show);
          final hit = conflictOf(probe, widget.others);
          if (hit == null) return const SizedBox.shrink();
          // auffällige Karte (Wunsch des Inhabers 29.12., wie Webmailer CalWarn)
          final hs = DateTime.fromMillisecondsSinceEpoch(hit.ev.start), he = DateTime.fromMillisecondsSinceEpoch(hit.ev.end);
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: CalWarn(
                icon: Icons.warning_amber_rounded,
                title: tr('Überschneidet sich mit „{v}“', {'v': hit.ev.summary.isEmpty ? tr('(ohne Titel)') : hit.ev.summary}),
                text: '${clockTime(hs)} – ${clockTime(he)} · ${tr('Kalender')} ${hit.calName}'),
          );
        }(),
        label(tr('Kalender')),
        // Farbpunkt je Kalender, nach Konto gruppiert (Konto als Überschrift) – wie Webmailer CalPick
        AngaroSelect<String>(
          value: _calId,
          checkTrailing: true,
          items: [
            for (final c in widget.cals)
              SelectItem(c.id, c.account != null && c.name.endsWith(' · ${c.account}') ? c.name.substring(0, c.name.length - c.account!.length - 3) : c.name,
                  group: c.account ?? 'Angaro',
                  sub: c.account == null ? null : '· ${c.account}',
                  hint: c.hidden ? tr('ausgeblendet') : null,
                  leading: Container(width: 11, height: 11, decoration: BoxDecoration(color: c.hidden ? c.color.withValues(alpha: .45) : c.color, shape: BoxShape.circle))),
          ],
          onChanged: (v) => setState(() => _calId = v),
        ),
        label(tr('Wiederholen')),
        AngaroSelect<String>(
          value: _repeat,
          items: [
            SelectItem('', tr('Nie')),
            SelectItem('DAILY', tr('Täglich')),
            SelectItem('WEEKLY', tr('Wöchentlich')),
            SelectItem('MONTHLY', tr('Monatlich')),
            SelectItem('YEARLY', tr('Jährlich')),
            SelectItem('CUSTOM', tr('Benutzerdefiniert …')),
          ],
          onChanged: (v) => setState(() {
            if (v == 'CUSTOM' && _repeat.isNotEmpty && _repeat != 'CUSTOM') _rule.freq = _repeat;
            _repeat = v;
          }),
        ),
        if (_repeat == 'CUSTOM') _customRule(a),
        label(tr('Erinnerung')),
        if (widget.dialog)
          _alarmPicker(a)
        else
          // Erinnerungen zum Antippen: gewählte sind hervorgehoben (mehrere möglich)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in ({
              ...(_allDay ? const [0, 1440, 2880, 10080] : const [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]),
              ..._alarms
            }.toList()
              ..sort()))
              FilterChip(
                showCheckmark: false,
                avatar: _alarms.contains(m) && !a.calm ? Icon(Icons.notifications_active_rounded, size: 16, color: a.accent) : null,
                label: Text(alarmLabel(m, allDay: _allDay)),
                selected: _alarms.contains(m),
                selectedColor: a.accent.withValues(alpha: .16),
                side: BorderSide(color: _alarms.contains(m) ? a.accent : a.border),
                shape: a.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : const StadiumBorder(),
                onSelected: (on) => setState(() => _alarms = on ? {..._alarms, m}.toList() : ([..._alarms]..remove(m))),
              ),
          ]),
        label(tr('Anzeigen als')),
        AngaroSelect<String>(
          value: _show,
          items: [
            SelectItem('', tr('Beschäftigt')),
            SelectItem('free', tr('Frei')),
            SelectItem('tentative', tr('Vorläufig')),
            SelectItem('oof', tr('Abwesend')),
          ],
          onChanged: (v) => setState(() => _show = v),
        ),
        label(tr('Notizen')),
        TextField(controller: _notes, minLines: 3, maxLines: 8),
        if (widget.onDelete != null) ...[
          const SizedBox(height: 16),
          if (_confirmDel)
            // Frage oben, beide Schaltflächen nebeneinander darunter
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e0.rrule != null ? tr('Die ganze Serie löschen?') : tr('Termin wirklich löschen?'), style: const TextStyle(color: Color(0xFF8A2F1F))),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (widget.onDeleteOne != null)
                  PillButton(label: tr('Nur diesen Termin'), small: true, kind: PillKind.danger, onPressed: widget.busy ? null : widget.onDeleteOne),
                PillButton(
                    label: widget.onDeleteOne != null ? tr('Ganze Serie') : tr('Löschen'),
                    small: true,
                    kind: PillKind.danger,
                    onPressed: widget.busy ? null : widget.onDelete),
                PillButton(label: tr('Abbrechen'), small: true, onPressed: () => setState(() => _confirmDel = false)),
              ]),
            ])
          else
            Align(
              alignment: Alignment.centerLeft,
              child: PillButton(
                  label: tr('Löschen'),
                  icon: Icons.delete_outline_rounded,
                  small: true,
                  kind: PillKind.danger,
                  onPressed: () => setState(() => _confirmDel = true)),
            ),
        ],
      ])),
      if (widget.dialog) bar,
    ]);
  }

  /// Erinnerung als Auswahlliste mit Kästchen (wie im Webmailer), bleibt beim Anhaken offen
  Widget _alarmPicker(AngaroColors a) {
    final opts = ({
      ...(_allDay ? const [0, 1440, 2880, 10080] : const [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]),
      ..._alarms
    }.toList()
      ..sort());
    final sel = [..._alarms]..sort();
    final text = sel.isEmpty ? tr('Keine') : sel.map((m) => alarmLabel(m, allDay: _allDay)).join(', ');
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(a.bg),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: a.border))),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
      ),
      menuChildren: [
        for (final m in opts)
          CheckboxMenuButton(
            value: _alarms.contains(m),
            closeOnActivate: false,
            onChanged: (on) => setState(() => _alarms = on == true ? {..._alarms, m}.toList() : ([..._alarms]..remove(m))),
            child: Padding(padding: const EdgeInsets.only(right: 16), child: Text(alarmLabel(m, allDay: _allDay), style: TextStyle(color: a.text))),
          ),
      ],
      builder: (ctx, ctl, _) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => ctl.isOpen ? ctl.close() : ctl.open(),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(12), border: Border.all(color: a.border)),
          child: Row(children: [
            Icon(Icons.notifications_active_rounded, size: 18, color: sel.isEmpty ? a.sub : a.accent),
            const SizedBox(width: 10),
            Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: sel.isEmpty ? a.sub : a.text))),
            Icon(Icons.expand_more_rounded, color: a.sub),
          ]),
        ),
      ),
    );
  }
}

/// Kalender-Einstellungen (wie im Webmailer): abgelehnte Termine, Feiertage, Konto-Kalender, Standard, Übertragen
class CalendarSettingsPane extends StatefulWidget {
  const CalendarSettingsPane({super.key});

  @override
  State<CalendarSettingsPane> createState() => _CalendarSettingsPaneState();
}

class _CalendarSettingsPaneState extends State<CalendarSettingsPane> {
  final _feedUrl = TextEditingController();
  bool _feedBusy = false;
  String? _feedErr;
  bool _shareBusy = false;
  bool _shareBusyOnly = false;
  String? _shareErr;
  /// Konto bearbeiten im Einstellungsfenster (breit) statt als Vollbild-Seite
  String? _editing;

  Future<void> _share(Future<void> Function() fn) async {
    setState(() {
      _shareBusy = true;
      _shareErr = null;
    });
    try {
      await fn();
    } catch (e) {
      _shareErr = e is CloudException ? e.message : '$e';
    } finally {
      if (mounted) setState(() => _shareBusy = false);
    }
  }

  /// Kalender per Link teilen (webcal): Adresse, kopieren, neue Adresse, beenden
  List<Widget> _shareSection(BuildContext context, CalendarRepo repo, CalendarSettings cfg, AngaroColors a, Widget Function(String) hint) {
    final c = AppScope.read(context);
    if (!c.cloud.isSignedIn) return [hint(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'))];
    final url = cfg.shareUrl;
    return [
      hint(tr(
          'Teile deinen Angaro-Kalender per Link – etwa mit Familie oder im Team. Wer den Link kennt, kann die Termine in Apple Kalender, Google Kalender oder Outlook abonnieren.')),
      hint(tr('Dafür liegen die geteilten Termine unverschlüsselt bei Angaro. Du kannst den Link jederzeit ändern oder das Teilen beenden.')),
      ToggleRow(
        title: tr('Nur „Belegt“ zeigen'),
        subtitle: tr('Ohne Titel, Ort und Notizen – andere sehen nur, wann du Zeit hast.'),
        value: cfg.shared ? cfg.shareBusyOnly : _shareBusyOnly,
        onChanged: _shareBusy ? null : (v) => cfg.shared ? _share(() => repo.setShareBusyOnly(v)) : setState(() => _shareBusyOnly = v),
      ),
      const SizedBox(height: 8),
      if (!cfg.shared)
        Align(
          alignment: Alignment.centerLeft,
          child: PillButton(
            label: tr('Link zum Abonnieren erstellen'),
            icon: Icons.link_rounded,
            kind: PillKind.primary,
            busy: _shareBusy,
            onPressed: () => _share(() => repo.startShare(busyOnly: _shareBusyOnly)),
          ),
        )
      else ...[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: a.border)),
          child: SelectableText(url!.replaceFirst(RegExp(r'^https?:'), 'webcal:'), style: TextStyle(color: a.text, fontSize: 13)),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          PillButton(
            label: tr('Kopieren'),
            icon: Icons.copy_rounded,
            small: true,
            kind: PillKind.primary,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url.replaceFirst(RegExp(r'^https?:'), 'webcal:')));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Link kopiert'))));
            },
          ),
          PillButton(
            label: tr('Im Kalender öffnen'),
            icon: Icons.event_available_rounded,
            small: true,
            onPressed: () => launchUrl(Uri.parse(url.replaceFirst(RegExp(r'^https?:'), 'webcal:')), mode: LaunchMode.externalApplication),
          ),
          PillButton(
            label: tr('Neuer Link'),
            icon: Icons.refresh_rounded,
            small: true,
            busy: _shareBusy,
            onPressed: () => _share(() => repo.startShare(busyOnly: cfg.shareBusyOnly)),
          ),
          PillButton(
            label: tr('Nicht mehr teilen'),
            small: true,
            kind: PillKind.danger,
            onPressed: _shareBusy ? null : () => _share(repo.stopShare),
          ),
        ]),
        const SizedBox(height: 6),
        hint(tr('„Neuer Link“ macht den bisherigen ungültig.')),
      ],
      if (_shareErr != null) hint(_shareErr!),
    ];
  }

  @override
  void dispose() {
    _feedUrl.dispose();
    super.dispose();
  }

  Future<void> _subscribe(CalendarRepo repo) async {
    if (_feedUrl.text.trim().isEmpty) return;
    setState(() {
      _feedBusy = true;
      _feedErr = null;
    });
    try {
      await repo.subscribe(_feedUrl.text);
      _feedUrl.clear();
    } catch (_) {
      if (mounted) setState(() => _feedErr = tr('Unter dieser Adresse wurde kein Kalender gefunden.'));
    } finally {
      if (mounted) setState(() => _feedBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final editing = _editing;
    if (MediaQuery.sizeOf(context).width >= 760 && editing != null && c.anyAccount(editing) != null) {
      return AccountSettingsScreen(accountId: editing, onBack: () => setState(() => _editing = null));
    }
    final repo = CalendarRepo(c);
    final cfg = repo.settings();
    final country = cfg.holidayCountry ?? guessCountry(Tr.lang, PlatformDispatcher.instance.locale.countryCode) ?? '';
    final writable = repo.writable();
    Widget h(String t) => SectionLabel(t);
    Widget hint(String t) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: TextStyle(color: a.sub, fontSize: 13, height: 1.4)));

    return KitPane(children: [
      h(tr('Abgelehnte Termine')),
      RadioGroup<String>(
        groupValue: cfg.declined,
        onChanged: (v) => repo.saveSettings(cfg..declined = v ?? 'show'),
        child: Column(children: [
          RadioListTile<String>(value: 'show', dense: true, contentPadding: EdgeInsets.zero, title: Text(tr('Im Kalender als abgelehnt anzeigen'))),
          RadioListTile<String>(value: 'hide', dense: true, contentPadding: EdgeInsets.zero, title: Text(tr('Nicht im Kalender eintragen'))),
        ]),
      ),
      h(tr('Arbeitszeit')),
      hint(tr('Außerhalb der Arbeitszeit ist die Wochenansicht leicht abgedunkelt; die Arbeitswoche zeigt nur die Arbeitstage.')),
      Text(tr('Arbeitstage'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.text)),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (var d = 1; d <= 7; d++)
          FilterChip(
            label: Text(weekdayShort(d - 1)),
            selected: cfg.workDays.contains(d),
            onSelected: (on) {
              final next = {...cfg.workDays};
              on ? next.add(d) : next.remove(d);
              if (next.isNotEmpty) repo.saveSettings(cfg..workDays = (next.toList()..sort()));
            },
          ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        for (final (lbl, v, set) in [
          (tr('Von'), cfg.workStart, (String x) => cfg.workStart = x),
          (tr('Bis'), cfg.workEnd, (String x) => cfg.workEnd = x),
        ]) ...[
          Expanded(
            child: AngaroSelect<String>(
              value: v,
              label: lbl,
              items: [
                for (var hh = 5; hh <= 22; hh++)
                  for (final mm in const ['00', '30']) SelectItem('${hh.toString().padLeft(2, '0')}:$mm', '${hh.toString().padLeft(2, '0')}:$mm')
              ],
              onChanged: (x) {
                set(x);
                repo.saveSettings(cfg);
              },
            ),
          ),
          const SizedBox(width: 10),
        ],
      ]),
      h(tr('Geburtstage')),
      hint(tr(
          'Geburtstage deiner Kontakte erscheinen als ganztägige Einträge im Kalender – nur hier, nichts wird in andere Kalender übertragen. Ein-, ausblenden und Farbe ändern direkt im Kalender über das Kalender-Symbol.')),
      h(tr('Feiertage')),
      hint(tr('Woher kommst du? Wir zeigen die gesetzlichen Feiertage deines Landes. Ein- und ausblenden direkt im Kalender über das Kalender-Symbol.')),
      Row(children: [
        Expanded(
          child: AngaroSelect<String>(
            value: holidayCountries.contains(country) ? country : null,
            label: tr('Land'),
            items: [for (final x in holidayCountries) SelectItem(x, _countryName(x))],
            onChanged: (v) => repo.saveSettings(cfg..holidays = {...?cfg.holidays, 'country': v, 'region': null}),
          ),
        ),
        if (country == 'DE') ...[
          const SizedBox(width: 12),
          Expanded(
            // Standard „Bundesweit“; gewählt steht die Abkürzung im Feld (MV statt Mecklenburg-Vorpommern)
            child: AngaroSelect<String>(
              value: cfg.holidayRegion ?? '',
              label: tr('Bundesland'),
              items: [
                SelectItem('', tr('Bundesweit')),
                for (final e in deStates.entries) SelectItem(e.key, e.value, short: e.key),
              ],
              onChanged: (v) => repo.saveSettings(cfg..holidays = {...?cfg.holidays, 'country': 'DE', 'region': v.isEmpty ? null : v}),
            ),
          ),
        ],
      ]),
      h(tr('Kalender der Mail-Konten')),
      // gewählt wird jetzt beim Konto (Einstellungen → Konten → Bearbeiten → „Nutzen für“), wie im Webmailer
      hint(tr('Die Kalender deiner Mail-Konten wählst du jetzt beim jeweiligen Konto: Einstellungen → Konten → Bearbeiten → Nutzen für.')),
      for (final acc in c.allAccounts.where((x) => !x.isPop))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(cfg.accounts[acc.email]?.enabled == true ? Icons.event_available_rounded : Icons.event_busy_outlined),
          title: Text(acc.email),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => MediaQuery.sizeOf(context).width >= 760
              ? setState(() => _editing = acc.id)
              : Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AccountSettingsScreen(accountId: acc.id))),
        ),
      h(tr('Abonnierte Kalender (Webcal)')),
      hint(tr(
          'Kalender per Adresse abonnieren – z. B. Schulferien, Sportverein, Müllabfuhr oder Firmenkalender. Nur lesen, wird automatisch aktualisiert und läuft zusätzlich zu den Kalendern deiner Mail-Konten.')),
      if (!c.cloud.isSignedIn)
        hint(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'))
      else ...[
        for (final f in cfg.subscriptions)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: f.visible,
            title: Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: hexColor(f.color), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Flexible(child: Text(f.name, overflow: TextOverflow.ellipsis)),
            ]),
            subtitle: Text(f.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.sub, fontSize: 12)),
            secondary: IconButton(
              tooltip: tr('Entfernen'),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => repo.removeFeed(f.id),
            ),
            onChanged: (v) {
              f.visible = v ?? true;
              repo.saveSettings(cfg);
            },
          ),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _feedUrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(hintText: tr('Adresse (webcal:// oder https://…/kalender.ics)')),
              onSubmitted: (_) => _subscribe(repo),
            ),
          ),
          const SizedBox(width: 10),
          PillButton(label: tr('Abonnieren'), small: true, kind: PillKind.primary, onPressed: _feedBusy ? null : () => _subscribe(repo)),
        ]),
        if (_feedBusy) Padding(padding: const EdgeInsets.only(top: 8), child: hint(tr('Suche Kalender …'))),
        if (_feedErr != null) Padding(padding: const EdgeInsets.only(top: 8), child: hint(_feedErr!)),
      ],
      h(tr('Kalender teilen')),
      ..._shareSection(context, repo, cfg, a, hint),
      h(tr('Neue Termine und Einladungen in')),
      AngaroSelect<String>(
        value: writable.any((w) => w.id == cfg.defaultCal) ? cfg.defaultCal : angaroCal,
        items: [
          for (final w in writable) SelectItem(w.id, w.id == angaroCal ? tr('Angaro-Kalender (verschlüsselt, auf allen Geräten)') : w.name),
        ],
        onChanged: (v) => repo.saveSettings(cfg..defaultCal = v),
      ),
      h(tr('Angaro-Termine nach außen übertragen')),
      hint(tr(
          'Auf Wunsch erscheinen Termine aus dem Angaro-Kalender zusätzlich in einem Kalender deiner Mail-Konten – z. B. iCloud, dann siehst du sie auch im Apple Kalender auf iPhone, iPad und Mac.')),
      if (writable.length < 2)
        hint(tr('Verbinde zuerst oben den Kalender eines Mail-Kontos (z. B. iCloud).'))
      else
        AngaroSelect<String>(
          value: cfg.mirrorTo != null && writable.any((w) => w.id == cfg.mirrorTo) ? cfg.mirrorTo : '',
          items: [
            SelectItem('', tr('Nicht übertragen')),
            for (final w in writable.skip(1)) SelectItem(w.id, w.name),
          ],
          onChanged: (v) => repo.saveSettings(cfg..mirrorTo = v.isEmpty ? null : v),
        ),
    ]);
  }

  static String _countryName(String code) =>
      const {
        'AT': 'Österreich',
        'DE': 'Deutschland',
        'CH': 'Schweiz',
        'LI': 'Liechtenstein',
        'IT': 'Italia',
        'FR': 'France',
        'ES': 'España',
        'BR': 'Brasil',
        'NL': 'Nederland',
        'PL': 'Polska',
        'TR': 'Türkiye',
        'UA': 'Україна',
        'CZ': 'Česko',
        'SE': 'Sverige',
        'DK': 'Danmark',
      }[code] ??
      code;
}

/// Farben zur Auswahl für Kalender (wie im Webmailer)
const calPalette = ['#6247ff', '#3a7bd5', '#3aa6b9', '#2e9e6a', '#c9a227', '#d9822b', '#d0573b', '#d4537e', '#8e5bd0', '#5f6b7a'];

/// Unterkalender: ein-/ausblenden, Farbe ändern (Punkt antippen), eigene Kalender anlegen, umbenennen, entfernen.
/// Gilt auf allen Geräten (Einstellungen „calendar“).
class _SubCalendarsSheet extends StatefulWidget {
  const _SubCalendarsSheet();

  @override
  State<_SubCalendarsSheet> createState() => _SubCalendarsSheetState();
}

class _SubCalendarsSheetState extends State<_SubCalendarsSheet> {
  Future<String?> _pickColor(String current) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          actionsAlignment: MainAxisAlignment.center,
          title: Text(textAlign: TextAlign.center, tr('Farbe')),
          content: Wrap(spacing: 12, runSpacing: 12, children: [
            for (final hex in calPalette)
              Semantics(
                button: true,
                selected: hex == current.toLowerCase(),
                child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                  onTap: () => Navigator.pop(ctx, hex),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colorOfHex(hex),
                      shape: BoxShape.circle,
                      border: Border.all(color: hex == current.toLowerCase() ? Theme.of(ctx).colorScheme.onSurface : Colors.transparent, width: 3),
                    ),
                    child: hex == current.toLowerCase() ? const Icon(Icons.check_rounded, color: Colors.white) : null,
                  ),
                )),
              ),
          ]),
        ),
      );

  /// Name (und Farbe) für einen neuen oder bestehenden eigenen Kalender
  Future<(String, String)?> _editSub({String name = '', String color = '#3a7bd5', required bool isNew}) async {
    final ctrl = TextEditingController(text: name);
    var col = color;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          actionsAlignment: MainAxisAlignment.center,
          title: Text(textAlign: TextAlign.center, isNew ? tr('Neuer Kalender') : tr('Kalender umbenennen')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('Name'), hintText: tr('z. B. Arbeit, Familie, Sport'))),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final hex in calPalette)
                MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                  onTap: () => set(() => col = hex),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: colorOfHex(hex),
                      shape: BoxShape.circle,
                      border: Border.all(color: hex == col ? Theme.of(ctx).colorScheme.onSurface : Colors.transparent, width: 2.5),
                    ),
                  ),
                )),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(isNew ? tr('Anlegen') : tr('Speichern'))),
          ],
        ),
      ),
    );
    final n = ctrl.text.trim();
    ctrl.dispose();
    return r == true && n.isNotEmpty ? (n, col) : null;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final repo = CalendarRepo(c);
    final cfg = repo.settings();
    void save() {
      repo.saveSettings(cfg);
      setState(() {});
    }

    // Standardkalender direkt hier wählbar (Wunsch des Inhabers 29.12.; = Webmailer CAL_DEFAULT)
    Widget? defBtn(String? id) {
      if (id == null) return null;
      final isDef = cfg.defaultCal == id;
      if (isDef) {
        return Container(
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: a.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
          child: Text(tr('Standard'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: a.accent)),
        );
      }
      return IconButton(
        tooltip: tr('Als Standardkalender für neue Termine'),
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.star_border_rounded, size: 18, color: a.sub),
        onPressed: () {
          cfg.defaultCal = id;
          save();
        },
      );
    }
    Widget row(String hex, String name, bool on, ValueChanged<bool> set, {ValueChanged<String>? color, Widget? more, String? def}) => ListTile(
          dense: true,
          contentPadding: const EdgeInsets.only(left: 8, right: 4),
          leading: IconButton(
            tooltip: color == null ? null : tr('Farbe ändern'),
            onPressed: color == null
                ? null
                : () async {
                    final v = await _pickColor(hex);
                    if (v != null) color(v);
                  },
            icon: Container(width: 18, height: 18, decoration: BoxDecoration(color: colorOfHex(hex), shape: BoxShape.circle)),
          ),
          title: Text(name, style: TextStyle(color: a.text, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (more != null) more,
            if (def != null) defBtn(def)!,
            Checkbox(value: on, onChanged: (v) => set(v ?? false)),
          ]),
          onTap: () => set(!on),
        );
    final accounts = [
      for (final acc in c.allAccounts)
        if (cfg.accounts[acc.email]?.enabled == true) (acc.email, cfg.accounts[acc.email]!.calendars),
    ];
    final subs = cfg.angaroSubs;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 16), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(tr('Kalender'), style: serif(20, color: a.text, weight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(tr('Farbpunkt antippen, um die Farbe zu ändern.'), style: TextStyle(color: a.sub, fontSize: 12.5)),
          ),
          row(cfg.angaroHex, tr('Angaro-Kalender'), cfg.showAngaro, (v) {
            cfg.showAngaro = v;
            save();
          }, color: (h) {
            cfg.angaroHex = h;
            save();
          }, def: angaroCal),
          for (final x in subs)
            row(x.color, x.name, x.visible, (v) {
              cfg.angaroSubs = [for (final y in subs) y.id == x.id ? (y..visible = v) : y];
              save();
            }, color: (h) {
              cfg.angaroSubs = [for (final y in subs) y.id == x.id ? (y..color = h) : y];
              save();
            }, def: angaroSubCal(x.id),
                more: PopupMenuButton<String>(
                  tooltip: tr('Mehr'),
                  icon: Icon(Icons.more_horiz_rounded, color: a.sub),
                  onSelected: (v) async {
                    if (v == 'rename') {
                      final r = await _editSub(name: x.name, color: x.color, isNew: false);
                      if (r == null) return;
                      cfg.angaroSubs = [
                        for (final y in subs)
                          y.id == x.id
                              ? (y
                                ..name = r.$1
                                ..color = r.$2)
                              : y
                      ];
                      save();
                    } else if (v == 'delete') {
                      repo.removeSub(x.id);
                      setState(() {});
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'rename', child: Text(tr('Umbenennen'))),
                    PopupMenuItem(value: 'delete', child: Text(tr('Entfernen (Termine wandern in den Angaro-Kalender)'))),
                  ],
                )),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: PillButton(
                label: tr('Neuer Kalender'),
                icon: Icons.add_rounded,
                small: true,
                onPressed: () async {
                  final r = await _editSub(color: calPalette[(subs.length + 1) % calPalette.length], isNew: true);
                  if (r == null) return;
                  cfg.angaroSubs = [...subs, AngaroSub(id: newEventUid().substring(0, 8), name: r.$1, color: r.$2)];
                  save();
                },
              ),
            ),
          ),
          for (final (email, cals) in accounts) ...[
            Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: SectionLabel(email)),
            for (final cal in cals)
              row(cal.color ?? '#5f6b7a', cal.name, cal.visible, (v) {
                cal.visible = v;
                save();
              }, color: (h) {
                cal.color = h;
                save();
              }, def: cal.readOnly ? null : calKey(email, cal.href)),
          ],
          if (cfg.subscriptions.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: SectionLabel(tr('Abonnierte Kalender (Webcal)'))),
            for (final f in cfg.subscriptions)
              row(f.color, f.name, f.visible, (v) {
                f.visible = v;
                save();
              }, color: (h) {
                f.color = h;
                save();
              }),
          ],
          const Divider(height: 20),
          row(cfg.birthdayColor, tr('Geburtstage'), cfg.showBirthdays, (v) {
            cfg.birthdays = {...?cfg.birthdays, 'show': v};
            save();
          }, color: (h) {
            cfg.birthdays = {...?cfg.birthdays, 'color': h};
            save();
          }),
          row('#b4412b', tr('Feiertage'), cfg.showHolidays, (v) {
            cfg.holidays = {...?cfg.holidays, 'show': v};
            save();
          }),
        ]),
      ),
    );
  }
}

/// „Personen einladen“: Adressen mit Vorschlägen aus Kontakten und bisherigen Mails
class _PeopleField extends StatefulWidget {
  const _PeopleField({required this.controller, this.onDone});

  final TextEditingController controller;
  final VoidCallback? onDone;

  @override
  State<_PeopleField> createState() => _PeopleFieldState();
}

class _PeopleFieldState extends State<_PeopleField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.read(context).store;
    final controller = widget.controller;
    return RawAutocomplete<Address>(
      textEditingController: controller,
      focusNode: _focus,
      optionsBuilder: (value) {
        final current = value.text.split(RegExp(r'[,;]')).last.trim();
        if (current.length < 2) return const [];
        return store.suggestAddresses(current);
      },
      displayStringForOption: (a) {
        final parts = controller.text.split(RegExp(r'[,;]'))..removeLast();
        return '${[...parts.map((p) => p.trim()).where((p) => p.isNotEmpty), a.toString()].join(', ')}, ';
      },
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextField(
        controller: ctrl,
        focusNode: focus,
        keyboardType: TextInputType.emailAddress,
        autocorrect: false,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => widget.onDone?.call(),
        onTapOutside: (_) {
          widget.onDone?.call();
          focus.unfocus();
        },
        decoration: InputDecoration(hintText: tr('Name oder Adresse')),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 260),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 6), children: [
              for (final a in options)
                ListTile(dense: true, title: Text(a.name ?? a.email), subtitle: a.name == null ? null : Text(a.email), onTap: () => onSelected(a)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Eingeladene Person im Termin: Name, Adresse, Antwort und Entfernen
class _GuestRow extends StatelessWidget {
  const _GuestRow({required this.person, required this.onRemove});

  final CalPerson person;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final ps = person.partstat ?? 'NEEDS-ACTION';
    final (label, tone) = switch (ps) {
      'ACCEPTED' => (tr('Zugesagt'), TagTone.ok),
      'DECLINED' => (tr('Abgesagt'), TagTone.warn),
      'TENTATIVE' => (tr('Vielleicht'), TagTone.gold),
      _ => (tr('Offen'), TagTone.neutral),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(person.name.isEmpty ? person.email : person.name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            if (person.name.isNotEmpty) Text(person.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.sub, fontSize: 13)),
          ]),
        ),
        TagChip(label, tone: tone),
        IconButton(tooltip: tr('Entfernen'), icon: const Icon(Icons.close_rounded, size: 18), onPressed: onRemove),
      ]),
    );
  }
}

/// Termine durchsuchen: ein Jahr zurück und ein Jahr voraus – Titel, Ort, Personen, Notizen
class _CalSearchScreen extends StatefulWidget {
  const _CalSearchScreen();

  @override
  State<_CalSearchScreen> createState() => _CalSearchScreenState();
}

class _CalSearchScreenState extends State<_CalSearchScreen> {
  List<UiEvent>? _all;
  String _q = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final now = DateTime.now();
      try {
        final (list, _) = await CalendarRepo(AppScope.read(context)).loadRange(now.subtract(const Duration(days: 365)), now.add(const Duration(days: 365)));
        if (mounted) setState(() => _all = list);
      } catch (_) {
        if (mounted) setState(() => _all = const []);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final q = _q.trim().toLowerCase();
    final hits = q.isEmpty || _all == null
        ? const <UiEvent>[]
        : _all!.where((u) {
            final e = u.ev;
            return [
              e.summary,
              e.location,
              e.description,
              e.organizer?.name ?? '',
              e.organizer?.email ?? '',
              for (final p in e.attendees) '${p.name} ${p.email}'
            ].join(' ').toLowerCase().contains(q);
          }).toList();
    // nächste zuerst, danach die vergangenen (jüngste zuerst)
    final now = DateTime.now().millisecondsSinceEpoch;
    final coming = hits.where((u) => u.ev.end >= now).toList()..sort((x, y) => x.ev.start.compareTo(y.ev.start));
    final past = hits.where((u) => u.ev.end < now).toList()..sort((x, y) => y.ev.start.compareTo(x.ev.start));
    return AngaroBackdrop(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: Text(tr('Termine durchsuchen'))),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SearchPill(hint: tr('Termine durchsuchen'), autofocus: true, onChanged: (v) => setState(() => _q = v))),
        Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child:
                Text(tr('Sucht ein Jahr zurück und ein Jahr voraus – in Titel, Ort, Personen und Notizen.'), style: TextStyle(color: a.sub, fontSize: 12.5))),
        if (_all == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        if (_all != null && q.isNotEmpty && hits.isEmpty)
          Padding(padding: const EdgeInsets.all(24), child: Text(tr('Keine Termine gefunden'), textAlign: TextAlign.center, style: TextStyle(color: a.sub))),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            for (final u in [...coming, ...past])
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Text(longDay(u.ev.startLocal), style: TextStyle(fontWeight: FontWeight.w700, color: u.ev.end < now ? a.sub : a.text, fontSize: 13))),
                _EventRow(e: u, onTap: () => Navigator.pop(context, u)),
              ]),
          ]),
        ),
      ]),
    ));
  }
}

/// Papierkorb des Kalenders: gelöschte Termine 30 Tage wiederherstellbar
class _CalTrashScreen extends StatefulWidget {
  const _CalTrashScreen();

  @override
  State<_CalTrashScreen> createState() => _CalTrashScreenState();
}

class _CalTrashScreenState extends State<_CalTrashScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final repo = CalendarRepo(AppScope.of(context));
    final list = repo.trash();
    return AngaroBackdrop(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: Text(tr('Papierkorb')), actions: [
        if (list.isNotEmpty)
          TextButton(
              onPressed: () => setState(() {
                    for (final t in list) {
                      repo.purge(t.$1);
                    }
                  }),
              child: Text(tr('Papierkorb leeren'))),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('Gelöschte Termine bleiben 30 Tage hier und werden dann endgültig entfernt.'), style: TextStyle(color: a.sub, fontSize: 13)),
        const SizedBox(height: 12),
        if (list.isEmpty)
          Padding(padding: const EdgeInsets.all(24), child: Text(tr('Der Papierkorb ist leer.'), textAlign: TextAlign.center, style: TextStyle(color: a.sub))),
        for (final (id, ev, _, _) in list)
          ListCard(
            margin: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ev.summary.isEmpty ? tr('(ohne Titel)') : ev.summary, style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
                  Text(whenText(ev), style: TextStyle(fontSize: 13, color: a.sub)),
                ]),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        try {
                          await repo.restore(id);
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                child: Text(tr('Wiederherstellen')),
              ),
              IconButton(tooltip: tr('Endgültig löschen'), icon: const Icon(Icons.delete_forever_outlined), onPressed: () => setState(() => repo.purge(id))),
            ]),
          ),
      ]),
    ));
  }
}

/// Kalender eines Kontos verbinden. Mit Google bzw. Microsoft angemeldete Konten brauchen einmal die zusätzliche
/// Freigabe für Kalender und Kontakte: dann Anmeldung mit diesen Rechten, neuen Token speichern, erneut versuchen
/// (Microsoft = Graph wie im Webmailer, Fehler `ms_scope`).
Future<void> connectAccountCalendar(BuildContext context, CalendarRepo repo, Account acc) async {
  try {
    await repo.connect(acc.email);
  } on CloudException catch (e) {
    final method = switch (e.code) { 'google_scope' => AuthMethod.google, 'ms_scope' => AuthMethod.microsoft, _ => null };
    if (method == null || !OAuthSignIn.isAvailable(method) || !context.mounted) rethrow;
    final google = method == AuthMethod.google;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, google ? tr('Google-Kalender freigeben') : tr('Microsoft-Kalender freigeben')),
        content: Text(google
            ? tr('Damit Angaro deine Google-Kalender und -Kontakte anzeigen kann, fragt Google einmal nach deiner Erlaubnis.')
            : tr('Damit Angaro deine Microsoft-Kalender und -Kontakte anzeigen kann, fragt Microsoft einmal nach deiner Erlaubnis.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Weiter'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) rethrow;
    final c = AppScope.read(context);
    final r = await OAuthSignIn.signIn(method, loginHint: acc.email, calendar: true);
    await c.service.setCalToken(acc, r.token);
    unawaited(c.syncCloud().catchError((_) {}));
    await repo.connect(acc.email);
  }
}


/// Auffälliger Hinweis im Termin-Editor (Überschneidung, Serie beim Anbieter) – gelbe Karte mit Kachel (= Webmailer `.cal-warn`)
class CalWarn extends StatelessWidget {
  const CalWarn({super.key, required this.icon, this.title, required this.text});

  final IconData icon;
  final String? title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    const amber = Color(0xFFF0B429);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF5C46B) : const Color(0xFF7A4A05);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: Color.alphaBlend(amber.withValues(alpha: .12), a.pane),
        borderRadius: BorderRadius.circular(a.calm ? 8 : 14),
        border: a.calm ? const Border(left: BorderSide(color: amber, width: 3)) : Border.all(color: amber, width: 1.5),
      ),
      child: Row(children: [
        if (!a.calm) ...[
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF5B93A), Color(0xFFE08A12)]),
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null) Text(title!, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: ink)),
            Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: dark ? ink : const Color(0xFF8A6A35))),
          ]),
        ),
      ]),
    );
  }
}
