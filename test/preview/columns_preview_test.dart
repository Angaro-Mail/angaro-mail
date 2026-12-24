// Vorschau einheitliche Spalten (Mail, Tresor, Zusagen, Anhänge): flutter test test/preview/columns_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/kit.dart';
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

Widget _empty(AngaroColors k, String text) => Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Image.asset('assets/brand/angaro-bote.webp', width: 160),
        const SizedBox(height: 16),
        Text(text, style: TextStyle(color: k.sub, fontSize: 17)),
      ]),
    );

Widget _pane(AngaroColors k, Widget head, Widget body, String right) => SizedBox(
      height: 520,
      child: Row(children: [
        Container(width: 120, color: k.side),
        SizedBox(width: 380, child: ColumnPane(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 10), Expanded(child: body)]))),
        const ColumnLine(),
        Expanded(child: ReaderPane(child: _empty(k, right))),
      ]),
    );

Widget _pill(AngaroColors k, String t) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Align(alignment: Alignment.centerLeft, child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(color: k.accent, borderRadius: BorderRadius.circular(999)),
        child: Text(t, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      )),
    );

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Spalten', (tester) async {
    tester.view.physicalSize = const Size(1100 * 2, 2140 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0), side: const Color(0xFF1C0D33), tinted: true);
    final sep = Container(height: 8, color: Colors.black);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k]),
      home: RepaintBoundary(
        key: _key,
        child: Material(child: Column(children: [
          _pane(k, ColumnHead(title: 'Alle Posteingänge', subtitle: '76 Mails · 2 ungelesen', actions: [
            RoundIconButton(icon: Icons.done_all_rounded, onPressed: () {}),
            RoundIconButton(icon: Icons.refresh_rounded, onPressed: () {}),
          ]), Column(children: [_pill(k, 'Alle  2')]), 'Keine Nachricht ausgewählt'),
          sep,
          _pane(k, const ColumnHead(title: 'Tresor'), Center(child: Icon(Icons.lock_outline_rounded, size: 48, color: k.sub)), 'Wähle eine Mail im Tresor aus.'),
          sep,
          _pane(k, ColumnHead(title: 'Offene Zusagen', actions: [RoundIconButton(icon: Icons.refresh_rounded, onPressed: () {})]),
              Column(children: [_pill(k, 'Alle')]), 'Wähle einen Eintrag aus.'),
          sep,
          _pane(k, ColumnHead(title: 'Anhänge', subtitle: '65 Dateien · 39.0 MB', actions: [RoundIconButton(icon: Icons.sort_rounded, onPressed: () {})]),
              const SizedBox(), 'Alle Dateien'),
        ])),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/columns.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
