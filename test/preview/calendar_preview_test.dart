// Vorschau Kalender am Handy (Monatskarte + Tag darunter): flutter test test/preview/calendar_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/calendar/cal_widgets.dart';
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
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Kalender Handy', (tester) async {
    tester.view.physicalSize = const Size(400 * 3, 1060 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0));
    const blue = Color(0xFF3D6FD8), green = Color(0xFF2E9E6B), orange = Color(0xFFE07B28), pink = Color(0xFFB517E0);
    final dots = <String, List<Color>>{
      '2026-12-01': [blue], '2026-12-03': [blue, green], '2026-12-07': [orange], '2026-12-09': [blue, pink, green],
      '2026-12-12': [blue, green, pink], '2026-12-15': [orange], '2026-12-17': [blue], '2026-12-18': [pink, green],
      '2026-12-24': [orange, pink], '2026-12-31': [green],
    };
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k], scaffoldBackgroundColor: const Color(0xFFF3EEFB)),
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(
          backgroundColor: const Color(0xFFF3EEFB),
          body: ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 20), children: [
            // Kopf (vereinfacht wie in der App)
            Row(children: [
              const Icon(Icons.chevron_left_rounded, size: 28),
              const SizedBox(width: 4),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: 'Dezember ', style: serif(28, color: k.text)),
                  TextSpan(text: '2026', style: serif(28, color: k.sub, weight: FontWeight.w500)),
                ])),
              ),
              IconButton(onPressed: () {}, icon: const Icon(Icons.search_rounded)),
              IconButton.filled(onPressed: () {}, style: IconButton.styleFrom(backgroundColor: k.accent), icon: const Icon(Icons.add_rounded, color: Colors.white)),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              IconButton(onPressed: () {}, icon: Icon(Icons.chevron_left_rounded, color: k.sub)),
              OutlinedButton(onPressed: () {}, child: const Text('Heute')),
              IconButton(onPressed: () {}, icon: Icon(Icons.chevron_right_rounded, color: k.sub)),
              const Spacer(),
              OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.calendar_view_month_rounded, size: 18), label: const Text('Monat')),
            ]),
            const SizedBox(height: 8),
            CalMonthCard(
              month: DateTime(2026, 12), gridStart: DateTime(2026, 11, 30), today: '2026-12-12', selected: '2026-12-12',
              dots: dots, holidays: const {'2026-12-08': 'Mariä Empfängnis', '2026-12-25': 'Christtag', '2026-12-26': 'Stefanitag'}, onTap: (_) {},
            ),
            const CalDayHeader(badge: 'Heute', title: 'Samstag, 12. Dezember', count: 3),
            CalEventCard(title: 'Geburtstag Anna', allDay: true, calendar: 'Privat', color: green, onTap: () {}),
            CalEventCard(title: 'Hochzeit Berger – Fotobox aufbauen', from: '09:00', to: '10:30', location: 'Schloss Velden', calendar: 'dieFotobox', color: orange, running: true, onTap: () {}),
            CalEventCard(title: 'Telefonat mit Lisa Wagner', from: '13:00', to: '13:30', calendar: 'Arbeit', color: blue, onTap: () {}),
            CalEventCard(title: 'Weihnachtsfeier Verein', from: '19:00', to: '23:00', location: 'Gasthof Tallach', calendar: 'Privat', color: green, open: true, onTap: () {}),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 2);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/calendar.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
