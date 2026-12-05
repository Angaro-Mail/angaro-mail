// Vorschau Drehräder (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/style.dart';
import 'package:angaro/ui/wheel_picker.dart';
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
const _months = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
  });

  testWidgets('Drehräder', (tester) async {
    tester.view.physicalSize = const Size(820 * 2, 520 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFF6247FF), tinted: true);
    final years = [for (var y = 2026; y >= 1900; y--) y];
    Widget card(String title, Widget child, {double width = 370}) => Container(
          width: width,
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          decoration: BoxDecoration(color: const Color(0xFFF8F6FC), borderRadius: BorderRadius.circular(28)),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Color(0xFF13233A))),
            const SizedBox(height: 16),
            child,
            const SizedBox(height: 18),
            FilledButton(onPressed: () {}, child: const Text('Übernehmen')),
          ]),
        );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k], colorScheme: ColorScheme.fromSeed(seedColor: k.accent)),
      home: RepaintBoundary(
        key: _key,
        child: Material(color: const Color(0xFF5D5870), child: Container(
          padding: const EdgeInsets.all(24),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            card('Geburtstag', WheelPicker(columns: [
              WheelColumn(label: 'Tag', items: [for (var d = 1; d <= 30; d++) '$d'], index: 13, onChanged: (_) {}),
              WheelColumn(label: 'Monat', flex: 3, items: _months, index: 10, onChanged: (_) {}),
              WheelColumn(label: 'Jahr', flex: 2, items: ['–', for (final y in years) '$y'], index: years.indexOf(1999) + 1, onChanged: (_) {}),
            ])),
            const SizedBox(width: 24),
            card('Uhrzeit', Center(child: SizedBox(width: 170, child: WheelPicker(columns: [
              WheelColumn(label: 'Std.', items: [for (var h = 0; h < 24; h++) h.toString().padLeft(2, '0')], index: 9, looping: true, onChanged: (_) {}),
              WheelColumn(label: 'Min.', items: [for (var m = 0; m < 60; m++) m.toString().padLeft(2, '0')], index: 0, looping: true, onChanged: (_) {}),
            ]))), width: 290),
          ]),
        )),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1.5);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    File('/mnt/user-data/outputs/drehrad.png').writeAsBytesSync(img!.buffer.asUint8List());
  });
}
