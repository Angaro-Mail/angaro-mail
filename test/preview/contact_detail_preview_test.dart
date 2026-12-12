// Vorschau Kontaktdetails (nur lesen): flutter test test/preview/contact_detail_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/contact_detail.dart';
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
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Kontaktdetails', (tester) async {
    tester.view.physicalSize = const Size(400 * 3, 1180 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final k = AngaroColors.light(const Color(0xFFB517E0));
    final c = Contact(
      firstName: 'Lisa', lastName: 'Wagner', company: 'Wagner Fotografie', position: 'Inhaberin',
      emails: ['kunde@example.at', 'lisa@wagner-foto.example'], emailLabels: ['home', 'work'],
      phones: ['+43 664 1234567', '+43 4242 98765', '+43 4242 98766'], phoneLabels: ['mobile', 'work', 'fax'],
      addresses: [const PostalAddress(label: 'work', street: 'Hauptplatz 1', zip: '9500', city: 'Villach', country: 'Österreich')],
      birthday: Birthday(24, 12, 1985), anniversary: Birthday(5, 6, 2010),
      tags: ['Kunden', 'Fotografie'], favorite: true, notes: 'Bevorzugt Termine am Vormittag.',
    );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', extensions: [k], scaffoldBackgroundColor: const Color(0xFFF3EEFB)),
      home: RepaintBoundary(
        key: _key,
        child: ColoredBox(
          color: const Color(0xFFF3EEFB),
          child: ContactDetailView(contact: c, onEdit: () {}, onFavorite: () {}, menu: IconButton(icon: const Icon(Icons.more_horiz_rounded), onPressed: () {}),
              today: DateTime(2026, 12, 12)),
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
    File('test/preview/out/contact_detail.png').writeAsBytesSync(img!.buffer.asUint8List());
  }, skip: true);
}
