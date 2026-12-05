import 'models.dart';

/// Liefert das Geheimnis für die Anmeldung (Passwort oder OAuth-Zugriffs-Token).
typedef SecretProvider = Future<String?> Function(Account account);

/// Ablage für Passwörter (bzw. OAuth-Tokens). In der App: Keychain / Keystore /
/// Windows Credential Manager (über flutter_secure_storage).
abstract class CredentialStore {
  Future<String?> readPassword(String accountId);
  Future<void> writePassword(String accountId, String password);
  Future<void> deletePassword(String accountId);
}

/// Nur für Tests.
class InMemoryCredentialStore implements CredentialStore {
  final _values = <String, String>{};

  @override
  Future<void> deletePassword(String accountId) async =>
      _values.remove(accountId);

  @override
  Future<String?> readPassword(String accountId) async => _values[accountId];

  @override
  Future<void> writePassword(String accountId, String password) async =>
      _values[accountId] = password;
}
