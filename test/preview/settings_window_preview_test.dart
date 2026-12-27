// Vorschau Einstellungsfenster wie im Webmailer: flutter test test/preview/settings_window_preview_test.dart --run-skipped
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

const _items = [
  NavItem('design', 'Design', Icons.image_outlined, group: 'Allgemein', color: Color(0xFFB517E0)),
  NavItem('notify', 'Benachrichtigungen', Icons.notifications_none_rounded, group: 'Allgemein', color: Color(0xFFE8693C)),
  NavItem('calendar', 'Kalender', Icons.calendar_today_outlined, group: 'Allgemein', color: Color(0xFF3A7BD5)),
  NavItem('compose', 'Schreiben', Icons.send_outlined, group: 'Senden & Antworten', color: Color(0xFF0099CA)),
  NavItem('signatures', 'Signaturen', Icons.draw_outlined, group: 'Senden & Antworten', color: Color(0xFF7E57C2)),
  NavItem('templates', 'Vorlagen', Icons.drafts_outlined, group: 'Senden & Antworten', color: Color(0xFF5F6B7A)),
  NavItem('replies', 'Automatische Antworten', Icons.reply_rounded, group: 'Senden & Antworten', color: Color(0xFF1D9E75)),
  NavItem('receipts', 'Lesebestätigung', Icons.check_rounded, group: 'Senden & Antworten', color: Color(0xFF1A8A66)),
  NavItem('rules', 'Regeln', Icons.sort_rounded, group: 'Ordnung & Schutz', color: Color(0xFFB98535)),
  NavItem('senders', 'Blockieren & Stumm', Icons.block_rounded, group: 'Ordnung & Schutz', color: Color(0xFFD4537E)),
  NavItem('chapar', 'Chapar', Icons.account_balance_outlined, group: 'Ordnung & Schutz', color: Color(0xFF6247FF)),
  NavItem('security', 'Sicherheit', Icons.verified_user_outlined, group: 'Ordnung & Schutz', color: Color(0xFF1D9E75)),
  NavItem('integrations', 'Erweiterungen', Icons.cloud_upload_outlined, group: 'Konto', color: Color(0xFF0099CA)),
  NavItem('accounts', 'Konten', Icons.person_outline_rounded, group: 'Konto', color: Color(0xFF5F6B7A)),
  NavItem('help', 'Hilfe', Icons.help_outline_rounded, group: 'Konto', color: Color(0xFFA8742A)),
];

Future<void> _shot(WidgetTester tester, AngaroColors k, String name) async {
  final key = GlobalKey();
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(fontFamily: 'Manrope', extensions: [k]),
    home: RepaintBoundary(
      key: key,
      child: ColoredBox(
        color: const Color(0xFF6E6A78),
        child: Center(
          child: NavWindow(
            title: 'Einstellungen',
            initial: 'accounts',
            items: _items,
            footer: const Text('Angaro Mail 1.0.62 (367)'),
            builder: (ctx, id) => ListView(padding: const EdgeInsets.all(16), children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(18), border: Border.all(color: k.border)),
                child: Text('Inhalt „$id“', style: TextStyle(color: k.text, fontSize: 15)),
              ),
            ]),
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  final img = await tester.runAsync(() async {
    final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final i = await b.toImage(pixelRatio: 1);
    return (await i.toByteData(format: ui.ImageByteFormat.png))!;
  });
  Directory('test/preview/out').createSync(recursive: true);
  File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
}

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['500', '600', '700'].map((w) => 'assets/fonts/Fraunces-$w.ttf').toList());
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('Einstellungsfenster', (tester) async {
    tester.view.physicalSize = const Size(1140, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _shot(tester, AngaroColors.light(const Color(0xFFB517E0), side: const Color(0xFF1C0D33), tinted: true), 'settings_window');
    await _shot(tester, AngaroColors.calmLight(const Color(0xFFB517E0)), 'settings_window_calm');
  }, skip: true);
}
