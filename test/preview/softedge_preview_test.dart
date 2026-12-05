// Vorschau weiche Kante (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/kit.dart';
import 'package:angaro/ui/soft_edge.dart';
import 'package:angaro/ui/style.dart';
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
    await _font('Manrope', ['400', '600', '700'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
  });

  Future<void> shot(WidgetTester tester, String name, bool soft) async {
    tester.view.physicalSize = const Size(430 * 3, 560 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFF6B4FD8));
    final c = ScrollController();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: soft ? const AngaroScrollBehavior() : const MaterialScrollBehavior(),
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors]),
      home: RepaintBoundary(
        key: _key,
        child: MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(top: 54), size: Size(430, 560)),
          child: AngaroBackdrop(
            child: Material(color: Colors.transparent, child: SafeArea(
              child: ListView.builder(
                controller: c,
                padding: const EdgeInsets.all(12),
                itemCount: 40,
                itemBuilder: (_, i) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                  child: Text('Absender ${i + 1}\nBetreff der Nachricht Nummer ${i + 1}', style: const TextStyle(fontSize: 15, height: 1.4)),
                ),
              ),
            )),
          ),
        ),
      ),
    ));
    c.jumpTo(137);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 2);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
  }

  testWidgets('vorher', (t) => shot(t, 'softedge-vorher', false));
  testWidgets('nachher', (t) => shot(t, 'softedge-nachher', true));
}
