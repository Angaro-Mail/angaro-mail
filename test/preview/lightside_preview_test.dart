// Vorschau helle Farbwelten (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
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

Widget _mock(String id, String name, bool dark) {
  final accent = AngaroColors.accents[id]!;
  final side0 = AngaroColors.sides[id]!;
  final side = dark ? Color.lerp(const Color(0xFF16133A), accent, .18)! : side0;
  final sl = side.computeLuminance() > .5;
  final k = dark
      ? AngaroColors.dark(accent, side: side, sideLight: sl, tinted: true)
      : AngaroColors.light(accent, side: side, sideLight: sl, tinted: true);
  Widget item(IconData i, String t, {bool sel = false, String? n}) => Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
            color: sel ? Color.alphaBlend(k.accent.withValues(alpha: .28), k.side) : null, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(i, size: 18, color: sel ? (k.sideLight ? k.sideInk : Colors.white) : k.sideInk.withValues(alpha: .92)),
          const SizedBox(width: 10),
          Expanded(child: Text(t, style: TextStyle(fontSize: 14, color: sel ? (k.sideLight ? k.sideInk : Colors.white) : k.sideInk, fontWeight: sel ? FontWeight.w700 : FontWeight.w500))),
          if (n != null) Text(n, style: TextStyle(fontSize: 12, color: k.sideMuted)),
        ]),
      );
  Widget row(String from, String subj, String time, {bool unread = false}) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(14), border: Border.all(color: k.border)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 15, backgroundColor: k.accent.withValues(alpha: .16), child: Text(from[0], style: TextStyle(color: k.accent, fontWeight: FontWeight.w800, fontSize: 13))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(from, style: TextStyle(fontWeight: unread ? FontWeight.w800 : FontWeight.w600, color: k.text, fontSize: 13.5))),
              Text(time, style: TextStyle(fontSize: 11.5, color: unread ? k.accent : k.sub)),
            ]),
            Text(subj, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: k.sub)),
          ])),
        ]),
      );
  return Theme(
    data: ThemeData(fontFamily: 'Manrope', brightness: dark ? Brightness.dark : Brightness.light, extensions: [k]),
    child: Material(type: MaterialType.transparency, child: SizedBox(
      width: 520,
      height: 400,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Row(children: [
          Container(
            width: 190,
            color: k.side,
            padding: const EdgeInsets.fromLTRB(10, 16, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 14),
                child: Image.asset(k.sideLight ? 'assets/brand/logo-mail-dark.png' : 'assets/brand/logo-mail-inverted.png', height: 26, alignment: Alignment.centerLeft),
              ),
              item(Icons.inbox_rounded, 'Posteingang', sel: true, n: '12'),
              item(Icons.star_outline_rounded, 'Markiert'),
              item(Icons.send_outlined, 'Gesendet'),
              item(Icons.drafts_outlined, 'Entwürfe', n: '2'),
              item(Icons.calendar_today_outlined, 'Kalender'),
              item(Icons.people_outline_rounded, 'Kontakte'),
              const Spacer(),
              Text(name, style: TextStyle(color: k.sideMuted, fontSize: 12, fontWeight: FontWeight.w700)),
            ]),
          ),
          Expanded(
            child: AngaroBackdrop(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Posteingang', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: k.text)),
                  const SizedBox(height: 10),
                  row('Anna Berger', 'Fotos vom Wochenende', '09:41', unread: true),
                  row('Stadtwerke', 'Ihre Rechnung November', '08:15'),
                  row('Markus Huber', 'Re: Termin nächste Woche', 'Gestern'),
                  row('Paketdienst', 'Ihre Sendung ist unterwegs', 'Gestern'),
                ]),
              ),
            ),
          ),
        ]),
      ),
    )),
  );
}

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  for (final dark in [false, true]) {
    testWidgets('helle Farbwelten ${dark ? 'dunkel' : 'hell'}', (tester) async {
      tester.view.physicalSize = const Size(1100 * 2, 860 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RepaintBoundary(
          key: _key,
          child: Container(
            color: dark ? const Color(0xFF111111) : const Color(0xFFE9E6F2),
            padding: const EdgeInsets.all(20),
            child: Wrap(spacing: 20, runSpacing: 20, children: [
              _mock('wolke', 'Wolke', dark),
              _mock('salbei', 'Salbei', dark),
              _mock('sand', 'Sand', dark),
              _mock('rose', 'Rosé', dark),
            ]),
          ),
        ),
      ));
      await tester.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await tester.pump();
      final img = await tester.runAsync(() async {
        final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final i = await b.toImage(pixelRatio: 1.5);
        return (await i.toByteData(format: ui.ImageByteFormat.png))!;
      });
      File('/mnt/user-data/outputs/farbwelten-hell-${dark ? 'dunkel' : 'hell'}.png').writeAsBytesSync(img!.buffer.asUint8List());
    });
  }
}
