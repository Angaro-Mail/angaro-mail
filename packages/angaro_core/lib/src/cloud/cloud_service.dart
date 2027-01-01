import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show SHA1Digest, SHA256Digest;
import 'package:synchronized/synchronized.dart';

import '../chapar.dart';
import '../contacts.dart';
import '../credential_store.dart';
import '../diag_log.dart';
import '../extensions.dart';
import '../mail_service.dart';
import '../mail_store.dart';
import '../models.dart';
import '../oauth.dart';
import '../smart.dart';
import '../protect_stats.dart';
import 'cloud_api.dart';
import 'crypto.dart';
import 'passkey.dart';
import 'push_crypto.dart';
import '../l10n.dart';

/// Sicherer Schlüssel-Wert-Speicher (Keychain & Co.) für Sitzung und Schlüssel.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class InMemorySecretStore implements SecretStore, CredentialStore {
  final _v = <String, String>{};

  @override
  Future<void> delete(String key) async => _v.remove(key);
  @override
  Future<String?> read(String key) async => _v[key];
  @override
  Future<void> write(String key, String value) async => _v[key] = value;

  @override
  Future<void> deletePassword(String accountId) => delete('pw.$accountId');
  @override
  Future<String?> readPassword(String accountId) => read('pw.$accountId');
  @override
  Future<void> writePassword(String accountId, String password) => write('pw.$accountId', password);
}

/// Nach "Passwort vergessen" + Mail-Code: nächster Schritt.
class ResetChallenge {
  ResetChallenge(this.email, this.resetToken, this.encSalt, this.iterations, this.wrappedDekRecovery);

  final String email;
  final String resetToken;
  final String encSalt;
  final int iterations;
  final String? wrappedDekRecovery;

  bool get canRecover => wrappedDekRecovery != null;
}

/// Angaro-Konto: Anmeldung, verschlüsselter Abgleich, Pro-Status, KI.
///
/// Das Konto ist optional – ohne Anmeldung funktioniert Angaro Free lokal.
class CloudService {
  CloudService({
    required this.store,
    required this.secrets,
    required this.deviceName,
    String baseUrl = CloudApi.defaultUrl,
    CloudApi? api,
  }) : api = api ?? CloudApi(baseUrl) {
    _localSub = store.localChanges.listen((_) => _scheduleSync());
  }

  final MailStore store;
  final SecretStore secrets;

  /// Profile pro Angaro-Konto (App): Anmelden schreibt nur die Sitzung. Abgleich und Übernahme lokaler Daten
  /// macht erst die Umgebung des Kontos ([startProfile]) – so landet nie etwas aus einem Profil in einem anderen.
  bool profileMode = false;
  bool _deferred = false;

  /// Für den Abgleich der Mail-Konten (ohne: Konten werden nicht übernommen).
  MailService? mail;
  final String deviceName;
  final CloudApi api;

  late final StreamSubscription<(String, String)> _localSub;
  final _lock = Lock();
  final _changes = StreamController<void>.broadcast();
  Timer? _debounce;
  Uint8List? _dek;
  String? _email;
  String? _userId;
  Entitlements _entitlements = Entitlements.free;

  /// Zustand hat sich geändert (Anmeldung, Pro-Status, Abgleich).
  Stream<void> get changes => _changes.stream;

  /// Server hat die Sitzung beendet (z. B. „Alle Geräte abmelden“, Konto gesperrt).
  final _sessionLost = StreamController<void>.broadcast();
  Stream<void> get sessionLost => _sessionLost.stream;

  /// Vom Server mit „lokale Daten löschen“ abgemeldet (Admin, verlorenes Gerät): die App entfernt das Profil
  bool wipeRequested = false;

  bool get isSignedIn => api.token != null && _dek != null;
  String? get email => _email;
  String? get userId => _userId;
  Entitlements get entitlements => _entitlements;
  DateTime? lastSync;
  String? lastError;

  /// Fehlercode des letzten Abgleichs, z. B. `email_unverified`
  String? lastErrorCode;

  static const _kToken = 'angaro.cloud.token';
  static const _kDek = 'angaro.cloud.dek';
  static const _kEmail = 'angaro.cloud.email';
  static const _kUser = 'angaro.cloud.user';
  static const _kDevice = 'angaro.cloud.device';

  // ------------------------------------------------------------ Start

  /// Gespeicherte Sitzung laden (beim App-Start).
  Future<void> restore() async {
    final token = await secrets.read(_kToken);
    final dek = await secrets.read(_kDek);
    final cached = store.kvGet('cloud.entitlements');
    if (cached != null) _entitlements = Entitlements.fromMe(jsonDecode(cached) as Map<String, Object?>);
    if (token == null || dek == null || token.isEmpty || dek.isEmpty) {
      _notify();
      return;
    }
    api.token = token;
    _dek = base64Decode(dek);
    _email = await secrets.read(_kEmail);
    _userId = await secrets.read(_kUser);
    // Geräte von vor dem Kontowechsel-Schutz: die angemeldete Sitzung besitzt die lokalen Daten
    if (store.kvGet(_kOwner) == null && _userId != null) _setOwner();
    _notify();
  }

  // ------------------------------------------------ Kontowechsel-Schutz
  // Die lokalen Daten (Mail-Konten mit Zugangsdaten, Kontakte, Einstellungen) gehören dem Angaro-Konto,
  // das sie hochgeladen hat. Meldet sich ein anderes Konto an, wird nichts hochgeladen, bis die App
  // entschieden hat: entfernen (anderes Konto) oder übernehmen (vorher ohne Angaro-Konto eingerichtet).
  static const _kOwner = 'cloud.owner', _kOwnerEmail = 'cloud.ownerEmail';

  void _setOwner() {
    store.kvSet(_kOwner, _userId);
    store.kvSet(_kOwnerEmail, _email);
  }

  /// Angaro-Konto, dem die Daten auf dem Gerät gehören, wenn es ein anderes als das angemeldete ist
  String? get deviceDataOwnerEmail {
    final owner = store.kvGet(_kOwner);
    return owner != null && owner != _userId ? (store.kvGet(_kOwnerEmail) ?? '?') : null;
  }

  /// Wartet eine Entscheidung? (dann gleicht [sync] nichts ab)
  bool get deviceDataPending => isSignedIn && store.kvGet(_kOwner) != null && store.kvGet(_kOwner) != _userId
      || isSignedIn && store.kvGet('cloud.adopt') == '1';

  /// Nach der Anmeldung: lokale Daten übernehmen oder Entscheidung verlangen
  void _claimDevice({bool adoptUnknown = false}) {
    final owner = store.kvGet(_kOwner);
    final hasLocal = store.accounts().isNotEmpty;
    if (owner != null && owner != _userId && (hasLocal || store.hasPersonalDocs)) {
      throw DeviceDataConflict(store.kvGet(_kOwnerEmail) ?? '?');
    }
    if (owner == null && hasLocal && !adoptUnknown) {
      store.kvSet('cloud.adopt', '1');
      throw DeviceDataConflict(null);
    }
    store.kvSet('cloud.adopt', null);
    _setOwner();
    store.kvSet('cloud.cursor', null);
    store.markAllForSync();
  }

  /// Profilmodus: nach der Anmeldung (Sitzung steht schon) in der Umgebung des Kontos starten.
  /// [adopt]: die Daten dieses Profils gehören neu zu diesem Konto (Gerät lief bisher ohne Angaro-Konto) → hochladen.
  Future<void> startProfile({bool adopt = false}) async {
    _requireSession();
    _deferred = false;
    store.kvSet('cloud.adopt', null);
    _setOwner();
    store.kvSet('cloud.cursor', null);
    if (adopt) store.markAllForSync();
    try {
      await sync();
    } on CloudException catch (e) {
      if (e.code != 'email_unverified') rethrow;
    }
  }

  /// Vor dem Abmelden (dabei werden alle Daten vom Gerät entfernt): was liegt nur hier und ginge verloren?
  /// Vorher [sync] versuchen, damit offene Änderungen noch gesichert werden.
  Future<List<LocalOnlyItem>> localOnlyData() async {
    final out = <LocalOnlyItem>[];
    final unverified = lastErrorCode == 'email_unverified';
    if (unverified) out.add(const LocalOnlyItem('unverified'));
    for (final a in store.accounts()) {
      if (a.protocol == IncomingProtocol.pop3) {
        final n = store.messageCountOf(a.id);
        if (n > 0) out.add(LocalOnlyItem('pop3', label: a.email, count: n));
      }
      if (unverified) continue;
      // Schlüsselbund kann hängen oder Fehler werfen – Abmelden darf daran nie scheitern
      Map<String, Object?>? p;
      try {
        p = await _readAccount(a.email.toLowerCase()).timeout(const Duration(seconds: 3));
      } catch (_) {
        p = null;
      }
      if (!store.accountSyncEnabled || p == null || !_hasCredentials(p)) out.add(LocalOnlyItem('account', label: a.email));
    }
    if (!unverified) {
      final pending = store.pendingSync().where((p) => p.collection != 'mail_accounts').length;
      if (pending > 0) out.add(LocalOnlyItem('changes', count: pending));
    }
    final o = store.offlinePending();
    if (o.mails > 0) out.add(LocalOnlyItem('outbox', count: o.mails));
    return out;
  }

