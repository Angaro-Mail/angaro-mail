import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'secure_credentials.dart';
import 'errors.dart';

import '../l10n/language.dart';
import '../l10n/tr.dart';
import 'focus.dart';
import 'notifications.dart';
import 'tones.dart';

/// Stand der Push-Einrichtung (für die Anzeige in den Einstellungen).
/// [unverified]: Angaro-Konto noch nicht bestätigt – kein Fehler, Push startet nach der Bestätigung
enum PushState { unknown, unsupported, signedOut, unverified, noFirebase, serviceOff, denied, noToken, failed, active }

/// Push-Benachrichtigungen über Firebase (iOS, macOS, Android).
///
/// Der Angaro-Push-Dienst (Hetzner) überwacht die Postfächer und schickt Absender
/// und Betreff verschlüsselt für den Schlüssel dieses Geräts. Entschlüsselt wird
/// erst hier: auf Android im Hintergrund-Handler, auf iOS/macOS in der
/// Notification Service Extension (Swift, liest den Schlüssel aus dem
/// gemeinsamen Schlüsselbund).
class PushNotifications {
  PushNotifications._();

  static final instance = PushNotifications._();

  /// Gemeinsame Schlüsselbund-Gruppe für App und Extension (iOS/macOS),
  /// z. B. `ABCDE12345.io.angaro.shared` – per `--dart-define=ANGARO_KEYCHAIN_GROUP=…`.
  static const keychainGroup = String.fromEnvironment('ANGARO_KEYCHAIN_GROUP');

  /// Gleiche Werte nutzt die Extension (platform_overlay/…/NotificationService.swift).
  static const service = 'io.angaro.push';
  static const kPrivate = 'push.device.private';
  static const kPublic = 'push.device.public';
  static const kMap = 'push.accounts'; // Push-Kennung → lokale Konto-ID
  static const kActive = 'push.active';
  static const kMuted = 'push.muted';
  static const kNews = 'push.news'; // '0' = keine Grüße/Neuigkeiten von Angaro
  static const kTone = 'push.tone'; // Benachrichtigungston (NotifyTones)
  static const kDirect = 'push.direct'; // iPhone/iPad: Push direkt über Apple (APNs), ohne Firebase
  static const kBadge = 'push.badge'; // Zahl am App-Symbol: Stand der App + von der Extension mitgezählte Meldungen

  static SafeSecrets get storage => SafeSecrets(FlutterSecureStorage(
        aOptions: const AndroidOptions(),
        iOptions: IOSOptions(
            accountName: service,
            groupId: keychainGroup.isEmpty ? null : keychainGroup,
            accessibility: KeychainAccessibility.first_unlock),
        // Mac: gemeinsamer Schlüsselbund mit der Extension nur bei signierter App mit Gruppe,
        // sonst klassischer Schlüsselbund (ohne Entitlement, Fehler -34018 vermeiden)
        mOptions: MacOsOptions(
            accountName: service,
            groupId: keychainGroup.isEmpty ? null : keychainGroup,
            usesDataProtectionKeychain: keychainGroup.isNotEmpty,
            accessibility: KeychainAccessibility.first_unlock),
      ));

  static const _fbApiKey = String.fromEnvironment('FIREBASE_APPLE_API_KEY');
  static const _fbAppId = String.fromEnvironment('FIREBASE_APPLE_APP_ID');
  static const _fbSender = String.fromEnvironment('FIREBASE_APPLE_SENDER_ID');
  static const _fbProject = String.fromEnvironment('FIREBASE_APPLE_PROJECT_ID');
  static const _fbBundle = String.fromEnvironment('FIREBASE_APPLE_BUNDLE_ID');

  static bool get platformSupported => Platform.isIOS || Platform.isAndroid || Platform.isMacOS;

  CloudService? _cloud;

  /// Stiller Push „Safety Check geändert“ (Bewertung im Admin) – die App lädt die Liste sofort neu
  void Function()? onSafetyChanged;

  /// Stiller Push „Einstellungen auf einem anderen Gerät geändert“ – die App gleicht sofort mit Angaro Cloud ab
  void Function()? onSyncRequested;

