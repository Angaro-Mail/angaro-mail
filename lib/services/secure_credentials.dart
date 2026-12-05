import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:path_provider/path_provider.dart';

/// Passwörter im sicheren Speicher des Betriebssystems:
/// iOS/macOS Keychain, Android Keystore, Windows Credential Manager, Linux Secret Service (GNOME-Schlüsselbund, KWallet).
/// Linux ohne Secret Service (manche Fenstermanager): Datei nur für den eigenen Benutzer lesbar (0600) –
/// sonst bricht libsecret die App hart ab.
///
/// Mac: Signierte Builds (mit Team, erkennbar an ANGARO_KEYCHAIN_GROUP) nutzen den modernen
/// Schlüsselbund wie iOS – der fragt nie nach dem Mac-Passwort. Der klassische Schlüsselbund
/// bindet Einträge an die Signatur des jeweiligen Builds und fragt nach jedem Update
/// „… möchte deine vertraulichen Informationen verwenden“. Alte Einträge werden einmalig
/// übernommen. Unsignierte Builds (CI, lokal ohne Team) bleiben beim klassischen Schlüsselbund.
class SecureCredentialStore implements CredentialStore, SecretStore {
  SecureCredentialStore();

  static const _group = String.fromEnvironment('ANGARO_KEYCHAIN_GROUP');
  static const _mark = 'angaro.keychain.migrated';

  static const _modern = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock, usesDataProtectionKeychain: true),
  );

  // Klassischer Schlüsselbund: funktioniert auch ohne Signatur/Entitlement
  // (sonst Fehler -34018 „A required entitlement is not present“)
  static const _classic = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.first_unlock, usesDataProtectionKeychain: false),
  );

  static bool _useClassic = Platform.isMacOS && _group.isEmpty;
  static Future<void>? _migration;

  FlutterSecureStorage get _storage => _useClassic ? _classic : _modern;

  /// Mac: einmalig alles aus dem klassischen in den modernen Schlüsselbund übernehmen.
  Future<void> _ready() {
    if (!Platform.isMacOS || _useClassic) return Future.value();
    return _migration ??= () async {
      try {
        if (await _modern.read(key: _mark) != null) return;
        Map<String, String> old = const {};
        try {
          old = await _classic.readAll();
        } catch (_) {}
        for (final e in old.entries) {
          if (await _modern.read(key: e.key) == null) await _modern.write(key: e.key, value: e.value);
        }
        await _modern.write(key: _mark, value: '1');
        for (final k in old.keys) {
          try {
            await _classic.delete(key: k);
          } catch (_) {}
        }
      } on PlatformException {
        // Build ohne passendes Entitlement → beim klassischen Schlüsselbund bleiben
        _useClassic = true;
      }
    }();
  }

  String _key(String accountId) => 'angaro.password.$accountId';

  @override
  Future<String?> readPassword(String accountId) => read(_key(accountId));

  @override
  Future<void> writePassword(String accountId, String password) => write(_key(accountId), password);

  @override
  Future<void> deletePassword(String accountId) => delete(_key(accountId));

  // ── Linux: gibt es einen Secret Service? (sonst wirft libsecret eine C++-Ausnahme und die App endet) ──
  static Future<bool>? _linuxSecrets;
  static Future<bool> _hasSecretService() => _linuxSecrets ??= () async {
        Future<bool> ask(String method) async {
          try {
            final r = await Process.run('gdbus', ['call', '--session', '--dest', 'org.freedesktop.DBus', '--object-path', '/org/freedesktop/DBus',
              '--method', 'org.freedesktop.DBus.$method', if (method == 'NameHasOwner') 'org.freedesktop.secrets']).timeout(const Duration(seconds: 3));
            return r.exitCode == 0 && '${r.stdout}'.contains(method == 'NameHasOwner' ? 'true' : 'org.freedesktop.secrets');
          } catch (_) {
            return false;
          }
        }
        return await ask('NameHasOwner') || await ask('ListActivatableNames');
      }();

  /// Ersatz ohne Secret Service: JSON-Datei im App-Ordner, nur für den eigenen Benutzer lesbar
  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return File('${dir.path}/secrets.json');
  }
  static Future<Map<String, String>> _readFile() async {
    try {
      final f = await _file();
      if (!await f.exists()) return {};
      return (jsonDecode(await f.readAsString()) as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      return {};
    }
  }
  static Future<void> _writeFile(Map<String, String> m) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(m), flush: true);
    await Process.run('chmod', ['600', tmp.path]);
    await tmp.rename(f.path);
  }
  static Future<bool> get _linuxFile async => Platform.isLinux && !await _hasSecretService();

  @override
  Future<String?> read(String key) async {
    if (await _linuxFile) return (await _readFile())[key];
    await _ready();
    return _storage.read(key: key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (await _linuxFile) return _writeFile({...await _readFile(), key: value});
    await _ready();
    return _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) async {
    if (await _linuxFile) return _writeFile({...await _readFile()}..remove(key));
    await _ready();
    return _storage.delete(key: key);
  }
}


/// Schlüssel-Wert-Speicher mit derselben Schnittstelle wie FlutterSecureStorage – unter Linux ohne
/// Secret Service in der Datei (0600), sonst im sicheren Speicher des Systems.
class SafeSecrets {
  const SafeSecrets(this._inner);
  final FlutterSecureStorage _inner;

  Future<String?> read({required String key}) async =>
      await SecureCredentialStore._linuxFile ? (await SecureCredentialStore._readFile())['kv.$key'] : _inner.read(key: key);

  Future<void> write({required String key, required String? value}) async {
    if (!await SecureCredentialStore._linuxFile) return _inner.write(key: key, value: value);
    final m = await SecureCredentialStore._readFile();
    if (value == null) {
      m.remove('kv.$key');
    } else {
      m['kv.$key'] = value;
    }
    await SecureCredentialStore._writeFile(m);
  }

  Future<void> delete({required String key}) => write(key: key, value: null);
}