  /// Gerät ist leer (nach dem Entfernen beim Abmelden): gehört keinem Angaro-Konto mehr
  void releaseDevice() {
    store.kvSet(_kOwner, null);
    store.kvSet(_kOwnerEmail, null);
    store.kvSet('cloud.adopt', null);
  }

  /// Entscheidung nach [DeviceDataConflict]: [upload] = lokale Daten in dieses Konto übernehmen
  /// (nur wenn sie keinem anderen Angaro-Konto gehören). Sonst hat die App sie vorher entfernt
  /// ([MailStore.wipePersonalData] + Mail-Konten), und es wird nur noch heruntergeladen.
  Future<void> adoptDevice({required bool upload}) async {
    _requireSession();
    final owner = store.kvGet(_kOwner);
    if (upload && owner != null && owner != _userId) throw StateError('fremde Daten werden nie übernommen');
    store.kvSet('cloud.adopt', null);
    if (!upload) store.clearAllPending();
    _setOwner();
    store.kvSet('cloud.cursor', null);
    if (upload) store.markAllForSync();
    await sync();
  }

  /// Kennung dieses Geräts (für „dieses Gerät“ in der Geräteliste).
  Future<String> deviceId() => _deviceId();

  String? _device;

  /// Die Gerätekennung ist kein Geheimnis: Sie liegt in der lokalen Datenbank, damit
  /// kein Schlüsselbund-Dialog (macOS) sie blockieren kann. Ältere Versionen hatten sie
  /// im Schlüsselbund – einmal übernehmen, Fehler oder „Abbrechen“ dort ignorieren.
  Future<String> _deviceId() async {
    if (_device != null) return _device!;
    var id = store.kvGet(_kDevice);
    if (id == null || id.isEmpty) {
      try {
        id = await secrets.read(_kDevice);
      } catch (_) {
        id = null;
      }
      id ??= newUuid();
      store.kvSet(_kDevice, id);
    }
    return _device = id;
  }

  // ----------------------------------------------------------- Konto

  /// Legt ein Konto an. Liefert den Wiederherstellungscode – der Nutzer muss
  /// ihn aufbewahren, sonst sind die Daten nach "Passwort vergessen" verloren.
  Future<String> register(String email, String password) async {
    final salt = AngaroCrypto.newSalt();
    const iterations = AngaroCrypto.defaultIterations;
    final master = await AngaroCrypto.deriveMaster(password, salt, iterations);
    final dek = AngaroCrypto.randomBytes(32);
    final recovery = AngaroCrypto.newRecoveryCode();
    final res = await api.post('/v1/auth/register', {
      'email': email,
      'authHash': AngaroCrypto.authHash(master),
      'encSalt': salt,
      'iterations': iterations,
      'wrappedDek': AngaroCrypto.encrypt(AngaroCrypto.kek(master), dek),
      'wrappedDekRecovery': AngaroCrypto.encrypt(AngaroCrypto.recoveryKey(recovery), dek),
      'deviceId': await _deviceId(),
      'deviceName': deviceName,
    });
    await _startSession(res, dek);
    // vorhandene lokale Daten hochladen – außer sie gehören einem anderen Angaro-Konto (DeviceDataConflict)
    // Gehören sie einem anderen Konto, fragt die App danach ([deviceDataPending]) – der Wiederherstellungscode
    // muss trotzdem zurückkommen, darum hier nicht werfen
    if (profileMode) {
      _deferred = true; // die App wechselt ins Profil des neuen Kontos
      return recovery;
    }
    try {
      _claimDevice(adoptUnknown: true);
    } on DeviceDataConflict {
      // entscheidet die App
    }
    unawaited(sync().catchError((_) {}));
    return recovery;
  }

  /// [totp]: Code aus der Authenticator-App (Zwei-Faktor-Anmeldung), wenn der Server ihn verlangt
  /// (CloudException mit code `totp_required` bzw. `totp_invalid`).
  Future<void> login(String email, String password, {String? totp}) async {
    final pre = await api.post('/v1/auth/prelogin', {'email': email});
    final master =
        await AngaroCrypto.deriveMaster(password, pre['encSalt']! as String, pre['iterations']! as int);
    final res = await api.post('/v1/auth/login', {
      'email': email,
      'authHash': AngaroCrypto.authHash(master),
      'deviceId': await _deviceId(),
      'deviceName': deviceName,
      if (totp != null && totp.trim().isNotEmpty) 'totp': totp.trim(),
    });
    final dek = AngaroCrypto.decrypt(AngaroCrypto.kek(master), res['wrappedDek']! as String);
    await _startSession(res, dek);
    if (profileMode) {
      _deferred = true; // die App wechselt ins Profil des Kontos
      return;
    }
    _claimDevice();
    try {
      await sync();
    } on CloudException catch (e) {
      // Angemeldet, aber E-Mail noch nicht bestätigt → Hinweis in den Einstellungen (lastErrorCode)
      if (e.code != 'email_unverified') rethrow;
    }
  }

  Future<void> _startSession(Map<String, Object?> res, Uint8List dek) async {
    api.token = res['token']! as String;
    _dek = dek;
    final user = res['user']! as Map<String, Object?>;
    _email = user['email']! as String;
    _userId = user['id']! as String;
    await secrets.write(_kToken, api.token!);
    await secrets.write(_kDek, base64Encode(dek));
    await secrets.write(_kEmail, _email!);
    await secrets.write(_kUser, _userId!);
    _setEntitlements(res);
  }

  Future<void> logout() async {
    try {
      if (api.token != null) await api.post('/v1/auth/logout').timeout(const Duration(seconds: 8));
    } catch (_) {
      // offline, Zeitüberschreitung oder Serverfehler: lokal trotzdem abmelden
    }
    await _clearSession();
  }

  Future<void> _clearSession() async {
    api.token = null;
    _dek = null;
    _email = null;
    _userId = null;
    _entitlements = Entitlements.free;
    store.kvSet('cloud.cursor', null);
    store.kvSet('cloud.entitlements', null);
    store.clearAllPending();
    // Jeden Schlüssel einzeln löschen – ein Schlüsselbund-Fehler darf die alte
    // Sitzung nicht stehen lassen (sonst wäre man nach dem Neustart wieder „angemeldet“)
    for (final k in [_kToken, _kDek, _kEmail, _kUser]) {
      try {
        await secrets.delete(k);
      } catch (_) {
        try {
          await secrets.write(k, '');
        } catch (_) {}
      }
    }
    _notify();
  }

  Future<void> changePassword(String oldPassword, String newPassword) async {
    _requireSession();
    final pre = await api.post('/v1/auth/prelogin', {'email': _email});
    final oldMaster =
        await AngaroCrypto.deriveMaster(oldPassword, pre['encSalt']! as String, pre['iterations']! as int);
    final salt = AngaroCrypto.newSalt();
    final master = await AngaroCrypto.deriveMaster(newPassword, salt, AngaroCrypto.defaultIterations);
    await api.post('/v1/auth/password', {
      'authHash': AngaroCrypto.authHash(oldMaster),
      'newAuthHash': AngaroCrypto.authHash(master),
      'encSalt': salt,
      'iterations': AngaroCrypto.defaultIterations,
      'wrappedDek': AngaroCrypto.encrypt(AngaroCrypto.kek(master), _dek!),
    });
  }

  Future<void> requestReset(String email) => api.post('/v1/auth/reset/request', {'email': email});

  Future<ResetChallenge> verifyReset(String email, String code) async {
    final r = await api.post('/v1/auth/reset/verify', {'email': email, 'code': code});
    return ResetChallenge(email, r['resetToken']! as String, r['encSalt']! as String,
        r['iterations']! as int, r['wrappedDekRecovery'] as String?);
  }

