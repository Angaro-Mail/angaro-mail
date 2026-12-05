// Vorschau des Schutz-Berichts (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/weekly_report_screen.dart';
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
    await _font('Fraunces', ['assets/fonts/Fraunces-600.ttf']);
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester tester, String name, {double width = 430}) async {
    tester.view.physicalSize = Size(width * 3, 932 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFF6B4DFF));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors], scaffoldBackgroundColor: colors.bg,
          appBarTheme: AppBarTheme(backgroundColor: Colors.transparent, foregroundColor: colors.text, surfaceTintColor: Colors.transparent,
              scrolledUnderElevation: 0, elevation: 0, centerTitle: true, leadingWidth: 64,
              titleTextStyle: TextStyle(fontFamily: 'Manrope', fontSize: 20, fontWeight: FontWeight.w700, color: colors.text)),
          actionIconTheme: ActionIconThemeData(closeButtonIconBuilder: (context) => Container(
              width: 38, height: 38, alignment: Alignment.center,
              decoration: BoxDecoration(color: colors.pane, shape: BoxShape.circle, border: Border.all(color: colors.border.withValues(alpha: .7)),
                  boxShadow: [BoxShadow(color: const Color(0xFF13233A).withValues(alpha: .08), blurRadius: 10, offset: const Offset(0, 3))]),
              child: Icon(Icons.close_rounded, size: 22, color: colors.text)))),
      home: RepaintBoundary(
        key: _key,
        child: WeeklyReportScreen(at: DateTime(2026, 11, 29, 18), stats: const {'pixels': 47, 'scripts': 6, 'links': 23, 'warned': 3, 'danger': 1}),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 3);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
  }

  testWidgets('Schutz-Bericht', (t) => shot(t, 'weekly-1'));
}
