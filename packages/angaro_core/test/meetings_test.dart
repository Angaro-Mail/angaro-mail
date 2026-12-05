import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/src/meetings.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/meeting-vectors.json)
void main() {
  final cases = jsonDecode(File('test/vectors/meeting-vectors.json').readAsStringSync()) as List;
  test('Besprechungs-Links erkennen', () {
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final got = findMeetings([c['text'] as String]).map((m) => {'p': m.provider, 'url': m.url}).toList();
      expect(got, (c['expect'] as List).map((e) => Map<String, String>.from(e as Map)).toList(), reason: c['text'] as String);
    }
  });
}