  /// Neues Passwort setzen. Mit [recoveryCode] bleiben die Daten erhalten;
  /// ohne werden sie gelöscht. Liefert einen neuen Wiederherstellungscode.
  Future<String> finishReset(ResetChallenge c, String newPassword, {String? recoveryCode, String? totp}) async {
    Uint8List dek;
    var wipe = false;
    if (recoveryCode != null && c.wrappedDekRecovery != null) {
      try {
        dek = AngaroCrypto.decrypt(AngaroCrypto.recoveryKey(recoveryCode), c.wrappedDekRecovery!);
      } on CryptoException {
        throw CloudException(400, 'invalid_recovery', CoreText.current.invalidRecoveryCode);
      }
    } else {
      dek = AngaroCrypto.randomBytes(32);
      wipe = true;
    }
    final salt = AngaroCrypto.newSalt();
    final master = await AngaroCrypto.deriveMaster(newPassword, salt, AngaroCrypto.defaultIterations);
    final recovery = AngaroCrypto.newRecoveryCode();
    final res = await api.post('/v1/auth/reset/finish', {
      'resetToken': c.resetToken,
      'authHash': AngaroCrypto.authHash(master),
      'encSalt': salt,
      'iterations': AngaroCrypto.defaultIterations,
      'wrappedDek': AngaroCrypto.encrypt(AngaroCrypto.kek(master), dek),
      'wrappedDekRecovery': AngaroCrypto.encrypt(AngaroCrypto.recoveryKey(recovery), dek),
      'wipe': wipe,
      'deviceId': await _deviceId(),
      'deviceName': deviceName,
      if (totp != null && totp.trim().isNotEmpty) 'totp': totp.trim(),
    });
    await _startSession(res, dek);
    if (profileMode) {
      _deferred = true; // die App wechselt ins Profil des Kontos
      return recovery;
    }
    try {
      _claimDevice();
      await sync();
    } on DeviceDataConflict {
      // entscheidet die App ([deviceDataPending]) – den neuen Wiederherstellungscode trotzdem zurückgeben
    }
    return recovery;
  }

  /// Konto und alle Cloud-Daten löschen (lokale Mails bleiben).
  Future<void> deleteAccount(String password) async {
    _requireSession();
    final pre = await api.post('/v1/auth/prelogin', {'email': _email});
    final master =
        await AngaroCrypto.deriveMaster(password, pre['encSalt']! as String, pre['iterations']! as int);
    await api.post('/v1/me/delete', {'authHash': AngaroCrypto.authHash(master)});
    await _clearSession();
  }

  /// Verlauf im persönlichen Bereich: Liste von {at, kind, product?, source?, device?, until?}, neueste zuerst
  Future<List<Map<String, Object?>>> history() async {
    _requireSession();
    final r = await _guarded(() => api.get('/v1/me/history'));
    return [for (final e in (r['events'] as List? ?? const [])) (e as Map).cast<String, Object?>()];
  }

  Future<Map<String, Object?>> me() async {
    _requireSession();
    final r = await _guarded(() => api.get('/v1/me'));
    _setEntitlements(r);
    return r;
  }

  /// Free-Kontingente des Monats (wie Webmailer `/v1/quota`): pro, peyk/later {used, limit}, accounts {limit}, safety {warned, danger}
  Future<Map<String, Object?>> quota() async {
    _requireSession();
    return _guarded(() => api.get('/v1/quota'));
  }

  /// Leak Alert (Pro): Zustand mit Einstellungen, Adressen, Funden und Risikowert (= Website Konto → Leak Alert)
  Future<Map<String, Object?>> leakState(String lang) async {
    _requireSession();
    return _guarded(() => api.get('/v1/leak?lang=${Uri.encodeQueryComponent(lang)}'));
  }

  /// Einstellungen ändern (`on`, `login`, `angaro`, `chapar`, `push`, `mail`, `accounts`); `started` = Prüfung läuft
  Future<Map<String, Object?>> leakSave(Map<String, Object?> prefs) async {
    _requireSession();
    return _guarded(() => api.put('/v1/leak', prefs));
  }

  Future<void> leakCheck() async {
    _requireSession();
    await _guarded(() => api.post('/v1/leak/check'));
  }

  Future<void> leakDone(String id, bool done) async {
    _requireSession();
    await _guarded(() => api.post('/v1/leak/${Uri.encodeComponent(id)}/done', {'done': done}));
  }

  Future<void> leakDelete() async {
    _requireSession();
    await _guarded(() => api.delete('/v1/leak'));
  }

  /// Pwned Passwords (k-Anonymität, = web/lib/pwned.ts): nur die ersten 5 Zeichen des SHA-1-Werts verlassen
  /// das Gerät. Liefert, wie oft das Passwort in Datenlecks vorkommt (0 = nicht gefunden).
  Future<int> pwnedCount(String password) async {
    _requireSession();
    final hash = SHA1Digest()
        .process(Uint8List.fromList(utf8.encode(password)))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    final r = await _guarded(() => api.get('/v1/pwned/${hash.substring(0, 5)}'));
    final rest = hash.substring(5);
    for (final line in (r['range'] as String? ?? '').split('\n')) {
      final i = line.indexOf(':');
      if (i > 0 && line.substring(0, i).trim().toUpperCase() == rest) return int.tryParse(line.substring(i + 1).trim()) ?? 1;
    }
    return 0;
  }

  /// Monatsrückblick: `last`/`current` (Zahlen je Monat), `mail` (Rückblick per Mail an)
  Future<Map<String, Object?>> recap() async {
    _requireSession();
    return _guarded(() => api.get('/v1/recap?month=${_localMonth()}'));
  }

