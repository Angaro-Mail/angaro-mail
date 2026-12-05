// Vorschau des Abmelde-Fensters (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/device_switch.dart';
import 'package:angaro/ui/style.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

final _key = GlobalKey();

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['assets/fonts/Fraunces-600.ttf']);
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester tester, String name, {bool on = false, double width = 430}) async {
    tester.view.physicalSize = Size(width * 3, 932 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFFB98535));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors], scaffoldBackgroundColor: colors.bg,
          switchTheme: SwitchThemeData(trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? colors.accent : null))),
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(
          backgroundColor: Colors.black54,
          body: Builder(builder: (context) {
            return const SignOutDialog(email: 'daniel@angaro.io', lost: [
              LocalOnlyItem('pop3', label: 'info@diefotobox.at', count: 86),
              LocalOnlyItem('outbox', count: 2),
            ]);
          }),
        ),
      ),
    ));
    if (on) {
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
    }
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 3);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
  }

  testWidgets('Abmelden – aus', (t) => shot(t, 'signout-1'));
  testWidgets('Abmelden – Daten entfernen', (t) => shot(t, 'signout-2', on: true));
  testWidgets('Abmelden – breit', (t) => shot(t, 'signout-3', width: 820));
}
