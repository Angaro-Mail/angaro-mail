// Vorschau Termin-Fenster (iPad/Mac/Windows/Linux): flutter test test/preview/event_window_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/kit.dart';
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

final _key = GlobalKey();

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Termin-Fenster', (tester) async {
    tester.view.physicalSize = const Size(1280 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final a = AngaroColors.light(const Color(0xFFB517E0));
    Widget label(String t) =>
        Padding(padding: const EdgeInsets.only(top: 12, bottom: 6), child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.text)));
    Widget btn(String t) =>
        OutlinedButton(onPressed: () {}, style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)), child: Text(t, style: TextStyle(color: a.text)));
    final field = InputDecoration(
        filled: true,
        fillColor: a.pane,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: a.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: a.border)));
    final dialog = Material(
      color: a.pane,
      clipBehavior: Clip.antiAlias,
      shape: StripeBorder(borderRadius: BorderRadius.circular(24), from: const Color(0xFFFF4FD8), to: a.accent),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 6),
          child: Text('Neuer Termin', textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: a.text)),
        ),
        Flexible(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(24, 4, 24, 28), children: [
            label('Titel'),
            TextField(decoration: field, controller: TextEditingController(text: 'Abendessen mit Anna')),
            const SizedBox(height: 6),
            ToggleRow(title: 'ganztägig', value: false, onChanged: (_) {}),
            label('Beginn'),
            Wrap(spacing: 8, children: [btn('Sa., 19. Dez. 2026'), btn('19:00')]),
            label('Ende'),
            Wrap(spacing: 8, children: [btn('Sa., 19. Dez. 2026'), btn('20:30')]),
            label('Ort'),
            TextField(decoration: field.copyWith(hintText: 'Adresse oder Ort')),
            label('Kalender'),
            AngaroSelect<String>(value: 'a', items: [SelectItem('a', 'Angaro')], onChanged: (_) {}),
            label('Wiederholen'),
            AngaroSelect<String>(value: '', items: [SelectItem('', 'Nie')], onChanged: (_) {}),
            label('Erinnerung'),
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(12), border: Border.all(color: a.border)),
              child: Row(children: [
                Icon(Icons.notifications_active_rounded, size: 18, color: a.accent),
                const SizedBox(width: 10),
                Expanded(child: Text('15 Minuten vorher, 1 Stunde vorher', style: TextStyle(color: a.text))),
                Icon(Icons.expand_more_rounded, color: a.sub),
              ]),
            ),
            label('Notizen'),
            TextField(decoration: field, minLines: 3, maxLines: 3),
          ]),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: BoxDecoration(color: a.pane, border: Border(top: BorderSide(color: a.border))),
          child: Row(children: [
            Expanded(child: PillButton(label: 'Abbrechen', onPressed: () {})),
            const SizedBox(width: 10),
            Expanded(child: PillButton(label: 'Speichern', kind: PillKind.primary, onPressed: () {})),
          ]),
        ),
      ]),
    );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [a]),
      home: RepaintBoundary(
        key: _key,
        child: Stack(children: [
          Row(children: [
            Container(width: 240, color: const Color(0xFF1C0D33)),
            Expanded(child: Container(color: const Color(0xFFF7F3FC))),
            Container(width: 360, color: Colors.white),
          ]),
          const Positioned.fill(child: ColoredBox(color: Color(0x8C0B0616))),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580, maxHeight: 860 * .92),
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 40, offset: Offset(0, 18))]),
                      child: dialog)),
            ),
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/event_window.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
