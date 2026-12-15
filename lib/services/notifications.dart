import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:angaro_core/angaro_core.dart';
import '../l10n/tr.dart';
import 'push.dart';
import 'tones.dart';

/// Lokale Benachrichtigungen für neue Mails (Android, iOS, macOS, Windows).
class MailNotifications {
  MailNotifications._();

  static final instance = MailNotifications._();

  final _plugin = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<MessageRef>.broadcast();
  final _birthdayTaps = StreamController<String>.broadcast();
  final _eventTaps = StreamController<String>.broadcast();
  final _reportTaps = StreamController<String>.broadcast();

  FlutterLocalNotificationsPlugin get plugin => _plugin;

  /// Angetippte Geburtstags-Erinnerung → Kontakt-ID.
  Stream<String> get birthdayTaps => _birthdayTaps.stream;

  /// Termin-Erinnerung angetippt → UID des Termins
  Stream<String> get eventTaps => _eventTaps.stream;

  /// Schutz-Bericht angetippt → Payload
  Stream<String> get reportTaps => _reportTaps.stream;

  /// Schaltfläche „Glückwunsch senden“ in der Geburtstags-Erinnerung (Kontakt-ID)
  final _birthdayGreets = StreamController<String>.broadcast();
  Stream<String> get birthdayGreets => _birthdayGreets.stream;
  bool _ready = false;

  /// Angetippte Benachrichtigungen → Nachricht öffnen.
  Stream<MessageRef> get taps => _taps.stream;


  /// Lokale Einstellungen (wie im Webmailer je Gerät): an/aus, Ton, nur Personen oder alle
  MailStore? store;
  bool get enabled => store?.kvGet('notify.enabled') != 'false';
  /// Ton: aus, Systemton oder ein Angaro-Ton (siehe NotifyTones)
  String get tone => NotifyTones.normalize(store?.kvGet('notify.tone') ?? (store?.kvGet('notify.sound') == 'false' ? NotifyTones.off : null));
  bool get sound => tone != NotifyTones.off;

  /// Ton wählen: lokal merken, für den Hintergrund (Android-Push) ablegen und dem Push-Dienst melden (iOS/macOS)
  Future<void> setTone(String id) async {
    final t = NotifyTones.normalize(id);
    store?.kvSet('notify.tone', t);
    store?.kvSet('notify.sound', t == NotifyTones.off ? 'false' : 'true');
    await PushNotifications.storage.write(key: PushNotifications.kTone, value: t).catchError((_) {});
    await PushNotifications.instance.refresh().catchError((_) {});
  }

  /// Darstellung je nach Ton – auch für den Push im Hintergrund (Android)
  static NotificationDetails detailsFor(String tone, {String? groupKey}) {
    final s = tone != NotifyTones.off;
    final darwin = DarwinNotificationDetails(
        threadIdentifier: 'mail', presentAlert: true, presentSound: s, presentBanner: true, presentList: true, sound: NotifyTones.darwinSound(tone));
    return NotificationDetails(
      android: AndroidNotificationDetails(
        NotifyTones.androidChannel(tone),
        NotifyTones.androidChannelName(tone),
        channelDescription: tr('Benachrichtigung bei neuen Nachrichten im Posteingang'),
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.email,
        playSound: s,
        sound: NotifyTones.androidSound(tone),
        groupKey: groupKey,
      ),
      iOS: darwin,
      macOS: darwin,
      windows: WindowsNotificationDetails(),
    );
  }
  /// Alle neuen Mails melden statt nur die von Personen – unter Windows (ohne Push) standardmäßig
  bool get allMail => (store?.kvGet('notify.scope') ?? (Platform.isWindows ? 'all' : 'people')) == 'all';

  void setPref(String key, String value) => store?.kvSet('notify.$key', value);

