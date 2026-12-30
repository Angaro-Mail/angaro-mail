import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/otp-vectors.json)
void main() {
  final cases = (jsonDecode(File('test/vectors/otp-vectors.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (final c in cases) {
    test('Code: ${c['name']}', () {
      final r = OtpDetect.detect(subject: c['subject'] as String?, text: c['text'] as String?, html: c['html'] as String?);
      expect(r?.code, c['code']);
      if (c['shown'] != null) expect(r?.shown, c['shown']);
    });
  }
}
