import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:enough_mail/enough_mail.dart';
import 'package:test/test.dart';

void main() {
  // Vektoren aus openpgp.js (wie im Webmailer erzeugt): Schlüssel und eine verschlüsselte, signierte Mail
  final v = jsonDecode(File('test/pgp_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  PgpOwnKey own(String who) => PgpOwnKey(email: '$who@x', name: who, armoredPrivate: v['${who}Private'] as String,
      armoredPublic: v['${who}Public'] as String, fingerprint: '', createdAt: 0);

  test('Mail aus dem Webmailer entschlüsseln und Signatur prüfen', () {
    final anna = Pgp.peer('anna@web.example', armored: v['annaPublic'] as String, source: 'manual')!;
    final r = Pgp.decrypt(v['encrypted'] as String, [own('ben')], sender: anna);
    expect(r.mime.replaceAll('\r\n', '\n'), (v['mime'] as String).replaceAll('\r\n', '\n'));
    expect(r.sig, PgpSig.valid);
    expect(Pgp.decrypt(v['encrypted'] as String, [own('ben')]).sig, PgpSig.unknown);
    final mallory = Pgp.peer('ben@app.example', armored: v['benPublic'] as String, source: 'manual')!;
    expect(Pgp.decrypt(v['encrypted'] as String, [own('ben')], sender: mallory).sig, PgpSig.invalid);
  });

  test('Schlüssel erzeugen, verschlüsseln, entschlüsseln (auch für den Webmailer lesbar)', () {
    final me = Pgp.generate('Daniel', 'Daniel@Angaro.test');
    expect(me.email, 'daniel@angaro.test');
    expect(me.armoredPrivate, contains('BEGIN PGP PRIVATE KEY BLOCK'));
    expect(me.fingerprint.length, 40);
    final anna = Pgp.peer('anna@web.example', armored: v['annaPublic'] as String, source: 'manual')!;
    final mime = Pgp.buildMime('Hallo Anna – äöü', [(name: 'a.txt', type: 'text/plain', data: utf8.encode('Anhang'))], subject: 'Geheim');
    final enc = Pgp.encrypt(mime, [anna.armored], me);
    expect(enc, startsWith('-----BEGIN PGP MESSAGE-----'));
    // Anna (Schlüssel aus openpgp.js) kann lesen, ich selbst auch
    final asAnna = Pgp.decrypt(enc, [own('anna')], sender: Pgp.peer('daniel@angaro.test', armored: me.armoredPublic, source: 'manual'));
    expect(asAnna.sig, PgpSig.valid);
    final parsed = MimeMessage.parseFromText(asAnna.mime);
    expect(parsed.decodeTextPlainPart()?.trim(), 'Hallo Anna – äöü');
    expect(parsed.decodeSubject(), 'Geheim');
    expect(Pgp.decrypt(enc, [me]).mime, mime);
    // gespeicherter Schlüssel ohne Passwort: wieder einlesbar
    expect(Pgp.importPrivate('daniel@angaro.test', me.armoredPrivate, '').fingerprint, me.fingerprint);
  });

  test('Fremde Schlüssel nur für die passende Adresse', () {
    expect(Pgp.peer('anna@web.example', armored: v['annaPublic'] as String, source: 'manual'), isNotNull);
    expect(Pgp.peer('eve@evil.example', armored: v['annaPublic'] as String, source: 'manual'), isNull);
    var refused = false;
    try {
      Pgp.importPrivate('eve@evil.example', v['annaPrivate'] as String, '');
    } on PgpException {
      refused = true;
    }
    expect(refused, true);
  });

  test('Autocrypt hin und zurück', () {
    final kd = Pgp.autocryptKeydata(v['annaPublic'] as String);
    final h = Pgp.autocryptHeader('Anna@Web.example', kd);
    final p = Pgp.parseAutocrypt(h.replaceAll('\r\n', ''))!;
    expect(p.addr, 'anna@web.example');
    expect(Pgp.peer(p.addr, binary: base64.decode(p.keydata), source: 'autocrypt')?.fingerprint,
        Pgp.peer('anna@web.example', armored: v['annaPublic'] as String, source: 'manual')!.fingerprint);
  });

  test('PGP/MIME verpacken, wieder erkennen und entschlüsseln (mit Anhang)', () {
    const account = Account(
      id: 'a1', email: 'ben@app.example', displayName: 'Ben', userName: 'ben@app.example',
      imap: ServerSettings(host: 'imap.example', port: 993), smtp: ServerSettings(host: 'smtp.example', port: 587),
    );
    final ben = own('ben');
    final inner = Pgp.buildMime('Geheimer Text', [(name: 'plan.pdf', type: 'application/pdf', data: [1, 2, 3, 4])], subject: 'Plan');
    final armored = Pgp.encrypt(inner, [v['annaPublic'] as String], ben);
    final mime = MessageComposer.build(account, OutgoingMessage(
      accountId: 'a1', to: const [Address('anna@web.example')], subject: 'Plan', body: '',
      pgpEncrypted: armored, autocrypt: Pgp.autocryptKeydata(v['benPublic'] as String),
    ));
    final raw = mime.renderMessage();
    expect(raw, contains('multipart/encrypted'));
    expect(raw, contains('application/pgp-encrypted'));
    expect(raw, isNot(contains('Geheimer Text')));
    final back = MimeMessage.parseFromText(raw);
    final parts = MimeUtils.pgpOf(back);
    expect(parts.encrypted, contains('-----BEGIN PGP MESSAGE-----'));
    expect(Pgp.parseAutocrypt(parts.autocrypt!)!.addr, 'ben@app.example');
    final r = Pgp.decrypt(parts.encrypted!, [own('anna')], sender: Pgp.peer('ben@app.example', armored: v['benPublic'] as String, source: 'autocrypt'));
    expect(r.sig, PgpSig.valid);
    final summary = MessageSummary(accountId: 'a1', folderPath: 'INBOX', uid: 1, from: const Address('ben@app.example'), to: const [], subject: 'Plan', date: DateTime(2026));
    final shown = MimeUtils.decryptedContent(MessageContent(summary: summary, plainText: null, html: null, attachments: const [], replyTo: const []), r.mime, r.sig);
    expect(shown.plainText?.trim(), 'Geheimer Text');
    expect(shown.attachments.single.fileName, 'plan.pdf');
    expect(shown.attachments.single.bytes, [1, 2, 3, 4]);
    expect(shown.pgpSig, PgpSig.valid);
  });

  test('Verschlüsselte Mail aus Thunderbird-Art (Text inline) wird erkannt', () {
    final raw = 'From: a@b.example\r\nTo: c@d.example\r\nSubject: x\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nHallo\r\n${v['encrypted']}\r\n';
    expect(MimeUtils.pgpOf(MimeMessage.parseFromText(raw)).encrypted, startsWith('-----BEGIN PGP MESSAGE-----'));
    expect(MimeUtils.pgpOf(MimeMessage.parseFromText('From: a@b.example\r\nSubject: y\r\n\r\nnur Text\r\n')).encrypted, isNull);
  });
}
