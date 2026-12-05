import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Tresor (Angaro Pro): PIN-Prüfwert wie im Webmailer (web/lib/vault.ts):
/// PBKDF2-SHA256 über „angaro-vault:PIN“ mit Salz, 32 Byte, Base64.
class VaultPin {
  const VaultPin({required this.salt, required this.hash, required this.iter});

  final String salt;
  final String hash;
  final int iter;

  static VaultPin? fromJson(Map<String, Object?> j) {
    final h = j['hash'], s = j['salt'], i = j['iter'];
    if (h is! String || s is! String || i is! num) return null;
    return VaultPin(salt: s, hash: h, iter: i.toInt());
  }

  Map<String, Object?> toJson() => {'salt': salt, 'hash': hash, 'iter': iter};

  static String derive(String pin, List<int> salt, int iter) {
    final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(Uint8List.fromList(salt), iter, 32));
    return base64.encode(d.process(Uint8List.fromList(utf8.encode('angaro-vault:$pin'))));
  }

  static VaultPin create(String pin, {int iter = 120000}) {
    final r = Random.secure();
    final salt = List<int>.generate(16, (_) => r.nextInt(256));
    return VaultPin(salt: base64.encode(salt), hash: derive(pin, salt, iter), iter: iter);
  }

  bool check(String pin) => derive(pin, base64.decode(salt), iter) == hash;

  static bool valid(String pin) => RegExp(r'^\d{4,8}$').hasMatch(pin);
}
