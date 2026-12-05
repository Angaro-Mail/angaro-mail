import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Passwortgeschützte Mail (Pro) – identisch zu web/lib/securemail.ts:
/// Schlüssel = SHA-256(Zufallswert aus dem Link nach „#“ ‖ PBKDF2-SHA256(Passwort, Salz)) → AES-256-GCM.
/// Der Server bekommt weder den Zufallswert noch das Passwort.
class SecureMail {
  SecureMail._();

  static const iterations = 310000;
  static final _rnd = Random.secure();
  static Uint8List _random(int n) => Uint8List.fromList(List.generate(n, (_) => _rnd.nextInt(256)));

  static Uint8List _key(Uint8List k1, String password, Uint8List salt, int iter) {
    final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(salt, iter, 32));
    final k2 = kdf.process(Uint8List.fromList(utf8.encode(password)));
    return SHA256Digest().process(Uint8List.fromList([...k1, ...k2]));
  }

  static Uint8List _gcm(bool forEncrypt, Uint8List key, Uint8List iv, Uint8List data) {
    final c = GCMBlockCipher(AESEngine())..init(forEncrypt, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
    return c.process(data);
  }

  static String _b64url(Uint8List b) => base64Url.encode(b).replaceAll('=', '');
  static Uint8List _unb64(String s) {
    final t = s.replaceAll('-', '+').replaceAll('_', '/');
    return base64Decode(t.padRight((t.length + 3) ~/ 4 * 4, '='));
  }

  /// Verschlüsseln (rechenintensiv, eigenes Isolate): Daten für /v1/secure plus Link-Teil nach „#“
  static Future<({String ct, String salt, String iv, int iter, String fragment})> encrypt(Map<String, Object?> payload, String password) =>
      Isolate.run(() {
        final k1 = _random(32), salt = _random(16), iv = _random(12);
        final ct = _gcm(true, _key(k1, password, salt, iterations), iv, Uint8List.fromList(utf8.encode(jsonEncode(payload))));
        return (ct: base64Encode(ct), salt: base64Encode(salt), iv: base64Encode(iv), iter: iterations, fragment: _b64url(k1));
      });

  /// Entschlüsseln; wirft bei falschem Passwort oder Link
  static Map<String, Object?> decryptSync(({String ct, String salt, String iv, int iter}) d, String fragment, String password) {
    final plain = _gcm(false, _key(_unb64(fragment), password, _unb64(d.salt), d.iter), _unb64(d.iv), _unb64(d.ct));
    return jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
  }

  /// Starkes, gut abschreibbares Passwort (4 Blöcke)
  static String newPassword() {
    const abc = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final s = List.generate(16, (_) => abc[_rnd.nextInt(abc.length)]).join();
    return [for (var i = 0; i < 16; i += 4) s.substring(i, i + 4)].join('-');
  }
}
