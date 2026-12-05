import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

/// Mails, die mailauth (Node) signiert hat – der Dart-Prüfer muss sie bestätigen (test/dkim_fixture.json)
void main() {
  final f = jsonDecode(File('test/dkim_fixture.json').readAsStringSync()) as Map<String, dynamic>;
  final pub = f['pub'] as String;
  TxtLookup dns({bool dmarc = true, String policy = 'v=DMARC1; p=reject', String? key}) => (name) async => switch (name) {
        'sel._domainkey.shop.at' => ['v=DKIM1; k=rsa; p=${key ?? pub}'],
        '_dmarc.shop.at' when dmarc => [policy],
        _ => null,
      };
  Uint8List b(String s) => Uint8List.fromList(latin1.encode(s));

  for (final c in ['relaxed/relaxed', 'simple/simple', 'relaxed/simple']) {
    test('DKIM $c: gültig → pass, DMARC über Hauptdomain', () async {
      final r = await SelfAuth.check(b(f[c] as String), 'info@mail.shop.at', dns());
      expect(r.dkim, 'pass');
      expect(r.dmarc, 'pass', reason: 'd=shop.at passt zu mail.shop.at (relaxed)');
    });
  }

  test('DKIM: veränderter Text oder Kopf → fail, kein DMARC', () async {
    final raw = f['relaxed/relaxed'] as String;
    final body = await SelfAuth.check(b(raw.replaceFirst('Rechnung liegt', 'neue IBAN liegt')), 'info@mail.shop.at', dns());
    expect(body.dkim, 'fail');
    expect(body.dmarc, isNull);
    final head = await SelfAuth.check(b(raw.replaceFirst('Subject: Rechnung', 'Subject: Mahnung')), 'info@mail.shop.at', dns());
    expect(head.dkim, 'fail');
  });

  test('DKIM: Schlüssel fehlt → nicht prüfbar; adkim=s, kein DMARC-Eintrag, LF-Zeilenenden', () async {
    final raw = f['relaxed/relaxed'] as String;
    expect((await SelfAuth.check(b(raw), 'info@mail.shop.at', (_) async => null)).any, isFalse);
    final strict = await SelfAuth.check(b(raw), 'info@mail.shop.at', dns(policy: 'v=DMARC1; p=reject; adkim=s'));
    expect(strict.dkim, 'pass');
    expect(strict.dmarc, isNull, reason: 'strikt: mail.shop.at ≠ shop.at');
    expect((await SelfAuth.check(b(raw), 'info@mail.shop.at', dns(dmarc: false))).dmarc, isNull);
    final other = await SelfAuth.check(b(raw), 'x@paypal.com', dns());
    expect(other.dmarc, isNull, reason: 'Signatur einer fremden Domain bestätigt den Absender nicht');
    final lf = await SelfAuth.check(b(raw.replaceAll('\r\n', '\n')), 'info@mail.shop.at', dns());
    expect(lf.dkim, 'pass');
  });

  test('TrustInfo: selbst geprüft nur, wenn der Server nichts liefert', () {
    const none = TrustInfo();
    final t = none.withExtras(selfAuth: const SelfAuthResult(dkim: 'pass', dmarc: 'pass'));
    expect(t.dmarc, 'pass');
    expect(t.selfAuth, isTrue);
    const server = TrustInfo(spf: 'pass');
    final s = server.withExtras(selfAuth: const SelfAuthResult(dkim: 'fail'));
    expect(s.dkim, isNull);
    expect(s.selfAuth, isFalse);
  });
}
