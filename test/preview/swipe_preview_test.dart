// Vorschau-Bilder der Wischzeile (nicht Teil der normalen Tests): flutter test test/preview --update-goldens
@Tags(['preview'])
library;

import 'dart:io';

import 'package:angaro/ui/message_list.dart';
import 'package:angaro/ui/style.dart';
import 'dart:ui' as ui;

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

/// Nachbau von MessageCard (gleiche Abstände, Schriftgrößen, Ungelesen-Punkt am linken Rand)
Widget _row(String name, String subject, String when, Color avatar, String initials, {bool unread = false}) {
  const text = Color(0xFF13233A), sub = Color(0xFF5F6979);
  // wie die echte Liste: jede Mail als eigene Karte
  return Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0x8CE3E6EC))),
    child: Stack(children: [
      if (unread)
        Positioned(left: 2, top: 27, child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: Color(0xFFB98535), shape: BoxShape.circle))),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 20, backgroundColor: avatar, child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: text, fontWeight: unread ? FontWeight.w700 : FontWeight.w500))),
                const SizedBox(width: 8),
                Text(when, style: const TextStyle(fontSize: 12.5, color: sub)),
              ]),
              const SizedBox(height: 3),
              Row(children: [
                Container(width: 7, height: 7, margin: const EdgeInsets.only(right: 8), decoration: const BoxDecoration(color: Color(0xFF1D9E75), shape: BoxShape.circle)),
                Expanded(child: Text(subject, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: unread ? text : sub, fontWeight: unread ? FontWeight.w600 : FontWeight.w400))),
              ]),
            ]),
          ),
        ]),
      ),
    ]),
  );
}

final _key = GlobalKey();

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    // Symbole aus dem Flutter-SDK (Pfad über die laufende Flutter-Installation)
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    final icons = File('$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf');
    expect(icons.existsSync(), isTrue, reason: icons.path);
    await _font('MaterialIcons', [icons.path]);
  });

  Future<void> shot(WidgetTester tester, String name, Future<void> Function(TestGesture? g, Finder row) act) async {
    tester.view.physicalSize = const Size(1170, 900);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final colors = AngaroColors.light(const Color(0xFFB98535));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [colors], scaffoldBackgroundColor: colors.pane),
      home: RepaintBoundary(key: _key, child: Scaffold(
        // wie die echte Liste: 8 Punkte seitlicher Rand
        body: ListView(padding: const EdgeInsets.fromLTRB(8, 20, 8, 0), children: [
          _row('Customer Service EU', 'Ihre Referenznummer – D-U-N-S Request', 'Gestern', const Color(0xFF2B7A8C), 'CS'),
          const SizedBox(height: 8),
          SwipeRowPreview(child: _row('App Store Connect', 'App Store Connect: Version 1.0.47 (120) for iOS', '21:13', const Color(0xFF13233A), 'AS', unread: true)),
          const SizedBox(height: 8),
          _row('Team Tauchshop', 'Hey Buddy! Heiße News für kalte Tage', 'Mo', const Color(0xFF8A8F99), 'TT'),
          const SizedBox(height: 8),
          _row('App Store Connect', 'Version 1.0.18 (91) for App Store', 'Mo', const Color(0xFF13233A), 'AS'),
        ]),
      )),
    ));
    await act(null, find.byType(SwipeRowPreview));
    final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 3);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory('test/preview/out').createSync(recursive: true);
      File('test/preview/out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  testWidgets('offen: Antworten und Löschen', (t) => shot(t, '1-offen', (_, row) async {
        final g = await t.startGesture(t.getCenter(row));
        await g.moveBy(const Offset(-60, 0));
        await g.moveBy(const Offset(-100, 0));
        await g.up();
        await t.pumpAndSettle();
      }));
  testWidgets('durchgewischt (gehalten)', (t) => shot(t, '2-durchgewischt', (_, row) async {
        final g = await t.startGesture(t.getCenter(row));
        for (var i = 0; i < 12; i++) {
          await g.moveBy(const Offset(-20, 0));
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pump(const Duration(milliseconds: 300));
      }));
  testWidgets('losgelassen: löst sich auf', (t) => shot(t, '3-ausloesen', (_, row) async {
        final g = await t.startGesture(t.getCenter(row));
        for (var i = 0; i < 12; i++) {
          await g.moveBy(const Offset(-20, 0));
          await t.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await t.pump(const Duration(milliseconds: 160));
      }));
  testWidgets('rechts: Erledigt und Später', (t) => shot(t, '4-rechts', (_, row) async {
        final g = await t.startGesture(t.getCenter(row));
        await g.moveBy(const Offset(60, 0));
        await g.moveBy(const Offset(100, 0));
        await g.up();
        await t.pumpAndSettle();
      }));
}
