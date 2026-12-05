import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

/// Hash einer Absenderadresse für den Push-Dienst (blockiert/stumm, Angaro Pro).
/// Gleich berechnet wie in push/src/service.ts und web/lib/senders.ts.
String quietHash(String email) {
  final d = SHA256Digest().process(Uint8List.fromList(utf8.encode('angaro-quiet:${email.trim().toLowerCase()}')));
  return d.map((b) => b.toRadixString(16).padLeft(2, '0')).join().substring(0, 32);
}
