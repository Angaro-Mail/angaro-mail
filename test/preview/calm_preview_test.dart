// Vorschau Stil „Ruhig“ (Kontakt, Einstellungszeilen, Schaltflächen): flutter test test/preview/calm_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/contact_detail.dart';
import 'package:angaro/ui/kit.dart';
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

Widget _side(AngaroColors k) => Theme(
      data: ThemeData(fontFamily: 'Manrope', extensions: [k], scaffoldBackgroundColor: k.bg),
      child: Builder(builder: (context) => ColoredBox(
        color: k.bg,
        child: Column(children: [
          Expanded(
            child: ContactDetailView(
              contact: Contact(firstName: 'Lisa', lastName: 'Wagner', company: 'Wagner Fotografie',
                  emails: ['kunde@example.at'], emailLabels: ['work'], phones: ['+43 664 1234567'], phoneLabels: ['mobile'],
                  birthday: Birthday(24, 12, 1985)),
              onEdit: () {}, onFavorite: () {}, menu: IconButton(icon: const Icon(Icons.more_horiz_rounded), onPressed: () {}),
              today: DateTime(2026, 12, 22)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              SettingsTile(icon: Icons.image_outlined, title: 'Design', subtitle: 'Stil, Farbwelt, Schrift', onTap: () {}),
              SettingsTile(icon: Icons.notifications_none_rounded, title: 'Benachrichtigungen', onTap: () {}),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: PillButton(label: 'Duplizieren', icon: Icons.copy_all_outlined, onPressed: () {})),
                const SizedBox(width: 10),
                Expanded(child: PillButton(label: 'Bearbeiten', icon: Icons.edit_outlined, kind: PillKind.primary, onPressed: () {})),
              ]),
              const SizedBox(height: 10),
              PillButton(label: 'PEYK schreibt mit', icon: Icons.auto_awesome, onPressed: () {}),
            ]),
          ),
        ]),
      )),
    );

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Ruhig', (tester) async {
    tester.view.physicalSize = const Size(840 * 2, 1180 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final playful = AngaroColors.light(const Color(0xFFB517E0), side: const Color(0xFF1C0D33), tinted: true);
    final calm = AngaroColors.calmLight(AngaroColors.calmAccent(const Color(0xFFB517E0)));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: RepaintBoundary(
        key: _key,
        child: Row(children: [
          Expanded(child: _side(playful)),
          Container(width: 2, color: Colors.black26),
          Expanded(child: _side(calm)),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await b.toImage(pixelRatio: 1.5);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/calm.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
