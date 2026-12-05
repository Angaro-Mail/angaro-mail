// Vorschau „Problem melden“ (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/report_problem.dart';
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

  testWidgets('Problem melden', (tester) async {
    tester.view.physicalSize = const Size(430 * 3, 932 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFF6B4FD8));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors], colorScheme: ColorScheme.fromSeed(seedColor: colors.accent),
          switchTheme: SwitchThemeData(trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? colors.accent : null))),
      home: RepaintBoundary(key: _key, child: const ReportProblemScreen(previewDiagnostics: {'app': {}}, previewSignedIn: false)),
    ));
    await tester.enterText(find.byType(TextField).first, 'Seit dem Update kommen bei meinem GMX-Konto keine neuen Mails mehr an.');
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 2);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/problem.png').writeAsBytesSync(img!.buffer.asUint8List());
  });
}
