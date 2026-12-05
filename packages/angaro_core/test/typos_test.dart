import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/typo-vectors.json)
void main() {
  test('Tippfehler in Adressen', () {
    final cases = jsonDecode(File('test/vectors/typo-vectors.json').readAsStringSync()) as List;
    for (final c in cases.cast<List>()) {
      final known = c.length > 2 ? (c[2] as List).cast<String>() : const <String>[];
      expect(suggestAddress(c[0] as String, known), c[1], reason: c[0] as String);
    }
  });
}
