// Vorschau Kontakt-Gruppen: flutter test test/preview/contact_groups_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/contact_groups.dart';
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

Contact _c(String f, String l, String mail, List<String> tags) => Contact(firstName: f, lastName: l, emails: [mail], tags: tags);

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Gruppen', (tester) async {
    tester.view.physicalSize = const Size(830 * 2, 760 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0));
    final people = [
      _c('Anna', 'Painter', 'anna@example.at', ['Familie']),
      _c('Thomas', 'Painter', 'thomas@example.at', ['Familie']),
      _c('Maria', 'Gruber', 'maria@example.at', ['Familie', 'Freunde']),
      _c('Lisa', 'Wagner', 'kunde@example.at', ['Freunde']),
      _c('Markus', 'Huber', 'markus@example.at', ['Freunde']),
      _c('Eva', 'Berger', 'eva@example.at', ['Verein']),
      _c('Peter', 'Kofler', 'peter@example.at', ['Verein']),
    ];
    Widget phone(Widget child) => SizedBox(width: 390, child: ClipRRect(borderRadius: BorderRadius.circular(24), child: Material(color: const Color(0xFFF3EEFB), child: child)));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k]),
      home: RepaintBoundary(
        key: _key,
        child: ColoredBox(
          color: const Color(0xFFE6DDF4),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              phone(Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Kontakte', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: k.text)),
                  const SizedBox(height: 10),
                  SegmentedButton<int>(segments: const [
                    ButtonSegment(value: 0, label: Text('Alle')),
                    ButtonSegment(value: 1, label: Text('Gruppen')),
                    ButtonSegment(value: 2, label: Text('Geburtstage')),
                  ], selected: const {1}, onSelectionChanged: (_) {}, showSelectedIcon: false),
                  ContactGroupsView(contacts: people, onOpen: (_) {}, onNew: (_) {}),
                ]),
              )),
              const SizedBox(width: 14),
              phone(SizedBox(
                height: 640,
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: ContactGroupBody(name: 'Familie', members: people.where((p) => p.tags.contains('Familie')).toList(),
                      onAdd: () {}, onWrite: () {}, onOpen: (_) {}, onRemove: (_) {}),
                ),
              )),
            ]),
          ),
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
    File('test/preview/out/contact_groups.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
