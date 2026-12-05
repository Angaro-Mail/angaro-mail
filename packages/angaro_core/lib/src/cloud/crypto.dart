import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import '../l10n.dart';

/// Ende-zu-Ende-Verschlüsselung für Angaro Cloud.
///
///   Passwort ──PBKDF2(encSalt)──▶ Master-Schlüssel
///      ├─ HMAC("auth") ──▶ Anmelde-Hash (geht an den Server, nie das Passwort)
///      └─ HMAC("enc")  ──▶ KEK ──AES-GCM──▶ verpackt den Datenschlüssel (DEK)
///   Wiederherstellungscode ──SHA-256──▶ zweite Verpackung des DEK
///
/// Alle Datensätze werden mit dem DEK (AES-256-GCM) verschlüsselt. Der Server
/// sieht nur Chiffrat – auch nicht, wie deine Kontakte heißen.
class AngaroCrypto {
  AngaroCrypto._();

  static const defaultIterations = 210000;
  static final _random = Random.secure();

  static Uint8List randomBytes(int n) =>
      Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

  static String newSalt() => base64Encode(randomBytes(16));

  /// Rechenintensiv (absichtlich) – läuft in einem eigenen Isolate.
  static Future<Uint8List> deriveMaster(String password, String saltB64, int iterations) =>
      Isolate.run(() => deriveMasterSync(password, saltB64, iterations));

  static Uint8List deriveMasterSync(String password, String saltB64, int iterations) {
    final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(base64Decode(saltB64), iterations, 32));
    return kdf.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Uint8List hmac(Uint8List key, String label) {
    final mac = HMac(SHA256Digest(), 64)..init(KeyParameter(key));
    return mac.process(Uint8List.fromList(utf8.encode(label)));
  }

  // ---------------------------------------------------------- Passkeys
  // Die PRF-Erweiterung des Passkeys liefert ein Geheimnis, das nur das Gerät bzw. der
  // Passwortmanager kennt. Daraus wird (HKDF-SHA256, leeres Salz) der Schlüssel abgeleitet,
  // der den Datenschlüssel verpackt – identisch zu angaro.io (WebCrypto).

  /// Fester PRF-Eingabewert (base64url ohne Auffüllung)
  static String get passkeyPrfSalt => base64Url
      .encode(SHA256Digest().process(Uint8List.fromList(utf8.encode('angaro-passkey-prf-v1'))))
      .replaceAll('=', '');

  /// HKDF-SHA256 (RFC 5869) mit leerem Salz, 32 Byte Ausgabe
  static Uint8List hkdf32(List<int> ikm, List<int> info) {
    final prk = (HMac(SHA256Digest(), 64)..init(KeyParameter(Uint8List(32)))).process(Uint8List.fromList(ikm));
    return (HMac(SHA256Digest(), 64)..init(KeyParameter(prk))).process(Uint8List.fromList([...info, 1]));
  }

  /// Schlüssel zum Verpacken des Datenschlüssels aus dem PRF-Ergebnis (base64url)
  static Uint8List passkeyWrapKey(String prfB64url) =>
      hkdf32(base64Url.decode(base64Url.normalize(prfB64url)), utf8.encode('angaro-passkey-dek-v1'));

  static String authHash(Uint8List master) => base64Encode(hmac(master, 'angaro-auth-v1'));
  static Uint8List kek(Uint8List master) => hmac(master, 'angaro-enc-v1');

  /// AES-256-GCM. Ergebnis: base64(nonce ‖ chiffrat ‖ tag)
  static String encrypt(Uint8List key, List<int> plain) {
    final nonce = randomBytes(12);
    final gcm = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
    final out = gcm.process(Uint8List.fromList(plain));
    return base64Encode([...nonce, ...out]);
  }

  /// Wirft [CryptoException], wenn Schlüssel oder Daten nicht passen.
  static Uint8List decrypt(Uint8List key, String data) {
    try {
      final bytes = base64Decode(data);
      final gcm = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(key), 128, bytes.sublist(0, 12), Uint8List(0)));
      return gcm.process(bytes.sublist(12));
    } catch (e) {
      throw CryptoException(CoreText.current.decryptFailed);
    }
  }

  static String encryptJson(Uint8List key, Object json) => encrypt(key, utf8.encode(jsonEncode(json)));
  static Object? decryptJson(Uint8List key, String data) => jsonDecode(utf8.decode(decrypt(key, data)));

  // ---------------------------------------------------- Wiederherstellung

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // ohne 0/O, 1/I

  /// z. B. `K7QM-2XRA-PW9F-HT3C-ZNBE-L4UD` (120 Bit)
  static String newRecoveryCode() {
    final chars = List.generate(24, (_) => _alphabet[_random.nextInt(_alphabet.length)]);
    return [for (var i = 0; i < 24; i += 4) chars.sublist(i, i + 4).join()].join('-');
  }

  static String normalizeRecoveryCode(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '').replaceAll('0', 'O').replaceAll('1', 'I');

  static Uint8List recoveryKey(String code) {
    final d = SHA256Digest();
    return d.process(Uint8List.fromList(utf8.encode('angaro-recovery-v1:${normalizeRecoveryCode(code)}')));
  }
}

class CryptoException implements Exception {
  CryptoException(this.message);

  final String message;

  @override
  String toString() => message;
}
