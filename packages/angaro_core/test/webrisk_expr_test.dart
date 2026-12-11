import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/src/webrisk_expr.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/webrisk-vectors.json)
void main() {
  final cases = (jsonDecode(File('test/vectors/webrisk-vectors.json').readAsStringSync()) as List).cast<Map<String, Object?>>();
  for (final c in cases) {
    test('Web Risk: ${c['url']}', () => expect(WebRiskExpr.expressions(c['url'] as String), c['expr']));
  }
}
