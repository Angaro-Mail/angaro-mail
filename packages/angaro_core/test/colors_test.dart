import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/color-vectors.json)
void main() {
  test('Eigene Farben – gleiche Ergebnisse wie im Webmailer', () {
    final cases = jsonDecode(File('test/vectors/color-vectors.json').readAsStringSync()) as List;
    for (final c in cases.cast<Map>()) {
      expect(readableAccent(c['in'] as String), c['accent'], reason: 'Schaltfläche ${c['in']}');
      expect(readableSide(c['in'] as String), c['side'], reason: 'Spalte ${c['in']}');
      expect(sideIsLight(c['in'] as String), c['lightSide'], reason: 'Schrift der Spalte ${c['in']}');
    }
    expect(readableAccent('kaputt'), '#b98535');
    expect(hexToArgb('#13233a'), 0xFF13233A);
  });
}
