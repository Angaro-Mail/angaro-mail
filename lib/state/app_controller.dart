import 'fresh_mail.dart';
import '../services/frame_stats.dart';
import 'dart:convert';
import '../services/review_prompt.dart';
import '../services/app_icon.dart';
import '../services/weekly_report.dart';
import '../services/desktop_tray.dart';
import 'dart:async';
import 'dart:isolate';
import '../services/errors.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:angaro_core/angaro_core.dart';

import '../services/app_badge.dart';
import '../services/home_widgets.dart';
import '../services/app_lock.dart';
import '../services/push.dart';
import '../services/birthday_reminders.dart';
import '../services/event_reminders.dart';
import '../calendar/calendar_data.dart' show CalendarRepo;
import '../services/focus.dart';
import '../services/notifications.dart';
import '../services/purchases.dart';
import '../l10n/tr.dart';

/// Welche Liste gerade angezeigt wird.
sealed class MailboxSelection {
  const MailboxSelection();
}

/// Posteingang (aller Konten oder eines Kontos) mit Pillen wie im Webmailer:
/// Alle, Bestellungen, Newsletter, Rechnungen.
class InboxSelection extends MailboxSelection {
  const InboxSelection({this.accountId, this.kind = MailKind.all});

  final String? accountId;
  final MailKind kind;

  InboxSelection withKind(MailKind k) => InboxSelection(accountId: accountId, kind: k);

  @override
  bool operator ==(Object other) => other is InboxSelection && other.accountId == accountId && other.kind == kind;

  @override
  int get hashCode => Object.hash(accountId, kind);
}

class FolderSelection extends MailboxSelection {
  const FolderSelection(this.accountId, this.path, {this.kind = MailKind.all});

  final String accountId;
  final String path;

  /// Ordner kennen nur „Alle“ und „Ungelesen“
  final MailKind kind;

  bool sameFolder(String a, String p) => accountId == a && path == p;

  @override
  bool operator ==(Object other) =>
      other is FolderSelection && other.accountId == accountId && other.path == path && other.kind == kind;

  @override
  int get hashCode => Object.hash(accountId, path, kind);
}

class SnoozedSelection extends MailboxSelection {
  const SnoozedSelection();

  @override
  bool operator ==(Object other) => other is SnoozedSelection;

  @override
  int get hashCode => 2;
}

class ScheduledSelection extends MailboxSelection {
  const ScheduledSelection();

  @override
  bool operator ==(Object other) => other is ScheduledSelection;

  @override
  int get hashCode => 4;
}

/// Sender Guard (Pro): wartende Mails aller Postfächer in einer Liste (wie im Webmailer)
class GuardSelection extends MailboxSelection {
  const GuardSelection();

  @override
  bool operator ==(Object other) => other is GuardSelection;

  @override
  int get hashCode => 5;
}

class AwaitingSelection extends MailboxSelection {
  const AwaitingSelection();

  @override
  bool operator ==(Object other) => other is AwaitingSelection;

  @override
  int get hashCode => 3;
}

