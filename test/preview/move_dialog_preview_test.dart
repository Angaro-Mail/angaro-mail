// Vorschau „Verschieben nach“: flutter test test/preview/move_dialog_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/ui/move_dialog.dart';
import 'package:angaro/ui/stripe_border.dart';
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

Folder _f(String path, FolderRole role, [String? name]) =>
    Folder(accountId: 'a', path: path, name: name ?? path.split('.').last, role: role);

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  for (final calm in [false, true]) {
    testWidgets('Verschieben nach ${calm ? 'Ruhig' : 'Verspielt'}', (tester) async {
      tester.view.physicalSize = const Size(520 * 2, 820 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final k = calm ? AngaroColors.calmLight(AngaroColors.calmAccent(const Color(0xFFB517E0))) : AngaroColors.light(const Color(0xFFB517E0));
      final key = GlobalKey();
      final folders = [
        _f('Archive', FolderRole.archive, 'Archiv'), _f('Junk', FolderRole.junk, 'Spam'), _f('Trash', FolderRole.trash, 'Papierkorb'),
        _f('Sent', FolderRole.sent, 'Gesendet'), _f('INBOX.Fotografie', FolderRole.other), _f('INBOX.Fotografie.Gewerbeanmeldung', FolderRole.other),
        _f('INBOX.Fotografie.Steuerberater', FolderRole.other), _f('INBOX.Fotografie.wichtig', FolderRole.other),
        _f('INBOX.Hausumbau', FolderRole.other), _f('INBOX.sonstiges', FolderRole.other), _f('INBOX.Tauchen', FolderRole.other),
      ];
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Manrope', extensions: [k], dialogTheme: DialogThemeData(
          backgroundColor: k.pane,
          shape: calm
              ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: k.border))
              : StripeBorder(borderRadius: BorderRadius.circular(24), from: const Color(0xFFFF4FD8), to: k.accent),
        )),
        home: RepaintBoundary(
          key: key,
          child: Container(
            color: const Color(0xFF7A7590),
            alignment: Alignment.center,
            child: MoveDialogView(
              folders: folders,
              subtitle: '„Angebot für Juni“ · aus Posteingang',
              recent: const ['INBOX.Fotografie.Steuerberater', 'INBOX.Hausumbau'],
              onPick: (_) {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final img = await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final i = await b.toImage(pixelRatio: 2);
        return (await i.toByteData(format: ui.ImageByteFormat.png))!;
      });
      Directory('test/preview/out').createSync(recursive: true);
      File('test/preview/out/move_${calm ? 'calm' : 'playful'}.png').writeAsBytesSync(img!.buffer.asUint8List());
    }, skip: true);
  }
}
