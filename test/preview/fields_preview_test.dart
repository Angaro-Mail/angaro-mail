// Vorschau der Eingabefelder (Feldname im Feld statt auf dem Rahmen): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/app.dart' show FieldBorder;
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
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Felder', (tester) async {
    tester.view.physicalSize = const Size(430 * 3, 520 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFF6247FF));
    InputDecoration d(String l, [IconData? i]) => InputDecoration(labelText: l, prefixIcon: i == null ? null : Icon(i));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k], scaffoldBackgroundColor: const Color(0xFFE6E0FA),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: k.pane,
            contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            border: FieldBorder(borderSide: BorderSide(color: k.border)),
            enabledBorder: FieldBorder(borderSide: BorderSide(color: k.border)),
            focusedBorder: FieldBorder(borderSide: BorderSide(color: k.accent, width: 1.6)),
          )),
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Row(children: [
                Expanded(child: TextField(controller: TextEditingController(text: 'Christine'), decoration: d('Vorname'))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: TextEditingController(text: 'Painter'), decoration: d('Nachname'))),
              ]),
              const SizedBox(height: 12),
              TextField(decoration: d('Firma', Icons.business_outlined)),
              const SizedBox(height: 12),
              TextField(controller: TextEditingController(text: 'christine-painter@gmx.at'), decoration: d('E-Mail (eine pro Zeile)', Icons.alternate_email)),
              const SizedBox(height: 12),
              TextField(decoration: d('Telefon (eine pro Zeile)', Icons.phone_outlined)),
              const SizedBox(height: 12),
              TextField(minLines: 2, maxLines: 4, decoration: d('Notizen')),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 3);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/fields.png').writeAsBytesSync(img!.buffer.asUint8List());
  });
}
