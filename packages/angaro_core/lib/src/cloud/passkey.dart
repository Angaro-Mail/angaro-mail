/// Passkeys fürs Angaro-Konto – plattformunabhängiger Teil.
///
/// Die App liefert einen [PasskeyClient] (Systemdialog von iOS, macOS bzw. Android),
/// der Kern erledigt Server-Abfragen und das Verpacken des Datenschlüssels.
library;

/// Ergebnis eines Passkey-Dialogs: Antwort für den Server (WebAuthn-JSON) und
/// das PRF-Ergebnis (base64url), falls der Passkey es geliefert hat.
typedef PasskeyResult = ({Map<String, Object?> response, String? prf});

abstract class PasskeyClient {
  /// Passkey anlegen. [options] sind die Server-Optionen, [prfSalt] der PRF-Eingabewert.
  Future<PasskeyResult> create(Map<String, Object?> options, String prfSalt);

  /// Mit Passkey anmelden; [credentialId] beschränkt auf genau diesen Passkey.
  Future<PasskeyResult> get(Map<String, Object?> options, String prfSalt, {String? credentialId});
}

class PasskeyException implements Exception {
  PasskeyException(this.code, [this.detail]);

  /// `unsupported`, `no_prf`, `cancelled`, `domain` (App nicht mit angaro.io verknüpft), `failed`
  final String code;
  final String? detail;

  @override
  String toString() => 'PasskeyException($code${detail == null ? '' : ': $detail'})';
}

class PasskeyInfo {
  PasskeyInfo(this.id, this.name, this.createdAt, this.lastUsedAt);

  factory PasskeyInfo.fromJson(Map<String, Object?> j) => PasskeyInfo(j['id']! as String, j['name'] as String? ?? 'Passkey',
      DateTime.fromMillisecondsSinceEpoch((j['createdAt'] as num?)?.toInt() ?? 0),
      j['lastUsedAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch((j['lastUsedAt']! as num).toInt()));

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
}