/// Zentraler App-Zustand. Liest ausschließlich aus dem lokalen Cache und
/// lädt neu, sobald der Cache eine Änderung meldet.
class AppController extends ChangeNotifier {
  AppController(this.service, {required this.cloud, required this.data, this.birthdays, this.weekly, this.events}) {
    purchases = PurchaseService(cloud);
    // Freigegebene Profilbilder anderer Angaro-Nutzer: neu geladen → Absenderbilder neu zeichnen
    SharedAvatars.instance.baseUrl = cloud.api.baseUrl;
    // Freigegebene Profilbilder kommen einzeln an: gesammelt melden statt die ganze App je Bild neu aufzubauen
    _avatarSub = SharedAvatars.instance.changes.stream.listen((_) {
      _avatarTimer ??= Timer(const Duration(milliseconds: 600), () {
        _avatarTimer = null;
        notifyListeners();
      });
    });
    sender = ScheduledSender(service, data, claim: cloud.claimScheduled);
    SyncEngine.gate = _notWhileScrolling;
    _storeSub = service.store.changes.listen((c) {
      if (c.docs == 'contacts' || c.docs == 'settings') _scheduleBirthdays();
      if (c.docs == 'events' || c.docs == 'settings') scheduleEventReminders();
      if (c.docs == 'events' || c.docs == 'settings') _scheduleWidgetCalendar();
      if (c.docs == 'commitments') _scheduleCommitments();
      if (c.docs == 'contacts') _applyFocus();
      if (c.docs == 'contacts' || c.docs == 'settings') _scheduleGuardSync();
      if (c.docs != null || c.accountsChanged) _docsDirty = true;
      _scheduleReload(docs: false);
    });
    _cloudSub = cloud.changes.listen((_) {
      // Wieder angemeldet → Anmeldebildschirm nach „Alle Geräte abmelden“ aufheben
      if (sessionLost && cloud.isSignedIn) {
        store.kvSet(_kSessionLost, null);
        notifyListeners();
      }
      _scheduleReload();
    });
    _lostSub = cloud.sessionLost.listen((_) => unawaited(_onSessionLost()));
    // Zurück in der App → sofort abgleichen (merkt auch eine beendete Sitzung gleich)
    try {
      // Abgleich nach dem Zurückkommen übernimmt setForeground (gestaffelt) – hier nur die Safety-Bewertungen,
      // etwas später, damit die Oberfläche nach dem Aufwecken sofort reagiert
      _lifecycle = AppLifecycleListener(onResume: () {
        _safetyResumeTimer?.cancel();
        _safetyResumeTimer = Timer(const Duration(seconds: 4), () {
          if (isForeground) unawaited(_loadSafetyFlags());
        });
      });
    } catch (_) {} // ohne Flutter-Binding (Tests)
    _scheduledTimer = Timer.periodic(const Duration(seconds: 30), (_) => _sendDue());
    _cloudTimer = Timer.periodic(const Duration(minutes: 5), (_) => syncCloud());
    // Schutz-Statistik fast live: Tageszähler höchstens alle 2 Minuten melden (die Website zeigt sie gleich an)
    _protectTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (cloud.isSignedIn) unawaited(cloud.reportProtect().catchError((_) {}));
    });
    // Live-Abgleich: solange die App offen ist, alle 10 s nur den Stand prüfen (winzige Abfrage) – geändert → abgleichen.
    // Ergänzt den stillen Push, den Apple/Google teils erst nach 30–60 s zustellen.
    _liveTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!isForeground || isCloudSyncing || !cloud.isSignedIn) return;
      if (await cloud.hasRemoteChanges()) unawaited(syncCloud());
    });
    PushNotifications.instance.onSafetyChanged = safetyChangedRemotely;
    // Live-Abgleich: anderes Gerät hat Einstellungen geändert → sofort abgleichen (Design, Liste, Schrift …)
    PushNotifications.instance.onSyncRequested = () => unawaited(syncCloud());
    PushNotifications.instance.onMailPushed = (ref) {
      final inbox = store.folderByRole(ref.accountId, FolderRole.inbox);
      final r = inbox != null && inbox.path != ref.folderPath ? MessageRef(ref.accountId, inbox.path, ref.uid) : ref;
      unawaited(service.fetchOne(r).then((_) {}, onError: (_) {}));
    };
    _scheduleBirthdays();
    scheduleEventReminders(delay: const Duration(seconds: 8));
    scheduleWeeklyReport();
    // Angezeigte Fehler (Sync, Senden …) auch ins Diagnose-Protokoll für „Problem melden“
    errors.addListener(() {
      final e = errors.value;
      if (e != null) DiagLog.add('UI: $e');
    });
    _syncSub = service.syncState.listen((state) {
      _syncing = state.keys.toSet();
      notifyListeners();
    });
    FreshMail.start();
    _mailSub = service.newMail.listen(_onNewMail);
    _reload();
  }

  final MailService service;
  final CloudService cloud;
  final UserData data;
  final BirthdayReminders? birthdays;

  /// Erinnerungen an Termine (Kalender)
  final EventReminders? events;
  final WeeklyReport? weekly;
  late final PurchaseService purchases;
  late final ScheduledSender sender;
  MailStore get store => service.store;

  /// App-Sperre (PIN / Face ID), aus bis zum Einschalten
  late final AppLock lock = AppLock(store);

  Entitlements get entitlements => cloud.entitlements;
  bool has(Extension e) => entitlements.has(e);
  bool get canAddAccount {
    final limit = entitlements.accountLimit;
    return limit == null || accounts.length < limit;
  }

  /// Ab wann eine unbeantwortete Frage als "wartet" gilt.
  static const awaitingAfter = Duration(days: 2);

  late final StreamSubscription<StoreChange> _storeSub;
  late final StreamSubscription<Map<String, bool>> _syncSub;
  late final StreamSubscription<SyncReport> _mailSub;
  late final StreamSubscription<void> _cloudSub;
  late final StreamSubscription<void> _lostSub;
  late final StreamSubscription<void> _avatarSub;
  AppLifecycleListener? _lifecycle;
  Timer? _liveTimer;
  Timer? _safetyResumeTimer;
  Timer? _resumeTimer;
  DateTime? _backgroundSince;
  Future<void>? _cloudSyncRun;
  Timer? _reloadTimer;
  Timer? _wakeTimer;
  Timer? _birthdayTimer;
  late final Timer _scheduledTimer;
  late final Timer _cloudTimer;
  late final Timer _protectTimer;

  // ── Safety Check: Bewertungen des Angaro-Teams (ganze Liste, damit keine Absender abgefragt werden) ──
  Map<String, String>? _safetyFlags;
  DateTime? _safetyLoaded;

  /// Warnwörter des Angaro-Teams (Admin): im Betreff → mindestens gelb
  List<String> _lureWords = const [];

  /// Offene Meldungen: von mindestens 3 Nutzern (Adressen/Domains) und von mir selbst (Adressen)
  Set<String> _reported = const {};
  final Set<String> _myReports = {};
  bool _safetyLoading = false;

  /// Stand der Liste (rev): jede Minute nachfragen, neu laden nur bei einer Änderung –
  /// eine Bewertung im Admin wirkt so in spätestens einer Minute in der App
  String? _safetyRev;
  Timer? _safetyTimer;

  /// Stiller Push vom Push-Dienst: Bewertung im Admin geändert → sofort neu laden
  void safetyChangedRemotely() {
    _safetyLoaded = null;
    unawaited(_loadSafetyFlags());
  }

  Future<void> _loadSafetyFlags() async {
    if (_safetyLoading || !isPro || !cloud.isSignedIn) return;
    await _notWhileScrolling();
    if (_safetyLoaded != null && DateTime.now().difference(_safetyLoaded!) < const Duration(minutes: 1)) return;
    _safetyTimer ??= Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_loadSafetyFlags()));
    _safetyLoading = true;
    try {
      final r = await cloud.api.get('/v1/safety/flags${_safetyRev == null ? '' : '?rev=${Uri.encodeQueryComponent(_safetyRev!)}'}');
      if (r['same'] == true && _safetyFlags != null) {
        _safetyLoaded = DateTime.now();
        return;
      }
      _safetyRev = r['rev'] as String?;
      // Bewertungen/Regeln im Admin geändert: Markierungen in der Liste neu berechnen,
      // Ergebnisse geöffneter Mails gelten nicht mehr (sie berücksichtigten die alte Bewertung)
      _safetyGen++;
      _openedClear();
      final map = <String, String>{};
      for (final f in (r['flags'] as List? ?? const [])) {
        // doppelt: der erste Eintrag gilt (Bewertung des Teams steht vor den KI-Funden)
        if (f is Map && f['key'] is String && f['status'] is String) map.putIfAbsent((f['key'] as String).trim().toLowerCase(), () => f['status'] as String);
      }
      _safetyFlags = map;
      _lureWords = [for (final w in (r['lureWords'] as List? ?? const [])) if (w is String) w];
      // Regeln aus dem Admin (abgeschaltete Regeln, Listen, eigene Regeln) gelten sofort für die Prüfung
      TrustInfo.setOverlay((r['rules'] as Map?)?.cast<String, Object?>());
      _reported = {for (final w in (r['reported'] as List? ?? const [])) if (w is String) w};
      _myReports
        ..clear()
        ..addAll([for (final w in (r['myReports'] as List? ?? const [])) if (w is String) w]);
      _safetyLoaded = DateTime.now();
      notifyListeners();
    } catch (_) {
      // offline – später erneut
    } finally {
      _safetyLoading = false;
    }
  }

  /// Sperrliste: welche Hosts einer Mail (Links, Absender-Domain) sind bekannte Phishing-Seiten?
  /// [urls]: Links für Google Web Risk (nur Hash-Präfixe verlassen das Gerät)
  Future<Set<String>> safetyBlocked(Iterable<String> hosts, [Iterable<String> urls = const []]) async {
    if (!isPro || !cloud.isSignedIn) return {};
    return SafetyLookup.blockedHosts(cloud.api, hosts, urls);
  }

  /// Anzeigename wie ein Kontakt, aber fremde Adresse (CEO-Fraud) → Name des Kontakts
  String? safetyImpostor(Address from) => TrustInfo.impostorOf(from.name, from.email, [
        for (final ct in data.contacts())
          if (ct.emails.isNotEmpty) (name: '${ct.firstName} ${ct.lastName}'.trim(), emails: ct.emails),
      ]);

  /// Früher gemerkte Bankverbindungen dieses Absenders (abgeglichen wie im Webmailer)
  List<String> safetyIbans(String addr) =>
      ((store.doc('safety_ibans', SafetyLookup.ibanDocId(addr))?['ibans'] as List?) ?? const []).cast<String>();

  void safetyRememberIbans(String addr, List<String> ibans) {
    final a = addr.trim().toLowerCase();
    store.putDoc('safety_ibans', SafetyLookup.ibanDocId(a), {'addr': a, 'ibans': ibans.length > 10 ? ibans.sublist(ibans.length - 10) : ibans});
    notifyListeners();
  }

  /// 'many' (mindestens 3 Nutzer), 'me' (selbst gemeldet) oder null – bis das Angaro-Team entscheidet
  String? safetyReported(String? address) {
    if (address == null) return null;
    final a = address.trim().toLowerCase();
    final domain = a.contains('@') ? a.split('@')[1] : '';
    final parts = domain.split('.');
    if (_reported.contains(a) || _reported.contains(domain) || (parts.length > 2 && _reported.contains(parts.sublist(parts.length - 2).join('.')))) return 'many';
    return _myReports.contains(a) ? 'me' : null;
  }

  final Map<String, String?> _brands = {};

  /// Marke bestätigt (BIMI-Logo mit Zertifikat): Name der Organisation oder null – je Domain zwischengespeichert
  Future<String?> safetyBrand(String domain) async {
    final d = domain.trim().toLowerCase();
    if (_brands.containsKey(d)) return _brands[d];
    try {
      final r = await cloud.api.bimi(d);
      _brands[d] = r['verified'] == true ? (r['org'] as String? ?? d) : null;
    } catch (_) {
      return null; // offline – später erneut
    }
    return _brands[d];
  }

  String? safetyBrandCached(String domain) => _brands[domain.trim().toLowerCase()];

  /// Erstes Warnwort im Betreff – oder null
  String? safetyLureWord(String? subject) {
    unawaited(_loadSafetyFlags());
    return TrustInfo.lureWordIn(subject, _lureWords);
  }

  /// 'green' | 'yellow' | 'red' | null – Adresse, dann Domain, dann Basis-Domain
  String? safetyFlagFor(String? address) {
    unawaited(_loadSafetyFlags());
    final map = _safetyFlags;
    if (map == null || address == null) return null;
    final a = address.trim().toLowerCase();
    final domain = a.contains('@') ? a.split('@')[1] : '';
    final parts = domain.split('.');
    final hits = [map[a], map[domain], parts.length > 2 ? map[parts.sublist(parts.length - 2).join('.')] : null];
    // Rot gilt immer, egal ob für Adresse oder Domain – sonst die genaueste Bewertung
    if (hits.contains('red')) return 'red';
    return hits.firstWhere((x) => x != null, orElse: () => null);
  }

  /// „Verdächtig melden“ – nur Absender, Anzeigename, Betreff und Prüfergebnisse
  /// [wrong]: Begründung des Nutzers – meldet eine gelbe/rote Einstufung als falsch
  Future<void> reportSafety({required String from, String? fromName, String? subject, required String verdict, required List<String> reasons, String? wrong}) async {
    await cloud.api.post('/v1/safety/report', {
      'from': from,
      'fromName': fromName ?? '',
      'subject': subject ?? '',
      'verdict': verdict,
      'reasons': reasons,
      if (wrong != null) ...{'kind': 'wrong', 'note': wrong},
    });
    if (wrong == null) {
      final addr = from.trim().toLowerCase();
      _myReports.add(addr);
      // Gemeldet: Markierung in der Liste für diesen Absender sofort neu bewerten
      _safetyGen++;
      _openedClear(sender: addr);
      notifyListeners();
    }
  }

  // ── Safety Check in der Liste: Ersteinschätzung aus Absender und Kopfzeile, nach dem Öffnen das volle Ergebnis ──
  int _safetyGen = 0;
  final Map<String, (int, TrustVerdict)> _quickVerdicts = {};
  Map<String, (TrustVerdict, String)>? _opened;

  static String _trustKey(MessageRef r) => '${r.accountId}|${r.folderPath}|${r.uid}';

  Map<String, (TrustVerdict, String)> get _openedMap {
    if (_opened != null) return _opened!;
    final map = <String, (TrustVerdict, String)>{};
    try {
      final j = jsonDecode(store.kvGet('trust.opened') ?? '{}') as Map<String, dynamic>;
      j.forEach((k, v) {
        if (v is List && v.length == 2 && v[0] is int && (v[0] as int) < TrustVerdict.values.length) map[k] = (TrustVerdict.values[v[0] as int], '${v[1]}');
      });
    } catch (_) {}
    return _opened = map;
  }

  void _openedSave() {
    final map = _openedMap;
    // nur die letzten 800 Mails merken
    while (map.length > 800) {
      map.remove(map.keys.first);
    }
    store.kvSet('trust.opened', jsonEncode({for (final e in map.entries) e.key: [e.value.$1.index, e.value.$2]}));
  }

  void _openedClear({String? sender}) {
    final map = _openedMap;
    if (map.isEmpty) return;
    if (sender == null) {
      map.clear();
    } else {
      map.removeWhere((_, v) => v.$2 == sender);
    }
    _openedSave();
  }

  /// Volles Ergebnis des Safety Checks einer geöffneten Mail – die Markierung in der Liste übernimmt es
  void noteOpenedVerdict(MessageSummary m, TrustVerdict v) {
    if (!isPro) return;
    final key = _trustKey(m.ref);
    final map = _openedMap;
    if (map[key]?.$1 == v) return;
    map.remove(key);
    map[key] = (v, m.from.email.trim().toLowerCase());
    _openedSave();
    notifyListeners();
  }

  /// Markierung am Absenderbild in der Liste: nur gelb (warn) oder rot (danger), sonst null.
  /// Ersteinschätzung – die volle Prüfung läuft beim Öffnen und ersetzt sie dann.
  /// Rolle eines Ordners aus der Ordnerliste im Speicher (statt einer Datenbankabfrage je Zeile)
  FolderRole? folderRoleOf(String accountId, String path) {
    for (final f in folders[accountId] ?? const <Folder>[]) {
      if (f.path == path) return f.role;
    }
    return null;
  }

  TrustVerdict? listVerdict(MessageSummary m) {
    final key = _trustKey(m.ref);
    final v = _openedMap[key]?.$1 ?? _quickVerdict(m, key);
    if (v != TrustVerdict.warn && v != TrustVerdict.danger) return null;
    // Free: nur der Vorab-Check – gelbes „!“ für auffällig und gefährlich gleich (Pro stuft genauer ein)
    return isPro ? v : TrustVerdict.warn;
  }

  TrustVerdict _quickVerdict(MessageSummary m, String key) {
    final hit = _quickVerdicts[key];
    if (hit != null && hit.$1 == _safetyGen) return hit.$2;
    final from = m.from;
    final domain = from.email.contains('@') ? from.email.split('@')[1] : '';
    final t = TrustInfo.quick(
      from: from.email,
      fromName: from.name,
      subject: m.subject,
      authResults: m.authResults,
      receivedSpf: m.receivedSpf,
      replyTo: m.replyToEmail,
      inReplyTo: m.inReplyTo,
      references: m.references,
    ).withExtras(
      // Bewertungen und Ausnahmen aus dem Admin (Adresse, Domain) gelten auch hier
      flag: safetyFlagFor(from.email),
      impostor: safetyImpostor(from),
      lureWord: TrustInfo.lureWordIn(m.subject, _lureWords),
      reported: safetyReported(from.email),
      brand: domain.isEmpty ? null : safetyBrandCached(domain),
      spamFolder: folderRoleOf(m.ref.accountId, m.ref.folderPath) == FolderRole.junk,
    );
    final v = t.verdict;
    if (_quickVerdicts.length > 4000) _quickVerdicts.clear();
    _quickVerdicts[key] = (_safetyGen, v);
    // Schutz-Statistik „Mails geprüft“: neue Mails zählen, sobald der Safety Check sie in der Liste bewertet hat
    if (ProtectStats.recent(m.date)) ProtectStats(cloud.store).countChecked('${m.ref.accountId}/${m.ref.folderPath}/${m.ref.uid}');
    return v;
  }

  List<Contact> contacts = const [];

  /// Kontaktbilder je Adresse (klein geschrieben) – Vorrang vor Firmenlogos
  Map<String, Uint8List>? _photos;
  // Dekodierte Bilder bleiben über Aktualisierungen gleich (gleiche Bytes → Bild-Cache greift, kein Flackern)
  final _photoBytes = <String, Uint8List>{};
  Uint8List? contactPhoto(String email) {
    final map = _photos ??= () {
      final out = <String, Uint8List>{};
      final used = <String>{};
      for (final c in contacts) {
        final p = c.photo;
        if (p == null) continue;
        final bytes = _photoBytes[p] ??= Contact.photoBytes(p) ?? Uint8List(0);
        if (bytes.isEmpty) continue;
        used.add(p);
        for (final e in c.emails) {
          out[e.trim().toLowerCase()] = bytes;
        }
      }
      _photoBytes.removeWhere((k, _) => !used.contains(k));
      return out;
    }();
    return map[email.trim().toLowerCase()];
  }
  List<UpcomingBirthday> upcomingBirthdays = const [];
  List<MailTemplate> templates = const [];
  List<ScheduledMail> scheduled = const [];
  AppearanceSettings appearance = const AppearanceSettings();

  /// Konten mit „E-Mail nutzen“ (Seitenleiste, Posteingang, Absender …)
  List<Account> accounts = const [];

  /// Alle Konten, auch nur für Kalender und Kontakte (Kalender, Kontakte, Kontoeinstellungen)
  List<Account> allAccounts = const [];
  Map<String, List<Folder>> folders = const {};
  MailboxSelection selection = const InboxSelection();
  Timer? _avatarTimer;
  List<MessageSummary> messages = const [];
  List<AwaitingReply> awaiting = const [];
  Map<MailCategory, int> categoryUnread = const {};

  /// Ungelesene je Pille (Bestellungen, Newsletter, Rechnungen) im gezeigten Posteingang
  Map<MailKind, int> kindUnread = const {};

  /// Ungelesene in allen Posteingängen
  int unifiedUnread = 0;
  int snoozedCount = 0;
  MessageRef? openMessage;
  int _pageSize = 100;

  /// Alles geladen (lokal und am Server nichts Älteres mehr): beim Scrollen ans Ende nicht ständig
  /// neu laden – das hat die Liste alle paar hundert Millisekunden neu aufgebaut und ruckeln lassen
  bool _endReached = false;
  bool loadingMore = false;
  bool isForeground = true;
  Set<String> _syncing = {};

  /// Meldungen für die UI (Snackbar). Wird nach Anzeige geleert.
  final errors = ValueNotifier<String?>(null);

  bool get isSyncing => _syncing.isNotEmpty;
  bool get hasAccounts => allAccounts.isNotEmpty;

  Account? account(String id) {
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Auch Konten ohne „E-Mail nutzen“ (Kontoeinstellungen)
  Account? anyAccount(String id) {
    for (final a in allAccounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// „E-Mail nutzen“ ein/aus (aus: nur Kalender und Kontakte), gilt auf allen Geräten und im Webmailer
  Future<void> setMailUse(Account a, bool use) async {
    await service.setMailUse(a, use);
    selection = const InboxSelection();
    _reload();
  }

  Folder? get currentFolder => switch (selection) {
        FolderSelection(:final accountId, :final path) => store.folder(accountId, path),
        InboxSelection(:final accountId?) => store.folderByRole(accountId, FolderRole.inbox),
        _ => null,
      };

  String get title => switch (selection) {
        InboxSelection(accountId: null) => tr('Alle Posteingänge'),
        InboxSelection() => tr('Posteingang'),
        FolderSelection() => currentFolder?.label ?? '',
        SnoozedSelection() => tr('Später'),
        ScheduledSelection() => tr('Geplant'),
        AwaitingSelection() => tr('Wartet auf Antwort'),
        GuardSelection() => 'Sender Guard',
      };

  /// Unter dem Titel: „1.234 Mails · 12 ungelesen“ (Stand am Server; null, wenn unbekannt)
  String? get countLine {
    final fs = switch (selection) {
      InboxSelection(:final accountId?) => [store.folderByRole(accountId, FolderRole.inbox)],
      InboxSelection() => [for (final a in accounts) store.folderByRole(a.id, FolderRole.inbox)],
      FolderSelection(:final accountId, :final path) => [store.folder(accountId, path)],
      GuardSelection() => _guardFolders.map((x) => x.$2).toList(),
      _ => const <Folder?>[],
    }.whereType<Folder>().toList();
    final total = fs.fold<int>(0, (n, f) => n + f.totalCount);
    if (total <= 0) return null;
    final unread = fs.fold<int>(0, (n, f) => n + f.unreadCount);
    final line = tr('{n} Mails', {'n': groupDigits(total)});
    return unread > 0 ? '$line · ${tr('{n} ungelesen', {'n': groupDigits(unread)})}' : line;
  }

  /// Kontext unter dem großen Titel (z. B. das Konto).
  String? get subtitle => switch (selection) {
        InboxSelection(:final accountId?) => account(accountId)?.email,
        InboxSelection() => null,
        FolderSelection(:final accountId) => account(accountId)?.email,
        SnoozedSelection() => tr('Kommt zur gewählten Zeit zurück'),
        ScheduledSelection() => tr('Wird zur gewählten Zeit gesendet'),
        AwaitingSelection() => tr('Deine Fragen ohne Antwort'),
        GuardSelection() => tr('Mails unbekannter Absender, bis du sie durchlässt'),
      };

  // --------------------------------------------------------------- Laden

  /// Eigene Reihenfolge der Konten (Einstellung „account_order“, gleich im Webmailer); neue alphabetisch dahinter
  List<Account> _ordered(List<Account> list) {
    final raw = (store.doc('settings', 'account_order') ?? const {})['order'];
    final order = raw is List ? raw.map((e) => '$e'.toLowerCase()).toList() : const <String>[];
    int pos(Account a) {
      final i = order.indexOf(a.email.toLowerCase());
      return i < 0 ? 1 << 30 : i;
    }
    return [...list]..sort((a, b) {
        final c = pos(a).compareTo(pos(b));
        return c != 0 ? c : a.email.toLowerCase().compareTo(b.email.toLowerCase());
      });
  }

  /// Konten neu anordnen (Einstellungen → Konten)
  void setAccountOrder(List<Account> list) {
    store.putDoc('settings', 'account_order', {'order': [for (final a in list) a.email.toLowerCase()]});
    _reload();
  }

  Timer? _widgetCalTimer;
  void _scheduleWidgetCalendar() {
    _widgetCalTimer?.cancel();
    _widgetCalTimer = Timer(const Duration(seconds: 3), () {
      // nach Profilwechsel/Abmelden ist die Datenbank zu („This database has already been closed“)
      if (_disposed || store.isClosed) return;
      unawaited(HomeWidgets.calendarChanged(this, force: true).catchError((Object e) {
        if (!store.isClosed) throw e;
      }));
    });
  }

  /// Design speichern (dieses Gerät oder alle – je nach Einstellung) und sofort anwenden
  void setDesign(AppearanceSettings a) {
    data.setAppearance(a);
    _scheduleReload();
  }

  void setDesignScope({bool? colorsLocal, bool? fontLocal}) {
    data.setDesignScope(colorsLocal: colorsLocal, fontLocal: fontLocal);
    _scheduleReload();
  }

  /// Wartet, bis die Liste nicht mehr gescrollt wird (gibt der Oberfläche in jedem Fall kurz Luft)
  static Future<void> _notWhileScrolling() async {
    await Future<void>.delayed(Duration.zero);
    while (listScrolling.value) {
      final c = Completer<void>();
      void l() {
        if (!listScrolling.value && !c.isCompleted) c.complete();
      }
      listScrolling.addListener(l);
      await c.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      listScrolling.removeListener(l);
    }
  }

  void _scheduleReload({bool docs = true}) {
    if (_disposed) return;
    if (docs) _docsDirty = true;
    _reloadTimer?.cancel();
    // Mitten im Scrollen nicht neu laden (dauert je nach Postfach einige zig Millisekunden und baut die
    // Liste neu auf) – erst, wenn die Liste steht
    if (listScrolling.value) {
      if (!_reloadAfterScroll) {
        _reloadAfterScroll = true;
        listScrolling.addListener(_afterScroll);
      }
      return;
    }
    _reloadTimer = Timer(const Duration(milliseconds: 60), () => _reload(docs: false));
  }

  bool _reloadAfterScroll = false;
  void _afterScroll() {
    if (listScrolling.value) return;
    listScrolling.removeListener(_afterScroll);
    _reloadAfterScroll = false;
    _scheduleReload(docs: false);
  }

  /// Nächstes Neuladen auch Kontakte, Vorlagen, Aussehen … (sonst nur Mails und Zähler)
  bool _docsDirty = true;

  void _reload({bool docs = true}) {
    if (_disposed) return;
    final had = messages.length;
    final full = docs || _docsDirty;
    _docsDirty = false;
    _reloadInner(docs: full);
    final check = _endCheck;
    if (check != null) {
      _endCheck = null;
      if (messages.length <= check) _endReached = true;
    } else if (messages.length != had) {
      _endReached = false; // neue Mails – am Ende darf wieder nachgeladen werden
    }
  }

  void _reloadInner({bool docs = true}) {
    allAccounts = _ordered(store.accounts());
    accounts = [for (final a in allAccounts) if (!a.mailOff) a];
    // Quarantäne-Ordner nur mit Pro zeigen
    folders = {for (final a in accounts) a.id: [for (final f in store.folders(a.id)) if (isPro || (!f.isQuarantine && !f.isSenderGuard)) f]};
    final sel = selection;
    if ((sel is FolderSelection && account(sel.accountId) == null) ||
        (sel is InboxSelection && sel.accountId != null && account(sel.accountId!) == null)) {
      selection = const InboxSelection();
    }
    final inboxAccount = switch (selection) {
      InboxSelection(:final accountId) => accountId,
      _ => null,
    };
    categoryUnread = store.categoryUnread(accountId: inboxAccount);
    unifiedUnread = store.categoryUnread().values.fold(0, (a, b) => a + b);
    AppBadge.set(unifiedUnread, store.unreadInboxKeys());
    unawaited(AppIcon.apply(appIcon));
    HomeWidgets.mailChanged(this);
    // Pillen: aus den neuesten Nachrichten des gezeigten Posteingangs zählen
    final recent = inboxAccount != null ? _inboxOf(inboxAccount, limit: 400) : store.unifiedInbox(limit: 400);
    // nur die ungelesenen prüfen (je Mail einmal) – vorher liefen 4 große Suchmuster über alle 400
    final counts = {MailKind.unread: 0, MailKind.orders: 0, MailKind.newsletter: 0, MailKind.invoices: 0};
    for (final m in recent) {
      if (m.isSeen) continue;
      counts[MailKind.unread] = counts[MailKind.unread]! + 1;
      final k = kindOf(m.subject, m.category);
      if (k != null) counts[k] = counts[k]! + 1;
    }
    kindUnread = counts;
    // „Wartet auf Antwort“ gehört seit 29.12. zu Pro (wie Webmailer loadAwaiting)
    awaiting = entitlements.pro ? service.awaitingReplies(minAge: awaitingAfter) : const <AwaitingReply>[];
    final snoozed = store.snoozed();
    snoozedCount = snoozed.length;
    if (docs) {
      final nextContacts = data.contacts();
      if (!identical(nextContacts, contacts)) _photos = null;
      contacts = nextContacts;
      upcomingBirthdays = Birthdays.upcoming(contacts, days: 14);
      templates = data.templates();
      scheduled = data.scheduled();
      final look = data.appearance().effective(entitlements);
      // Widgets übernehmen Farben und Schrift: Kalender-Widgets neu schreiben (Mail-Widget folgt unten von selbst)
      if (jsonEncode(look.toJson()) != jsonEncode(appearance.toJson())) _scheduleWidgetCalendar();
      appearance = look;
      pins = [for (final (id, d) in store.docs(pinsCollection)) Pin.fromDoc(id, d)].whereType<Pin>().toList();
      _pinnedKeys = {for (final p in pins) p.key};
    }
    // Posteingang „Alle“: die schon geladenen neuesten 400 wiederverwenden statt erneut abzufragen
    List<MessageSummary> inboxList(int limit, List<MessageSummary> Function() query) =>
        limit <= recent.length || recent.length < 400 ? recent.take(limit).toList() : query();
    messages = switch (selection) {
      InboxSelection(:final accountId?, :final kind) =>
        _withPins(_filter(kind == MailKind.all ? inboxList(_kindLimit(kind), () => _inboxOf(accountId, limit: _kindLimit(kind))) : _inboxOf(accountId, limit: _kindLimit(kind), flagged: kind == MailKind.flagged), kind), kind, accountId),
      InboxSelection(:final kind) => _withPins(_filter(kind == MailKind.all ? inboxList(_kindLimit(kind), () => store.unifiedInbox(limit: _kindLimit(kind))) : store.unifiedInbox(limit: _kindLimit(kind), flagged: kind == MailKind.flagged), kind), kind, null),
      FolderSelection(:final accountId, :final path, :final kind) =>
        _filter(store.messages(accountId, path, limit: _kindLimit(kind), flagged: kind == MailKind.flagged), kind),
      SnoozedSelection() => snoozed,
      ScheduledSelection() => const [],
      AwaitingSelection() => [for (final a in awaiting) a.message],
      GuardSelection() => ([
          for (final (a, f) in _guardFolders) ...store.messages(a, f.path, limit: _pageSize),
        ]..sort((x, y) => y.date.compareTo(x.date))),
    };
    final open = openMessage;
    if (open != null && store.message(open) == null) openMessage = null;
    _scheduleWake();
    notifyListeners();
  }

  List<MessageSummary> _inboxOf(String accountId, {int? limit, bool flagged = false}) {
    final inbox = store.folderByRole(accountId, FolderRole.inbox);
    if (inbox == null) return const [];
    return store.messages(accountId, inbox.path, limit: limit ?? _pageSize, flagged: flagged);
  }

  // ---------------------------------------------------------------- Angepinnt

  /// Angepinnte Mails (abgeglichen mit dem Webmailer)
  List<Pin> pins = const [];
  Set<String> _pinnedKeys = const {};

  bool isPinned(MessageSummary m) {
    final id = m.messageId, email = account(m.accountId)?.email;
    return id != null && email != null && _pinnedKeys.contains(pinKey(email, id));
  }

  /// Anpinnen geht nur im Posteingang (dort stehen angepinnte Mails ganz oben).
  bool canPin(MessageSummary m) =>
      m.messageId != null && store.folderRole(m.accountId, m.folderPath) == FolderRole.inbox;

  void togglePin(MessageSummary m) {
    final id = m.messageId, email = account(m.accountId)?.email;
    if (id == null || email == null) return;
    final key = pinKey(email, id);
    final old = pins.where((p) => p.key == key).toList();
    if (old.isNotEmpty) {
      for (final p in old) {
        store.deleteDoc(pinsCollection, p.id);
      }
    } else {
      final p = Pin.of(email, m);
      store.putDoc(pinsCollection, p.id, p.toDoc());
    }
  }

  /// „Alle“ im Posteingang: angepinnte Mails zuerst (zuletzt angepinnt oben).
  List<MessageSummary> _withPins(List<MessageSummary> list, MailKind kind, String? accountId) {
    if (kind != MailKind.all || pins.isEmpty) return list;
    final top = <MessageSummary>[];
    final sorted = [...pins]..sort((a, b) => b.pinnedAt.compareTo(a.pinnedAt));
    for (final p in sorted) {
      final acc = store.accountByEmail(p.account);
      if (acc == null || (accountId != null && acc.id != accountId)) continue;
      final inbox = store.folderByRole(acc.id, FolderRole.inbox);
      if (inbox == null) continue;
      final m = store.messageByMessageId(acc.id, inbox.path, p.messageId);
      if (m != null && !top.any((x) => x.ref == m.ref)) top.add(m);
    }
    if (top.isEmpty) return list;
    final refs = {for (final m in top) m.ref};
    return [...top, ...list.where((m) => !refs.contains(m.ref))];
  }

  /// Gefilterte Pillen brauchen mehr Nachrichten, um eine Seite zu füllen.
  int _kindLimit(MailKind k) => k == MailKind.all ? _pageSize : _pageSize * 5;

  // Ungelesen: die gerade geöffnete Mail bleibt stehen, bis man weitergeht
  List<MessageSummary> _filter(List<MessageSummary> list, MailKind k) => k == MailKind.all
      ? list
      : list.where((m) => k.matches(m) || (k == MailKind.unread && m.ref == openMessage)).take(_pageSize).toList();

  /// Weckt verschobene Mails pünktlich, solange die App läuft.
  void _scheduleWake() {
    _wakeTimer?.cancel();
    final next = store.nextSnoozeWake();
    if (next == null) return;
    final delay = next.difference(DateTime.now());
    _wakeTimer = Timer(delay.isNegative ? Duration.zero : delay + const Duration(seconds: 1),
        () => service.wakeSnoozes());
  }

  void select(MailboxSelection s) {
    final wasOtherPage = page != 'mail';
    page = 'mail';
    // Ein Posteingang aus der Ordnerliste → als Bereichs-Ansicht öffnen.
    if (s is FolderSelection && store.folder(s.accountId, s.path)?.role == FolderRole.inbox) {
      s = InboxSelection(accountId: s.accountId);
    }
    // Entwürfe sind nie ungelesen → dort immer „Alle“
    if (s is FolderSelection && s.kind != MailKind.all && isDraftsFolder(s.accountId, s.path)) {
      s = FolderSelection(s.accountId, s.path);
    }
    if (s == selection) {
      // Gleicher Ordner wie zuvor, aber aus Kalender/Zusagen/Kontakten zurück → trotzdem neu zeichnen
      // (sonst blieb die Ansicht beim Tippen auf „Mail“ stehen, z. B. am iPad)
      if (wasOtherPage) notifyListeners();
      return;
    }
    selection = s;
    openMessage = null;
    picked.clear();
    _pageSize = 100;
    _endReached = false;
    _reload();
    if (s is InboxSelection || s is FolderSelection || s is GuardSelection) unawaited(refresh(silent: true));
  }

  /// Entwürfe-Ordner: keine Auswahl „Alle/Ungelesen“, die Liste zeigt immer alle
  bool isDraftsFolder(String accountId, String path) => store.folder(accountId, path)?.role == FolderRole.drafts;

  void selectKind(MailKind k) {
    final sel = selection;
    select(switch (sel) {
      InboxSelection() => sel.withKind(k),
      FolderSelection(:final accountId, :final path) => FolderSelection(accountId, path, kind: k),
      _ => InboxSelection(kind: k),
    });
  }

  /// Synchronisiert, was gerade angezeigt wird.
  Future<void> refresh({bool silent = false}) async {
    await _notWhileScrolling();
    try {
      switch (selection) {
        case FolderSelection(:final accountId, :final path):
          await service.syncFolder(accountId, path);
        case InboxSelection(:final accountId?):
          await service.sync(accountId);
        case GuardSelection():
          await Future.wait([for (final (a, f) in _guardFolders) service.syncFolder(a, f.path)]);
        default:
          final reports = await service.syncAll();
          unawaited(HomeWidgets.calendarChanged(this));
          final failed = reports.where((r) => r.hasErrors).toList();
          for (final r in failed) {
            for (final e in r.errors.take(3)) {
              DiagLog.add('Sync: $e');
            }
          }
          if (failed.isNotEmpty && !silent) errors.value = friendlyError(failed.first.errors.first);
      }
    } catch (e) {
      if (!silent) errors.value = friendlyError(e);
    }
  }

  /// Nächste Seite: erst aus dem Cache, dann ältere vom Server.
  Future<void> loadMore() async {
    final sel = selection;
    if (loadingMore || _endReached || sel is SnoozedSelection || sel is AwaitingSelection || sel is ScheduledSelection) return;
    // Ohne sofortiges notifyListeners: das baute mitten im Scrollen die ganze Liste neu auf
    loadingMore = true;
    final before = messages.length;
    var grew = false;
    try {
      // Seite nur vergrößern, wenn sie voll ist – sonst liegt lokal ohnehin nichts mehr
      if (before >= _pageSize) {
        _pageSize += 100;
        grew = true;
      }
      if (!grew) {
        var got = 0;
        final targets = switch (sel) {
          FolderSelection(:final accountId, :final path) => [(accountId, path)],
          GuardSelection() => [for (final (a, f) in _guardFolders) (a, f.path)],
          InboxSelection(:final accountId) => [
              for (final a in accounts)
                if (accountId == null || a.id == accountId)
                  if (store.folderByRole(a.id, FolderRole.inbox) case final inbox?) (a.id, inbox.path),
            ],
          _ => <(String, String)>[],
        };
        // alle Konten gleichzeitig (statt nacheinander)
        final counts = await Future.wait([for (final (id, path) in targets) service.loadOlder(id, path)]);
        got = counts.fold(0, (a, b) => a + b);
        if (got == 0) _endReached = true;
      }
    } catch (e) {
      errors.value = friendlyError(e);
    } finally {
      loadingMore = false;
      // Neu laden über die Warteschlange: beim Scrollen erst danach
      _scheduleReload();
      // Kam nach dem Neuladen nichts dazu, gilt das Ende als erreicht (bis neue Mails eintreffen)
      _endCheck = before;
    }
  }

  /// Anzahl vor dem letzten Nachladen – bleibt die Liste danach gleich lang, ist das Ende erreicht
  int? _endCheck;

  // ------------------------------------------------------------ Aktionen

  final _notificationOpens = StreamController<MessageRef>.broadcast();

  /// Angetippte Benachrichtigung: die Oberfläche öffnet diese Mail (am Handy als eigene Seite)
  Stream<MessageRef> get notificationOpens => _notificationOpens.stream;

  /// Beim Kaltstart kommt der Tipp, bevor die Oberfläche steht – sie holt ihn hier ab
  MessageRef? pendingNotificationOpen;

  /// Widget „Neuer Termin“: der Kalender öffnet gleich den Editor
  bool pendingNewEvent = false;

  /// „Im Kalender eintragen“ aus einer Mail: Termin-Entwurf (CalEvent), den der Kalender gleich im Editor öffnet
  Object? pendingEventDraft;

  /// Über eine Benachrichtigung geöffnet: Posteingang zeigen, die Mail notfalls erst abholen
  /// (sie kann neuer sein als der letzte Abgleich) und dann genau diese Mail öffnen.
  Future<void> openFromNotification(MessageRef ref) async {
    final inbox = store.folderByRole(ref.accountId, FolderRole.inbox);
    final r = inbox != null && ref.folderPath.toUpperCase() == 'INBOX' && inbox.path != ref.folderPath
        ? MessageRef(ref.accountId, inbox.path, ref.uid)
        : ref;
    final sel = selection;
    final shows = sel is InboxSelection && sel.kind == MailKind.all && (sel.accountId == null || sel.accountId == ref.accountId);
    if (!shows) {
      select(const InboxSelection());
    } else if (page != 'mail') {
      setPage('mail');
    }
    if (store.message(r) == null || store.rawBody(r) == null) {
      // nur diese eine Mail holen (Kopf + Inhalt in einem Abruf) – der ganze Ordner gleicht danach im Hintergrund ab
      var found = false;
      // beim Kaltstart steht die Verbindung oft noch nicht – bis zu 30 s erneut versuchen
      for (var i = 0; i < 6 && !found; i++) {
        try {
          found = await service.fetchOne(r);
          if (!found) break; // nicht mehr auf dem Server
        } catch (_) {
          await Future<void>.delayed(Duration(seconds: i < 2 ? 1 : 5));
        }
      }
      unawaited(service.syncFolder(r.accountId, r.folderPath).catchError((_) {}));
      if (store.message(r) == null) return; // z. B. schon gelöscht: Posteingang bleibt offen
    }
    open(r);
    pendingNotificationOpen = r;
    _notificationOpens.add(r);
  }

  void open(MessageRef? ref) {
    openMessage = ref;
    notifyListeners();
    if (ref != null) {
      final m = store.message(ref);
      if (m != null && !m.isSeen) _guard(service.setSeen(ref, true));
    }
  }

  // ------------------------------------------------ Tresor (Pro, wie im Webmailer)
  // Mails Ende-zu-Ende verschlüsselt als Dokument „vault“, PIN-Prüfwert in settings/vault.

  VaultPin? get vaultPin => VaultPin.fromJson(settingsDoc('vault'));

  void setVaultPin(String pin) => setSettingsDoc('vault', VaultPin.create(pin).toJson());

  /// Inhalt des Tresors, neueste zuerst
  List<(String, Map<String, Object?>)> get vaultItems {
    final list = [for (final (k, d) in store.docs('vault')) (k, d)];
    list.sort((a, b) => ((b.$2['addedAt'] as num?) ?? 0).compareTo((a.$2['addedAt'] as num?) ?? 0));
    return list;
  }

  /// Mail in den Tresor: Original holen, verschlüsselt ablegen, am Mailserver endgültig löschen.
  Future<void> moveToVault(MessageSummary m) async {
    final acc = account(m.accountId);
    if (acc == null || acc.isPop) throw StateError(tr('Nur für IMAP-Konten'));
    final r = await cloud.webMail('source', acc.email, {'folder': m.ref.folderPath, 'uid': m.ref.uid});
    final raw = r['raw'] as String? ?? '';
    if (raw.isEmpty) throw StateError('leer');
    if (raw.length * 0.75 > 10000000) throw StateError(tr('Für den Tresor zu groß (höchstens 10 MB).'));
    final id = '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${m.ref.uid}';
    store.putDoc('vault', id, {
      'subject': m.subject,
      'from': {'name': m.from.name ?? '', 'address': m.from.email},
      'date': m.date.millisecondsSinceEpoch,
      'acc': acc.email,
      'size': (raw.length * 0.75).round(),
      'addedAt': DateTime.now().millisecondsSinceEpoch,
      'raw': raw,
    });
    await syncCloud();
    await cloud.webMail('destroy', acc.email, {'folder': m.ref.folderPath, 'uids': [m.ref.uid]});
    _leave(m.ref);
    store.deleteMessages(m.ref.accountId, m.ref.folderPath, [m.ref.uid]);
    notifyListeners();
  }

  /// Anzeige: das Original rendert der Webmailer-Dienst (nur gelesen, nicht gespeichert)
  Future<Map<String, Object?>> renderVault(Map<String, Object?> item) async {
    final email = item['acc'] as String? ?? '';
    final acc = accounts.where((a) => a.email == email && !a.isPop).firstOrNull ?? accounts.where((a) => !a.isPop).firstOrNull;
    if (acc == null) throw StateError(tr('Nur für IMAP-Konten'));
    return cloud.webMail('render', acc.email, {'raw': item['raw']});
  }

  /// Zurück in den Posteingang des Kontos
  Future<void> restoreVault(String id, Map<String, Object?> item) async {
    final email = item['acc'] as String? ?? '';
    final acc = accounts.where((a) => a.email == email && !a.isPop).firstOrNull ?? accounts.where((a) => !a.isPop).firstOrNull;
    if (acc == null) throw StateError(tr('Nur für IMAP-Konten'));
    await cloud.webMail('append', acc.email, {'raw': item['raw']});
    store.deleteDoc('vault', id);
    notifyListeners();
    unawaited(refresh(silent: true));
  }

  void deleteVault(String id) {
    store.deleteDoc('vault', id);
    notifyListeners();
  }

  // ------------------------------------------------ Massenauswahl (wie im Webmailer)
  final picked = <MessageRef>{};
  MessageRef? _lastPick;

  bool get picking => picked.isNotEmpty;

  /// Auswahl umschalten; range = bis zur letzten Auswahl (Shift)
  void togglePick(MessageRef ref, {bool range = false}) {
    final from = _lastPick == null ? -1 : messages.indexWhere((m) => m.ref == _lastPick);
    final to = messages.indexWhere((m) => m.ref == ref);
    if (range && from >= 0 && to >= 0) {
      for (var i = from < to ? from : to; i <= (from < to ? to : from); i++) {
        picked.add(messages[i].ref);
      }
    } else if (!picked.remove(ref)) {
      picked.add(ref);
    }
    _lastPick = ref;
    notifyListeners();
  }

  void pickAll() {
    picked.addAll(messages.map((m) => m.ref));
    notifyListeners();
  }

  void clearPicks() {
    if (picked.isEmpty) return;
    picked.clear();
    _lastPick = null;
    notifyListeners();
  }

  List<MessageSummary> get pickedMessages => messages.where((m) => picked.contains(m.ref)).toList();

  /// Alle ausgewählten: erledigt, löschen, verschieben (nur innerhalb eines Kontos) oder gelesen setzen.
  /// Liefert die Anzahl.
  Future<int> bulk(String action, {String? path}) async {
    final list = pickedMessages;
    picked.clear();
    _lastPick = null;
    notifyListeners();
    final refs = [for (final m in list) m.ref];
    // Erledigen, Löschen, Verschieben: gebündelt – ein Server-Befehl je Ordner, Liste ändert sich nur einmal
    if (action == 'done' || action == 'delete' || action == 'move') {
      for (final r in refs) {
        _leave(r);
      }
      final op = switch (action) {
        'done' => service.doneMany(refs),
        'delete' => service.deleteMany(refs),
        _ => path == null ? Future<void>.value() : service.moveMany(refs, (_) => path),
      };
      await _guard(op);
      return list.length;
    }
    // Gelesen/ungelesen: nur die, die es betrifft – gebündelt je Ordner
    if (action == 'seen' || action == 'unseen') {
      final seen = action == 'seen';
      final todo = [for (final m in list) if (m.isSeen != seen) m.ref];
      if (todo.isNotEmpty) await _guard(service.setSeenMany(todo, seen));
    }
    return list.length;
  }

  void toggleSeen(MessageSummary m) => _guard(service.setSeen(m.ref, !m.isSeen));
  void toggleFlag(MessageSummary m) => _guard(service.setFlagged(m.ref, !m.isFlagged));

  /// Erledigt → Archiv (wird bei Bedarf angelegt).
  Future<void> done(MessageRef ref) async {
    _leave(ref);
    await _guard(service.done(ref));
  }

  void snooze(MessageRef ref, DateTime until) {
    _leave(ref);
    service.snooze(ref, until);
  }

  void unsnooze(MessageRef ref) => service.unsnooze(ref);

  Future<void> delete(MessageRef ref, {bool permanent = false}) async {
    _leave(ref);
    await _guard(service.delete(ref, permanent: permanent));
  }

  Future<void> move(MessageRef ref, String targetPath) async {
    _leave(ref);
    await _guard(service.move(ref, targetPath));
  }

  // ── Ordner vorschlagen: neue Mail im Posteingang, frühere Mails des Absenders liegen in einem eigenen Ordner.
  //    Suche über angaro.io (nur IMAP SEARCH am Mailserver), je Absender höchstens alle 12 h; abgelehnte Vorschläge in
  //    settings/folder_hints {no: ['konto|absender']} – gleich im Webmailer.
  final _folderHintCache = <String, ({DateTime at, String? path})>{};

  String _folderHintKey(String accEmail, String addr) => '${accEmail.toLowerCase()}|${addr.toLowerCase()}';

  /// Ordner mit übergeordneten Ordnern für Hinweise: „Tauchen ➝ Werbung“ (Posteingang als Elternteil ausgelassen)
  String folderTrail(String accId, Folder f) {
    for (final d in const ['/', '.']) {
      if (!f.path.contains(d)) continue;
      final parts = f.path.split(d);
      final names = <String>[];
      for (var n = 1; n < parts.length; n++) {
        final p = store.folder(accId, parts.sublist(0, n).join(d));
        if (p != null && p.role != FolderRole.inbox) names.add(p.label);
      }
      if (names.isNotEmpty) return [...names, f.label].join(' ➝ ');
    }
    return f.label;
  }

  Future<Folder?> folderHintFor(MessageSummary m) async {
    final acc = account(m.ref.accountId);
    final addr = m.from.email.trim().toLowerCase();
    if (acc == null || acc.isPop || addr.isEmpty || !cloud.isSignedIn) return null;
    if (store.folder(acc.id, m.ref.folderPath)?.role != FolderRole.inbox) return null;
    if (allAccounts.any((a) => a.email.toLowerCase() == addr)) return null;
    final key = _folderHintKey(acc.email, addr);
    final no = (settingsDoc('folder_hints')['no'] as List?) ?? const [];
    if (no.contains(key)) return null;
    Folder? pick(String? path) {
      if (path == null) return null;
      final f = store.folder(acc.id, path);
      return f != null && f.selectable && f.role == FolderRole.other ? f : null;
    }
    final hit = _folderHintCache[key];
    if (hit != null && DateTime.now().difference(hit.at) < const Duration(hours: 12)) return pick(hit.path);
    try {
      final r = await cloud.webMail('senderFolders', acc.email, {'email': addr});
      final list = (r['folders'] as List?) ?? const [];
      final path = list.isEmpty ? null : ((list.first as Map)['path'] as String?);
      _folderHintCache[key] = (at: DateTime.now(), path: path);
      return pick(path);
    } catch (_) {
      return null;
    }
  }

  void folderHintNo(MessageSummary m) {
    final acc = account(m.ref.accountId);
    if (acc == null) return;
    final no = [...((settingsDoc('folder_hints')['no'] as List?) ?? const []).whereType<String>()];
    final key = _folderHintKey(acc.email, m.from.email);
    if (!no.contains(key)) no.add(key);
    setSettingsDoc('folder_hints', {'no': no.length > 1000 ? no.sublist(no.length - 1000) : no});
  }

  Future<void> folderHintMove(MessageSummary m, Folder f) async {
    final acc = account(m.ref.accountId);
    if (acc != null) _folderHintCache.remove(_folderHintKey(acc.email, m.from.email));
    await move(m.ref, f.path);
  }

  /// „Immer so“: Regel „Absender ist … → in Ordner“ am Mailserver (Sieve) bzw. als lokale Regel, dann verschieben
  Future<void> folderHintAlways(MessageSummary m, Folder f) async {
    final acc = account(m.ref.accountId);
    if (acc == null) return;
    final addr = m.from.email.trim().toLowerCase();
    final label = f.customName ?? f.name;
    final rule = <String, Object?>{
      'id': DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      'name': tr('Von {name} nach {folder}', {'name': addr, 'folder': label}),
      'enabled': true,
      'match': 'all',
      'conds': [{'field': 'from', 'op': 'is', 'value': addr}],
      'actions': {'fileinto': f.path, 'seen': false, 'flag': false, 'forward': null, 'stop': true},
    };
    bool has(List l) => l.any((r) => r is Map && r['enabled'] != false && (r['actions'] as Map?)?['fileinto'] == f.path &&
        ((r['conds'] as List?) ?? const []).any((c) => c is Map && c['field'] == 'from' && '${c['value']}'.trim().toLowerCase() == addr));
    try {
      try {
        final cur = await cloud.webMail('rulesGet', acc.email);
        final list = (cur['rules'] as List?) ?? const [];
        if (!has(list)) await cloud.webMail('rulesSet', acc.email, {'rules': [...list, rule]});
      } on CloudException catch (e) {
        if (e.code != 'unsupported') rethrow;
        final list = localRules(acc.email);
        if (!has(list)) setLocalRules(acc.email, [for (final x in list) if (x is Map) x.cast<String, Object?>(), rule]);
      }
      await folderHintMove(m, f);
      errors.value = tr('Regel angelegt: Mails von {name} kommen künftig nach „{folder}“.', {'name': addr, 'folder': label});
    } catch (e) {
      errors.value = tr('Aktion fehlgeschlagen: {e}', {'e': friendlyError(e)});
    }
  }

  /// Quarantäne (Pro): Mail von Hand in den Ordner „Quarantine“ schieben (wird bei Bedarf angelegt)
  Future<void> quarantine(MessageRef ref) async {
    try {
      final f = await service.quarantineFolder(ref.accountId);
      await move(ref, f.path);
    } catch (e) {
      errors.value = tr('Aktion fehlgeschlagen: {e}', {'e': friendlyError(e)});
    }
  }

  /// Aus der Quarantäne zurück in den Posteingang
  Future<void> release(MessageRef ref) async {
    final inbox = store.folderByRole(ref.accountId, FolderRole.inbox)?.path ?? 'INBOX';
    await move(ref, inbox);
  }

  bool inQuarantine(MessageRef ref) => store.folder(ref.accountId, ref.folderPath)?.isQuarantine ?? false;

  void setSenderCategory(MessageSummary m, MailCategory c) =>
      service.setSenderCategory(m.from.email, c);

  void dismissAwaiting(MessageSummary m) => service.dismissAwaiting(m);

  /// Liefert das Ergebnis, damit die UI ggf. den Browser öffnet.
  Future<UnsubscribeResult?> unsubscribe(MessageSummary m) async {
    try {
      return await service.unsubscribe(m);
    } catch (e) {
      errors.value = tr('Abmelden fehlgeschlagen: {e}', {'e': friendlyError(e)});
      return null;
    }
  }

  Future<void> markAllRead() async {
    final targets = switch (selection) {
      FolderSelection(:final accountId, :final path) => [(accountId, path)],
      _ => [
          for (final a in accounts)
            if (store.folderByRole(a.id, FolderRole.inbox) case final inbox?) (a.id, inbox.path),
        ],
    };
    // alle Konten gleichzeitig
    await Future.wait([for (final (id, path) in targets) _guard(service.markAllSeen(id, path))]);
  }

  /// Wenn die geöffnete Nachricht verschwindet, die nächste zeigen.
  void _leave(MessageRef ref) {
    if (openMessage != ref) return;
    final i = messages.indexWhere((m) => m.ref == ref);
    openMessage = i < 0
        ? null
        : (i + 1 < messages.length ? messages[i + 1].ref : (i > 0 ? messages[i - 1].ref : null));
  }

  /// Rolle des geöffneten Ordners, wenn er sich leeren lässt (Papierkorb / Spam), sonst null.
  FolderRole? get emptyableRole {
    final sel = selection;
    if (sel is! FolderSelection) return null;
    final role = store.folder(sel.accountId, sel.path)?.role;
    return role == FolderRole.trash || role == FolderRole.junk ? role : null;
  }

  /// Papierkorb: alle endgültig löschen · Spam: alle in den Papierkorb. Liefert die Anzahl (null bei Fehler).
  Future<int?> emptyCurrent() async {
    final sel = selection;
    final role = emptyableRole;
    if (sel is! FolderSelection || role == null) return null;
    if (openMessage?.folderPath == sel.path) openMessage = null;
    try {
      final n = await service.emptyFolder(sel.accountId, sel.path, toTrash: role == FolderRole.junk);
      notifyListeners();
      return n;
    } catch (e) {
      errors.value = tr('Aktion fehlgeschlagen: {e}', {'e': friendlyError(e)});
      notifyListeners();
      return null;
    }
  }

  Future<void> _guard(Future<void> f) async {
    try {
      await f;
    } catch (e) {
      errors.value = tr('Aktion fehlgeschlagen: {e}', {'e': friendlyError(e)});
    }
  }

  /// Ordner umbenennen (Standardordner: nur Anzeigename). Folgt der Auswahl,
  /// wenn ein eigener Ordner am Server einen neuen Pfad bekommt.
  Future<void> renameFolder(String accountId, String path, String newName) async {
    await service.renameFolder(accountId, path, newName);
    final moved = store.folder(accountId, path) == null;
    if (moved && selection is FolderSelection && (selection as FolderSelection).sameFolder(accountId, path)) {
      final renamed = store.folders(accountId).where((f) => f.label == newName.trim()).firstOrNull;
      if (renamed != null) selection = FolderSelection(accountId, renamed.path);
    }
    _reload();
  }

  // ------------------------------------------------------- Konten/Senden

  /// Mail-Konten, die ohne Anmeldung auf diesem Gerät angelegt wurden (Komma-Liste der IDs)
  static const localOwnKey = 'profile.localOwn';

  Future<void> addAccount(Account a, String password) async {
    await service.addAccount(a, password);
    // ohne Angaro-Konto selbst angelegt: gehört sicher zum lokalen Profil (Profiles.sanitizeLocal)
    if (!cloud.isSignedIn) {
      final own = (store.kvGet(localOwnKey) ?? '').split(',').where((x) => x.isNotEmpty).toSet()..add(a.id);
      store.kvSet(localOwnKey, own.join(','));
    }
    cloud.resyncFromStart(); // z. B. "Später" dieses Kontos von anderen Geräten
    _reload();
  }

  // ------------------------------------------------------ Angaro Cloud

  // ------------------------------------------------------ Chapar (Pro): Wegwerf-Adressen

  /// Adressen und Zähler (null = noch nicht geladen)
  ChaparList? chapar;

  /// Ein/Aus gilt kontoweit (abgeglichenes Einstellungs-Dokument „features“, wie im Webmailer).
  /// Noch nie gesetzt: eingeschaltet, sobald es Adressen gibt (oder früher auf diesem Gerät eingeschaltet).
  bool get chaparOn {
    final v = settingsDoc('features')['chapar'];
    if (v is bool) return v;
    return store.kvGet('ui.chapar') == '1' || (chapar?.aliases.isNotEmpty ?? false);
  }

  bool get chaparVisible => chaparOn;

  // Geburtstagshinweis im Posteingang: per Wischen ausblendbar (heute und morgen getrennt, gilt nur auf diesem Gerät)
  static String _birthdayKey(UpcomingBirthday b) =>
      '${b.contact.id}@${b.date.year}-${b.date.month}-${b.date.day}@${b.isToday ? 't' : 'm'}';

  Set<String>? _hiddenBirthdaysCache;
  Set<String> get _hiddenBirthdays => _hiddenBirthdaysCache ??= (store.kvGet('birthday.hidden') ?? '').split(',').where((x) => x.isNotEmpty).toSet();

  List<UpcomingBirthday> get birthdayStrip {
    final hidden = _hiddenBirthdays;
    return upcomingBirthdays.where((b) => b.daysAway <= 1 && !hidden.contains(_birthdayKey(b))).toList();
  }

  void hideBirthdays(List<UpcomingBirthday> items) {
    // nur Einträge der kommenden Tage behalten, damit die Liste nicht wächst
    final current = {for (final b in upcomingBirthdays) ...['${b.contact.id}@${b.date.year}-${b.date.month}-${b.date.day}@t', '${b.contact.id}@${b.date.year}-${b.date.month}-${b.date.day}@m']};
    final next = {..._hiddenBirthdays.where(current.contains), ...items.map(_birthdayKey)};
    store.kvSet('birthday.hidden', next.join(','));
    _hiddenBirthdaysCache = next;
    notifyListeners();
  }

  void setChaparOn(bool v) {
    store.kvSet('ui.chapar', v ? '1' : null);
    store.putDoc('settings', 'features', {...settingsDoc('features'), 'chapar': v});
    if (v) unawaited(loadChapar());
    notifyListeners();
  }

  Future<void> loadChapar() async {
    if (!cloud.isSignedIn) return;
    try {
      chapar = await cloud.chaparList();
      notifyListeners();
    } catch (_) {
      // offline – später erneut
    }
  }

  void setChapar(ChaparList list) {
    chapar = list;
    notifyListeners();
  }

  /// Abgleich mit Angaro Cloud läuft (z. B. erste Anmeldung: Mail-Konten kommen)
  bool isCloudSyncing = false;

  /// Cloud-Abgleich – läuft schon einer, wird dieser abgewartet statt einen zweiten zu starten
  Future<void> syncCloud() => _cloudSyncRun ??= _syncCloud().whenComplete(() => _cloudSyncRun = null);

  Future<void> _syncCloud() async {
    if (!cloud.isSignedIn) return;
    await _notWhileScrolling();
    isCloudSyncing = true;
    notifyListeners();
    try {
      await cloud.sync();
      await cloud.me(); // Pro-Status aktuell halten
      _updateSendFooter();
      unawaited(_reconcileScheduled().catchError((_) {}));
      unawaited(cloud.reportProtect().catchError((_) {}));
      unawaited(loadChapar());
      unawaited(syncContacts());
      unawaited(loadRecap());
      unawaited(ensureGuardFolders());
      // Pro-Status kann sich geändert haben
      _applyFocus();
      _scheduleCommitments();
      // Push: einmal je Sitzung Gerät melden, danach nur Zugangsdaten abgleichen
      if (!_pushRegistered) {
        _pushRegistered = true;
        unawaited(PushNotifications.instance.refresh());
      } else {
        unawaited(PushNotifications.instance.syncAccounts().catchError((_) {}));
      }
    } on DeviceDataConflict {
      // Kontowechsel wurde nicht entschieden (App vorher beendet): sicher ist nur Abmelden –
      // dann wird nichts ins falsche Konto abgeglichen; bei der nächsten Anmeldung fragt die App
      await cloud.logout();
    } on CloudException catch (e) {
      // Unbestätigte E-Mail zeigt die Konto-Seite als Karte an – nicht alle 5 Minuten als Meldung
      if (!e.isOffline && !e.isUnauthorized && e.code != 'email_unverified' && e.code != 'account_blocked') {
        errors.value = e.message;
      }
    } finally {
      isCloudSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _sendDue() async {
    if (scheduled.isEmpty) return;
    final n = await sender.sendDue();
    if (n > 0) errors.value = n == 1 ? tr('Geplante Mail gesendet') : tr('{n} geplante Mails gesendet', {'n': n});
  }

  /// Mail zum gewählten Zeitpunkt senden lassen. Zuerst lokal gemerkt (geht nie verloren), dann beim
  /// Push-Dienst eingeplant – der sendet pünktlich, auch wenn kein Gerät läuft. Ohne Push-Dienst
  /// sendet das nächste Gerät, das läuft.
  Future<void> scheduleSend(OutgoingMessage msg, DateTime at) async {
    final account = this.account(msg.accountId)!;
    final mail = ScheduledMail(accountEmail: account.email, sendAt: at, message: msg);
    // Free: 2× im Monat (zählt die Cloud) – erst beim Push-Dienst anmelden; ist das Kontingent aufgebraucht,
    // wird nichts geplant (sonst sendete das Gerät trotzdem). Ohne Cloud-Verbindung bleibt es beim Gerät (29.12.)
    if (!has(Extension.templates)) {
      String? serverId;
      try {
        serverId = await cloud.scheduleOnServer(_updateFooterFor(msg), at);
      } on CloudException catch (e) {
        if (e.freeQuota) rethrow;
      } catch (_) {}
      data.schedule(serverId == null ? mail : mail.withServerId(serverId));
      return;
    }
    data.schedule(mail);
    try {
      final serverId = await cloud.scheduleOnServer(_updateFooterFor(msg), at);
      if (serverId != null && data.scheduled().any((x) => x.id == mail.id)) data.schedule(mail.withServerId(serverId));
    } catch (_) {
      // bleibt beim Gerät
    }
  }

  OutgoingMessage _updateFooterFor(OutgoingMessage msg) {
    _updateSendFooter();
    return msg;
  }

  /// Geplante Mail abbrechen (auch beim Push-Dienst)
  Future<void> cancelScheduled(ScheduledMail m) async {
    data.cancelScheduled(m.id);
    final id = m.serverId;
    if (id != null) await cloud.cancelScheduledJob(id).catchError((_) {});
  }

  /// Stand beim Push-Dienst übernehmen: gesendete entfernen, gescheiterte wieder dem Gerät geben
  Future<void> _reconcileScheduled() async {
    final mine = data.scheduled().where((m) => m.serverId != null).toList();
    if (mine.isEmpty) return;
    final jobs = await cloud.scheduledJobs();
    for (final m in mine) {
      final j = jobs[m.serverId];
      if (j == null) continue;
      if (j.$1 == 'sent') {
        data.cancelScheduled(m.id);
      } else if (j.$1 == 'failed') {
        data.schedule(m.withServerId(null));
        errors.value = '${tr('Geplante Mail konnte nicht gesendet werden.')} ${errorText(j.$2 ?? 'E999')} (${tr('Fehlercode {code}', {'code': j.$2 ?? 'E999'})})';
      }
    }
  }

  /// Wöchentlicher Schutz-Bericht (je Gerät, Standard: an)
  /// App-Symbol (je Gerät): standard, oder mit Angaro Pro gold, night, violet – ohne Pro automatisch wieder Standard
  String get appIcon {
    if (!isPro) return 'standard';
    final v = store.kvGet('icon.variant') ?? (store.kvGet('icon.gold') == 'true' ? 'gold' : 'standard');
    return AppIcon.variants.contains(v) ? v : 'standard';
  }

  /// Liefert null bei Erfolg, sonst den Grund – dann bleibt die bisherige Auswahl
  Future<String?> setAppIcon(String variant) async {
    final before = store.kvGet('icon.variant');
    store.kvSet('icon.variant', variant);
    notifyListeners();
    final err = await AppIcon.apply(appIcon);
    if (err != null) {
      store.kvSet('icon.variant', before);
      notifyListeners();
    }
    return err;
  }

  bool get weeklyReportOn => store.kvGet('report.weekly') != 'false';

  void setWeeklyReport(bool on) {
    store.kvSet('report.weekly', on ? 'true' : 'false');
    scheduleWeeklyReport();
    notifyListeners();
  }

  Timer? _weeklyTimer;

  /// Nach jeder neuen Zählung und beim Start: Bericht für Sonntag neu planen
  void scheduleWeeklyReport() {
    final w = weekly;
    if (w == null) return;
    _weeklyTimer?.cancel();
    _weeklyTimer = Timer(const Duration(seconds: 3), () => w.reschedule(cloud.store, enabled: weeklyReportOn).catchError((Object _) {}));
  }

  Timer? _eventTimer;
  DateTime? _remindersAt;

  /// Termin-Erinnerungen der nächsten Wochen neu rechnen und planen (alle Kalender: Angaro, Konten, Abos)
  void scheduleEventReminders({Duration delay = const Duration(seconds: 4)}) {
    final r = events;
    if (r == null) return;
    _eventTimer?.cancel();
    _eventTimer = Timer(delay, () async {
      try {
        final now = DateTime.now();
        final (list, _) = await CalendarRepo(this).loadRange(now, now.add(const Duration(days: EventReminders.days)));
        if (_disposed || store.isClosed) return;
        await r.reschedule([for (final u in list) u.ev], now: now, save: (raw) {
          if (!store.isClosed) store.kvSet(EventReminders.kvKey, raw);
        });
        _remindersAt = DateTime.now();
      } catch (_) {/* nächster Versuch bei der nächsten Änderung */}
    });
  }

  void _scheduleBirthdays() {
    final b = birthdays;
    if (b == null) return;
    _birthdayTimer?.cancel();
    _birthdayTimer = Timer(const Duration(seconds: 2), () => b.reschedule(data.contacts(), prefs: birthdayPrefs));
  }

  // ------------------------------------------------------------ Ruhezeiten & VIP, Fristen (Angaro Pro)

  /// Je Gerät gespeichert (wie im Webmailer je Browser)
  FocusPrefs get focusPrefs {
    try {
      final raw = service.store.kvGet('notify.focus');
      return raw == null ? const FocusPrefs() : FocusPrefs.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {
      return const FocusPrefs();
    }
  }

  void setFocusPrefs(FocusPrefs p) {
    service.store.kvSet('notify.focus', jsonEncode(p.toJson()));
    _applyFocus();
    _scheduleCommitments();
    notifyListeners();
  }

  /// Favoriten in den Kontakten = VIP
  Set<String> get _vipEmails => {
        for (final ct in data.contacts())
          if (ct.favorite)
            for (final e in ct.emails) e.trim().toLowerCase(),
      };

  /// Filter für die Meldungen dieses Geräts und Ablage für Push-Meldungen
  void _applyFocus() {
    final on = has(Extension.focus);
    final prefs = focusPrefs;
    final vip = on ? _vipEmails : const <String>{};
    MailNotifications.instance.allowSender = on ? (email) => prefs.allows(vip.contains(email.trim().toLowerCase())) : null;
    unawaited(FocusPrefs.publish(on ? prefs : null, vip));
  }

  Timer? _commitTimer;
  late final CommitmentReminders _commitReminders = CommitmentReminders(MailNotifications.instance.plugin);

  void _scheduleCommitments() {
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_commitReminders
          .reschedule(service.store.docs('commitments'), enabled: has(Extension.reminders), auto: focusPrefs.reminders)
          .catchError((_) {}));
    });
  }

  /// Geburtstags-Erinnerung (Einstellung „birthdays“, wie im Webmailer)
  BirthdayPrefs get birthdayPrefs => BirthdayPrefs.fromJson(settingsDoc('birthdays'));

  void setBirthdayPrefs(BirthdayPrefs p) {
    setSettingsDoc('birthdays', p.toJson());
    _scheduleBirthdays();
  }

  bool _pushRegistered = false;

  Future<void> logoutCloud() async {
    // Push und Käufe abmelden darf das Abmelden nie verhindern (z. B. RevenueCat: „Nutzer ist anonym“)
    try {
      await PushNotifications.instance.stop().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('Abmelden (Push): $e');
    }
    _pushRegistered = false;
    try {
      await purchases.logout().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('Abmelden (Käufe): $e');
    }
    await cloud.logout();
    store.kvSet('attach.cache.v1', ''); // Zwischenspeicher der Anhang-Bibliothek
    _reload();
  }

  static const _kSessionLost = 'cloud.sessionLost';

  /// Vom Server abgemeldet („Alle Geräte abmelden“, Konto gesperrt): Die App zeigt nur noch
  /// den Anmeldebildschirm, bis man sich wieder anmeldet – auch nach einem Neustart.
  bool get sessionLost => store.kvGet(_kSessionLost) == '1' && !cloud.isSignedIn;

  /// Sitzung serverseitig beendet („Alle Geräte abmelden“, gesperrt): sichtbar abmelden.
  /// Vom Server verlangt: Daten dieses Kontos vom Gerät löschen (Admin „Alle abmelden und lokale Daten löschen“)
  void Function()? onWipeRequested;

  Future<void> _onSessionLost() async {
    if (cloud.wipeRequested) {
      cloud.wipeRequested = false;
      await service.stopWatching().catchError((_) {});
      await MailNotifications.instance.clear().catchError((_) {});
      await PushNotifications.instance.dropLocal().catchError((_) {});
      await purchases.logout().catchError((_) {});
      onWipeRequested?.call();
      return;
    }
    store.kvSet(_kSessionLost, '1');
    selection = const InboxSelection();
    _pushRegistered = false;
    await PushNotifications.instance.dropLocal().catchError((_) {});
    await purchases.logout().catchError((_) {});
    // Abgemeldet heißt auch: keine neuen Mails mehr melden, Mitteilungen weg, Widgets/Uhr ohne Inhalte –
    // „Alle Geräte abmelden“ ist oft die Reaktion auf ein verlorenes Gerät
    await service.stopWatching().catchError((_) {});
    await MailNotifications.instance.clear().catchError((_) {});
    HomeWidgets.mailChanged(this, now: true);
    unawaited(HomeWidgets.calendarChanged(this, force: true));
    errors.value = tr('Du wurdest von deinem Angaro-Konto abgemeldet. Bitte melde dich erneut an.');
    _reload();
  }

  Future<void> removeAccount(String id) async {
    final email = store.account(id)?.email;
    await service.removeAccount(id);
    if (email != null) {
      try {
        CalendarRepo(this).forgetAccount(email);
      } catch (_) {
        // Kalenderliste blendet fremde Konten ohnehin aus
      }
    }
    _reload();
  }


  /// Angaro Free: „Gesendet mit Angaro Mail“ unter jeder Mail
  void _updateSendFooter() =>
      service.sendFooter = entitlements.pro || settingsDoc('compose')['noFooter'] == true ? null : '${tr('Gesendet mit Angaro Mail')} · https://angaro.io';

  /// true: keine Verbindung – die Mail wartet und geht beim nächsten Abgleich raus
  Future<bool> send(OutgoingMessage msg) async {
    _updateSendFooter();
    final queued = await service.send(msg);
    // Sender Guard: wem man schreibt, der kommt künftig direkt durch
    final g = guardPrefs;
    if (g.on) {
      final next = g.allowAll([for (final a in [...msg.to, ...msg.cc, ...msg.bcc]) a.email]);
      if (!identical(next, g)) setGuardPrefs(next);
    }
    // Guter Moment für die (seltene) Bitte um eine Bewertung – nicht abwarten
    if (!queued) unawaited(ReviewPrompt.afterSent(store));
    return queued;
  }

  // ------------------------------------------------------- Lebenszyklus

  /// Bereich am Desktop: 'mail', 'calendar' oder 'commitments' (Reiter in der Seitenleiste)
  String page = 'mail';

  void setPage(String p) {
    if (page == p) return;
    page = p;
    notifyListeners();
  }

  /// Chapar-Adresse in den Spalten (breit): Seite 'chapar'
  String? chaparOpen;

  void openChapar(String aliasId) {
    chaparOpen = aliasId;
    page = 'chapar';
    notifyListeners();
  }

  /// Lokale Daten geändert (Kalender, Zusagen) → Oberfläche neu aufbauen
  void dataChanged() => notifyListeners();

  // --------------------------------------------- Einstellungen (wie im Webmailer)

  /// Hell/Dunkel: 'system', 'light' oder 'dark' (je Gerät, wie im Browser)
  String get themeChoice => store.kvGet('ui.theme') ?? 'system';

  void setThemeChoice(String v) {
    store.kvSet('ui.theme', v);
    notifyListeners();
  }

  /// Abgeglichene Einstellungen (gleiche Dokumente wie der Webmailer: privacy, receipts, compose …)
  Map<String, Object?> settingsDoc(String id) => store.doc('settings', id) ?? const {};

  // ── Gespeicherte Suchen (Seitenleiste), abgeglichen mit dem Webmailer: settings/searches {list: [{id, name, q}]} ──
  List<({String id, String name, String q})> get savedSearches => [
        for (final x in (settingsDoc('searches')['list'] as List? ?? const []))
          if (x is Map && (x['q'] as String? ?? '').trim().isNotEmpty)
            (id: x['id'] as String? ?? '${x['q']}', name: (x['name'] as String? ?? '').isEmpty ? x['q']! as String : x['name']! as String, q: x['q']! as String),
      ];
  bool isSearchSaved(String q) => savedSearches.any((x) => x.q.trim().toLowerCase() == q.trim().toLowerCase());
  void _putSearches(List<({String id, String name, String q})> list) {
    store.putDoc('settings', 'searches', {
      'list': [for (final x in list) {'id': x.id, 'name': x.name, 'q': x.q}],
    });
    notifyListeners();
  }
  void saveSearch(String q) {
    final t = q.trim();
    if (t.isEmpty || isSearchSaved(t)) return;
    _putSearches([...savedSearches, (id: DateTime.now().microsecondsSinceEpoch.toRadixString(36), name: t.length > 60 ? t.substring(0, 60) : t, q: t)]);
  }
  void removeSearch(String q) =>
      _putSearches([for (final x in savedSearches) if (x.q.trim().toLowerCase() != q.trim().toLowerCase()) x]);

  /// Gestaltete (HTML-)Signatur aus dem Webmailer – Ende-zu-Ende-verschlüsselt abgeglichen.
  /// [group] `accounts` (Schlüssel = Adresse) oder `extras` (Schlüssel = Signatur-ID).
  String? htmlSignature(String group, String key) {
    final g = settingsDoc('html_signatures')[group];
    if (g is! Map) return null;
    var v = g[key];
    if (v == null && group == 'accounts') {
      for (final e in g.entries) {
        if ('${e.key}'.toLowerCase() == key.toLowerCase()) v = e.value;
      }
    }
    return v is String && v.trim().isNotEmpty ? v : null;
  }

  /// Gestaltete Signatur entfernen (danach gilt wieder die Textfassung – überall).
  void removeHtmlSignature(String group, String key) {
    final doc = Map<String, Object?>.from(settingsDoc('html_signatures'));
    final g = doc[group];
    if (g is! Map) return;
    final next = Map<String, Object?>.from(g.cast<String, Object?>())
      ..removeWhere((k, _) => k == key || (group == 'accounts' && k.toLowerCase() == key.toLowerCase()));
    doc[group] = next;
    doc.putIfAbsent('accounts', () => <String, Object?>{});
    doc.putIfAbsent('extras', () => <String, Object?>{});
    store.putDoc('settings', 'html_signatures', doc);
  }

  // ── PGP (Angaro Pro) – gleiche Sammlungen wie im Webmailer (pgp_keys privat, pgp_public Kontakte) ──

  List<PgpOwnKey> get pgpOwnKeys => [
        for (final (_, d) in store.docs('pgp_keys'))
          if (d['armoredPrivate'] is String) PgpOwnKey.fromJson(d),
      ];

  List<PgpPeerKey> get pgpPeerKeys => [
        for (final (_, d) in store.docs('pgp_public'))
          if (d['armored'] is String) PgpPeerKey.fromJson(d),
      ];

  PgpOwnKey? pgpOwnFor(String email) {
    final d = store.doc('pgp_keys', email.trim().toLowerCase());
    return d == null || d['armoredPrivate'] is! String ? null : PgpOwnKey.fromJson(d);
  }

  PgpPeerKey? pgpPeerFor(String email) {
    final d = store.doc('pgp_public', email.trim().toLowerCase());
    return d == null || d['armored'] is! String ? null : PgpPeerKey.fromJson(d);
  }

  /// Eigenen öffentlichen Schlüssel per Autocrypt mitsenden (Einstellung wie im Webmailer)
  bool get pgpAutocrypt => settingsDoc('compose')['autocrypt'] != false;
  set pgpAutocrypt(bool on) => setSettingsDoc('compose', {...settingsDoc('compose'), 'autocrypt': on});

  /// Autocrypt-Daten (Base64) des eigenen Schlüssels für ausgehende Mails von [email]
  String? pgpAutocryptFor(String email) {
    if (!has(Extension.pgp) || !pgpAutocrypt) return null;
    final own = pgpOwnFor(email);
    if (own == null) return null;
    try {
      return Pgp.autocryptKeydata(own.armoredPublic);
    } catch (_) {
      return null;
    }
  }

  Future<PgpOwnKey> pgpGenerate(String name, String email) async {
    final k = await Isolate.run(() => Pgp.generate(name, email));
    store.putDoc('pgp_keys', k.email, k.toJson());
    notifyListeners();
    return k;
  }

  Future<PgpOwnKey> pgpImport(String email, String armored, String passphrase) async {
    final k = await Isolate.run(() => Pgp.importPrivate(email, armored, passphrase));
    store.putDoc('pgp_keys', k.email, k.toJson());
    notifyListeners();
    return k;
  }

  void pgpRemoveOwn(String email) {
    store.deleteDoc('pgp_keys', email.trim().toLowerCase());
    notifyListeners();
  }

  /// Schlüssel eines Kontakts speichern – nur wenn er zu der Adresse gehört (sonst null)
  PgpPeerKey? pgpAddPeer(String email, {String? armored, Uint8List? binary, required String source}) {
    final k = Pgp.peer(email, armored: armored, binary: binary, source: source);
    if (k == null) return null;
    store.putDoc('pgp_public', k.email, k.toJson());
    notifyListeners();
    return k;
  }

  void pgpRemovePeer(String email) {
    store.deleteDoc('pgp_public', email.trim().toLowerCase());
    notifyListeners();
  }

  /// Schlüssel im Internet suchen (WKD des Anbieters, keys.openpgp.org)
  Future<PgpPeerKey?> pgpLookup(String email) async {
    if (!cloud.isSignedIn) return null;
    try {
      final r = await cloud.api.pgpLookup(email.trim().toLowerCase());
      final armored = r['armored'] as String?;
      final binary = r['binary'] as String?;
      if (armored == null && binary == null) return null;
      return pgpAddPeer(email, armored: armored, binary: binary == null ? null : base64.decode(binary), source: 'lookup');
    } catch (_) {
      return null;
    }
  }

  /// Eigenen öffentlichen Schlüssel veröffentlichen: 'published' oder 'pending' (Bestätigungs-Mail)
  Future<String> pgpPublish(PgpOwnKey k) async {
    final r = await cloud.api.pgpPublish(k.email, k.armoredPublic);
    return r['status'] as String? ?? 'pending';
  }

  /// Verschlüsselte Mail öffnen: entschlüsselt im Hintergrund, Signatur geprüft. null = kein PGP.
  /// Wirft [PgpException], wenn sie sich mit den eigenen Schlüsseln nicht öffnen lässt.
  Future<MessageContent?> pgpOpen(MessageContent content) async {
    final enc = content.pgp.encrypted;
    if (enc == null) return null;
    final own = pgpOwnKeys;
    if (own.isEmpty) throw const PgpException('Kein eigener Schlüssel');
    final sender = pgpPeerFor(content.summary.from.email);
    final r = await Isolate.run(() => Pgp.decrypt(enc, own, sender: sender));
    return MimeUtils.decryptedContent(content, r.mime, r.sig);
  }

  /// Autocrypt: Schlüssel des Absenders automatisch übernehmen (nur passende Adresse, eigene nicht überschreiben)
  void pgpAdoptAutocrypt(MessageContent content) {
    final h = content.pgp.autocrypt;
    if (h == null || !has(Extension.pgp)) return;
    final ac = Pgp.parseAutocrypt(h);
    if (ac == null || ac.addr != content.summary.from.email.trim().toLowerCase()) return;
    final cur = pgpPeerFor(ac.addr);
    if (cur != null && cur.source != 'autocrypt') return;
    try {
      final k = Pgp.peer(ac.addr, binary: base64.decode(ac.keydata), source: 'autocrypt');
      if (k == null || k.fingerprint == cur?.fingerprint) return;
      store.putDoc('pgp_public', k.email, k.toJson());
    } catch (_) {
      // ungültige Kopfzeile – ignorieren
    }
  }

  void setSettingsDoc(String id, Map<String, Object?> data) {
    store.putDoc('settings', id, data);
    notifyListeners();
  }

  /// Kontakte mit dem Adressbuch des Mail-Kontos abgleichen (CardDAV über angaro.io, gleich wie im Webmailer).
  /// Automatisch nach dem Cloud-Abgleich höchstens alle 15 Minuten, [force] = „Jetzt abgleichen“ (Fehler werden dann geworfen).
  bool contactSyncBusy = false;
  Future<({int fromBook, int toBook, int removed})?> syncContacts({bool force = false}) async {
    final cfg = settingsDoc('contact_sync');
    final email = '${cfg['account'] ?? ''}';
    if (cfg['on'] != true || email.isEmpty || '${cfg['book'] ?? ''}'.isEmpty || !cloud.isSignedIn) return null;
    if (!allAccounts.any((a) => a.email.toLowerCase() == email.toLowerCase())) return null;
    final last = cfg['lastSync'] is num ? (cfg['lastSync'] as num).toInt() : 0;
    if (!force && DateTime.now().millisecondsSinceEpoch - last < const Duration(minutes: 15).inMilliseconds) return null;
    contactSyncBusy = true;
    notifyListeners();
    try {
      final r = await ContactSync.run(
        store: store,
        cfg: cfg,
        cal: (action, body) => cloud.webCal(action, email, body),
        saveCfg: (v) => store.putDoc('settings', 'contact_sync', v),
      );
      // Änderungen gleich in die Cloud (Webmailer und andere Geräte)
      unawaited(cloud.sync().catchError((_) {}));
      return r;
    } catch (e) {
      if (force) rethrow;
      return null;
    } finally {
      contactSyncBusy = false;
      notifyListeners();
    }
  }

  /// Externe Bilder sofort laden (Tracking-Schutz aus)
  bool get loadRemoteImages => settingsDoc('privacy')['loadRemoteImages'] == true;

  /// Absender, deren Bilder immer geladen werden (Adressen kleingeschrieben, Datenschutz → „imageSenders“, auch im Webmailer)
  List<String> get imageSenders => [
        for (final e in (settingsDoc('privacy')['imageSenders'] as List?) ?? const [])
          if (e is String && e.isNotEmpty) e.toLowerCase(),
      ];

  /// Bilder dieser Mail sofort laden: Tracking-Schutz aus oder Absender in der Liste
  bool imagesFor(String? email) => loadRemoteImages || (email != null && imageSenders.contains(email.trim().toLowerCase()));

  /// Absender zur Liste „Bilder immer anzeigen“ hinzufügen oder entfernen
  void setImageSender(String email, bool always) {
    final e = email.trim().toLowerCase();
    if (e.isEmpty) return;
    final list = imageSenders.where((x) => x != e).toList();
    if (always) list.insert(0, e);
    setSettingsDoc('privacy', {...settingsDoc('privacy'), 'imageSenders': list.take(500).toList()});
  }

  /// Firmenlogos statt Initialen
  bool get showLogos => settingsDoc('privacy')['showLogos'] != false;

  /// Safety Check mit Peyk: unsichere Mails zusätzlich von der KI prüfen lassen (Pro, Standard: aus) – wie im Webmailer
  bool get safetyAi => isPro && settingsDoc('privacy')['safetyAi'] == true;
  set safetyAi(bool v) => setSettingsDoc('privacy', {...settingsDoc('privacy'), 'safetyAi': v});

  // Ergebnisse der KI-Prüfung je Mail (nur im Speicher) und gezählte Treffer je Regel (ohne Mails, gesammelt gesendet)
  final Map<String, ({String verdict, String reason})?> _aiChecks = {};
  final Set<String> _aiRunning = {};
  final Set<String> _ruleCounted = {};
  final Map<String, int> _ruleHits = {};
  Timer? _hitsTimer;

  ({String verdict, String reason})? aiCheckOf(String key) => _aiChecks[key];
  bool aiCheckRunning(String key) => _aiRunning.contains(key);

  /// Treffer einer Regel zählen (einmal je Mail) – alle 5 Minuten gesammelt an Angaro Cloud
  /// [sources]: Listen, die die Mail rot gemacht haben (Sperrlisten, Google) – zählen als „src:<kennung>“
  void countSafetyRule(String key, String rule, {List<String> sources = const []}) {
    if (!isPro || !_ruleCounted.add(key)) return;
    _ruleHits[rule] = (_ruleHits[rule] ?? 0) + 1;
    for (final s in sources) {
      _ruleHits['src:$s'] = (_ruleHits['src:$s'] ?? 0) + 1;
    }
    _hitsTimer ??= Timer.periodic(const Duration(minutes: 5), (_) {
      if (_ruleHits.isEmpty || !cloud.isSignedIn) return;
      final hits = Map<String, int>.of(_ruleHits);
      _ruleHits.clear();
      unawaited(cloud.zoom('/v1/safety/hits', {'hits': hits}).then((_) {}, onError: (_) {}));
    });
  }

  // ── Schutz-Datenbank: Domains roter Mails mit harten Befunden an Angaro Cloud melden ──
  /// Einstellungen → Datenschutz (Standard: an, nur Pro)
  bool get safetyShare => isPro && settingsDoc('privacy')['safetyShare'] != false;
  set safetyShare(bool v) => setSettingsDoc('privacy', {...settingsDoc('privacy'), 'safetyShare': v});

  /// Domain melden, wenn die Mail rot ist und der Befund am Absender selbst hängt: nachgeahmte Domain immer;
  /// Marke/junge Domain/Druck nur bei bestandener Absender-Prüfung (sonst ist es eine gefälschte, fremde Domain).
  /// Nur die Domain (nie Adressen, nie Gratis-Anbieter), je Domain einmal.
  void shareRedDomain(String fromEmail, TrustInfo t) {
    if (!safetyShare || !cloud.isSignedIn || t.verdict != TrustVerdict.danger || !fromEmail.contains('@')) return;
    final rule = t.verdictRule.rule;
    final authOk = t.dmarc == 'pass' || (t.dkim == 'pass' && t.spf == 'pass');
    if (!(rule == 'A8' || (authOk && const {'B1', 'B3', 'B5', 'B10', 'B15'}.contains(rule)))) return;
    final domain = TrustInfo.baseDomain(fromEmail.split('@')[1].trim().toLowerCase());
    final sent = (store.kvGet('safety.shared') ?? '').split(',').where((x) => x.isNotEmpty).toList();
    if (sent.contains(domain)) return;
    store.kvSet('safety.shared', [...sent.length > 300 ? sent.sublist(sent.length - 300) : sent, domain].join(','));
    unawaited(cloud.zoom('/v1/safety/auto', {'domain': domain, 'rule': rule}).then((_) {}, onError: (_) {}));
  }

  /// KI-Prüfung einer unsicheren Mail anstoßen (einmal je Mail); das Ergebnis darf die Ampel nur verschärfen
  Future<void> runAiCheck(String key, TrustInfo t, {required String from, required String fromName, required String subject, required List<String> hosts, required String text, required String lang}) async {
    if (!safetyAi || _aiChecks.containsKey(key) || _aiRunning.contains(key)) return;
    _aiRunning.add(key);
    notifyListeners();
    try {
      final clean = text.length > 6000 ? text.substring(0, 6000) : text;
      final hash = TrustInfo.aiMailHash(from, subject, hosts, clean);
      final r = await cloud.zoom('/v1/safety/ai', {
        'hash': hash, 'lang': lang, 'from': from.toLowerCase(), 'fromName': fromName, 'subject': subject, 'hosts': hosts.take(10).toList(),
        'findings': t.aiFindings, 'text': clean, 'rule': t.verdict.name, 'auth': 'dmarc=${t.dmarc ?? '-'} spf=${t.spf ?? '-'} dkim=${t.dkim ?? '-'}',
      });
      final v = r['verdict'];
      _aiChecks[key] = v is String ? (verdict: v, reason: '${r['reason'] ?? ''}') : null;
    } catch (_) {
      _aiChecks[key] = null;
    } finally {
      _aiRunning.remove(key);
      notifyListeners();
    }
  }

  /// Eigene Kontaktbilder in der Kontaktliste und neben Absendern (Standard: an)
  bool get showContactPhotos => settingsDoc('privacy')['showPhotos'] != false;

  /// Klassische Lesebestätigung bei jeder Mail anfordern
  bool get requestReceiptByDefault => settingsDoc('receipts')['mdn'] == true;

  // ------------------------------------------------ Pro: Blockieren & Stummschalten
  // Einstellung „senders“ wie im Webmailer: blocked {adresse: seit}, muted {adresse: bis, 0 = dauerhaft}

  bool get isPro => entitlements.pro;

  Map<String, int> _senderMap(String key) {
    final raw = settingsDoc('senders')[key];
    if (raw is! Map) return {};
    return {for (final e in raw.entries) if (e.value is num) e.key.toString(): (e.value as num).toInt()};
  }

  Map<String, int> get blockedSenders => _senderMap('blocked');

  /// Stummgeschaltete Absender, die noch gelten (bis ms, 0 = dauerhaft)
  Map<String, int> get mutedSenders {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _senderMap('muted')..removeWhere((_, u) => u != 0 && u <= now);
  }

  bool isBlocked(String? email) => email != null && blockedSenders.containsKey(email.trim().toLowerCase());

  /// Stumm bis (ms, 0 = dauerhaft) oder null
  int? mutedUntil(String? email) => email == null ? null : mutedSenders[email.trim().toLowerCase()];

  /// Keine Meldung für diesen Absender (nur mit Pro wirksam)
  bool isQuiet(String? email) => isPro && (isBlocked(email) || mutedUntil(email) != null);

  void _saveSenders(Map<String, int> blocked, Map<String, int> muted) {
    final now = DateTime.now().millisecondsSinceEpoch;
    muted.removeWhere((_, u) => u != 0 && u <= now);
    setSettingsDoc('senders', {'blocked': blocked, 'muted': muted, 'expire': _expireRaw()});
    unawaited(_syncQuiet(blocked, muted));
  }

  /// Push-Dienst: nur Hashes der Adressen
  Future<void> _syncQuiet(Map<String, int> blocked, Map<String, int> muted) async {
    if (!cloud.isSignedIn) return;
    final list = [
      for (final e in blocked.keys) {'h': quietHash(e), 'until': 0},
      for (final e in muted.entries) if (!blocked.containsKey(e.key)) {'h': quietHash(e.key), 'until': e.value},
    ];
    try {
      await cloud.api.put('/v1/push/quiet', {'senders': list});
    } catch (_) {}
  }

  /// Blockieren: alle Mails des Absenders (alle Konten) in den Spam-Ordner, auch künftige.
  /// Liefert die Anzahl verschobener Mails.
  Future<int> blockSender(String email, bool on) async {
    final e = email.trim().toLowerCase();
    final blocked = blockedSenders, muted = _senderMap('muted');
    if (on) {
      blocked[e] = DateTime.now().millisecondsSinceEpoch;
    } else {
      blocked.remove(e);
    }
    _saveSenders(blocked, muted);
    return on ? sweepBlocked(only: e) : 0;
  }

  /// Stummschalten (until: ms, 0 = dauerhaft, null = aufheben)
  void muteSender(String email, int? until) {
    final e = email.trim().toLowerCase();
    final muted = _senderMap('muted');
    if (until == null) {
      muted.remove(e);
    } else {
      muted[e] = until;
    }
    _saveSenders(blockedSenders, muted);
  }

  // Automatisch aufräumen: {adresse: {days, action: 'archive' | 'delete'}}
  Map<String, Object?> _expireRaw() {
    final raw = settingsDoc('senders')['expire'];
    return raw is Map ? {for (final e in raw.entries) e.key.toString(): e.value} : {};
  }

  Map<String, ({int days, bool delete})> get expiringSenders => {
        for (final e in _expireRaw().entries)
          if (e.value is Map)
            e.key: (
              days: (((e.value as Map)['days'] as num?) ?? 30).toInt(),
              delete: (e.value as Map)['action'] == 'delete',
            ),
      };

  ({int days, bool delete})? expireOf(String? email) => email == null ? null : expiringSenders[email.trim().toLowerCase()];

  /// Regel setzen (null = aufheben) und ältere Mails gleich aufräumen
  Future<int> setExpire(String email, ({int days, bool delete})? rule) async {
    final raw = _expireRaw();
    final e = email.trim().toLowerCase();
    if (rule == null) {
      raw.remove(e);
    } else {
      raw[e] = {'days': rule.days, 'action': rule.delete ? 'delete' : 'archive'};
    }
    setSettingsDoc('senders', {...settingsDoc('senders'), 'expire': raw});
    return rule == null ? 0 : sweepExpired();
  }

  bool _sweepingExpired = false;

  /// Abgelaufene Mails aus den Posteingängen archivieren oder löschen
  Future<int> sweepExpired() async {
    if (!isPro || _sweepingExpired) return 0;
    final rules = expiringSenders;
    if (rules.isEmpty) return 0;
    _sweepingExpired = true;
    var n = 0;
    try {
      final now = DateTime.now();
      for (final a in accounts) {
        final inbox = store.folderByRole(a.id, FolderRole.inbox);
        if (inbox == null) continue;
        for (final m in store.messages(a.id, inbox.path, limit: 5000)) {
          final r = rules[m.from.email.toLowerCase()];
          if (r == null || !m.date.isBefore(now.subtract(Duration(days: r.days)))) continue;
          if (r.delete) {
            await delete(m.ref);
          } else if (!a.isPop) {
            await done(m.ref);
          } else {
            continue;
          }
          n++;
        }
      }
    } finally {
      _sweepingExpired = false;
    }
    return n;
  }

  // ------------------------------------------------ Pro: Sender Guard (ein Schalter für alle Postfächer)

  // ------------------------------------------------ Monatsrückblick
  /// Rückblick auf den Vormonat (erste 7 Tage im Monat, bis weggeklickt); `mail` = auch per Mail
  Map<String, Object?>? recap;
  /// Monatsrückblick an (Karte und Mail, alle Geräte); null = noch nicht geladen
  bool? recapOn;
  bool _recapLoaded = false;
  bool _recapPrefLoading = false;

  static bool recapWorth(Map<String, Object?> r) =>
      ['checked', 'pixels', 'links', 'held', 'chapar', 'leaks'].any((k) => ((r[k] as num?) ?? 0) > 0);

  Future<void> loadRecap() async {
    if (_recapLoaded || !cloud.isSignedIn || DateTime.now().day > 7) return;
    _recapLoaded = true;
    try {
      final j = await cloud.recap();
      final last = (j['last'] as Map?)?.cast<String, Object?>();
      recapOn = (j['on'] ?? j['mail']) != false;
      if (recapOn == false || last == null || !recapWorth(last) || store.kvGet('recap.seen') == last['month']) {
        notifyListeners();
        return;
      }
      recap = last;
      notifyListeners();
    } catch (_) {
      _recapLoaded = false;
    }
  }

  void dismissRecap() {
    final m = recap?['month'];
    if (m is String) store.kvSet('recap.seen', m);
    recap = null;
    notifyListeners();
  }

  /// Schalter in den Einstellungen: Stand einmal von der Cloud holen
  Future<void> loadRecapPref() async {
    if (recapOn != null || _recapPrefLoading || !cloud.isSignedIn) return;
    _recapPrefLoading = true;
    try {
      final j = await cloud.recap();
      recapOn = (j['on'] ?? j['mail']) != false;
      notifyListeners();
    } catch (_) {
    } finally {
      _recapPrefLoading = false;
    }
  }

  /// Monatsrückblick an/aus (Karte und Mail); aus blendet die Karte sofort aus
  Future<void> setRecapOn(bool on) async {
    final before = recapOn;
    recapOn = on;
    if (!on) recap = null;
    notifyListeners();
    try {
      await cloud.recapMail(on);
    } catch (_) {
      recapOn = before;
      notifyListeners();
    }
  }

  GuardPrefs get guardPrefs => GuardPrefs.fromJson(settingsDoc('sender_guard'));

  void setGuardPrefs(GuardPrefs g) {
    setSettingsDoc('sender_guard', g.toJson());
    _scheduleGuardSync();
    notifyListeners();
  }

  /// Einschalten: ab jetzt; bisherige Absender (Posteingang) und Empfänger (Gesendet) kommen weiter direkt
  Future<void> setGuardOn(bool on) async {
    final g = guardPrefs;
    if (!on) return setGuardPrefs(g.copyWith(on: false));
    final found = <String>[];
    for (final a in accounts) {
      if (a.isPop) continue;
      final inbox = store.folderByRole(a.id, FolderRole.inbox);
      final sent = store.folderByRole(a.id, FolderRole.sent);
      if (inbox != null) for (final m in store.messages(a.id, inbox.path, limit: 2000)) found.add(m.from.email);
      if (sent != null) {
        for (final m in store.messages(a.id, sent.path, limit: 1000)) {
          for (final x in [...m.to, ...m.cc]) found.add(x.email);
        }
      }
    }
    final own = {for (final a in allAccounts) a.email.toLowerCase()};
    setGuardPrefs(GuardPrefs(on: true, since: DateTime.now().millisecondsSinceEpoch, allow: g.allow, seeded: true)
        .allowAll(found.where((e) => !own.contains(e.toLowerCase()))));
    unawaited(ensureGuardFolders());
  }

  Set<String> get _contactEmails => {for (final c in contacts) for (final e in c.emails) e.trim().toLowerCase()};

  bool _guardHolds(GuardPrefs g, MessageSummary m) {
    final own = {for (final a in allAccounts) a.email.toLowerCase()};
    final cts = _contactEmails;
    return g.shouldHold(
      fromEmail: m.from.email,
      date: m.date,
      seen: m.isSeen,
      reply: (m.inReplyTo ?? '').isNotEmpty,
      known: (e) => own.contains(e) || cts.contains(e) || isBlocked(e),
    );
  }

  Future<void> _moveToGuard(List<MessageSummary> list) async {
    var n = 0;
    for (final m in list) {
      try {
        final f = await service.guardFolder(m.accountId);
        await move(m.ref, f.path);
        n++;
      } catch (_) {}
    }
    if (n > 0) ProtectStats(cloud.store).countHeld(n);
  }

  /// Ordner „Sender Guard“ aller Postfächer (Konto-ID, Ordner)
  List<(String, Folder)> get _guardFolders => [
        for (final a in accounts)
          for (final f in store.folders(a.id))
            if (f.isSenderGuard) (a.id, f),
      ];

  /// Beim Einschalten: Ordner „Sender Guard“ in jedem Postfach gleich anlegen (erscheint auch leer)
  final _guardMade = <String>{};
  Future<void> ensureGuardFolders() async {
    if (!isPro || !guardPrefs.on) return;
    for (final a in accounts) {
      if (a.isPop || _guardMade.contains(a.id) || store.folders(a.id).isEmpty) continue;
      if (store.folders(a.id).any((f) => f.isSenderGuard)) continue;
      _guardMade.add(a.id);
      try {
        await service.guardFolder(a.id);
      } catch (_) {
        _guardMade.remove(a.id);
      }
    }
  }

  /// Wartende Mails in allen Postfächern
  int get guardWaiting {
    if (!isPro) return 0;
    var n = 0;
    for (final a in accounts) {
      for (final f in store.folders(a.id)) {
        if (f.isSenderGuard) n += f.totalCount;
      }
    }
    return n;
  }

  /// Erster Sender-Guard-Ordner mit wartenden Mails (zum Öffnen aus dem Hinweis)
  Folder? get guardFolderWithMail {
    for (final a in accounts) {
      for (final f in store.folders(a.id)) {
        if (f.isSenderGuard && f.totalCount > 0) return f;
      }
    }
    return null;
  }

  bool inSenderGuard(MessageRef ref) => store.folder(ref.accountId, ref.folderPath)?.isSenderGuard ?? false;

  /// Durchlassen: Absender zulassen, seine wartenden Mails (alle Postfächer) zurück in den Posteingang
  Future<void> guardLet(String email) async {
    final e = email.trim().toLowerCase();
    setGuardPrefs(guardPrefs.allowAll([e]));
    for (final a in accounts) {
      if (a.isPop) continue;
      final inbox = store.folderByRole(a.id, FolderRole.inbox);
      if (inbox == null) continue;
      for (final f in store.folders(a.id)) {
        if (!f.isSenderGuard) continue;
        for (final m in store.messages(a.id, f.path, limit: 2000)) {
          if (m.from.email.toLowerCase() == e) await move(m.ref, inbox.path);
        }
      }
    }
  }

  /// Blockieren: wie „Absender blockieren“ (künftig Spam) und diese Mail in den Spam-Ordner
  Future<void> guardBlock(MessageRef ref, String email) async {
    await blockSender(email, true);
    final junk = store.folderByRole(ref.accountId, FolderRole.junk);
    if (junk != null) await move(ref, junk.path);
  }

  Timer? _guardTimer;
  String? _guardSig;
  void _scheduleGuardSync() {
    _guardTimer?.cancel();
    _guardTimer = Timer(const Duration(seconds: 2), () {
      // Profilwechsel/Abmelden: Datenbank ist dann schon zu („Bad state: database has already been closed“)
      if (_disposed || store.isClosed) return;
      unawaited(syncGuard());
    });
  }

  /// Push-Dienst: Konten (bei „an“ alle Postfächer) + Hashes der zugelassenen Adressen
  Future<void> syncGuard() async {
    if (_disposed || store.isClosed || !cloud.isSignedIn) return;
    final g = guardPrefs;
    final active = g.on && g.seeded && isPro;
    final ids = active
        ? [for (final a in allAccounts) if (!a.isPop && !a.mailOff) PushCrypto.accountId(a.email, a.imap.host)]
        : <String>[];
    final emails = {...g.allow.keys, ..._contactEmails, for (final a in allAccounts) a.email.toLowerCase()};
    final allow = active ? [for (final e in emails.take(20000)) quietHash(e)] : <String>[];
    // nur bei Änderungen hochladen (Einstellungen ändern sich oft aus anderen Gründen)
    final sig = '${ids.join(',')}|${allow.length}|${allow.isEmpty ? '' : quietHash(allow.join())}';
    if (sig == _guardSig) return;
    try {
      await cloud.api.put('/v1/push/guard', {'accounts': ids, 'allow': allow});
      _guardSig = sig;
    } catch (_) {}
  }

  /// Mails blockierter Absender aus den Posteingängen in den Spam-Ordner
  Future<int> sweepBlocked({String? only}) async {
    if (!isPro) return 0;
    final blocked = blockedSenders;
    if (only == null && blocked.isEmpty) return 0;
    var n = 0;
    for (final a in accounts) {
      if (a.isPop) continue;
      final inbox = store.folderByRole(a.id, FolderRole.inbox);
      final junk = store.folderByRole(a.id, FolderRole.junk);
      if (inbox == null || junk == null) continue;
      for (final m in store.messages(a.id, inbox.path, limit: 2000)) {
        final f = m.from.email.toLowerCase();
        if (only != null ? f == only : blocked.containsKey(f)) {
          await move(m.ref, junk.path);
          n++;
        }
      }
    }
    return n;
  }

  /// Fenster hat den Fokus (Desktop) – nur dann ist eine neue Mail „schon gesehen“.
  bool isFocused = true;

  void setFocused(bool value) => isFocused = value;

  void setForeground(bool value) {
    if (isForeground == value) return;
    isForeground = value;
    if (!value) {
      _backgroundSince = DateTime.now();
      _resumeTimer?.cancel();
      return;
    }
    // iPhone nach Ruhezustand/Sperre: vorher lief hier alles gleichzeitig los (Verbindungen, Mail- und Cloud-Abgleich,
    // Aufräumen, geplante Mails) – die App reagierte dann mehrere Sekunden nicht. Jetzt zuerst die Oberfläche,
    // danach die Arbeit nacheinander; nach kurzer Pause reicht das Wiederverbinden (IDLE holt Neues selbst).
    final away = _backgroundSince == null ? const Duration(hours: 1) : DateTime.now().difference(_backgroundSince!);
    service.wakeSnoozes();
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(milliseconds: 800), () => unawaited(_afterResume(away)));
  }

  Future<void> _afterResume(Duration away) async {
    bool gone() => _disposed || !isForeground;
    try {
      unawaited(service.restartWatching());
      if (away >= const Duration(seconds: 45)) {
        await refresh(silent: true);
        if (gone()) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (gone()) return;
      await syncCloud();
      if (gone()) return;
      // Termin-Erinnerungen nach längerer Pause neu rechnen (Änderungen auf anderen Geräten, Kalender der Konten)
      final ra = _remindersAt;
      if (ra == null || DateTime.now().difference(ra) > const Duration(minutes: 30)) scheduleEventReminders(delay: const Duration(seconds: 2));
      await sweepExpired();
      await _sendDue();
    } catch (_) {}
  }

  /// Benachrichtigt nur über Mails von Personen und über Erinnerungen.
  void _onNewMail(SyncReport report) {
    if (report.newInboxMessages.isEmpty) return;
    // gerade angekommen: Rand in der Liste pulsiert dreimal (wie im Webmailer)
    FreshMail.note([for (final m in report.newInboxMessages) FreshMail.keyOf(m.accountId, m.folderPath, m.uid)]);
    MailNotifications.instance.note('detected');
    // Regeln, die Angaro selbst anwendet (Mailserver ohne Sieve) – verschobene Mails melden sich nicht
    _applyLocalRules(report);
    if (report.newInboxMessages.isEmpty) return MailNotifications.instance.note('rules');
    // Pro: Sender Guard – Rückfall, falls der Push-Dienst nicht schneller war
    if (isPro) {
      final g = guardPrefs;
      if (g.on && g.seeded) {
        final held = [for (final m in report.newInboxMessages) if (_guardHolds(g, m)) m];
        if (held.isNotEmpty) {
          report.newInboxMessages.removeWhere(held.contains);
          unawaited(_moveToGuard(held));
          if (report.newInboxMessages.isEmpty) return MailNotifications.instance.note('guard');
        }
      }
    }
    // Pro: blockierte Absender → Spam, blockierte und stumme melden sich nicht
    if (isPro) {
      if (report.newInboxMessages.any((m) => isBlocked(m.from.email))) unawaited(sweepBlocked());
      if (expiringSenders.isNotEmpty) unawaited(sweepExpired());
      report.newInboxMessages.removeWhere((m) => isQuiet(m.from.email));
      if (report.newInboxMessages.isEmpty) return MailNotifications.instance.note('quiet');
    }
    final sel = selection;
    final visible = sel is InboxSelection && sel.kind == MailKind.all;
    if (DesktopTray.supported) {
      // Windows: den echten Fensterzustand fragen – Ereignisse beim Verstecken in den Infobereich sind unzuverlässig
      unawaited(DesktopTray.instance.windowActive().then((active) async {
        if (active && visible && !report.isReminder) {
          MailNotifications.instance.note('foreground');
          return;
        }
        if (!active) unawaited(DesktopTray.instance.attention(report.newInboxMessages.length));
        await MailNotifications.instance.showNewMail(report, account(report.accountId));
      }));
      return;
    }
    if (isForeground && isFocused && visible && !report.isReminder) return MailNotifications.instance.note('foreground');
    unawaited(MailNotifications.instance.showNewMail(report, account(report.accountId)));
  }

  /// Lokale Regeln je Konto-Adresse (Einstellungen → Regeln, wenn der Server kein Sieve kann)
  List<Object?> localRules(String email) => (settingsDoc('localRules')[email.toLowerCase()] as List?) ?? const [];

  void setLocalRules(String email, List<Map<String, Object?>> rules) =>
      setSettingsDoc('localRules', {...settingsDoc('localRules'), email.toLowerCase(): rules});

  void _applyLocalRules(SyncReport report) {
    if (!has(Extension.rules)) return;
    final acc = account(report.accountId);
    if (acc == null) return;
    final rules = localRules(acc.email);
    if (rules.isEmpty) return;
    final moved = <MessageSummary>[];
    for (final m in report.newInboxMessages) {
      final a = LocalRules.evaluate(rules, m);
      if (a.isEmpty) continue;
      if (a.seen) unawaited(_guard(service.setSeen(m.ref, true)));
      if (a.flag) unawaited(_guard(service.setFlagged(m.ref, true)));
      if (a.fileinto != null && a.fileinto != m.folderPath && store.folder(m.accountId, a.fileinto!) != null) {
        moved.add(m);
        unawaited(_guard(service.move(m.ref, a.fileinto!)));
      } else if (a.seen) {
        moved.add(m); // gelesen markiert → keine Benachrichtigung
      }
    }
    report.newInboxMessages.removeWhere(moved.contains);
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _widgetCalTimer?.cancel();
    _weeklyTimer?.cancel();
    _safetyTimer?.cancel();
    _hitsTimer?.cancel();
    _guardTimer?.cancel();
    _eventTimer?.cancel();
    _commitTimer?.cancel();
    _reloadTimer?.cancel();
    listScrolling.removeListener(_afterScroll); // sonst lädt ein alter Controller (Profilwechsel) nach dem Scrollen neu
    _wakeTimer?.cancel();
    _birthdayTimer?.cancel();
    _scheduledTimer.cancel();
    _cloudTimer.cancel();
    _protectTimer.cancel();
    _liveTimer?.cancel();
    _resumeTimer?.cancel();
    _safetyResumeTimer?.cancel();
    _cloudSub.cancel();
    _lostSub.cancel();
    _avatarSub.cancel();
    _avatarTimer?.cancel();
    _lifecycle?.dispose();
    _storeSub.cancel();
    _syncSub.cancel();
    _mailSub.cancel();
    errors.dispose();
    super.dispose();
  }
}
