import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

/// Echte Newsletter (anonymisiert genug: keine persönlichen Daten) am iPhone-Format rendern und prüfen,
/// dass der Text die volle Breite nutzt – früher landete er im mittleren Drittel.
Future<Rect> _layout(WidgetTester t, String file, String probe) async {
  t.view.physicalSize = const Size(390 * 3, 2400 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final html = fitHtmlForScreen(File('test/fixtures/$file').readAsStringSync());
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
    padding: const EdgeInsets.all(12),
    child: HtmlWidget(html, buildAsync: false),
  ))));
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  final f = find.textContaining(probe, findRichText: true);
  if (f.evaluate().isEmpty) {
    // ignore: avoid_print
    for (final w in t.widgetList<RichText>(find.byType(RichText)).take(8)) print('TEXT: ${w.text.toPlainText().replaceAll('\n', ' ').substring(0, w.text.toPlainText().length.clamp(0, 80))}');
  }
  expect(f, findsWidgets);
  return t.getRect(f.first);
}

void main() {
  testWidgets('App Store Connect: Text nutzt die Breite', (t) async {
    final r = await _layout(t, 'appstore.html', 'The following build');
    expect(r.width, greaterThan(300));
  });
  testWidgets('willhaben: Text nutzt die Breite', (t) async {
    final r = await _layout(t, 'willhaben.html', 'Bitte beachte');
    expect(r.width, greaterThan(300));
  });
}
