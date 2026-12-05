// Vorschau: Safety-Check-Markierung am Absenderbild in der Liste (nicht Teil der normalen Tests)
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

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

const _warn = Color(0xFFD49B0B), _danger = Color(0xFFB4412B);

Widget _avatar(Color bg, String initials, Color? ring, bool badge) {
  final core = CircleAvatar(radius: 20, backgroundColor: bg, child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)));
  if (ring == null) return core;
  return SizedBox(
    width: 40, height: 40,
    child: Stack(clipBehavior: Clip.none, children: [
      core,
      Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ring, width: 2.5)))),
      if (badge)
        Positioned(right: -3, bottom: -3, child: Container(
          width: 17, height: 17,
          decoration: BoxDecoration(color: ring, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
          child: const Icon(Icons.priority_high_rounded, size: 11, color: Colors.white),
        )),
    ]),
  );
}

Widget _row(String name, String subject, String when, Color bg, String initials, {Color? ring, bool badge = false, bool unread = false}) {
  const text = Color(0xFF13233A), sub = Color(0xFF5F6979);
  return Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0x8CE3E6EC))),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _avatar(bg, initials, ring, badge),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: text, fontWeight: unread ? FontWeight.w700 : FontWeight.w500))),
            const SizedBox(width: 8),
            Text(when, style: const TextStyle(fontSize: 12.5, color: sub)),
          ]),
          const SizedBox(height: 3),
          Text(subject, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: unread ? text : sub, fontWeight: unread ? FontWeight.w600 : FontWeight.w400)),
        ])),
      ]),
    ),
  );
}

final _key = GlobalKey();

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Markierung am Logo', (tester) async {
    tester.view.physicalSize = const Size(1170, 1050);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFFB98535));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors], scaffoldBackgroundColor: colors.pane),
      home: RepaintBoundary(key: _key, child: Scaffold(
        body: ListView(padding: const EdgeInsets.fromLTRB(8, 20, 8, 0), children: [
          _row('App Store Connect', 'Version 1.0.51 (242) is ready', '06:12', const Color(0xFF13233A), 'AS', unread: true),
          const SizedBox(height: 8),
          _row('PayPal', 'Ihr Konto wurde eingeschränkt – jetzt bestätigen', '05:40', const Color(0xFF1E5AA8), 'PP', ring: _danger, badge: true, unread: true),
          const SizedBox(height: 8),
          _row('zooplus service', 'Paket 1 (von 1) Ihrer Bestellung ist unterwegs', '07:19', const Color(0xFF2E8B3D), 'ZS'),
          const SizedBox(height: 8),
          _row('Post AT Zustellung', 'Ihre Sendung konnte nicht zugestellt werden', 'Gestern', const Color(0xFF8A6D00), 'PZ', ring: _warn),
          const SizedBox(height: 8),
          _row('Meta Business Support', 'Mitteilung über Richtlinienverstöße', 'Gestern', const Color(0xFF9C4A3A), 'MB'),
        ]),
      )),
    ));
    final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 3);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory('test/preview/out').createSync(recursive: true);
      File('test/preview/out/trust-ring.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
