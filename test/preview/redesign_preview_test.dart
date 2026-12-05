// Vorschau der neuen Gestaltung (nicht Teil der normalen Tests): flutter test test/preview --run-skipped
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

const _mails = [
  ('AS', 'Amit Sharma', '10:44', 'Re: Build, application', Color(0xFF3F7D5C), true),
  ('SF', 'SEIDS for Fadr', 'Gestern', 'Make a KPop Demon Hunters anthem', Color(0xFFD6336C), false),
  ('D', 'Dunraven1982', 'Gestern', '[Dunraven1982/angaro] Run failed: Build', Color(0xFF6B7280), false),
  ('RG', 'Register Gunzelman', 'Di', 'Rinner & Kollegen Rechtsanwälte – Register', Color(0xFF2F4A6D), false),
  ('TT', 'Team Tauchshop', 'Mo', 'Hey Buddy! Heiße News für kalte Tage', Color(0xFF8A7F72), false),
  ('A', 'App Store Connect', 'Mo', 'App Store Connect: Version 1.0.18 (90) for …', Color(0xFF111111), false),
  ('A', 'Amazon.de', 'Mo', 'Bestellt: „GUESS Damen-Halskette mit …“', Color(0xFF444444), false),
  ('RF', 'Resch&Frisch', 'Mo', 'FRESCH DAYS-AKTION sichern', Color(0xFFC77D2E), false),
  ('SI', 'SSI International', 'Mo', 'Was Top Professionals gerade lernen', Color(0xFFB91C1C), false),
];

Widget _avatar(String t, Color c, {double size = 40}) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(t, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * .34)),
    );

Widget _title(BuildContext context, String t, {String? sub}) {
  final a = AngaroColors.of(context);
  return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Text(t, style: serif(25, color: a.text, weight: FontWeight.w700)),
    if (sub != null) Text(sub, style: TextStyle(fontSize: 12.5, color: a.sub)),
  ]);
}

Widget _inbox(BuildContext context) {
  final a = AngaroColors.of(context);
  return Stack(children: [
    ListView(padding: const EdgeInsets.only(top: 54, bottom: 90), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(children: [
          Icon(Icons.menu_rounded, color: a.text),
          const SizedBox(width: 12),
          Expanded(child: _title(context, 'Alle Posteingänge', sub: '57 Mails · 1 ungelesen')),
          RoundIconButton(icon: Icons.refresh_rounded, onPressed: () {}),
        ]),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 10), child: SearchPill(hint: 'In Alle Posteingänge suchen', onTap: _noop)),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
                color: a.accent,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [BoxShadow(color: a.accent.withValues(alpha: .35), blurRadius: 8, offset: const Offset(0, 2))]),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Alle  1', style: TextStyle(color: a.onAccent, fontWeight: FontWeight.w700)),
              const SizedBox(width: 4),
              Icon(Icons.expand_more_rounded, size: 18, color: a.onAccent),
            ]),
          ),
        ),
      ),
      for (final (ini, name, time, subj, c, unread) in _mails)
        ListCard(
          onTap: () {},
          child: Row(children: [
            _avatar(ini, c),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                      child: Text(name,
                          style: TextStyle(fontWeight: unread ? FontWeight.w800 : FontWeight.w700, fontSize: 14.5, color: a.text))),
                  Text(time, style: TextStyle(fontSize: 11.5, color: unread ? a.accent : a.sub, fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: unread ? a.accent : const Color(0xFF2BB673), shape: BoxShape.circle)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(subj, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: a.sub))),
                ]),
              ]),
            ),
          ]),
        ),
    ]),
    Positioned(right: 16, bottom: 30, child: ShrinkFab(icon: Icons.edit_outlined, label: 'Schreiben', onPressed: () {})),
  ]);
}

void _noop() {}