  /// App offen und eine neue Mail wird gemeldet: diese Mail gleich vorab laden (Tippen öffnet sie dann sofort)
  void Function(MessageRef ref)? onMailPushed;
  bool _started = false;
  StreamSubscription<String>? _tokenSub;

  /// Aktueller Stand, z. B. für „Push-Status“ in den Einstellungen.
  final status = ValueNotifier<PushState>(PushState.unknown);
  String? statusDetail;
  final Set<PushState> _reported = {};

  void _set(PushState s, [String? detail]) {
    statusDetail = detail;
    status.value = s;
    // Fehler einmal pro Sitzung an den Admin-Bereich melden
    if ((s == PushState.noFirebase || s == PushState.failed || s == PushState.noToken) && _reported.add(s)) {
      unawaited(_report(s, detail));
    }
  }

  static const _device = MethodChannel('angaro/device');

  Future<void> _report(PushState s, String? detail) async {
    final os = Platform.operatingSystem;
    var extra = '';
    if (Platform.isAndroid) {
      try {
        final info = await _device.invokeMapMethod<String, Object?>('info');
        // Googles Testgeräte (Pre-Launch-Bericht, Test Lab) haben oft keine Push-Registrierung – kein Fehler
        if (info?['testLab'] == true) return;
        final play = info?['playServices'];
        // Ohne Google Play-Dienste (z. B. Emulator ohne Play Store, Geräte ohne Google) gibt es kein FCM –
        // das ist kein Fehler von Angaro, also nicht melden
        if (play == -1 || '${info?['model'] ?? ''}'.startsWith('sdk_gphone')) return;
        extra = ' · ${info?['model']} · Android-SDK ${info?['sdk']} · Play-Dienste '
            '${play == 0 ? 'ok' : play == -1 ? 'nicht vorhanden' : 'Status $play'}';
      } catch (_) {}
    }
    await _cloud?.reportError('Push: ${s.name} ($os)', detail: '${detail ?? ''}$extra').catchError((_) {});
  }

  /// Schaltfläche „Erneut versuchen“.
  Future<void> retry() async {
    final cloud = _cloud;
    if (cloud == null) return;
    if (!_started || status.value == PushState.noFirebase) {
      _started = false;
      return start(cloud);
    }
    return refresh();
  }

  /// Push aktiv → lokale Hinweise für neue Mails nicht doppelt zeigen.
  bool active = false;

  /// Grüße und Neuigkeiten von Angaro (Rundruf aus dem Adminbereich).
  bool news = true;

  Future<void> setNews(bool v) async {
    news = v;
    await storage.write(key: kNews, value: v ? '1' : '0');
    await refresh(); // Gerät mit neuer Einstellung melden
  }

  /// iPhone/iPad: Push direkt über Apple statt über Firebase (Einstellungen → Benachrichtigungen)
  bool direct = false;
  bool _firebaseReady = false;

  static bool get directSupported => Platform.isIOS;

  Future<void> setDirect(bool v) async {
    direct = v && directSupported;
    await storage.write(key: kDirect, value: direct ? '1' : '0');
    final cloud = _cloud;
    if (cloud == null) return;
    // Weg wechseln: Firebase bei Bedarf noch starten, dann Gerät mit dem neuen Token melden
    if (!direct && !_firebaseReady) {
      _started = false;
      return start(cloud);
    }
    await refresh();
  }

  /// Lokale Konto-IDs mit „Push aus“ (gilt auch für lokale Hinweise).
  Set<String> muted = {};

  /// Gemerkter Stand (auch im Hintergrund-Isolate).
  Future<void> loadCached() async {
    try {
      active = platformSupported && await storage.read(key: kActive) == '1';
      muted = ((jsonDecode(await storage.read(key: kMuted) ?? '[]') as List).cast<String>()).toSet();
      news = await storage.read(key: kNews) != '0';
      direct = directSupported && await storage.read(key: kDirect) == '1';
    } catch (_) {}
  }