  /// Monat nach der Uhr des Geräts (JJJJ-MM)
  static String _localMonth() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}';
  }

  Future<void> recapMail(bool on) async {
    _requireSession();
    await _guarded(() => api.put('/v1/recap', {'on': on, 'mail': on}));
  }

  /// Freunde einladen: eigener Link und Zähler (`code`, `url`, `rewarded`, `pending`)
  Future<Map<String, Object?>> referral() async {
    _requireSession();
    return _guarded(() => api.get('/v1/referral'));
  }

  // ------------------------------------------------ Familie & Team

  /// Stand: `seats`, `owner`, `members` [{email, status}], `memberOf` {ownerId, ownerEmail, active}, `invites` [{ownerId, ownerEmail}]
  Future<Map<String, Object?>> family() async {
    _requireSession();
    return _guarded(() => api.get('/v1/family'));
  }

  Future<void> familyInvite(String email) async {
    _requireSession();
    await _guarded(() => api.post('/v1/family/invite', {'email': email}));
  }

  Future<void> familyRemove(String email) async {
    _requireSession();
    await _guarded(() => api.delete('/v1/family/members/${Uri.encodeComponent(email)}'));
  }

  Future<void> familyAccept(String ownerId) async {
    _requireSession();
    _setEntitlements(await _guarded(() => api.post('/v1/family/accept', {'ownerId': ownerId})));
  }

  Future<void> familyDecline(String ownerId) async {
    _requireSession();
    await _guarded(() => api.post('/v1/family/decline', {'ownerId': ownerId}));
  }

  Future<void> familyLeave() async {
    _requireSession();
    _setEntitlements(await _guarded(() => api.post('/v1/family/leave', {})));
  }

  // ------------------------------------------------------------ Passkeys

  Future<List<PasskeyInfo>> passkeys() async {
    _requireSession();
    final r = await _guarded(() => api.get('/v1/passkeys'));
    return [for (final p in (r['passkeys'] as List? ?? const [])) PasskeyInfo.fromJson((p as Map).cast<String, Object?>())];
  }

  Future<void> deletePasskey(String id) async {
    _requireSession();
    await _guarded(() => api.delete('/v1/passkeys/${Uri.encodeComponent(id)}'));
  }

  /// Passkey hinzufügen – mit dem aktuellen Passwort bestätigt. Der Datenschlüssel wird mit dem
  /// PRF-Ergebnis des Passkeys verpackt; Angaro Cloud speichert nur das Paket.
  Future<void> addPasskey(String password, PasskeyClient client, {required String name}) async {
    _requireSession();
    final pre = await api.post('/v1/auth/prelogin', {'email': _email});
    final master = await AngaroCrypto.deriveMaster(password, pre['encSalt']! as String, pre['iterations']! as int);
    final authHash = AngaroCrypto.authHash(master);
    // Passwort prüfen, bevor das System nach dem Passkey fragt
    await _guarded(() => api.post('/v1/auth/password/check', {'authHash': authHash}));
    final o = await _guarded(() => api.post('/v1/passkeys/register/options', {}));
    final options = (o['options']! as Map).cast<String, Object?>();
    final salt = AngaroCrypto.passkeyPrfSalt;
    final created = await client.create(options, salt);
    var prf = created.prf;
    // Manche Systeme liefern das PRF-Ergebnis erst bei der Anmeldung: einmal mit genau diesem Passkey abfragen
    if (prf == null) {
      final rp = (options['rp'] as Map?)?.cast<String, Object?>();
      final probe = await client.get({
        'challenge': base64Url.encode(AngaroCrypto.randomBytes(32)).replaceAll('=', ''),
        'rpId': rp?['id'],
        'userVerification': 'required',
      }, salt, credentialId: created.response['id'] as String?);
      prf = probe.prf;
    }
    if (prf == null || prf.isEmpty) throw PasskeyException('no_prf');
    final wrapped = AngaroCrypto.encrypt(AngaroCrypto.passkeyWrapKey(prf), _dek!);
    await _guarded(() => api.post('/v1/passkeys/register', {
          'challengeId': o['challengeId'],
          'response': created.response,
          'wrappedDek': wrapped,
          'authHash': authHash,
          'name': name,
        }));
  }

  /// Mit Passkey anmelden (ohne E-Mail und Passwort). Ein Passkey mit Gerätesperre gilt
  /// bereits als zweiter Faktor.
  Future<void> loginWithPasskey(PasskeyClient client) async {
    final o = await api.post('/v1/auth/passkey/options', {});
    final options = (o['options']! as Map).cast<String, Object?>();
    final r = await client.get(options, AngaroCrypto.passkeyPrfSalt);
    if (r.prf == null || r.prf!.isEmpty) throw PasskeyException('no_prf');
    final res = await api.post('/v1/auth/passkey/login', {
      'challengeId': o['challengeId'],
      'response': r.response,
      'deviceId': await _deviceId(),
      'deviceName': deviceName,
    });
    final Uint8List dek;
    try {
      dek = AngaroCrypto.decrypt(AngaroCrypto.passkeyWrapKey(r.prf!), res['wrappedDek']! as String);
    } on CryptoException {
      throw PasskeyException('no_prf', 'unwrap');
    }
    await _startSession(res, dek);
    if (profileMode) {
      _deferred = true; // die App wechselt ins Profil des Kontos
      return;
    }
    _claimDevice();
    try {
      await sync();
    } on CloudException catch (e) {
      if (e.code != 'email_unverified') rethrow;
    }
  }

  // ------------------------------------------------ Selbstheilung

  final _reported = <String, DateTime>{};

  /// Fehler der App an Angaro Cloud melden (ohne Mail-Inhalte; Adressen entfernt der Server).
  /// Gleiche Meldung höchstens alle 10 Minuten; Fehler beim Melden werden verschluckt.
  Future<void> reportError(String message, {String? detail}) async {
    DiagLog.add(message);
    final key = message.length > 200 ? message.substring(0, 200) : message;
    final last = _reported[key];
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
    _reported[key] = DateTime.now();
    try {
      await api.post('/v1/errors', {
        'source': 'app',
        'message': message.length > 900 ? message.substring(0, 900) : message,
        if (detail != null) 'detail': detail.length > 4000 ? detail.substring(0, 4000) : detail,
        // „1.0.14 (43) windows“ – Build und Plattform zeigen, ob ein Fehler schon behoben ist
        'version': '${AngaroVersion.current} (${AngaroVersion.build}) ${CloudApi.clientPlatform}',
      });
    } catch (_) {
      // offline – nicht weiter schlimm
    }
  }

  /// „Problem melden“: Beschreibung und Diagnosedaten an Angaro Cloud. Mit bestätigtem Angaro-Konto
  /// entsteht zusätzlich ein Support-Ticket – Rückgabe dann dessen Nummer. [email]: Antwortadresse ohne Anmeldung.
  Future<int?> reportProblem({required String message, String? email, String? lang, Map<String, Object?>? diagnostics}) async {
    final r = await api.post('/v1/problems', {
      'message': message,
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      'platform': switch (CloudApi.clientPlatform) { 'ipados' => 'ios', final p => p },
      'version': '${AngaroVersion.current} (${AngaroVersion.build}) ${CloudApi.clientPlatform}',
      if (lang != null) 'lang': lang,
      if (diagnostics != null) 'diagnostics': diagnostics,
    });
    return (r['ticket'] as num?)?.toInt();
  }

  /// `true`, wenn [latest] neuer ist als die laufende App (1.2.10 > 1.2.9)
  static bool isNewer(String latest, [String? current]) {
    final a = latest.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final b = (current ?? AngaroVersion.current).split('.').map((x) => int.tryParse(x) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// Bestätigungsmail (Link) erneut senden.
  Future<void> resendVerification() async {
    _requireSession();
    await _guarded(() => api.post('/v1/auth/verify/resend', {}));
  }

  /// E-Mail-Adresse bestätigt? (aus /v1/me)
  static bool emailVerifiedOf(Map<String, Object?> me) => (me['user'] as Map?)?['emailVerified'] != false;

  Future<void> removeDevice(String deviceId) => _guarded(() => api.delete('/v1/devices/$deviceId'));

  // ------------------------------------------------------------ Eigene Profilbilder (je Adresse, freiwillig)

  /// Eigene bestätigte Adressen: {email, shared, image (data:-URL), updatedAt}
  Future<List<Map<String, Object?>>> ownAvatars() async =>
      ((await _guarded(() => api.get('/v1/avatars')))['avatars'] as List? ?? const []).cast<Map<String, Object?>>();

  /// Code an die Adresse schicken lassen (Betreff „Angaro-Bestätigung 123456“)
  Future<void> claimAvatar(String email) => _guarded(() => api.post('/v1/avatars/claim', {'email': email}));
  Future<void> confirmAvatar(String email, String code) =>
      _guarded(() => api.post('/v1/avatars/confirm', {'email': email, 'code': code}));
  Future<void> saveAvatar(String email, String? image, bool shared) =>
      _guarded(() => api.put('/v1/avatars', {'email': email, 'image': image, 'shared': shared}));

  void _setEntitlements(Map<String, Object?> me) {
    _entitlements = Entitlements.fromMe(me);
    store.kvSet('cloud.entitlements', jsonEncode(_entitlements.toJson()));
    _notify();
  }

  void _requireSession() {
    if (!isSignedIn) throw CloudException(401, 'unauthorized', CoreText.current.cloudSignInRequired);
  }

  /// Bei abgelaufener Sitzung lokal abmelden.
  Future<T> _guarded<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on CloudException catch (e) {
      if (e.isUnauthorized || e.code == 'account_blocked') {
        final was = isSignedIn;
        if (e.code == 'device_wipe') wipeRequested = true;
        await _clearSession();
        if (was) _sessionLost.add(null);
      }
      rethrow;
    }
  }

  // ------------------------------------------------------------ Push

  /// Öffentlicher Schlüssel des Push-Dienstes (null = Push nicht eingerichtet).
  Future<String?> pushWorkerKey() async {
    if (!isSignedIn) return null;
    final r = await _guarded(() => api.get('/v1/push/config'));
    final pq = r['pqPublicKey'];
    _pushPq = pq is String && pq.length == 1579 ? pq : null;
    return r['enabled'] == true ? r['publicKey'] as String? : null;
  }

  /// ML-KEM-768-Schlüssel des Push-Dienstes (quantensichere Versiegelung der Zugangsdaten), sonst null
  String? _pushPq;

  /// Zugangsdaten für den Push-Dienst werden quantensicher (ML-KEM-768) versiegelt – gilt nach [pushWorkerKey]
  bool get pushQuantumSafe => _pushPq != null;

  /// Dieses Gerät für Push melden. [scope]: `all` oder `important` (ohne Newsletter).
  Future<void> registerPushDevice({required String token, required String platform, required String publicKey,
      required String lang, String scope = 'all', bool news = true, String sound = 'system'}) async {
    _requireSession();
    await _guarded(() => api.post('/v1/push/devices', {
          'token': token, 'platform': platform, 'publicKey': publicKey, 'lang': lang, 'scope': scope, 'news': news, 'sound': sound,
        }));
  }

  /// Live-Aktivität dieses iPhones (Dynamic Island) melden: Token der laufenden Aktivität (null = keine,
  /// z. B. bei 0 ungelesenen), Start-Token (iOS 17.2: der Push-Dienst darf sie neu starten), aktuelle Zahl
  /// ungelesener Mails sowie Farbe und Texte für einen Start per Push. Ohne Absender oder Betreff.
  /// Antwort: Schlüssel, mit dem das iPhone das Token einer per Push gestarteten Aktivität selbst nachmeldet.
  Future<String?> reportLiveActivity({String? token, String? startToken, int unread = 0, bool alert = true, int? startedAt,
      Map<String, String>? attrs}) async {
    if (!isSignedIn) return null;
    final r = await _guarded(() => api.put('/v1/push/live', {
          'token': token, 'startToken': startToken, 'unread': unread, 'alert': alert,
          if (startedAt != null) 'startedAt': startedAt,
          if (attrs != null) 'attrs': attrs,
        }));
    return r['key'] as String?;
  }

  /// Adresse von Angaro Cloud (für die Rückmeldung des iPhones im Hintergrund)
  String get cloudBaseUrl => api.baseUrl;

  Future<void> unregisterPushDevice() async {
    if (!isSignedIn) return;
    final id = await _deviceId();
    try {
      await _guarded(() => api.delete('/v1/push/devices/${Uri.encodeComponent(id)}'));
    } on CloudException catch (_) {}
  }

  /// Zugangsdaten aller IMAP-Konten für den Push-Dienst versiegeln (nur er kann sie öffnen).
  /// Hochgeladen wird nur bei Änderungen (Vergleichswert bleibt auf dem Gerät).
  Future<void> syncPushAccounts() async {
    final key = await pushWorkerKey();
    final m = mail;
    if (key == null || m == null) return;
    final remote = await _guarded(() => api.get('/v1/push/accounts'));
    final have = {for (final a in (remote['accounts'] as List? ?? const [])) (a as Map)['id'] as String};
    final want = <String>{};
    final hashes = (jsonDecode(store.kvGet('push.hashes') ?? '{}') as Map).cast<String, String>();
    for (final a in store.accounts()) {
      // „E-Mail nutzen“ aus: keine Mitteilungen → vom Push-Dienst entfernen (unten)
      if (a.isPop || a.mailOff) continue;
      final id = PushCrypto.accountId(a.email, a.imap.host);
      want.add(id);
      final stored = await m.credentials.readPassword(a.id);
      // Ohne Zugangsdaten auf diesem Gerät nichts hochladen – sonst würde der Stand der anderen Geräte
      // mit einem leeren Passwort überschrieben (Push-Dienst: „Anmeldefehler“)
      if (stored == null || stored.isEmpty) continue;
      final oauth = OAuthToken.tryParse(stored);
      final plain = jsonEncode({
        'email': a.email, 'userName': a.userName, 'imap': a.imap.toJson(),
        'password': oauth == null ? stored : null, 'oauth': oauth?.toJson(withAccess: false), 'protocol': 'imap',
      });
      // „v2“: einmal alle Konten neu hochladen (eine Mac-App ohne Passwörter hatte leere Zugänge hinterlegt)
      // „pq“: einmal neu hochladen, sobald der Push-Dienst ML-KEM anbietet (quantensicher versiegelt)
      final h = PushCrypto.b64u(SHA256Digest().process(Uint8List.fromList(utf8.encode('$key|v2|${_pushPq != null ? 'pq' : ''}|$plain'))));
      if (have.contains(id) && hashes[id] == h) continue;
      await _guarded(() => api.put('/v1/push/accounts/$id', {'sealed': PushCrypto.sealFor(key, _pushPq, plain, PushCrypto.infoCredentials)}));
      hashes[id] = h;
    }
    for (final id in have.difference(want)) {
      try {
        await _guarded(() => api.delete('/v1/push/accounts/$id'));
        hashes.remove(id);
      } on CloudException catch (_) {}
    }
    store.kvSet('push.hashes', jsonEncode(hashes));
  }

  // ------------------------------------------------------------ Senden planen (Push-Dienst)

  /// Mail beim Push-Dienst einplanen: versiegelt (Mail + SMTP-Zugang), nur der Dienst kann sie öffnen.
  /// Liefert die Auftrags-ID – oder null, wenn kein Push-Dienst da ist (dann sendet ein Gerät).
  Future<String?> scheduleOnServer(OutgoingMessage msg, DateTime at) async {
    if (!isSignedIn) return null;
    final key = await pushWorkerKey();
    final m = mail;
    final a = store.account(msg.accountId);
    if (key == null || m == null || a == null) return null;
    final (raw, recipients, saveSent) = await m.buildRaw(msg);
    final stored = await m.credentials.readPassword(a.id);
    final oauth = OAuthToken.tryParse(stored);
    final plain = jsonEncode({
      'v': 1, 'email': a.email, 'userName': a.userName,
      'password': oauth == null ? stored : null, 'oauth': oauth?.toJson(withAccess: false),
      'smtp': a.smtp.toJson(), 'imap': a.isPop ? null : a.imap.toJson(),
      'raw': base64Encode(raw), 'recipients': recipients, 'saveSent': saveSent,
    });
    final id = newUuid();
    await _guarded(() => api.post('/v1/scheduled', {
          'id': id, 'sendAt': at.millisecondsSinceEpoch, 'sealed': PushCrypto.sealFor(key, _pushPq, plain, PushCrypto.infoScheduled),
        }));
    return id;
  }

  /// Schutz-Statistik: anonyme Tagessummen melden (höchstens alle 2 Minuten)
  Future<void> reportProtect() async {
    if (!isSignedIn) return;
    ProtectStats.flushChecked();
    final p = ProtectStats(store);
    final days = p.pending();
    if (days == null) return;
    await _guarded(() => api.post('/v1/stats/protect', {'days': days}));
    p.sent();
  }

  // ------------------------------------------------ Chapar (Pro): Wegwerf-Empfangsadressen

  Future<ChaparList> chaparList() async => ChaparList.fromJson(await _guarded(() => api.get('/v1/chapar')));

  Future<String> chaparSuggest(String label) async =>
      (await _guarded(() => api.post('/v1/chapar/suggest', {'label': label})))['address'] as String? ?? '';

  /// Neue Adresse; liefert die neue Liste und die angelegte Adresse
  Future<(ChaparList, ChaparAlias)> chaparCreate({required String label, String? address, Object expiresDays = 30, bool notify = false}) async {
    final r = await _guarded(() => api.post('/v1/chapar', {'label': label, if (address != null) 'address': address, 'expiresDays': expiresDays, 'notify': notify}));
    return (ChaparList.fromJson(r), ChaparAlias.fromJson((r['alias'] as Map).cast<String, Object?>()));
  }

  Future<ChaparList> chaparUpdate(String id, {String? label, bool? active, bool? notify, Object? expiresDays}) async =>
      ChaparList.fromJson(await _guarded(() => api.patch('/v1/chapar/${Uri.encodeComponent(id)}', {
            if (label != null) 'label': label,
            if (active != null) 'active': active,
            if (notify != null) 'notify': notify,
            if (expiresDays != null) 'expiresDays': expiresDays,
          })));

  Future<ChaparList> chaparDelete(String id) async =>
      ChaparList.fromJson(await _guarded(() => api.delete('/v1/chapar/${Uri.encodeComponent(id)}')));

  Future<List<ChaparMail>> chaparMails(String aliasId) async {
    final r = await _guarded(() => api.get('/v1/chapar/${Uri.encodeComponent(aliasId)}/mails'));
    return [for (final m in (r['mails'] as List? ?? const [])) ChaparMail.fromJson((m as Map).cast<String, Object?>())];
  }

  /// Rohtext (MIME) einer Mail
  Future<List<int>> chaparRaw(String mailId) async {
    final r = await _guarded(() => api.get('/v1/chapar/mails/${Uri.encodeComponent(mailId)}'));
    return base64Decode(r['raw'] as String? ?? '');
  }

  Future<void> chaparSeen(List<String> ids, {bool seen = true}) async {
    await _guarded(() => api.post('/v1/chapar/mails/seen', {'ids': ids, 'seen': seen}));
  }

  Future<void> chaparDeleteMails(List<String> ids) async {
    await _guarded(() => api.post('/v1/chapar/mails/delete', {'ids': ids}));
  }

  /// Stand der Aufträge beim Push-Dienst: ID → (Status, Fehlercode)
  Future<Map<String, (String, String?)>> scheduledJobs() async {
    final r = await _guarded(() => api.get('/v1/scheduled'));
    return {
      for (final j in (r['scheduled'] as List? ?? const []).cast<Map<String, Object?>>())
        j['id']! as String: (j['status']! as String, j['error'] as String?),
    };
  }

  Future<void> cancelScheduledJob(String id) async {
    await _guarded(() => api.delete('/v1/scheduled/${Uri.encodeComponent(id)}'));
  }

  /// Konten mit „Push aus“ (lokale Konto-IDs). Gilt auf allen Geräten.
  Future<Set<String>> mutedPushAccounts() async {
    final r = await _guarded(() => api.get('/v1/push/accounts'));
    final muted = {for (final a in (r['accounts'] as List? ?? const [])) if ((a as Map)['muted'] == true) a['id'] as String};
    return {for (final a in store.accounts()) if (muted.contains(PushCrypto.accountId(a.email, a.imap.host))) a.id};
  }

  Future<void> setPushAccountMuted(Account a, bool muted) async {
    final id = PushCrypto.accountId(a.email, a.imap.host);
    try {
      await _guarded(() => api.put('/v1/push/accounts/$id/muted', {'muted': muted}));
    } on CloudException catch (e) {
      if (e.status != 404) rethrow;
      await syncPushAccounts();
      await _guarded(() => api.put('/v1/push/accounts/$id/muted', {'muted': muted}));
    }
  }

  // ------------------------------------------------------------ Shop

  Future<Map<String, Object?>> catalog() => api.get('/v1/store/catalog');

  /// Stripe-Checkout (Desktop). Produkt: `pro_monthly` / `pro_yearly`.
  Future<Uri> checkoutUrl(String product) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/store/checkout', {'product': product}));
    return Uri.parse(r['url']! as String);
  }

  Future<Uri> billingPortalUrl() async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/store/portal'));
    return Uri.parse(r['url']! as String);
  }

  /// Nach einem In-App-Kauf: Server fragt RevenueCat und schaltet frei.
  Future<void> refreshPurchases() async {
    _requireSession();
    _setEntitlements(await _guarded(() => api.post('/v1/store/refresh')));
  }

  // -------------------------------------------------------------- Erweiterungen

  /// Microsoft: Zugriff über Angaro Cloud erneuern (nur weitergeleitet, nichts gespeichert)
  Future<Map<String, Object?>> microsoftToken(String refresh, {bool web = false}) async {
    _requireSession();
    return _guarded(() => api.post('/v1/integrations/microsoft/token', {'refresh_token': refresh, if (web) 'kind': 'web'}));
  }

  /// Erweiterung Zoom: Aufrufe über Angaro Cloud (Zoom braucht den Clientschlüssel und erlaubt keinen Direktzugriff)
  /// Zoom: Client-ID vom Server (Development zum Testen, Production nach der Freigabe)
  Future<String?> zoomClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/zoom/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Google Meet: Client-ID vom Server (null = in Hostinger noch nicht eingetragen)
  Future<String?> googleClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/google/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Todoist: Client-ID vom Server (null = in Hostinger noch nicht eingetragen)
  /// Slack: Client-ID und Rechte vom Server (clientId null = in Hostinger noch nicht eingetragen)
  Future<({String? clientId, String? scopes})> slackConfig() async {
    _requireSession();
    try {
      final r = await _guarded(() => api.get('/v1/integrations/slack/config'));
      return (clientId: r['clientId'] as String?, scopes: r['scopes'] as String?);
    } catch (_) {
      return (clientId: null, scopes: null);
    }
  }

  /// Box: Client-ID vom Server (null = in Hostinger noch nicht eingetragen)
  Future<String?> boxClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/box/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<String?> dropboxClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/dropbox/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<String?> notionClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/notion/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<String?> todoistClientId() async {
    _requireSession();
    try {
      return (await _guarded(() => api.get('/v1/integrations/todoist/config')))['clientId'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Aufrufe der Erweiterungen Zoom und Google Meet über Angaro Cloud
  Future<Map<String, Object?>> zoom(String path, Map<String, Object?> body) async {
    _requireSession();
    return _guarded(() => api.post(path, body));
  }

  // -------------------------------------------------------------- KI

  /// Zusammenfassung in der App-Sprache [lang] (z. B. „de“), auch bei Mails in anderen Sprachen
  Future<String> summarize(MessageContent c, {String? lang}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/summarize', {..._aiPayload(c), if (lang != null) 'lang': lang}));
    return r['summary']! as String;
  }

  Future<String> suggestReply(MessageContent c, {String? instruction, String? senderName}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/reply', {
          ..._aiPayload(c),
          if (instruction != null && instruction.trim().isNotEmpty) 'instruction': instruction.trim(),
          if (senderName != null) 'senderName': senderName,
        }));
    return r['reply']! as String;
  }

  /// PEYK: das Wichtigste (kind: deadline, date, amount, todo, info)
  Future<List<({String kind, String text})>> keyPoints(MessageContent c, {required String lang}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/keypoints', {..._aiPayload(c), 'lang': lang}));
    return [
      for (final p in (r['points'] as List? ?? const []))
        if (p is Map) (kind: (p['kind'] as String?) ?? 'info', text: (p['text'] as String?) ?? ''),
    ];
  }

  /// PEYK: einen Anhang (PDF, Bild, Text bis 8 MB) zusammenfassen
  Future<String> summarizeAttachment({required String name, required String mime, required Uint8List bytes, required String lang}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/attachment', {'name': name, 'mime': mime, 'data': base64Encode(bytes), 'lang': lang}));
    return r['summary']! as String;
  }

  /// PEYK: Rechnung aus der Mail lesen (null = keine erkannt)
  Future<AiInvoice?> readInvoice(MessageContent c, {required String lang, required String today}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/extract', {..._aiPayload(c), 'kind': 'invoice', 'lang': lang, 'today': today}));
    final j = r['invoice'];
    return j is Map ? AiInvoice.fromJson(j.cast<String, Object?>()) : null;
  }

  /// PEYK: Termin aus der Mail lesen (null = keiner erkannt); Datum/Uhrzeit sind Ortszeit
  Future<AiEvent?> readEvent(MessageContent c, {required String lang, required String today}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/extract', {..._aiPayload(c), 'kind': 'event', 'lang': lang, 'today': today}));
    final j = r['event'];
    return j is Map ? AiEvent.fromJson(j.cast<String, Object?>()) : null;
  }

  /// PEYK: Mail in die App-Sprache [lang] übersetzen
  Future<({String? subject, String translation})> translate(MessageContent c, {required String lang}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/translate', {..._aiPayload(c), 'lang': lang}));
    return (subject: r['subject'] as String?, translation: r['translation']! as String);
  }

  /// PEYK schreibt mit: mode write (instruction), rewrite (tone: friendly, formal, casual, short, fix) oder subject
  Future<String> compose({
    required String mode,
    required String lang,
    String text = '',
    String? instruction,
    String? tone,
    String? quote,
    String? senderName,
  }) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/compose', {
          'mode': mode,
          'lang': lang,
          'text': text,
          if (instruction != null) 'instruction': instruction,
          if (tone != null) 'tone': tone,
          if (quote != null && quote.isNotEmpty) 'quote': quote,
          if (senderName != null) 'senderName': senderName,
        }));
    return ((mode == 'subject' ? r['subject'] : r['text']) as String? ?? '').trim();
  }

  /// PEYK: Verlauf zusammenfassen (älteste Mail zuerst)
  Future<({String summary, int count})> threadSummary(List<({String from, String date, String text})> messages, {required String lang}) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/thread', {
          'lang': lang,
          'messages': [for (final m in messages) {'from': m.from, 'date': m.date, 'text': m.text}],
        }));
    return (summary: r['summary']! as String, count: (r['count'] as num?)?.toInt() ?? messages.length);
  }

  /// PEYK: Regel aus einer Beschreibung (Felder wie die Regeln am Mailserver); missing = Ordner, den es noch nicht gibt
  Future<({Map<String, Object?> rule, String? missing})> ruleFromText(String text, List<String> folders) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/rule', {'text': text, 'folders': folders}));
    return (rule: (r['rule']! as Map).cast<String, Object?>(), missing: r['missing'] as String?);
  }

  /// PEYK: Besprechungsnotizen auswerten
  Future<({String summary, List<String> todos, String mail})> meeting({
    required String notes,
    required String title,
    required String date,
    required List<String> attendees,
    required String lang,
    String? senderName,
  }) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/meeting', {
          'notes': notes,
          'title': title,
          'date': date,
          'attendees': attendees,
          'lang': lang,
          if (senderName != null) 'senderName': senderName,
        }));
    return (
      summary: r['summary'] as String? ?? '',
      todos: [for (final t in (r['todos'] as List? ?? const [])) if (t is String) t],
      mail: r['mail'] as String? ?? '',
    );
  }

  /// ID der Besprechungsnotiz zu einem Termin (gleich wie im Webmailer)
  static String meetingNoteId(String uid, int start) =>
      'mn-${uid.replaceAll(RegExp(r'[^\w.@-]'), '_').substring(0, uid.length < 56 ? uid.length : 56)}-$start';

  /// KI-Tagesbriefing (Pro): nur Absender, Betreffe, offene Zusagen und heutige Termine – keine Mail-Texte
  Future<String> briefing({
    required String lang,
    required String today,
    required List<Map<String, Object?>> mails,
    required List<Map<String, Object?>> commitments,
    required List<Map<String, Object?>> events,
  }) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/briefing', {'lang': lang, 'today': today, 'mails': mails, 'commitments': commitments, 'events': events}));
    return (r['briefing'] as String?) ?? '';
  }

  /// Frag dein Postfach, Schritt 1: Suchbegriffe aus der Frage (kein Mailinhalt)
  Future<({List<String> queries, DateTime? since})> askPlan(String question) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/ask/plan', {'question': question, 'today': DateTime.now().toIso8601String().substring(0, 10)}));
    final s = r['since'];
    return (queries: [for (final q in (r['queries'] as List? ?? const [])) q.toString()], since: s is String ? DateTime.tryParse(s) : null);
  }

  /// Frag dein Postfach, Schritt 2: Antwort aus höchstens 8 gefundenen Mails, mit Quellen (ref)
  Future<({String answer, List<String> sources})> ask(String question, String lang, List<Map<String, String>> mails) async {
    _requireSession();
    final r = await _guarded(() => api.post('/v1/ai/ask', {'question': question, 'lang': lang, 'today': DateTime.now().toIso8601String().substring(0, 10), 'mails': mails}));
    return (answer: (r['answer'] as String?) ?? '', sources: [for (final s in (r['sources'] as List? ?? const [])) s.toString()]);
  }

  Map<String, Object?> _aiPayload(MessageContent c) => {
        'subject': c.summary.subject,
        'from': c.summary.from.toString(),
        'text': (c.plainText?.trim().isNotEmpty ?? false) ? c.plainText : _stripHtml(c.html ?? ''),
      };

  static String _stripHtml(String html) =>
      html.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  // ---------------------------------------------------------- Abgleich

  void _scheduleSync() {
    if (!isSignedIn) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), () => unawaited(sync().catchError((_) {})));
  }

  /// Schnell-Check (offene App): hat sich in Angaro Cloud seit dem letzten Abgleich etwas geändert?
  /// Nur eine Zahl, keine Daten. Bei Fehlern false (der normale Abgleich holt es später nach).
  Future<bool> hasRemoteChanges() async {
    if (!isSignedIn || _deferred) return false;
    final cursor = int.tryParse(store.kvGet('cloud.cursor') ?? '');
    if (cursor == null) return false;
    try {
      final r = await api.get('/v1/sync/seq');
      return ((r['seq'] as num?)?.toInt() ?? 0) > cursor;
    } catch (_) {
      return false;
    }
  }

  /// Lokale Änderungen hochladen und fremde übernehmen.
  Future<void> sync() => _lock.synchronized(() async {
        if (!isSignedIn || _deferred) return;
        // Kontowechsel noch nicht entschieden: nichts hoch- oder herunterladen
        if (deviceDataPending) throw DeviceDataConflict(store.kvGet(_kOwner) != _userId && store.kvGet(_kOwner) != null ? (store.kvGet(_kOwnerEmail) ?? '?') : null);
        try {
          // PGP-Schlüssel (pgp_keys, pgp_public) werden erst seit dieser Version abgeglichen: einmal alles neu lesen,
          // damit im Webmailer angelegte Schlüssel auch auf dieses Gerät kommen
          if (store.kvGet('cloud.cursor') != null && store.kvGet('cloud.pgp1') != '1') store.kvSet('cloud.cursor', null);
          store.kvSet('cloud.pgp1', '1');
          await _recoverMissingPasswords();
          var more = true;
          while (more) {
            final pending = store.pendingSync();
            final changes = <Map<String, Object?>>[];
            for (final p in pending) {
              final payload = p.collection == 'mail_accounts'
                  ? await _readAccount(p.localKey)
                  : _read(p.collection, p.localKey);
              // Konto ohne Zugangsdaten auf diesem Gerät (z. B. Schlüsselbund nicht lesbar): nicht hochladen –
              // sonst stünde es auf allen Geräten und im Webmailer ohne Passwort da
              if (p.collection == 'mail_accounts' && payload != null && !_hasCredentials(payload)) continue;
              changes.add({
                'collection': p.collection,
                'id': _remoteId(p.collection, p.localKey),
                'modifiedAt': p.modifiedAt,
                'data': payload == null ? null : AngaroCrypto.encryptJson(_dek!, payload),
              });
            }
            final cursor = int.tryParse(store.kvGet('cloud.cursor') ?? '') ?? 0;
            final res = await _guarded(() => api.post('/v1/sync', {'cursor': cursor, 'changes': changes}));
            store.clearPending(pending);
            for (final c in (res['changes']! as List).cast<Map<String, Object?>>()) {
              final data = c['data'] as String?;
              Map<String, Object?>? json;
              if (data != null) {
                try {
                  json = AngaroCrypto.decryptJson(_dek!, data) as Map<String, Object?>;
                } on CryptoException {
                  continue; // fremder/alter Schlüssel → überspringen
                }
              }
              if (c['collection'] == 'mail_accounts') {
                json == null ? await _removeAccountByRemoteId(c['id']! as String) : await _applyAccount(json);
                continue;
              }
              _apply(c['collection']! as String, c['id']! as String, json,
                  DateTime.fromMillisecondsSinceEpoch(c['modifiedAt']! as int));
            }
            store.kvSet('cloud.cursor', '${res['cursor']}');
            more = res['hasMore'] == true || pending.length >= 500;
          }
          lastSync = DateTime.now();
          lastError = null;
          lastErrorCode = null;
        } on CloudException catch (e) {
          lastError = e.message;
          lastErrorCode = e.code;
          rethrow;
        } finally {
          _notify();
        }
      });

  /// Eine geplante Mail exklusiv übernehmen (nur ein Gerät sendet sie).
  Future<bool> claimScheduled(String id) async {
    if (!isSignedIn) return true;
    final r = await _guarded(() => api.post('/v1/sync/claim', {'collection': 'scheduled', 'id': id}));
    return r['claimed'] == true;
  }

  static const _docCollections = {'pins', 'contacts', 'templates', 'signatures', 'scheduled', 'settings', 'events', 'receipts', 'commitments', 'meeting_notes', 'contact_log', 'shared_files', 'vault', 'pgp_keys', 'pgp_public', 'safety_ibans', 'cal_trash'};

  /// Schlüssel auf dem Server: Dokument-IDs direkt, sonst ein Hash (≤ 80 Zeichen,
  /// und verrät keine Adressen).
  String _remoteId(String collection, String localKey) {
    if (_docCollections.contains(collection)) return localKey;
    if (collection == 'snoozes') {
      final ref = MailStore.refFromSnoozeKey(localKey);
      final email = store.account(ref.accountId)?.email ?? ref.accountId;
      return _hash('$email\u001f${ref.folderPath}\u001f${ref.uid}');
    }
    return _hash(localKey.toLowerCase());
  }

  String _hash(String s) {
    final d = SHA256Digest().process(Uint8List.fromList(utf8.encode('$_userId:$s')));
    return d.sublist(0, 20).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Mail-Funktionen am Mailserver über den Webmailer-Server (Sieve: automatische Antworten,
  /// Regeln). Die Zugangsdaten gehen – wie im Browser – nur für diese eine Anfrage mit.
  Future<Map<String, Object?>> webMail(String action, String email, [Map<String, Object?> body = const {}]) async =>
      api.webMail(action, {...body, 'account': await _webCreds(email)});

  /// Kalender eines Mail-Kontos (CalDAV: discover, list, put, delete, reply) – wie im Webmailer.
  Future<Map<String, Object?>> webCal(String action, String email, [Map<String, Object?> body = const {}]) async =>
      api.webCal(action, {...body, 'account': await _webCreds(email)});

  /// Kalender teilen (webcal): beginnen bzw. neue Adresse – liefert {url, webcal}
  Future<Map<String, Object?>> calShareStart(String ics) {
    _requireSession();
    return _guarded(() => api.post('/v1/cal/share', {'ics': ics}));
  }

  /// Geteilten Kalender aktualisieren (false = wird nicht mehr geteilt)
  Future<bool> calShareUpdate(String ics) async {
    _requireSession();
    try {
      await _guarded(() => api.put('/v1/cal/share', {'ics': ics}));
      return true;
    } on CloudException catch (e) {
      if (e.code == 'not_shared') return false;
      rethrow;
    }
  }

  Future<void> calShareStop() async {
    _requireSession();
    await _guarded(() => api.delete('/v1/cal/share'));
  }

  /// Abonnierter Kalender (webcal:// oder .ics-Adresse) – Termine im Zeitraum, ohne Mail-Konto.
  Future<Map<String, Object?>> calFeed(String url, int from, int to) {
    _requireSession();
    return api.webCal('feed', {'url': url, 'from': from, 'to': to});
  }

  Future<Map<String, Object?>> _webCreds(String email) async {
    _requireSession();
    final a = store.accountByEmail(email);
    if (a == null) throw CloudException(404, 'not_found', 'Konto nicht gefunden');
    final stored = await mail?.credentials.readPassword(a.id);
    final oauth = OAuthToken.tryParse(stored);
    return {
      'email': a.email,
      'displayName': a.displayName,
      'userName': a.userName,
      'password': oauth == null ? (stored ?? '') : '',
      'imap': a.imap.toJson(),
      'smtp': a.smtp.toJson(),
      'protocol': a.protocol == IncomingProtocol.pop3 ? 'pop3' : 'imap',
      'oauth': oauth?.toJson(withAccess: false),
      if (await mail?.calTokenFor(a) case final cal?) 'calOauth': cal.toJson(withAccess: false),
    };
  }

  /// Mail-Konto inkl. Passwort. Abgleich aus → nur ein Platzhalter, damit
  /// das Passwort die Cloud verlässt, ohne das Konto anderswo zu löschen.
  Future<Map<String, Object?>?> _readAccount(String email) async {
    if (!store.accountSyncEnabled) return {'email': email, 'withdrawn': true};
    final a = store.accountByEmail(email);
    if (a == null) return null;
    final stored = await mail?.credentials.readPassword(a.id);
    final oauth = OAuthToken.tryParse(stored);
    return {
      'email': a.email,
      'displayName': a.displayName,
      'userName': a.userName,
      'imap': a.imap.toJson(),
      'smtp': a.smtp.toJson(),
      'colorValue': a.colorValue,
      'signature': a.signature,
      'protocol': a.protocol.name,
      'auth': a.auth.name,
      'popKeepOnServer': a.popKeepOnServer,
      if (a.mailOff) 'mailOff': true,
      'provider': a.provider,
      // OAuth: nur der Refresh-Token (+ Client-ID), kein kurzlebiger Zugriffs-Token
      if (oauth != null) 'oauth': oauth.toJson(withAccess: false) else 'password': stored,
      // eigene Anmeldung am Ausgangsserver (z. B. Brevo)
      if (a.smtp.user != null) 'smtpPassword': await mail?.smtpSecretFor(a),
      // Freigabe nur für Kalender/Kontakte von Google bzw. Microsoft („Kalender verbinden“) – für den Webmailer
      if (await mail?.calTokenFor(a) case final cal?) 'calOauth': cal.toJson(withAccess: false),
    };
  }

  static bool _hasCredentials(Map<String, Object?> j) =>
      j['withdrawn'] == true || (j['password'] is String && (j['password'] as String).isNotEmpty) || j['oauth'] is Map;

  Future<void> _applyAccount(Map<String, Object?>? data) async {
    final m = mail;
    if (m == null || !store.accountSyncEnabled || data == null || data['withdrawn'] == true) return;
    // Konto kam ohne Zugangsdaten an (ein Gerät ohne Passwort hat es überschrieben): hat dieses Gerät das
    // Passwort, den vollständigen Stand wieder hochladen – nichts übernehmen
    if (!_hasCredentials(data)) {
      final local = store.accountByEmail(data['email'] as String? ?? '');
      if (local != null && (await m.credentials.readPassword(local.id))?.isNotEmpty == true) {
        store.markAccountForSync(local.email);
      }
      return;
    }
    final remote = Account(
      id: newUuid(),
      email: data['email']! as String,
      displayName: data['displayName'] as String? ?? '',
      userName: data['userName']! as String,
      imap: ServerSettings.fromJson((data['imap']! as Map).cast()),
      smtp: ServerSettings.fromJson((data['smtp']! as Map).cast()),
      colorValue: data['colorValue'] as int? ?? 0xFF3F51B5,
      signature: data['signature'] as String?,
      protocol: IncomingProtocol.fromName(data['protocol'] as String?),
      auth: AuthMethod.fromName(data['auth'] as String?),
      popKeepOnServer: data['popKeepOnServer'] as bool? ?? true,
      mailOff: data['mailOff'] as bool? ?? false,
      provider: data['provider'] as String?,
    );
    final oauth = data['oauth'] as Map<String, Object?>?;
    final cal = data['calOauth'] as Map<String, Object?>?;
    await m.applyRemoteAccount(
        remote, oauth != null ? OAuthToken.fromJson(oauth).encode() : data['password'] as String?,
        smtpPassword: data['smtpPassword'] as String?, calToken: cal != null ? OAuthToken.fromJson(cal).encode() : null);
  }

  /// Ein gelöschter Datensatz kommt ohne Inhalt – die Adresse steckt nur im
  /// Hash. Deshalb das passende lokale Konto über den Hash suchen.
  Future<void> _removeAccountByRemoteId(String remoteId) async {
    final m = mail;
    if (m == null || !store.accountSyncEnabled) return;
    for (final a in store.accounts()) {
      if (_remoteId('mail_accounts', a.email.toLowerCase()) == remoteId) await m.removeRemoteAccount(a.email);
    }
  }

  /// Aktueller lokaler Stand als JSON (null = gelöscht).
  Map<String, Object?>? _read(String collection, String key) {
    switch (collection) {
      case 'sender_rules':
        final r = store.senderRule(key);
        if (r == null) return null;
        return {
          'email': key,
          'category': r.category?.index,
          'unsubscribedAt': r.unsubscribedAt?.millisecondsSinceEpoch,
        };
      case 'snoozes':
        final ref = MailStore.refFromSnoozeKey(key);
        final until = store.snoozedUntil(ref);
        final account = store.account(ref.accountId);
        if (until == null || account == null) return null;
        return {'accountEmail': account.email, 'folder': ref.folderPath, 'uid': ref.uid, 'until': until.millisecondsSinceEpoch};
      case 'dismissed':
        return {'messageId': key};
      default:
        return store.doc(collection, key);
    }
  }

  void _apply(String collection, String remoteId, Map<String, Object?>? data, DateTime modifiedAt) {
    switch (collection) {
      case 'folder_names':
        // Schlüssel am Server ist ein Hash (verrät keine Adresse) → lokal wieder auflösen.
        if (data != null) {
          store.putDoc(collection, folderNameKey(data['email']! as String, data['path']! as String), data,
              fromSync: true, modifiedAt: modifiedAt);
        } else {
          for (final (key, _) in store.docs(collection)) {
            if (_remoteId(collection, key) == remoteId) store.deleteDoc(collection, key, fromSync: true);
          }
        }
      case 'sender_rules':
        if (data == null) return;
        final cat = data['category'] as int?;
        final unsub = data['unsubscribedAt'] as int?;
        store.putSenderRule(data['email']! as String, cat == null ? null : MailCategory.fromIndex(cat),
            unsub == null ? null : DateTime.fromMillisecondsSinceEpoch(unsub));
      case 'snoozes':
        if (data == null) {
          // Gelöscht: passenden lokalen Eintrag über den Hash finden.
          for (final ref in store.snoozeRefs()) {
            if (_remoteId('snoozes', MailStore.snoozeKey(ref)) == remoteId) store.unsnooze(ref, fromSync: true);
          }
          return;
        }
        final account = store.accountByEmail(data['accountEmail']! as String);
        if (account == null) return; // Konto ist auf diesem Gerät nicht eingerichtet
        final ref = MessageRef(account.id, data['folder']! as String, data['uid']! as int);
        final until = DateTime.fromMillisecondsSinceEpoch(data['until']! as int);
        if (until.isAfter(DateTime.now())) {
          store.snooze(ref, until, fromSync: true);
        } else {
          store.unsnooze(ref, fromSync: true);
        }
      case 'dismissed':
        if (data != null) store.dismissAwaiting(data['messageId']! as String, fromSync: true);
      default:
        if (!_docCollections.contains(collection)) return;
        if (data == null) {
          store.deleteDoc(collection, remoteId, fromSync: true);
        } else {
          store.putDoc(collection, remoteId, data, fromSync: true, modifiedAt: modifiedAt);
        }
    }
  }

  /// Fehlt zu einem Konto das Passwort im Schlüsselbund (z. B. nach einem Wechsel des Schlüsselbunds oder
  /// einer anders signierten App), einmal alles von vorn abgleichen – die Zugangsdaten liegen verschlüsselt
  /// in der Cloud und werden dabei wieder eingetragen. Einmal je App-Start.
  bool _passwordCheckDone = false;
  Future<void> _recoverMissingPasswords() async {
    final m = mail;
    if (_passwordCheckDone || m == null || !store.accountSyncEnabled || store.kvGet('cloud.cursor') == null) return;
    _passwordCheckDone = true;
    // Einmalig alles neu lesen: Konten, die ohne Passwort in der Cloud stehen, repariert ein Gerät mit
    // Passwort dabei automatisch (siehe _applyAccount)
    if (store.kvGet('cloud.heal1') != '1') {
      store.kvSet('cloud.heal1', '1');
      store.kvSet('cloud.cursor', null);
      return;
    }
    for (final a in store.accounts()) {
      try {
        if (await m.credentials.readPassword(a.id) == null) {
          store.kvSet('cloud.cursor', null);
          return;
        }
      } catch (_) {
        return;
      }
    }
  }

  /// Nach dem Hinzufügen eines Mail-Kontos: alles neu anwenden (z. B. "Später").
  void resyncFromStart() {
    store.kvSet('cloud.cursor', null);
    _scheduleSync();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    _debounce?.cancel();
    await _localSub.cancel();
    await _changes.close();
    await _sessionLost.close();
    api.close();
  }
}

/// Stand einer Lesebestätigung: gesendet (✓), geöffnet (✓✓)

/// PEYK: aus einer Mail gelesene Rechnung
class AiInvoice {
  const AiInvoice({this.payee = '', this.amount, this.currency = 'EUR', this.due, this.iban, this.reference, this.invoiceNo, this.paid = false, this.note = ''});

  factory AiInvoice.fromJson(Map<String, Object?> j) => AiInvoice(
        payee: j['payee'] as String? ?? '',
        amount: (j['amount'] as num?)?.toDouble(),
        currency: j['currency'] as String? ?? 'EUR',
        due: j['due'] as String?,
        iban: j['iban'] as String?,
        reference: j['reference'] as String?,
        invoiceNo: j['invoiceNo'] as String?,
        paid: j['paid'] == true,
        note: j['note'] as String? ?? '',
      );

  final String payee;
  final double? amount;
  final String currency;

  /// JJJJ-MM-TT
  final String? due;
  final String? iban;
  final String? reference;
  final String? invoiceNo;
  final bool paid;
  final String note;
}

/// PEYK: aus einer Mail gelesener Termin (Datum JJJJ-MM-TT, Uhrzeiten HH:MM als Ortszeit)
class AiEvent {
  const AiEvent({required this.title, required this.date, this.start, this.end, this.endDate, this.location});

  factory AiEvent.fromJson(Map<String, Object?> j) => AiEvent(
        title: j['title'] as String? ?? '',
        date: j['date'] as String? ?? '',
        start: j['start'] as String?,
        end: j['end'] as String?,
        endDate: j['endDate'] as String?,
        location: j['location'] as String?,
      );

  final String title;
  final String date;
  final String? start;
  final String? end;
  final String? endDate;
  final String? location;
}