Widget _settings(BuildContext context) {
  final a = AngaroColors.of(context);
  const rows = [
    (Icons.image_outlined, 'Design'),
    (Icons.notifications_none_rounded, 'Benachrichtigungen'),
    (Icons.send_outlined, 'Schreiben'),
    (Icons.done_rounded, 'Lesebestätigung'),
    (Icons.reply_rounded, 'Automatische Antworten'),
    (Icons.tune_rounded, 'Regeln'),
    (Icons.block_rounded, 'Blockieren & Stumm'),
    (Icons.draw_outlined, 'Signaturen'),
    (Icons.mail_outline_rounded, 'Vorlagen'),
    (Icons.calendar_today_outlined, 'Kalender'),
    (Icons.account_balance_outlined, 'Chapar'),
    (Icons.person_outline_rounded, 'Konten'),
  ];
  return ListView(padding: const EdgeInsets.fromLTRB(16, 54, 16, 30), children: [
    Row(children: [
      RoundIconButton(icon: Icons.chevron_left_rounded, onPressed: () {}),
      Expanded(child: Center(child: Text('Einstellungen', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: a.text)))),
      const SizedBox(width: 38),
    ]),
    const SizedBox(height: 16),
    for (final (i, t) in rows) SettingsTile(icon: i, title: t, onTap: () {}),
    const SizedBox(height: 10),
    Text('Angaro Mail 1.0.47 (137)', style: TextStyle(fontSize: 12, color: a.sub)),
  ]);
}

Widget _contacts(BuildContext context) {
  final a = AngaroColors.of(context);
  const people = [
    ('A', 'Alexander', Color(0xFF3E5C8A)),
    ('HA', 'Hanni Augustin', Color(0xFF8A3E6B)),
    ('KE', 'Karin Ebner', Color(0xFF5B5BA8)),
    ('HE', 'Herbert Eicher', Color(0xFF3E5C8A)),
    ('UG', 'Uwe Guggenberger', Color(0xFFC0692B)),
    ('DH', 'Daria Hallegger', Color(0xFF3F7D5C)),
    ('MH', 'Manuel Hallegger', Color(0xFF8A3E6B)),
    ('SK', 'Srecko Kuri', Color(0xFF3E6B8A)),
    ('M', 'Mama', Color(0xFF8A7230)),
    ('O', 'Oma', Color(0xFF9B4FA0)),
    ('BP', 'Barbara Painter', Color(0xFF3F7D5C)),
  ];
  return Stack(children: [
    ListView(padding: const EdgeInsets.only(top: 54, bottom: 90), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Row(children: [
          RoundIconButton(icon: Icons.chevron_left_rounded, onPressed: () {}),
          Expanded(child: Center(child: Text('Kontakte', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: a.text)))),
          RoundIconButton(icon: Icons.cake_outlined, onPressed: () {}),
        ]),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 10), child: SearchPill(hint: 'Kontakte durchsuchen', onTap: _noop)),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Segmented<int>(expand: true, items: const [(0, 'Alle'), (1, 'Kontakte'), (2, 'Geburtstage')], value: 0, onChanged: (_) {}),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
        child: Row(children: [
          Text('Alle (35)', style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
          const Spacer(),
          Icon(Icons.sort_rounded, size: 16, color: a.sub),
          Text(' Nachname', style: TextStyle(fontSize: 12.5, color: a.sub)),
        ]),
      ),
      for (final (ini, name, c) in people)
        ListCard(
          onTap: () {},
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            _avatar(ini, c, size: 34),
            const SizedBox(width: 12),
            Expanded(child: Text(name, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, color: a.text))),
            const IconTile(Icons.cake_outlined, size: 28),
          ]),
        ),
    ]),
    Positioned(right: 16, bottom: 30, child: ShrinkFab(icon: Icons.person_add_alt_1_rounded, label: 'Neuer Kontakt', onPressed: () {})),
  ]);
}

