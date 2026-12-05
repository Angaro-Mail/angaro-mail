import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:path_provider/path_provider.dart';

import 'secure_credentials.dart';

/// Profil des Angaro-Kontos auf dem Gerät (eigene Datenbank: Mail-Konten, Mails, Kontakte, Einstellungen).
/// Aus Sicherheitsgründen gibt es pro Gerät nur EIN Angaro-Konto: Meldet sich ein anderes an, werden die
/// Daten des bisherigen vorher entfernt (device_switch.dart). Nach dem Abmelden bleibt das Profil geschlossen
/// liegen und ist beim erneuten Anmelden mit demselben Konto sofort wieder da.
/// „local“ ist der Bereich ohne Angaro-Konto (Angaro Free ohne Anmeldung).
///
/// Mail-Passwörter liegen im Schlüsselbund unter der Konto-ID. Beim Löschen eines Profils werden sie mit
/// entfernt – außer ein anderes Profil nutzt dieselbe Konto-ID noch.
class Profiles {
  Profiles._(this._dir, this._data, this._credentials);

  static const local = 'local';
  final Directory _dir;
  Map<String, Object?> _data;
  final CredentialStore Function() _credentials;

  static Future<Profiles> load() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return at(dir);
  }

  /// Profile in einem bestimmten Ordner (Tests: mit eigenem Schlüsselbund)
  static Profiles at(Directory dir, {CredentialStore Function()? credentials}) {
    final f = File(_join(dir.path, 'profiles.json'));
    Map<String, Object?> data = {};
    try {
      if (f.existsSync()) data = (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
    } catch (_) {
      // beschädigt: neu anlegen (die Datenbanken bleiben unangetastet)
    }
    return Profiles._(dir, data, credentials ?? SecureCredentialStore.new);
  }

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  /// Datenbank eines Profils. Das lokale Profil nutzt die bisherige Datei (bestehende Installationen).
  String dbPath(String profile) => _join(_dir.path, profile == local ? 'angaro.db' : 'angaro-$profile.db');

  bool get migrated => _data['v'] == 1;
  String get active => (_data['active'] as String?) ?? local;
  Map<String, String> get emails => ((_data['emails'] as Map?) ?? {}).cast<String, String>();

  bool exists(String profile) => File(dbPath(profile)).existsSync();

  void _save() {
    _data['v'] = 1;
    final f = File(_join(_dir.path, 'profiles.json'));
    final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode(_data), flush: true);
    tmp.renameSync(f.path);
  }

  void setActive(String profile, {String? email}) {
    _data['active'] = profile;
    if (profile != local && email != null) _data['emails'] = {...emails, profile: email};
    _save();
  }

  /// Erster Start mit Profilen: Die bisherige Datenbank gehört dem angemeldeten Konto (bzw. dem Konto,
  /// das sie zuletzt abgeglichen hat). Ohne Anmeldung bleibt sie das lokale Profil.
  void migrate({required String? signedInUser, required String? signedInEmail}) {
    if (migrated) return;
    final owner = signedInUser ?? _ownerOf(dbPath(local));
    if (owner != null && exists(local) && !exists(owner)) {
      _moveDb(dbPath(local), dbPath(owner));
      _data['emails'] = {...emails, owner: signedInEmail ?? _ownerEmailOf(dbPath(owner)) ?? ''};
    }
    _data['active'] = signedInUser ?? local;
    _save();
  }

  /// Gerät lief ohne Angaro-Konto: die lokalen Daten werden zum Profil dieses Kontos (danach ist „local“ leer).
  void adoptLocal(String profile) {
    if (!exists(local)) return;
    if (exists(profile)) deleteFiles(profile);
    _moveDb(dbPath(local), dbPath(profile));
  }

  /// Das lokale Profil (ohne Anmeldung) darf nie Daten eines Angaro-Kontos zeigen. Gehört es einem Konto
  /// (`cloud.owner`) oder hat es Mail-Konten mit derselben ID wie in einem Kontoprofil (Altbestand vor den
  /// Profilen), wird es weggelegt: ins Profil des Besitzers, falls es das noch nicht gibt, sonst ins Archiv
  /// (`angaro-archiv-….db`, bleibt auf dem Gerät, wird mit „Alle Daten vom Gerät löschen“ entfernt).
  /// Gibt true zurück, wenn etwas weggelegt wurde.
  bool sanitizeLocal() {
    if (!exists(local)) return false;
    final owner = _ownerOf(dbPath(local));
    if (owner != null && owner != local && !exists(owner)) {
      _moveDb(dbPath(local), dbPath(owner));
      _data['emails'] = {...emails, owner: _ownerEmailOf(dbPath(owner)) ?? ''};
      _save();
      return true;
    }
    var foreign = owner != null;
    if (!foreign) {
      // Altbestand: Konten mit derselben ID oder derselben Adresse wie in einem Kontoprofil – außer sie
      // wurden ohne Anmeldung hier selbst angelegt (profile.localOwn)
      final own = (_kv(dbPath(local), 'profile.localOwn') ?? '').split(',').where((x) => x.isNotEmpty).toSet();
      final mine = _accounts(local).where((a) => !own.contains(a.$1)).toList();
      if (mine.isNotEmpty) {
        for (final p in _profileFiles().where((p) => p != local && !p.startsWith('archiv-'))) {
          final theirs = _accounts(p);
          if (mine.any((m) => theirs.any((t) => t.$1 == m.$1 || t.$2 == m.$2))) {
            foreign = true;
            break;
          }
        }
      }
    }
    if (!foreign) return false;
    _moveDb(dbPath(local), dbPath('archiv-${DateTime.now().millisecondsSinceEpoch}'));
    return true;
  }

  List<(String, String)> _accounts(String profile) {
    if (!exists(profile)) return const [];
    final s = MailStore.open(dbPath(profile));
    try {
      return [for (final a in s.accounts()) (a.id, a.email.toLowerCase())];
    } finally {
      s.close();
    }
  }

  Set<String> _accountIds(String profile) {
    if (!exists(profile)) return const {};
    final s = MailStore.open(dbPath(profile));
    try {
      return {for (final a in s.accounts()) a.id};
    } finally {
      s.close();
    }
  }

  /// Profile anderer Angaro-Konten auf diesem Gerät (ohne lokales Profil; Archive zählen mit).
  /// Es darf nur eines geben – vor dem Anmelden mit einem anderen Konto werden sie entfernt.
  List<String> accountProfiles({String? except}) => [
        for (final p in {...emails.keys, ..._profileFiles()})
          if (p != local && p != except && exists(p)) p,
      ];

  /// Daten, die es nur auf dem Gerät gibt (POP3-Mails, nicht gesendete Mails) – Warnung vor dem Entfernen
  List<LocalOnlyItem> offlineOnly(String profile) {
    if (!exists(profile)) return const [];
    final s = MailStore.open(dbPath(profile));
    try {
      final out = <LocalOnlyItem>[];
      for (final a in s.accounts()) {
        if (a.protocol == IncomingProtocol.pop3) {
          final n = s.messageCountOf(a.id);
          if (n > 0) out.add(LocalOnlyItem('pop3', label: a.email, count: n));
        }
      }
      final o = s.offlinePending();
      if (o.mails > 0) out.add(LocalOnlyItem('outbox', count: o.mails));
      return out;
    } catch (_) {
      return const [];
    } finally {
      s.close();
    }
  }

  /// Hat das lokale Profil Daten (Mail-Konten oder Kontakte/Einstellungen)?
  bool localHasData() {
    if (!exists(local)) return false;
    final s = MailStore.open(dbPath(local));
    try {
      return s.accounts().isNotEmpty || s.hasPersonalDocs;
    } finally {
      s.close();
    }
  }

  /// Profil endgültig vom Gerät entfernen: Mail-Konten samt Passwörtern im Schlüsselbund, dann die Datei.
  Future<void> wipe(String profile) async {
    if (exists(profile)) {
      // Schlüsselbund-Einträge, die ein anderes Profil mit derselben Konto-ID noch nutzt (kopierte Datenbank
      // aus der Zeit vor den Profilen), bleiben stehen – sonst verlöre das andere Profil seine Passwörter
      final shared = <String>{
        for (final p in {local, ...emails.keys, ..._profileFiles()}.where((p) => p != profile)) ..._accountIds(p),
      };
      final s = MailStore.open(dbPath(profile));
      try {
        final creds = _credentials();
        for (final a in s.accounts()) {
          if (shared.contains(a.id)) continue;
          await creds.deletePassword(a.id).catchError((_) {});
          await creds.deletePassword(MailService.smtpSecretKey(a.id)).catchError((_) {});
        }
      } finally {
        s.close();
      }
      deleteFiles(profile);
    }
    final e = emails..remove(profile);
    _data['emails'] = e;
    if (active == profile) _data['active'] = local;
    _save();
  }

  /// Alle Profile (auch das lokale) vom Gerät entfernen
  Future<void> wipeAll() async {
    for (final p in {local, ...emails.keys, ..._profileFiles()}) {
      await wipe(p);
    }
    _data = {'v': 1, 'active': local};
    _save();
  }

  Iterable<String> _profileFiles() sync* {
    for (final f in _dir.listSync().whereType<File>()) {
      final n = f.uri.pathSegments.last;
      final m = RegExp(r'^angaro-(.+)\.db$').firstMatch(n);
      if (m != null) yield m.group(1)!;
    }
  }

  void deleteFiles(String profile) {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('${dbPath(profile)}$suffix');
      if (f.existsSync()) f.deleteSync();
    }
  }

  void _moveDb(String from, String to) {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('$from$suffix');
      if (f.existsSync()) f.renameSync('$to$suffix');
    }
  }

  static String? _ownerOf(String path) => _kv(path, 'cloud.owner');
  static String? _ownerEmailOf(String path) => _kv(path, 'cloud.ownerEmail');

  static String? _kv(String path, String key) {
    if (!File(path).existsSync()) return null;
    final s = MailStore.open(path);
    try {
      return s.kvGet(key);
    } finally {
      s.close();
    }
  }
}