  Future<void> init({bool requestPermission = true}) async {
    if (_ready) return;
    final darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      notificationCategories: darwinCategories(),
    );
    final settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: darwin,
      macOS: darwin,
      windows: WindowsInitializationSettings(
        appName: 'Angaro',
        appUserModelId: 'Angaro.Mail',
        guid: '6b1d4c2e-3f0a-4a8e-9b57-0c7e2d9a41f3',
      ),
      // Linux: Benachrichtigungen über den Desktop (freedesktop), Symbol aus dem App-Bundle
      linux: const LinuxInitializationSettings(defaultActionName: 'Öffnen'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        final p = response.payload;
        if (p != null && p.startsWith('birthday:')) {
          final id = p.substring(9);
          if (response.actionId == birthdayGreetAction) {
            _birthdayGreets.add(id);
          } else if (response.actionId != birthdayOkAction) {
            _birthdayTaps.add(id);
          }
          return;
        }
        if (p != null && p.startsWith('event:')) {
          _eventTaps.add(p.substring(6));
          return;
        }
        if (p != null && p.startsWith('protect_report')) {
          _reportTaps.add(p);
          return;
        }
        final ref = decodePayload(response.payload);
        if (ref != null) _taps.add(ref);
      },
    );
    _ready = true;
    await NotifyTones.install();
    if (requestPermission) await _requestPermission();
  }

  /// App über „Glückwunsch senden“ gestartet (war geschlossen)? → Kontakt-ID
  Future<String?> launchBirthdayGreet() async {
    final d = await _launchDetails();
    final r = d?.notificationResponse;
    if ((d?.didNotificationLaunchApp ?? false) && r?.actionId == birthdayGreetAction && (r?.payload ?? '').startsWith('birthday:')) {
      return r!.payload!.substring(9);
    }
    return null;
  }

  /// App über den Schutz-Bericht gestartet (war geschlossen)? → Payload
  Future<String?> launchReport() async {
    final d = await _launchDetails();
    final p = d?.notificationResponse?.payload;
    return (d?.didNotificationLaunchApp ?? false) && p != null && p.startsWith('protect_report') ? p : null;
  }

  /// Startdaten der Benachrichtigung – unter Linux gibt es das im Plugin nicht (UnimplementedError) → null
  Future<NotificationAppLaunchDetails?> _launchDetails() async {
    if (Platform.isLinux) return null;
    try {
      return await _plugin.getNotificationAppLaunchDetails();
    } on UnimplementedError {
      return null;
    }
  }

  /// Wurde die App über eine Benachrichtigung gestartet?
  Future<MessageRef?> launchRef() async {
    final details = await _launchDetails();
    if (details?.didNotificationLaunchApp ?? false) {
      return decodePayload(details!.notificationResponse?.payload);
    }
    return null;
  }

  Future<void> _requestPermission() async {
    if (Platform.isAndroid) {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } else if (Platform.isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (Platform.isMacOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
  }

  /// Zuletzt erkannte neue Mail und was daraus wurde (Einstellungen → Benachrichtigungen, für den Support)
  ({DateTime at, String state})? last;
  void note(String state) => last = (at: DateTime.now(), state: state);

  /// Letzte Prüfung des Posteingangs am Computer (alle 2 Minuten) – Fehlertext oder null
  ({DateTime at, String? error})? lastCheck;

  /// Ruhezeiten & VIP (Angaro Pro): darf eine Mail dieses Absenders jetzt gemeldet werden? (null = alles)
  bool Function(String email)? allowSender;

  Future<void> showNewMail(SyncReport report, Account? account) async {
    if (!_ready) return note('notReady');
    // „Push aus“ für dieses Konto; mit Push kommt die Meldung vom Push-Dienst (sonst doppelt)
    if (PushNotifications.instance.muted.contains(report.accountId) && !report.isReminder) return note('muted');
    if (PushNotifications.instance.active && !report.isReminder) return note('push');
    if (!enabled && !report.isReminder) return note('off');
    final allow = allowSender;
    final unread = (allMail && !report.isReminder
            ? report.newInboxMessages.where((m) => !m.isSeen).toList()
            : report.notifiable)
        .where((m) => report.isReminder || allow == null || allow(m.from.email))
        .toList();
    if (unread.isEmpty) return note('filtered');
    final details = detailsFor(tone);
    try {
      await _showMail(report, unread, account, details);
      note('shown');
    } catch (e, st) {
      note('error');
      if (!Platform.isWindows) rethrow;
      // Windows: Sonderzeichen (&, <, >) im Absender/Betreff oder die Rücksprung-Daten können die
      // Meldung scheitern lassen → einmal vereinfacht versuchen und den Fehler melden
      onError?.call('Benachrichtigung (Windows): $e', st);
      try {
        await _showMail(report, unread, account, details, plain: true);
        note('shown');
      } catch (_) {}
    }
  }

  /// Einfacher Hinweis (z. B. „Mail geöffnet“) mit dem gewählten Ton – wenn Benachrichtigungen an sind
  Future<void> showInfo(int id, String title, String body) async {
    if (!_ready || !enabled) return;
    try {
      await _plugin.show(id: id, title: title, body: body, notificationDetails: detailsFor(tone));
    } catch (_) {}
  }

  /// Fehlerbericht (wird in main gesetzt)
  void Function(String message, StackTrace stack)? onError;

  static String _plain(String s) => s.replaceAll(RegExp(r'[&<>"\u0000-\u001f]'), ' ').replaceAll(RegExp(r' {2,}'), ' ').trim();

  Future<void> _showMail(SyncReport report, List<MessageSummary> unread, Account? account, NotificationDetails details,
      {bool plain = false}) async {
    String t(String s) => plain ? _plain(s) : (Platform.isWindows ? s.replaceAll(RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]'), ' ') : s);
    if (unread.length > 3) {
      await _plugin.show(
        id: report.accountId.hashCode & 0x7fffffff,
        title: report.isReminder ? tr('{length} Erinnerungen', {'length': unread.length}) : tr('{length} neue E-Mails', {'length': unread.length}),
        body: t(account?.email ?? ''),
        notificationDetails: details,
      );
      return;
    }
    for (final m in unread) {
      await _plugin.show(
        id: m.ref.hashCode & 0x7fffffff,
        title: t(report.isReminder ? tr('Erinnerung · {label}', {'label': m.from.label}) : m.from.label),
        body: t(m.preview.isEmpty ? m.subject : '${m.subject}\n${m.preview}'),
        notificationDetails: details,
        payload: plain ? null : encodePayload(m.ref),
      );
    }
  }

  /// Probe aus den Einstellungen: Erlaubnis anfragen und sofort eine Meldung zeigen.
  /// Liefert null bei Erfolg, sonst eine Erklärung.
  /// Ton anhören: kurze Probe-Benachrichtigung mit diesem Ton
  Future<void> preview(String id) async {
    try {
      if (!_ready) await init();
      if (id == NotifyTones.off) return;
      await _plugin.show(id: 2, title: NotifyTones.label(id), body: tr('So klingt dieser Ton.'), notificationDetails: detailsFor(id));
    } catch (_) {}
  }

  Future<String?> test() async {
    try {
      if (!_ready) await init();
      bool? allowed = true;
      if (Platform.isMacOS) {
        allowed = await _plugin
            .resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      } else if (Platform.isIOS) {
        allowed = await _plugin
            .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      } else if (Platform.isAndroid) {
        allowed = await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      }
      if (allowed == false) {
        return tr('Mitteilungen sind für Angaro Mail ausgeschaltet. Bitte in den Systemeinstellungen unter „Mitteilungen“ erlauben.');
      }
      await _plugin.show(
        id: 1,
        title: 'Angaro Mail',
        body: tr('So sieht eine Benachrichtigung aus.'),
        notificationDetails: detailsFor(tone),
      );
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<void> clear() => _plugin.cancelAll();

  /// Rücksprung-Daten der Meldung. Ohne Steuerzeichen: Windows packt sie in XML, und ein
  /// Steuerzeichen (früher \u001f als Trenner) ließ dort jede Mail-Benachrichtigung scheitern.
  static String encodePayload(MessageRef r) =>
      'm1:${base64Url.encode(utf8.encode(jsonEncode([r.accountId, r.folderPath, r.uid])))}';

  static MessageRef? decodePayload(String? payload) {
    if (payload == null) return null;
    if (payload.startsWith('m1:')) {
      try {
        final l = jsonDecode(utf8.decode(base64Url.decode(payload.substring(3)))) as List;
        return MessageRef(l[0] as String, l[1] as String, (l[2] as num).toInt());
      } catch (_) {
        return null;
      }
    }
    // ältere Meldungen
    final parts = payload.split('\u001f');
    if (parts.length != 3) return null;
    final uid = int.tryParse(parts[2]);
    return uid == null ? null : MessageRef(parts[0], parts[1], uid);
  }
}

/// Geburtstags-Erinnerung: Schaltflächen „OK“ und „Glückwunsch senden“
const birthdayCategory = 'birthday';
const birthdayOkAction = 'birthday.ok';
const birthdayGreetAction = 'birthday.greet';

/// Kategorien für iOS/macOS. Überall gleich übergeben, wo das Plug-in initialisiert wird – Apple ersetzt
/// sonst die Liste und die Schaltflächen verschwinden.
List<DarwinNotificationCategory> darwinCategories() => [
      DarwinNotificationCategory(birthdayCategory, actions: [
        DarwinNotificationAction.plain(birthdayOkAction, tr('OK')),
        DarwinNotificationAction.plain(birthdayGreetAction, tr('Glückwunsch senden'),
            options: {DarwinNotificationActionOption.foreground}),
      ]),
    ];