Widget _compose(BuildContext context) {
  final a = AngaroColors.of(context);
  Widget field(String label, {Widget? child, String? trailing}) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: a.pane.withValues(alpha: .85), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          SizedBox(width: 70, child: Text(label, style: TextStyle(fontSize: 13, color: a.sub))),
          Expanded(child: child ?? const SizedBox()),
          if (trailing != null) Text(trailing, style: TextStyle(fontSize: 13, color: a.accent, fontWeight: FontWeight.w700)),
        ]),
      );
  Widget chip(IconData i, String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(999), border: Border.all(color: a.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: 14, color: a.text), const SizedBox(width: 4), Text(t, style: TextStyle(fontSize: 12, color: a.text))]),
      );
  return Column(children: [
    Expanded(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 54, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const IconTile(Icons.send_outlined, size: 34),
            const SizedBox(width: 10),
            Expanded(child: Text('Neue Nachricht', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: a.text))),
            RoundIconButton(icon: Icons.close_rounded, onPressed: () {}, size: 34),
          ]),
          const SizedBox(height: 12),
          field('Absender',
              child: Row(children: [
                Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFF2BB673), shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text('Daniel Painter ', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: a.text)),
                Flexible(child: Text('daniel@angaro.io', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: a.sub))),
              ])),
          field('An', trailing: 'Cc/Bcc'),
          field('Betreff'),
          const SizedBox(height: 4),
          Row(children: [
            for (final i in [Icons.format_bold, Icons.format_italic, Icons.format_underline, Icons.strikethrough_s, Icons.text_fields, Icons.format_color_text, Icons.format_list_bulleted, Icons.format_list_numbered, Icons.link])
              Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Icon(i, size: 18, color: a.text)),
          ]),
          const SizedBox(height: 8),
          // Nachrichtenfeld bleibt über der Tastatur sichtbar
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: a.pane,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: a.accent.withValues(alpha: .45), width: 1.4),
                boxShadow: softShadow(context),
              ),
              child: Text('Nachricht schreiben …', style: TextStyle(color: a.sub)),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            chip(Icons.done_rounded, 'Lesebestätigung'),
            chip(Icons.lock_outline_rounded, 'Verschlüsseln'),
            chip(Icons.key_outlined, 'Mit Passwort'),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            PillButton(label: 'Senden', icon: Icons.send_rounded, kind: PillKind.primary, small: true, onPressed: () {}),
            const SizedBox(width: 8),
            Icon(Icons.attach_file_rounded, color: a.text),
            const SizedBox(width: 8),
            PillButton(label: 'Große Datei', icon: Icons.upload_rounded, small: true, onPressed: () {}),
            const Spacer(),
            Icon(Icons.delete_outline_rounded, color: a.sub),
          ]),
        ]),
      ),
    ),
    // angedeutete Tastatur
    Container(
      height: 250,
      color: const Color(0xFFD1D3D9),
      alignment: Alignment.center,
      child: const Text('Tastatur', style: TextStyle(color: Color(0xFF6B6F78), fontSize: 15)),
    ),
  ]);
}

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['assets/fonts/Fraunces-600.ttf', 'assets/fonts/Fraunces-700.ttf']);
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester tester, String name, Color accent, {bool tinted = true, Brightness b = Brightness.light, Color? glow}) async {
    // echte, weiche Schatten wie am Gerät (der Testrenderer zeichnet sie sonst hart)
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    const w = 400.0, h = 860.0;
    tester.view.physicalSize = const Size(w * 4 + 60, h + 0) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final colors = (b == Brightness.light ? AngaroColors.light(accent, tinted: tinted) : AngaroColors.dark(accent, tinted: tinted)).withBackdrop(glow: glow);
    Widget phone(Widget Function(BuildContext) f) => SizedBox(
          width: w,
          height: h,
          child: ClipRRect(borderRadius: BorderRadius.circular(28), child: AngaroBackdrop(child: Builder(builder: f))),
        );
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Manrope', brightness: b, extensions: [colors], scaffoldBackgroundColor: colors.bg),
      home: RepaintBoundary(
        key: _key,
        child: Material(
          color: b == Brightness.light ? Colors.white : Colors.black,
          child: Padding(
            padding: EdgeInsets.zero,
            child: Row(children: [
              phone(_inbox),
              const SizedBox(width: 20),
              phone(_settings),
              const SizedBox(width: 20),
              phone(_contacts),
              const SizedBox(width: 20),
              phone(_compose),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final img = await tester.runAsync(() async {
      final bo = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final i = await bo.toImage(pixelRatio: 2);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
  }

  testWidgets('Neugestaltung – Angaro (Standard)', (t) => shot(t, 'redesign-angaro', AngaroColors.accents['angaro']!));
  testWidgets('Neugestaltung – Angaro mit rosa Hintergrund', (t) => shot(t, 'redesign-angaro-glow', AngaroColors.accents['angaro']!, glow: const Color(0xFFFF4F8B)));
  testWidgets('Neugestaltung – Traube', (t) => shot(t, 'redesign-traube', AngaroColors.accents['traube']!));
  testWidgets('Neugestaltung – eigene Farbe Blau', (t) => shot(t, 'redesign-blau', const Color(0xFF0099CA)));
  testWidgets('Neugestaltung – Gold mit blauem Hintergrund', (t) => shot(t, 'redesign-glow-blau', AngaroColors.accents['angaro']!, tinted: false, glow: const Color(0xFF3A7BD5)));
  testWidgets('Neugestaltung – Lila mit rosa Hintergrund', (t) => shot(t, 'redesign-glow-rosa', AngaroColors.accents['traube']!, glow: const Color(0xFFD4537E)));
  testWidgets('Neugestaltung – dunkel', (t) => shot(t, 'redesign-dunkel', AngaroColors.accents['traube']!, b: Brightness.dark));
}
