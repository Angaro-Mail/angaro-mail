// Vorschau der Oberfläche „Modern“ mit der echten App (nicht Teil der normalen Tests):
// flutter test test/preview/modern_preview_test.dart --run-skipped
@Tags(['preview'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:angaro/app.dart';
import 'package:angaro/state/app_controller.dart';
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

const _mails = [
  ('Amit Sharma', 'amit@example.com', 'Re: Build, application', 'Danke, ich schau mir das gleich an und melde mich.', false),
  ('Sophie Fischer', 'sophie@example.com', 'Angebot Fotobox Hochzeit', 'Hallo, wir heiraten im Juni und hätten gerne …', false),
  ('GitHub', 'noreply@github.com', 'Run failed: Build', 'The workflow Build failed on main.', true),
  ('Rinner & Kollegen', 'office@example.at', 'Register – Unterlagen', 'Anbei die gewünschten Unterlagen zur Eintragung.', true),
  ('Team Tauchshop', 'news@example.de', 'Heiße News für kalte Tage', 'Neue Trockenanzüge eingetroffen – jetzt ansehen.', true),
  ('App Store Connect', 'no_reply@example.com', 'Version 1.0.56 (295) ist bereit', 'Dein Build hat die Prüfung bestanden.', true),
  ('Amazon.de', 'bestellung@example.de', 'Bestellt: „Halskette mit Anhänger“', 'Danke für deine Bestellung. Lieferung Mittwoch.', true),
  ('Resch&Frisch', 'info@example.at', 'FRESCH DAYS-AKTION sichern', 'Nur diese Woche: Gebäck zum Aktionspreis.', true),
];

void main() {
  setUpAll(() async {
    await _font('Manrope', ['400', '500', '600', '700', '800'].map((w) => 'assets/fonts/Manrope-$w.ttf').toList());
    await _font('Fraunces', ['assets/fonts/Fraunces-600.ttf', 'assets/fonts/Fraunces-700.ttf']);
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent.path;
    await _font('MaterialIcons', ['$sdk/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  Future<void> shot(WidgetTester tester, String name, {required bool modern, bool dark = false, Size size = const Size(400, 860), String view = 'list'}) async {
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    final store = MailStore.inMemory();
    final secrets = InMemorySecretStore();
    // angemeldet mit Pro (ohne Server)
    await secrets.write('angaro.cloud.token', 'vorschau');
    await secrets.write('angaro.cloud.dek', base64Encode(List.filled(32, 7)));
    store.kvSet('cloud.entitlements', jsonEncode({'pro': true, 'extensions': [for (final e in Extension.values) e.id], 'purchases': [{'product': 'pro'}]}));
    final cloud = CloudService(store: store, secrets: secrets, deviceName: 'Vorschau', baseUrl: 'http://127.0.0.1:9');
    await cloud.restore();
    final service = MailService(store: store, credentials: secrets);
    final data = UserData(store);
    store.saveAccount(const Account(
        id: 'a1', email: 'kunde@example.at', displayName: 'Daniel', userName: 'kunde@example.at',
        imap: ServerSettings(host: 'h', port: 993), smtp: ServerSettings(host: 'h', port: 465)));
    store.replaceFolders('a1', [
      Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
      Folder(accountId: 'a1', path: 'Sent', name: 'Gesendet', role: FolderRole.sent),
      Folder(accountId: 'a1', path: 'Drafts', name: 'Entwürfe', role: FolderRole.drafts),
      Folder(accountId: 'a1', path: 'Archive', name: 'Archiv', role: FolderRole.archive),
    ]);
    final now = DateTime.now();
    store.upsertMessages([
      for (final (i, (n, e, s, p, seen)) in _mails.indexed)
        MessageSummary(
            accountId: 'a1', folderPath: 'INBOX', uid: 100 - i, subject: s, preview: p,
            from: Address(e, n), to: const [Address('kunde@example.at')],
            date: now.subtract(Duration(minutes: 20 + i * 190)),
            isSeen: seen),
    ]);
    // erste Mail mit Inhalt (für die Ansicht der Mail)
    final ref = MessageRef('a1', 'INBOX', 100);
    const body = 'Hallo Daniel,\r\n\r\ndanke für die schnelle Rückmeldung. Ich habe den Build angestoßen und die Anwendung '
        'ist jetzt im Testflug. Kannst du bis Freitag einen Blick darauf werfen?\r\n\r\nLiebe Grüße\r\nAmit\r\n';
    final raw = 'From: Amit Sharma <amit@example.com>\r\nTo: kunde@example.at\r\nSubject: Re: Build, application\r\n'
        'MIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n$body';
    store.storeBody(ref, Uint8List.fromList(utf8.encode(raw)), preview: 'Danke, ich schau mir das gleich an', searchText: body);
    data.setAppearance(data.appearance().copyWith(modern: modern, compact: false));
    final c = AppController(service, cloud: cloud, data: data);
    await tester.pumpWidget(RepaintBoundary(child: AngaroApp(controller: c)));
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    if (view == 'side') {
      await tester.tap(find.byTooltip('Ordner').first);
      await settle();
    } else if (view == 'read') {
      await tester.tap(find.text('Amit Sharma').first);
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
      await settle();
    }
    final img = await tester.runAsync(() async {
      final bo = tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
      final i = await bo.toImage(pixelRatio: 2);
      return (await i.toByteData(format: ui.ImageByteFormat.png))!;
    });
    Directory('test/preview/out').createSync(recursive: true);
    File('test/preview/out/$name.png').writeAsBytesSync(img!.buffer.asUint8List());
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  }

  testWidgets('Modern hell', (t) => shot(t, 'modern-inbox', modern: true));
  testWidgets('Verspielt hell', (t) => shot(t, 'playful-inbox', modern: false));
  testWidgets('Modern Seitenleiste', (t) => shot(t, 'modern-side', modern: true, view: 'side'));
  testWidgets('Modern Mail', (t) => shot(t, 'modern-read', modern: true, view: 'read'));
  testWidgets('Modern dunkel', (t) => shot(t, 'modern-inbox-dark', modern: true, dark: true));
}