  /// Beim App-Start: Firebase vorbereiten, Gerät melden, Zugangsdaten versiegeln.
  Future<void> start(CloudService cloud) async {
    _cloud = cloud;
    await loadCached();
    if (!platformSupported) {
      _set(PushState.unsupported);
      // Windows: kein Push, aber Zugangsdaten für die anderen Geräte hochladen und „Push aus“ beachten
      if (cloud.isSignedIn) await syncAccounts().catchError((_) {});
      return;
    }
    if (_started) return refresh();
    _started = true;
    // iPhone/iPad: Tipp auf eine Push-Meldung meldet auch die App selbst (AppDelegate) –
    // falls das Firebase-Plugin den Tipp beim Start verpasst
    if (Platform.isIOS) {
      _tapChannel.setMethodCallHandler((call) async {
        if (call.method == 'tap' && call.arguments is Map) unawaited(_openFrom((call.arguments as Map).cast<String, dynamic>()));
        // direkt über Apple: Push bei offener App bzw. stiller Hintergrund-Push (gone, sync, safety)
        if (call.method == 'message' && call.arguments is Map) _onData((call.arguments as Map).map((k, v) => MapEntry('$k', '$v')));
      });
      try {
        final initial = await _tapChannel.invokeMethod<Map<Object?, Object?>>('initial');
        final t = (initial?['t'] as num?)?.toDouble() ?? 0;
        // nur frische Tipps (nicht eine alte Meldung von vor Tagen)
        if (initial != null && DateTime.now().millisecondsSinceEpoch / 1000 - t < 120) {
          unawaited(_openFrom(initial.cast<String, dynamic>()));
        }
      } catch (_) {}
    }
    // Direkt über Apple: Firebase gar nicht starten – Token, Meldungen und Tipps kommen über den eigenen Kanal
    if (direct) return refresh();
    try {
      // Mac: Firebase-Daten kommen beim Bauen aus der GoogleService-Info.plist der iPhone-App (gleiche
      // Bundle-ID) – die Mac-App bräuchte die Datei sonst zusätzlich im Xcode-Projekt
      if (Platform.isMacOS && _fbAppId.isNotEmpty) {
        await Firebase.initializeApp(
            options: const FirebaseOptions(
                apiKey: _fbApiKey, appId: _fbAppId, messagingSenderId: _fbSender, projectId: _fbProject, iosBundleId: _fbBundle));
      } else {
        await Firebase.initializeApp();
      }
    } catch (e) {
      // Firebase nicht eingerichtet (GoogleService-Info.plist / google-services.json fehlt)
      _set(PushState.noFirebase, e.toString());
      await _setActive(false);
      return;
    }
    // Android: Meldungen zeigen; alle: stilles Zurückziehen, wenn Mails woanders gelöscht/gelesen wurden
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
    // iOS/macOS: Meldung auch zeigen, wenn die App offen ist (Extension hat sie schon entschlüsselt)
    if (!Platform.isAndroid) {
      await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
    }
    FirebaseMessaging.onMessage.listen((m) => _onData(m.data));
    // Angetippte Apple-Meldung (von der Extension) → Mail öffnen
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _openFrom(m.data));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) _openFrom(initial.data);
    _tokenSub = FirebaseMessaging.instance.onTokenRefresh.listen((_) => unawaited(refresh()));
    _firebaseReady = true;
    await refresh();
  }

  /// Push bei offener App (Firebase oder direkt über Apple) – gleiche Behandlung für beide Wege
  void _onData(Map<String, dynamic> data) {
    if (data['k'] == 'gone') return unawaited(_gone(data));
    if (data['k'] == 'safety') return onSafetyChanged?.call();
    if (data['k'] == 'sync') return onSyncRequested?.call();
    if (data['k'] == 'mail' && onMailPushed != null) {
      unawaited(() async {
        final note = await _decrypt(data);
        final ref = note == null ? null : await _ref(note);
        if (ref != null) onMailPushed?.call(ref);
      }());
    }
    // App offen: Android zeigt Datennachrichten nicht selbst an
    if (Platform.isAndroid) unawaited(_show(data));
  }

  /// Direkt über Apple: Erlaubnis holen und APNs-Token abfragen (AppDelegate, Kanal „angaro/push_tap“).
  /// Ergebnis: `apns:HEX:prod` bzw. `apns:HEX:dev`, null = abgelehnt (Status ist dann gesetzt).
  Future<String?> _apnsToken() async {
    final r = await _tapChannel.invokeMethod<Map<Object?, Object?>>('apnsRegister');
    if (r?['status'] == 'denied') {
      await _setActive(false);
      _set(PushState.denied);
      return null;
    }
    final token = r?['token'] as String?;
    if (token == null || token.isEmpty) {
      _set(PushState.noToken, 'APNs: ${r?['error'] ?? 'kein Token'}');
      return null;
    }
    return 'apns:$token:${r?['env'] == 'dev' ? 'dev' : 'prod'}';
  }

  /// Mails, die hier oder beim Abgleich als gelöscht/verschoben/gelesen erkannt wurden:
  /// ihre Meldungen entfernen (Push-Meldungen und die der App selbst).
  Future<void> retract(List<MessageRef> refs) async {
    final inbox = refs.where((r) => r.folderPath.toUpperCase() == 'INBOX').toList();
    if (inbox.isEmpty) return;
    try {
      final map = (jsonDecode(await storage.read(key: kMap) ?? '{}') as Map).cast<String, String>();
      final pushIds = <String, String>{for (final e in map.entries) e.value: e.key};
      final plugin = FlutterLocalNotificationsPlugin();
      for (final r in inbox) {
        await plugin.cancel(id: r.hashCode & 0x7fffffff);
        final p = pushIds[r.accountId];
        if (p != null) await plugin.cancel(id: pushNoteId(p, r.uid));
      }
    } catch (_) {}
  }

  // nicht broadcast: ein Tipp beim Kaltstart kommt, bevor main.dart zuhört – so geht er nicht verloren
  final _opens = StreamController<MessageRef>();
  Stream<MessageRef> get opens => _opens.stream;

  static const _tapChannel = MethodChannel('angaro/push_tap');
  MessageRef? _lastOpen;
  DateTime _lastOpenAt = DateTime(2000);

  Future<void> _openFrom(Map<String, dynamic> data) async {
    final note = await _decrypt(data);
    final ref = note == null ? null : await _ref(note);
    if (ref == null) return;
    // derselbe Tipp kann über Firebase und die App selbst kommen – nur einmal öffnen
    if (ref == _lastOpen && DateTime.now().difference(_lastOpenAt).inSeconds < 5) return;
    _lastOpen = ref;
    _lastOpenAt = DateTime.now();
    _opens.add(ref);
  }

  Future<void> _register(CloudService cloud, String token) async {
    await cloud.registerPushDevice(
      token: token,
      platform: Platform.isIOS ? 'ios' : Platform.isMacOS ? 'macos' : 'android',
      publicKey: await _deviceKey(),
      lang: Tr.lang,
      news: news,
      sound: NotifyTones.normalize(await storage.read(key: kTone)),
    );
    await _setActive(true);
    _apnsTries = 0;
    _fcmTries = 0;
    _cloudTries = 0;
    _set(PushState.active);
    await syncAccounts();
  }

  /// Gerät (neu) melden – nach Anmeldung, Token-Wechsel, App-Start.
  Future<void> refresh() async {
    final cloud = _cloud;
    if (cloud == null || !cloud.isSignedIn) {
      if (platformSupported) _set(PushState.signedOut);
      return;
    }
    if (!platformSupported || !_started) {
      await syncAccounts().catchError((_) {});
      return;
    }
    try {
      final key = await cloud.pushWorkerKey();
      if (key == null) {
        _set(PushState.serviceOff); // Push-Dienst nicht erreichbar / nicht eingerichtet
        return;
      }
      if (direct) {
        final token = await _apnsToken();
        if (token == null) return;
        await _register(cloud, token);
        return;
      }
      final fm = FirebaseMessaging.instance;
      final perm = await fm.requestPermission(alert: true, badge: true, sound: true);
      if (perm.authorizationStatus == AuthorizationStatus.denied) {
        await _setActive(false);
        _set(PushState.denied);
        return;
      }
      if (Platform.isIOS || Platform.isMacOS) {
        // APNs-Token muss da sein, bevor Firebase ein Token ausgibt – kann nach dem Start
        // oder bei schlechter Verbindung dauern. Nicht da → kein Fehler, später erneut.
        for (var i = 0; i < 20 && await fm.getAPNSToken() == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (await fm.getAPNSToken() == null) {
          _waitForApns();
          return;
        }
      }
      final token = await fm.getToken();
      if (token == null) {
        final apns = Platform.isAndroid ? '' : ' (APNs: ${await fm.getAPNSToken() == null ? 'fehlt' : 'ok'})';
        _set(PushState.noToken, 'getToken() == null$apns');
        return;
      }
      await _register(cloud, token);
    } on FirebaseException catch (e) {
      // APNs-Token kam doch zu spät – kein echter Fehler
      if (e.code == 'apns-token-not-set') {
        _waitForApns();
      } else if ('${e.message}'.contains('not allowed for this application')) {
        // macOS wirft statt „denied“ eine Ausnahme, wenn Mitteilungen in den Systemeinstellungen aus sind –
        // Entscheidung der Person, kein Fehler: Hinweis in den Einstellungen, nichts melden
        await _setActive(false);
        _set(PushState.denied);
      } else if (Platform.isAndroid && _fcmTransient(e) && _fcmTries < _fcmWaits.length) {
        // Google Play-Dienste kurz nicht erreichbar (kein Netz, gerade gestartet) – kein echter Fehler:
        // nach 30 s, 2 min und 10 min erneut, erst danach als Problem melden
        _fcmTimer?.cancel();
        if (status.value != PushState.active) statusDetail = 'Warte auf Google …';
        _fcmTimer = Timer(_fcmWaits[_fcmTries++], () => unawaited(refresh()));
      } else if (status.value != PushState.active) {
        _set(PushState.failed, e.toString());
      }
    } on CloudException catch (e) {
      // Angaro Cloud kurz nicht erreichbar (kein Netz, 502/503/504 vom Hosting) – kein echter Fehler:
      // still nach 30 s, 2 min und 10 min erneut, erst danach als Problem melden
      if (_cloudTransient(e) && _cloudTries < _fcmWaits.length) {
        _retryLater();
      } else if (status.value != PushState.active) {
        // E-Mail-Adresse noch nicht bestätigt: kein Fehler (nicht melden) – Hinweis in den Einstellungen
        _set(e.code == 'email_unverified' ? PushState.unverified : PushState.failed, e.toString());
      }
    } catch (e) {
      if (isTransientNetworkError(e) && _cloudTries < _fcmWaits.length) {
        _retryLater();
      } else if (status.value != PushState.active) {
        // nächster Versuch beim nächsten Start/Abgleich
        _set(PushState.failed, e.toString());
      }
    }
  }

  int _cloudTries = 0;
  static bool _cloudTransient(CloudException e) => e.status == 0 || e.status == 502 || e.status == 503 || e.status == 504 || e.status == 429;
  void _retryLater() {
    _fcmTimer?.cancel();
    if (status.value != PushState.active) statusDetail = 'Warte auf Angaro Cloud …';
    _fcmTimer = Timer(_fcmWaits[_cloudTries++], () => unawaited(refresh()));
  }

  // Android: Registrierung bei Firebase scheitert vorübergehend („FCM Registration failed!“,
  // SERVICE_NOT_AVAILABLE, TIMEOUT) – meist kein Netz oder Play-Dienste starten gerade
  Timer? _fcmTimer;
  int _fcmTries = 0;
  static const _fcmWaits = [Duration(seconds: 30), Duration(minutes: 2), Duration(minutes: 10)];
  static bool _fcmTransient(FirebaseException e) {
    final m = '${e.code} ${e.message}'.toUpperCase();
    return m.contains('REGISTRATION FAILED') || m.contains('SERVICE_NOT_AVAILABLE') || m.contains('TIMEOUT') || m.contains('IOEXCEPTION') || m.contains('INTERNAL_SERVER_ERROR');
  }

  // Apple hat das Gerät noch nicht für Mitteilungen registriert: nach 30 s, 2 min und 10 min
  // erneut versuchen; erst wenn es dann noch fehlt, als Problem melden.
  Timer? _apnsTimer;
  int _apnsTries = 0;
  void _waitForApns() {
    _apnsTimer?.cancel();
    const waits = [Duration(seconds: 30), Duration(minutes: 2), Duration(minutes: 10)];
    if (_apnsTries >= waits.length) {
      _set(PushState.noToken, 'APNs-Token nach ${_apnsTries + 1} Versuchen nicht erhalten');
      return;
    }
    if (status.value != PushState.active) statusDetail = 'Warte auf Apple …';
    _apnsTimer = Timer(waits[_apnsTries++], () => unawaited(refresh()));
  }

  /// Zugangsdaten versiegeln und Zuordnung Push-Kennung → Konto merken.
  Future<void> syncAccounts() async {
    final cloud = _cloud;
    if (cloud == null || !cloud.isSignedIn) return;
    await cloud.syncPushAccounts();
    final map = {for (final a in cloud.store.accounts()) if (!a.isPop) PushCrypto.accountId(a.email, a.imap.host): a.id};
    await storage.write(key: kMap, value: jsonEncode(map));
    try {
      muted = await cloud.mutedPushAccounts();
      await storage.write(key: kMuted, value: jsonEncode(muted.toList()));
    } catch (_) {}
  }

  /// „Push aus“ für ein Konto – über die Cloud auf allen Geräten (POP3 / ohne Anmeldung: nur hier).
  Future<void> setMuted(Account a, bool value) async {
    final cloud = _cloud;
    if (cloud != null && cloud.isSignedIn && !a.isPop && await cloud.pushWorkerKey() != null) {
      await cloud.setPushAccountMuted(a, value);
    }
    if (value) {
      muted = {...muted, a.id};
    } else {
      muted = {...muted}..remove(a.id);
    }
    await storage.write(key: kMuted, value: jsonEncode(muted.toList()));
  }

  /// Beim Abmelden vom Angaro-Konto.
  Future<void> stop() async {
    _fcmTimer?.cancel();
    await _cloud?.unregisterPushDevice();
    await _setActive(false);
    if (platformSupported && status.value != PushState.noFirebase) _set(PushState.signedOut);
    try {
      if (_firebaseReady) await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  /// Sitzung serverseitig beendet (z. B. „Alle Geräte abmelden“): nur lokal aufräumen.
  Future<void> dropLocal() async {
    _fcmTimer?.cancel();
    await _setActive(false);
    if (platformSupported && status.value != PushState.noFirebase) _set(PushState.signedOut);
    try {
      if (_firebaseReady) await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  Future<void> dispose() async => _tokenSub?.cancel();

  Future<void> _setActive(bool v) async {
    active = v;
    await storage.write(key: kActive, value: v ? '1' : '0');
  }

  Future<String> _deviceKey() async {
    final pub = await storage.read(key: kPublic);
    final priv = await storage.read(key: kPrivate);
    if (pub != null && priv != null) return pub;
    final k = PushCrypto.generateKeyPair();
    await storage.write(key: kPrivate, value: k.privateKey);
    await storage.write(key: kPublic, value: k.publicKey);
    return k.publicKey;
  }
}

/// Entschlüsselte Benachrichtigung: a = Push-Kennung des Kontos, e = Konto-Adresse,
/// f = Absender, fa = Absender-Adresse, s = Betreff, u = UID im Posteingang.
Future<Map<String, Object?>?> _decrypt(Map<String, dynamic> data) async {
  if ((data['k'] != 'mail' && data['k'] != 'gone') || data['n'] is! String) return null;
  try {
    final priv = await PushNotifications.storage.read(key: PushNotifications.kPrivate);
    if (priv == null) return null;
    final sealed = (jsonDecode(data['n'] as String) as Map).cast<String, Object?>();
    return (jsonDecode(PushCrypto.open(priv, sealed, PushCrypto.infoNotification)) as Map).cast<String, Object?>();
  } catch (_) {
    return null;
  }
}

Future<MessageRef?> _ref(Map<String, Object?> note) async {
  final map = (jsonDecode(await PushNotifications.storage.read(key: PushNotifications.kMap) ?? '{}') as Map).cast<String, String>();
  final local = map[note['a']];
  final uid = note['u'];
  return local == null || uid is! int ? null : MessageRef(local, 'INBOX', uid);
}

/// Android: Rundruf von Angaro (Grüße, Hinweise) – Text kommt schon in der App-Sprache.
Future<void> _showNews(Map<String, dynamic> data) async {
  if (await PushNotifications.storage.read(key: PushNotifications.kNews) == '0') return;
  final title = (data['t'] as String?)?.trim();
  if (title == null || title.isEmpty) return;
  final body = (data['b'] as String?)?.trim() ?? '';
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await plugin.show(
    id: DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'angaro_news',
        tr('Grüße und Neuigkeiten von Angaro'),
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );
}

/// Android: Datennachricht → lokale Benachrichtigung (auch wenn die App beendet ist).
Future<void> _show(Map<String, dynamic> data) async {
  if (data['k'] == 'news') return _showNews(data);
  if (data['k'] != 'mail') return;
  final note = await _decrypt(data);
  final ref = note == null ? null : await _ref(note);
  if (ref != null) {
    final muted = (jsonDecode(await PushNotifications.storage.read(key: PushNotifications.kMuted) ?? '[]') as List).cast<String>();
    if (muted.contains(ref.accountId)) return;
  }
  // Ruhezeiten & VIP (Angaro Pro): außerhalb der erlaubten Zeit nichts melden
  if (!await FocusPrefs.allowsPush(note?['fa'] as String?)) return;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  final from = (note?['f'] as String?)?.trim();
  final subject = (note?['s'] as String?)?.trim();
  await plugin.show(
    id: note != null && note['a'] is String && note['u'] is int
        ? pushNoteId(note['a'] as String, note['u'] as int)
        : DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
    title: from == null || from.isEmpty ? tr('Neue E-Mail') : from,
    body: note == null ? null : (subject == null || subject.isEmpty ? tr('(kein Betreff)') : subject),
    notificationDetails: MailNotifications.detailsFor(NotifyTones.normalize(await PushNotifications.storage.read(key: PushNotifications.kTone)), groupKey: note?['a'] as String?),
    payload: ref == null ? null : MailNotifications.encodePayload(ref),
  );
}

/// Mails wurden woanders gelöscht/verschoben oder gelesen: ihre Meldungen entfernen.
/// Trifft Push-Meldungen (Kennung pushNoteId, auf Apple-Geräten = apns-collapse-id) und
/// Meldungen, die die App selbst gezeigt hat (Kennung aus der MessageRef).
Future<void> _gone(Map<String, dynamic> data) async {
  final note = await _decrypt(data);
  final a = note?['a'];
  final uids = note?['g'];
  if (a is! String || uids is! List) return;
  final map = (jsonDecode(await PushNotifications.storage.read(key: PushNotifications.kMap) ?? '{}') as Map).cast<String, String>();
  final local = map[a];
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false, notificationCategories: darwinCategories()),
      macOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false, notificationCategories: darwinCategories()),
    ),
  );
  for (final u in uids.whereType<int>()) {
    await plugin.cancel(id: pushNoteId(a, u));
    if (local != null) await plugin.cancel(id: MessageRef(local, 'INBOX', u).hashCode & 0x7fffffff);
  }
}

@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (message.data['k'] == 'gone') return _gone(message.data);
  if (message.data['k'] == 'safety') return; // nur für die offene App (lädt beim nächsten Öffnen ohnehin neu)
  if (message.data['k'] == 'sync') return; // ebenso: Abgleich beim nächsten Öffnen
  if (!Platform.isAndroid) return; // Apple: Meldungen zeigt die Extension
  applySystemLanguage();
  await _show(message.data);
}
