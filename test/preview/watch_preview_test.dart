// App-Store-Bilder der Apple-Watch-App (422 × 514, Ultra 3), nachgebaut nach AngaroWatchApp.swift
// flutter test test/preview/watch_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const gold = Color(0xFFB98535);
const danger = Color(0xFFB4412B);
const cell = Color(0xFF222224);
const sub = Color(0xFF9A9AA0);
final _key = GlobalKey();

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

Widget _screen(String title, List<Widget> rows) => Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: gold, fontSize: 15, fontWeight: FontWeight.w600))),
          const Text('09:41', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 6),
        // Liste läuft unten aus dem Bild (wie beim Scrollen auf der Uhr)
        Expanded(child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows))),
      ]),
    );

Widget _cell(Widget child) => Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(11, 7, 11, 7),
      decoration: BoxDecoration(color: cell, borderRadius: BorderRadius.circular(16)),
      child: child,
    );

Widget _mail(String from, String subject, String time, {bool unread = false, bool warn = false}) => _cell(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        if (unread) ...[Container(width: 5, height: 5, decoration: const BoxDecoration(color: gold, shape: BoxShape.circle)), const SizedBox(width: 4)],
        if (warn) ...[const Icon(Icons.gpp_maybe_rounded, color: danger, size: 12), const SizedBox(width: 3)],
        Expanded(child: Text(from, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600))),
        Text(time, style: const TextStyle(color: sub, fontSize: 10.5)),
      ]),
      const SizedBox(height: 1),
      Text(subject, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: unread ? Colors.white : sub, fontSize: 12, height: 1.2)),
    ]));

Widget _event(String title, String when, Color c) => _cell(Row(children: [
      Container(width: 4, height: 30, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
          Text(when, style: const TextStyle(color: sub, fontSize: 10.5)),
        ]),
      ),
    ]));

void main() {
  setUpAll(() async {
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    final fonts = '$sdk/artifacts/material_fonts';
    await _font('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf']);
    await _font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester t, String name, Widget w) async {
    t.view.physicalSize = const Size(211, 257);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: RepaintBoundary(key: _key, child: Material(color: Colors.black, child: w)),
    ));
    final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final img = await b.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory('test/preview/out').createSync(recursive: true);
      File('test/preview/out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  testWidgets('Mails', (t) => shot(t, 'watch-1-mails', _screen('Alle Posteingänge', [
        _cell(const Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Text('3', style: TextStyle(color: gold, fontSize: 28, fontWeight: FontWeight.w600)),
          SizedBox(width: 6),
          Text('ungelesen', style: TextStyle(color: sub, fontSize: 12)),
        ])),
        _mail('Anna Berger', 'Fotos vom Wochenende sind online', '09:12', unread: true),
        _mail('Hotel Seeblick', 'Ihre Buchung ist bestätigt', '08:40', unread: true),
        _mail('Stadtwerke', 'Ihre Jahresabrechnung 2026', 'Gestern'),
      ])));

  testWidgets('Kalender', (t) => shot(t, 'watch-2-kalender', _screen('Diese Woche', [
        _event('Team-Besprechung', 'Heute · 10:00', const Color(0xFF3B6FD8)),
        _event('Zahnarzt', 'Morgen · 08:30', const Color(0xFF1D9E75)),
        _event('Geburtstag Lisa', 'Fr., 20. Nov. · ganztägig', gold),
      ])));
}
