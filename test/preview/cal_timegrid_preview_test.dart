// Vorschau Zeitachse (Woche) wie im Webmailer: flutter test test/preview/cal_timegrid_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/calendar/cal_time_grid.dart';
import 'package:angaro/calendar/calendar_data.dart';
import 'package:angaro/calendar/holidays.dart';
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

UiEvent _e(String id, String title, DateTime s, DateTime e, Color c) => UiEvent(
    key: id, ev: CalEvent(uid: id, summary: title, start: s.millisecondsSinceEpoch, end: e.millisecondsSinceEpoch), calId: 'x', calName: 'Privat', color: c, readOnly: false);

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Zeitachse Woche', (tester) async {
    tester.view.physicalSize = const Size(1200 * 2, 720 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0));
    const blue = Color(0xFF3D6FD8), green = Color(0xFF2E9E6B), orange = Color(0xFFE07B28), pink = Color(0xFFE5484D), violet = Color(0xFFB517E0);
    final now = DateTime.now();
    final mon = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    DateTime t(int d, int h, [int m = 0]) => DateTime(mon.year, mon.month, mon.day + d, h, m);
    final events = [
      _e('1', 'Arbeiten', t(0, 6, 15), t(0, 14), violet),
      _e('2', 'Schule', t(0, 7, 50), t(0, 13, 5), pink),
      _e('3', 'Blutabnahme', t(0, 9), t(0, 10), blue),
      _e('4', 'Hausmüll', t(1, 8), t(1, 8, 30), green),
      _e('5', 'Projektbesprechung mit Kundin', t(2, 10), t(2, 11, 30), orange),
      _e('6', 'Mittag', t(2, 10, 15), t(2, 11), green),
      _e('7', 'Telefonat', t(3, 9), t(3, 9, 20), blue),
      _e('8', 'Fotobox aufbauen', t(4, 8), t(4, 12), orange),
      _e('9', 'Lieferung', t(4, 9, 30), t(4, 10, 30), violet),
      UiEvent(key: 'r', ev: CalEvent(uid: 'r', summary: 'Restmüll', allDay: true, start: t(1, 0).millisecondsSinceEpoch, end: t(2, 0).millisecondsSinceEpoch), calId: 'x', calName: 'Privat', color: green, readOnly: false),
    ];
    final byDay = <String, List<UiEvent>>{};
    for (final e in events) {
      for (final d in e.ev.days()) {
        (byDay[d] ??= []).add(e);
      }
    }
    Widget chip(UiEvent e, String kk, double? h) => Container(
          padding: const EdgeInsets.fromLTRB(6, 3, 4, 2),
          decoration: BoxDecoration(
            color: Color.alphaBlend(e.color.withValues(alpha: .20), k.pane),
            borderRadius: BorderRadius.circular(6),
            border: Border(left: BorderSide(color: e.color, width: 3)),
          ),
          clipBehavior: Clip.hardEdge,
          child: (h ?? 0) < 34
              ? Text('${e.ev.summary} ', maxLines: 1, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: k.text))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Flexible(child: Text(e.ev.summary, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: k.text, height: 1.2))),
                  Row(children: [
                    Icon(Icons.schedule_rounded, size: 11, color: k.sub),
                    const SizedBox(width: 3),
                    Expanded(child: Text('08:00 – 09:00', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: k.sub))),
                  ]),
                ]),
        );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k]),
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(
          backgroundColor: k.pane,
          body: CalTimeGrid(
            days: [for (var i = 0; i < 7; i++) DateTime(mon.year, mon.month, mon.day + i)],
            today: dayKey(now),
            selected: dayKey(now),
            byDay: byDay,
            header: (d, kk) => Text('${['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'][d.weekday - 1]} ${d.day}',
                style: TextStyle(fontWeight: FontWeight.w800, color: kk == dayKey(now) ? k.accent : k.text)),
            chip: chip,
            drop: (kk, c) => c,
            onPickDay: (_) {},
            onNew: (_) {},
            current: true,
            allDayLabel: 'ganztägig',
            holidays: {dayKey(DateTime(mon.year, mon.month, mon.day + 3)): 'Neujahr'},
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/timegrid.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
