import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:angaro_core/src/lure_db.g.dart';
import 'package:test/test.dart';

/// Dieselben Fälle wie im Webmailer (web/test/trust-vectors.json)
void main() {
  final file = File('test/vectors/trust-vectors.json');
  final cases = (jsonDecode(file.readAsStringSync()) as List).cast<Map<String, Object?>>();
  for (final c in cases) {
    test('Vertrauen: ${c['name']}', () {
      final base = TrustInfo.analyze(
        header: (n) => n == 'authentication-results' && ((c['ar'] as String?) ?? '').isNotEmpty
            ? c['ar'] as String
            : n == 'delivered-to'
                ? c['deliveredTo'] as String?
                : (c['headers'] as Map?)?[n] as String?,
        html: c['html'] as String?,
        from: c['from'] as String?,
        replyTo: (c['replyTo'] as List).cast<String>(),
        fromName: c['fromName'] as String?,
        subject: c['subject'] as String?,
        attachments: ((c['attachments'] as List?) ?? const []).cast<String?>(),
        extraRisky: ((c['extraRisky'] as List?) ?? const []).cast<String>(),
        text: c['text'] as String?,
      );
      final contacts = c['contacts'] as List?;
      final known = c['knownIbans'] as List?;
      final blocked = (c['blocked'] as List?)?.cast<String>();
      final t = base.withExtras(
        flag: c['flag'] as String?,
        spamFolder: c['spamFolder'] == true,
        history: c['history'] == null ? null : (count: (c['history'] as Map)['count'] as int, first: (c['history'] as Map)['first'] as int?),
        domainAge: c['domainAge'] == null ? null : (domain: (c['domainAge'] as Map)['domain'] as String, days: (c['domainAge'] as Map)['days'] as int),
        lockedZip: c['lockedZip'] as String?,
        ai: c['ai'] == null ? null : (verdict: c['ai'] as String, reason: ''),
        htmlForm: c['htmlForm'] as String?,
        page: c['page'] == null ? null : (host: (c['page'] as Map)['host'] as String, asks: (c['page'] as Map)['asks'] as String, brand: (c['page'] as Map)['brand'] as String?),
        impostor: contacts == null
            ? base.impostor
            : TrustInfo.impostorOf(c['fromName'] as String?, c['from'] as String?, [
                for (final x in contacts.cast<Map<String, Object?>>()) (name: x['name'] as String, emails: (x['emails'] as List).cast<String>()),
              ]),
        ibanChanged: known == null ? base.ibanChanged : TrustInfo.ibanChange(TrustInfo.ibansIn(c['text'] as String?), known.cast<String>()),
        blocked: blocked == null ? const [] : TrustInfo.blockedLinks(c['html'] as String?, blocked.contains),
        lureWord: c['lureWords'] == null ? base.lureWord : TrustInfo.lureWordIn(c['subject'] as String?, (c['lureWords'] as List).cast<String>()),
        reported: c['reported'] as String?,
        brand: c['brand'] as String?,
        qr: c['qr'] == null ? const [] : TrustInfo.qrLinks((c['qr'] as List).cast<String>(), c['from'] as String?, blocked: (blocked ?? const <String>[]).contains),
      );
      if (c.containsKey('lureWord')) expect(t.lureWord, c['lureWord']);
      if (c.containsKey('lureHit')) {
        final h = t.lureHit;
        expect(h == null ? null : {'word': h.word, 'cat': h.cat, 'where': h.where}, c['lureHit']);
      }
      if (c.containsKey('freemailOrg')) {
        final f = t.freemailOrg;
        expect(f == null ? null : {'free': f.free, 'org': f.org}, c['freemailOrg']);
      }
      expect(t.spf, c['spf']);
      expect(t.dkim, c['dkim']);
      expect(t.dmarc, c['dmarc']);
      expect(t.links.map((l) => l.why.name).toList(), c['links']);
      if (c.containsKey('replyToOther')) expect(t.replyToOther, c['replyToOther']);
      if (c.containsKey('nameMismatch')) expect(t.nameMismatch, c['nameMismatch']);
      if (c.containsKey('riskyFiles')) expect(t.riskyFiles, c['riskyFiles']);
      if (c.containsKey('lookalike')) expect(t.lookalike, c['lookalike']);
      if (c.containsKey('throwaway')) expect(t.throwaway, c['throwaway']);
      if (c.containsKey('subjectIl')) expect(t.subjectIl, c['subjectIl']);
      if (c.containsKey('impostor')) expect(t.impostor, c['impostor']);
      if (c.containsKey('ibanChanged')) {
        final x = c['ibanChanged'] as Map?;
        expect(t.ibanChanged == null ? null : {'before': t.ibanChanged!.before, 'now': t.ibanChanged!.now}, x);
      }
      if (c.containsKey('genericGreet')) expect(t.genericGreet, c['genericGreet'], reason: 'genericGreet');
      if (c.containsKey('gavah')) {
        final g = c['gavah'] as Map<String, dynamic>?;
        expect(t.gavah == null ? null : {'id': t.gavah!.id, 'listed': t.gavah!.listed}, g == null ? null : {'id': g['id'], 'listed': g['listed']}, reason: 'gavah');
      }
      if (c.containsKey('rule')) expect(t.verdictRule.rule, c['rule'], reason: 'rule');
      expect(t.verdict.name, c['verdict']);
    });
  }

  final files = (jsonDecode(File('test/vectors/trust-files.json').readAsStringSync()) as List).cast<Map<String, Object?>>();
  for (final f in files) {
    test('Anhang ansehen: ${f['name']}', () {
      expect(TrustInfo.inspectAttachment(f['name'] as String, base64.decode(f['b64'] as String)), f['expect']);
    });
  }

  test('Link beim Antippen prüfen', () {
    expect(TrustInfo.linkRisk('https://paypa1.com/login', 'Anmelden'), LinkWhy.lookalike);
    expect(TrustInfo.linkRisk('https://evil.example/x', 'www.paypal.com'), LinkWhy.mismatch);
    expect(TrustInfo.linkRisk('https://a.bad.example/x', 'Login', blocked: (h) => h == 'bad.example'), LinkWhy.blocked);
    expect(TrustInfo.linkRisk('http://192.168.1.1/x', 'Router'), LinkWhy.ip);
    expect(TrustInfo.linkRisk('https://www.paypal.com/', 'www.paypal.com'), null);
    expect(TrustInfo.linkRisk('mailto:x@y.at', 'x@y.at'), null);
  });

  test('Sensible Daten beim Senden', () {
    expect(TrustInfo.sensitiveData('Meine Karte: 4111 1111 1111 1111, gültig bis 12/28'), ['card']);
    expect(TrustInfo.sensitiveData('Das Passwort lautet: Sommer2026!'), ['password']);
    expect(TrustInfo.sensitiveData('Rechnung 2026-1042, Kundennummer 123456789012, IBAN AT61 1904 3002 3457 3201'), <String>[]);
    expect(TrustInfo.sensitiveData('Ihre PIN: 4711'), ['password']);
  });

  test('Prüfergebnisse nur vom eigenen Mailserver (wie trust.test.ts)', () {
    final t = TrustInfo.trustedAuthHeaders;
    expect(t([('received', 'from mail.shop.at by mx.google.com with ESMTPS'), ('received-spf', 'pass'), ('authentication-results', 'mx.google.com; dmarc=pass'), ('received', 'from x by mail.shop.at')]).ar, contains('mx.google.com'));
    expect(t([('received', 'from smtp.evil.example by mx1.hostinger.com'), ('authentication-results', 'mx.google.com; dmarc=pass'), ('received', 'from pc by smtp.evil.example')]).ar, isNull);
    expect(t([('received', 'from smtp.evil.example by mx1.hostinger.com'), ('received', 'from pc by smtp.evil.example'), ('authentication-results', 'mx1.hostinger.com; dmarc=pass')]).ar, isNull);
    expect(t([('received', 'from AM0 by AM9PR.eurprd.prod.outlook.com'), ('authentication-results', 'spf=pass smtp.mailfrom=shop.at; dmarc=pass header.from=shop.at'), ('received', 'from x by AM0.eurprd.protection.outlook.com'), ('received', 'from y by mail.shop.at')]).ar, contains('dmarc=pass'));
    expect(t([('authentication-results', 'mx; dmarc=pass')]).ar, 'mx; dmarc=pass');
    // Outlook.com reicht intern von outlook.com über outlook.office365.com weiter – gleicher Betreiber
    expect(t([('received', 'from SN7PR by MW4PR10MB5749.namprd10.prod.outlook.com with HTTPS'), ('received', 'from PH7P by SN7PR10MB6408.namprd10.prod.outlook.com'), ('received', 'from MW1P by PH7P221CA0025.outlook.office365.com'), ('authentication-results', 'spf=fail smtp.mailfrom=x.onmicrosoft.com; dkim=pass; dmarc=none'), ('received', 'from mail-yx1-f43.google.com by MW1PEPF00016160.mail.protection.outlook.com')]).ar, contains('spf=fail'));
    // Hostinger: nur ARC-Authentication-Results
    expect(t([('arc-authentication-results', 'i=1; fr-int-smtpin19.hostinger.io; dkim=pass; dmarc=pass (policy=reject) header.from=email.link.com; spf=pass'), ('received', 'from h148-191.smtp-out.us-west-2.amazonses.com by fr-int-smtpin19.hostinger.io (mx.hostinger.com)')]).ar, contains('dmarc=pass'));
    expect(t([('received', 'from smtp.evil.example by mx1.hostinger.com'), ('arc-authentication-results', 'i=1; mx.google.com; dmarc=pass')]).ar, isNull);
    expect(t([('received', 'from smtp.evil.example by mx1.hostinger.com'), ('received', 'from pc by smtp.evil.example'), ('arc-authentication-results', 'i=1; mx1.hostinger.com; dmarc=pass')]).ar, isNull);
    expect(t([('received', 'from localhost by localhost (Dovecot)'), ('received', 'from x by mx-1.mail.hostinger.io'), ('authentication-results', 'mx.hostinger.com; dmarc=pass'), ('received', 'from y by mail.shop.at')]).ar, isNotNull);
    final info = TrustInfo.analyze(header: (_) => 'mx.google.com; dmarc=pass', headerLines: [('received', 'from smtp.evil.example by mx1.hostinger.com'), ('authentication-results', 'mx.google.com; dmarc=pass')], html: null, from: 'a@paypal.com', replyTo: const []);
    expect(info.dmarc, isNull);
    expect(info.verdict, TrustVerdict.unknown);
  });

  test('Warn-Formulierungen: gleiche Faltung wie im Web (lure-db.g.ts)', () {
    for (final l in lureDb) {
      for (final (_, f, w) in [...l.phrases, ...l.objects]) {
        expect(TrustInfo.foldWord(w), f, reason: '${l.l}: $w');
      }
      for (final (f, w) in l.triggers) {
        expect(TrustInfo.foldWord(w), f, reason: '${l.l}: $w');
      }
    }
  });

  test('Gratis-Adresse wird erkannt, Kurzlink-Dienste auch', () {
    expect(TrustInfo.analyze(header: (_) => null, html: null, from: 'max@gmail.com', replyTo: const []).freemail, 'gmail.com');
    expect(TrustInfo.analyze(header: (_) => null, html: null, from: 'max@firma.at', replyTo: const []).freemail, null);
    expect(TrustInfo.isRedirectorHost('share.google'), isTrue);
    expect(TrustInfo.isRedirectorHost('google.com'), isFalse);
  });

  test('Kurzlink-Prüfung: Download und gefährliches Ziel hinter dem Link', () {
    const html = '<a href="https://share.google/abc">A</a><a href="https://www.dropbox.com/s/x/y?dl=1">B</a><a href="https://firma.at">C</a>';
    expect(TrustInfo.checkableLinks(html), ['https://share.google/abc', 'https://www.dropbox.com/s/x/y?dl=1']);
    final links = TrustInfo.resolvedLinks([
      (href: 'https://share.google/abc', target: 'https://evil.example/d/Rechnung.zip', resolved: true, file: 'Rechnung.zip'),
      (href: 'https://bit.ly/x', target: 'https://paypa1.com/login', resolved: true, file: null),
      (href: 'https://bit.ly/y', target: 'https://firma.at/', resolved: true, file: null),
    ]);
    expect(links.map((l) => [l.why.name, l.via, l.text]).toList(), [
      ['file', 'share.google', 'Rechnung.zip'],
      ['lookalike', 'bit.ly', ''],
    ]);
  });

  test('Quarantäne-Ordner erkennen (auch unter INBOX.)', () {
    Folder f(String path, String name) => Folder(accountId: 'a', path: path, name: name, role: FolderRole.other);
    expect(f('Quarantine', 'Quarantine').isQuarantine, isTrue);
    expect(f('INBOX.Quarantine', 'Quarantine').isQuarantine, isTrue);
    expect(f('Quarantine-alt', 'Quarantine-alt').isQuarantine, isFalse);
  });

  test('Anhänge: verschlüsseltes ZIP, Passwort im Text, HTML-Phishing-Seite, Rückruf, versteckte Zeichen', () {
    expect(TrustInfo.zipEncrypted([0x50, 0x4b, 0x03, 0x04, 0x14, 0x00, 0x01, 0x00, 0, 0, 0, 0]), isTrue);
    expect(TrustInfo.zipEncrypted([0x50, 0x4b, 0x03, 0x04, 0x14, 0x00, 0x00, 0x08, 0, 0, 0, 0]), isFalse);
    expect(TrustInfo.passwordInText('Anbei die Rechnung. Passwort: 4471'), isTrue);
    expect(TrustInfo.passwordInText('Ihr Passwort läuft bald ab.'), isFalse);
    expect(TrustInfo.htmlAttachmentRisk('<form action="https://evil.example/p"><input type="password"></form>'), isTrue);
    expect(TrustInfo.htmlAttachmentRisk('<h1>Speisekarte</h1>'), isFalse);
    expect(TrustInfo.doubleExtOf(['a.pdf', 'Rechnung.pdf.exe']), 'Rechnung.pdf.exe');
    expect(TrustInfo.hiddenCharsOf('Pass\u200Bwort', null, const [], null), 'zw');
  });

  test('Tracking-Link-Schutz', () {
    expect(TrustInfo.cleanTrackingLink('https://shop.example/p/1?utm_source=nl&utm_medium=email&id=7&fbclid=abc#top'), 'https://shop.example/p/1?id=7#top');
    expect(TrustInfo.cleanTrackingLink('https://news.example/a?mc_cid=1&mc_eid=2'), 'https://news.example/a');
    expect(TrustInfo.cleanTrackingLink('https://www.google.com/url?q=https%3A%2F%2Fziel.example%2Fx%3Futm_campaign%3Da%26k%3D1&sa=D'), 'https://ziel.example/x?k=1');
    expect(TrustInfo.cleanTrackingLink('https://l.facebook.com/l.php?u=https%3A%2F%2Fziel.example%2F&h=AT0'), 'https://ziel.example/');
    expect(TrustInfo.cleanTrackingLink('https://shop.example/p?id=7&ref=abc'), 'https://shop.example/p?id=7&ref=abc');
    expect(TrustInfo.cleanTrackingLink('mailto:a@b.example'), 'mailto:a@b.example');
  });

  test('Marken-Logo: Social-Media-Symbole in der Fußzeile sind keine Behauptung', () {
    expect(TrustInfo.brandClaimOf('info@500px.com', 'We miss you!', '<div><img src="https://x.example/logo.png" alt="500px Logo"></div><p>Your subscription has expired</p><table><tr><td class="icon"><a href="https://www.facebook.com/500px" target="_blank"><img src="https://img.example/f.png" alt="Facebook"></a></td><td class="icon"><a href="https://www.instagram.com/500px" target="_blank"><img src="https://img.example/i.png" alt="Instagram"></a></td></tr></table>', 'Your subscription has expired'), isNull);
    // Grußzeile „Dein SSI Team“ gefolgt vom Social-Link „Facebook“ ist keine Behauptung (SSI-Newsletter)
    // Echte Instagram-Mail: Titel „Facebook“, Fußzeile „Meta Platforms, Inc.“ – Meta-Familie gilt als eine Marke
    expect(TrustInfo.brandClaimOf('posts-recaps@mail.instagram.com', 'Sieh dir an', '<html><head><title>Facebook</title></head><body>Bring dich auf Instagram auf den neuesten Stand<p>Meta Platforms, Inc., 1 Meta Way</p></body></html>', ''), isNull);
    // Social-Media-Logo unten (Fußzeile) ist keine Behauptung, Text schon
    expect(TrustInfo.brandClaimOf('x@evil.example', 'Konto', '<p>Hallo, hier unser Newsletter mit vielen Tipps und Neuigkeiten für dich.</p><p>Viel Spaß beim Lesen!</p><img src="https://evil.example/ig.png" alt="Instagram" width="120">', 'Hallo'), isNull);
    expect(TrustInfo.brandClaimOf('x@evil.example', 'Konto', null, 'Dein Instagram-Team')?.brand, 'Instagram');
    expect(TrustInfo.brandClaimOf('x@evil.example', 'Konto', '<p>© 2026 Instagram from Meta</p>', '')?.brand, 'Instagram');
    expect(TrustInfo.nameMismatchOf('Instagram', 'security@evil.example'), 'Instagram');
    expect(TrustInfo.nameMismatchOf('Facebook', 'security@facebookmail.com'), isNull);
    expect(TrustInfo.brandClaimOf('x@evil.example', 'Konto', '<img src="a.png" alt="PayPal" width="120">', 'x')?.brand, 'Paypal');
    // Social-Symbol (height=25) mit „?height=50“ in der Bild-URL, Link über HubSpot-Tracking (sevDesk-Newsletter)
    expect(TrustInfo.brandClaimOf('team@sevdesk.de', 'Steuerspartipps', '<p>Hallo</p><a href="https://cbmph04.eu1.hubspotlinks.com/Ctc/x"><img src="https://hs-4999173.f.hubspotemail-eu1.net/hub/4999173/hubfs/Logos/instagram.png?height=50&amp;upscale=true&amp;name=instagram.png" alt="Instagram" title="Instagram" height="25" border="0"></a>', 'Hallo'), isNull);
    expect(TrustInfo.brandClaimOf('info@reply.divessi.com', 'Was Top Professionals gerade lernen', null, 'Herzliche Grüße,\r\n\r\nDein SSI Team\r\n\r\nFacebook\r\nhttps://news.divessi.com/u/x'), isNull);
    expect(TrustInfo.brandClaimOf('alert@konto-hilfe.example', 'Konto', null, 'Ihr Team von PayPal')?.brand, 'Paypal');
    expect(TrustInfo.brandClaimOf('security@konto-hilfe.example', 'Konto', '<img src="https://evil.example/ig.png" alt="Instagram"><p>Bestätige dein Konto</p><a href="https://verify-login.example/x">Jetzt bestätigen</a>', 'Bestätige dein Konto')?.brand, 'Instagram');
  });

  test('Regeln aus dem Admin: abschalten, Listen ändern, eigene Regeln (wie trust.test.ts)', () {
    TrustInfo mk({String subject = 'Hallo', String fromName = 'Shop', String from = 'info@shop.at'}) => TrustInfo.analyze(
        header: (n) => n == 'authentication-results' ? 'mx.test; dmarc=pass; spf=pass; dkim=pass' : null, html: '<p>Hallo</p>', from: from, fromName: fromName, subject: subject, replyTo: const []);
    try {
      expect(TrustInfo.nameMismatchOf('Fotoboxwelt Support', 'a@meinesel.at'), isNull);
      TrustInfo.setOverlay({'brands': [{'name': 'Fotoboxwelt', 'domains': ['fotoboxwelt']}], 'brandOff': ['temu'], 'redirects': ['kurz.example'], 'redirectOff': ['bit.ly']});
      expect(TrustInfo.nameMismatchOf('Fotoboxwelt Support', 'a@meinesel.at'), 'Fotoboxwelt');
      expect(TrustInfo.nameMismatchOf('Temu', 'a@x.at'), isNull);
      expect(TrustInfo.isRedirectorHost('kurz.example'), isTrue);
      expect(TrustInfo.isRedirectorHost('bit.ly'), isFalse);
      final t = mk(fromName: 'Fotoboxwelt Support', from: 'a@meinesel.at');
      expect(t.verdictRule, (verdict: TrustVerdict.warn, rule: 'C3'));
      TrustInfo.setOverlay({'brands': [{'name': 'Fotoboxwelt', 'domains': ['fotoboxwelt']}], 'off': ['C3', 'F1']});
      expect(mk(fromName: 'Fotoboxwelt Support', from: 'a@meinesel.at').verdictRule, (verdict: TrustVerdict.ok, rule: 'O1'));
      expect(t.withFlag('red').verdictRule.rule, 'F1');
      TrustInfo.setOverlay({});
      expect(mk(subject: 'Ihr Konto wurde gesperrt').lureHit, isNotNull);
      TrustInfo.setOverlay({'lureOff': ['konto wurde gesperrt', 'konto gesperrt']});
      expect(mk(subject: 'Ihr Konto wurde gesperrt').lureHit?.word == 'Konto wurde gesperrt', isFalse);
      final custom = {'id': 'abcdefgh1', 'name': 'World4you-Fälschung', 'level': 'danger', 'conds': [
        {'field': 'fromName', 'op': 'contains', 'value': 'Internet Services'}, {'field': 'fromDomain', 'op': 'equals', 'value': 'meinesel.at'},
      ]};
      TrustInfo.setOverlay({'custom': [custom]});
      expect(TrustInfo.customHitsOf(TrustInfo.customRules, fromName: 'World4 Internet Services GmbH', from: 'x@world4you.com'), isEmpty);
      expect(mk(fromName: 'World4 Internet Services GmbH', from: 'x@meinesel.at').verdictRule, (verdict: TrustVerdict.danger, rule: 'X:abcdefgh1'));
      expect(TrustInfo.aiMailKey('a@B.at', 'Rechnung 42', ['y.at', 'x.at', 'x.at'], 'Hallo  Welt 7'), 'b.at|rechnung #|x.at,y.at|hallo welt #');
    } finally {
      TrustInfo.setOverlay({});
    }
  });

  test('Markenhinweis-Filter bleibt bei langem Text ohne Satzzeichen schnell (Beleg-Mail hing 48 s)', () {
    final long = List.filled(9000, 'wort').join(' ');
    final sw = Stopwatch()..start();
    TrustInfo.brandClaimOf('info@shop.example', 'Beleg', '<p>$long</p>', long);
    expect(sw.elapsedMilliseconds, lessThan(2000));
    // Sätze mit Markenhinweis zählen weiterhin nicht als Behauptung
    expect(TrustInfo.brandClaimOf('info@shop.example', 'Hallo', null, 'PayPal ist eine eingetragene Marke der PayPal Inc. Viele Grüße'), isNull);
  });
}
