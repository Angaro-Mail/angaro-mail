// Vorschau Paketverfolgung (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/message_view.dart';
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

  Future<void> shot(WidgetTester tester, String name, bool dark) async {
    tester.view.physicalSize = const Size(430 * 3, 330 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = dark ? AngaroColors.dark(const Color(0xFFB98535)) : AngaroColors.light(const Color(0xFFB98535));
    final ps = Parcels.detect(html: '<a href="https://nolp.dhl.de/x?idc=00340434161094015902">x</a>', text: 'Ihre Sendung RR123456785AT ist unterwegs');
    await tester.pumpWidget(RepaintBoundary(key: _key, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', brightness: dark ? Brightness.dark : Brightness.light, extensions: [colors], scaffoldBackgroundColor: colors.bg),
      home: Scaffold(
        backgroundColor: colors.pane,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Ihr Paket ist unterwegs', style: TextStyle(fontFamily: 'Fraunces', fontSize: 22, color: colors.text)),
            const SizedBox(height: 16),
            for (final p in ps) ParcelCard(parcel: p),
            Text('Hallo, deine Bestellung #4711 wurde heute versendet …', style: TextStyle(color: colors.text)),
          ]),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 3);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
  }

  testWidgets('Paket hell', (t) => shot(t, 'parcel_light', false));
  testWidgets('Paket dunkel', (t) => shot(t, 'parcel_dark', true));
}
