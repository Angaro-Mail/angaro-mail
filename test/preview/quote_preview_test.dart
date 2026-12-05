// Vorschau Zitat im Schreibfenster (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/rich_body.dart';
import 'package:angaro/ui/style.dart';
import 'package:flutter_quill/flutter_quill.dart';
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
    // Quill nimmt in Tests die Standardschrift – für die Vorschau dieselbe Schrift darunter legen
    await _font('Roboto', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
  });

  testWidgets('Zitat', (tester) async {
    tester.view.physicalSize = const Size(430 * 2, 640 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFF6247FF), tinted: true);
    final body = RichBody();
    body.text = 'Hallo,\n\ndanke, passt für mich!\n\nLG Daniel\n\nAm 29.11.2026, 07:58 schrieb Tauchshop Klagenfurt:\n> Hallo Daniel\n>\n> Danke für Deine Buchung! Hier sind die Bestätigung, Zahlungsinformationen und wichtige Informationen zu Deinem Taucherlebnis!\n>\n> * Gesamtbetrag: EUR 29\n>> Früher zitierte Zeile\n>\n> Viele Grüße, dein Tauchshop-Team';
    final plain = body.text;
    body.styleQuote(plain.indexOf('\n\nAm '));
    expect(body.text, plain);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k]),
      localizationsDelegates: const [FlutterQuillLocalizations.delegate],
      home: RepaintBoundary(
        key: _key,
        child: Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Builder(builder: (context) => QuillEditor.basic(
              controller: body.controller,
              config: QuillEditorConfig(customStyles: RichBody.styles(context, k.text, k.sub, k.accent, fontFamily: 'Manrope')),
            )),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1.5);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    File('/mnt/user-data/outputs/zitat-app.png').writeAsBytesSync(img!.buffer.asUint8List());
  });
}
