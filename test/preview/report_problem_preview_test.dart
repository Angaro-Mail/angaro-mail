// Vorschau „Problem melden“ als Fenster: flutter test test/preview/report_problem_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/report_problem.dart';
import 'package:angaro/ui/stripe_border.dart';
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

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Problem melden Fenster', (tester) async {
    tester.view.physicalSize = const Size(1100 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0));
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: 'Manrope',
        extensions: [k],
        textTheme: const TextTheme(titleLarge: TextStyle(fontFamily: 'Fraunces', fontSize: 24, fontWeight: FontWeight.w600)),
        dialogTheme: DialogThemeData(backgroundColor: k.pane, shape: StripeBorder(borderRadius: BorderRadius.circular(24), from: const Color(0xFFFF4FD8), to: k.accent)),
      ),
      home: RepaintBoundary(
        key: key,
        child: Container(
          color: const Color(0xFF7A7590),
          child: const ReportProblemScreen(window: true, previewDiagnostics: {'app': '1.0.64'}, previewSignedIn: true),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/report_problem.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
