import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const account = Account(
  id: 'a1',
  email: 'daniel@example.at',
  displayName: 'Daniel',
  userName: 'daniel@example.at',
  imap: ServerSettings(host: 'imap.example.at', port: 993),
  smtp: ServerSettings(host: 'smtp.example.at', port: 587, security: SecurityMode.starttls),
  signature: 'Daniel Painter\ndanielpainter.at',
);

MessageSummary msg(int uid, {String folder = 'INBOX', bool seen = false, String subject = 'Hallo'}) =>
    MessageSummary(
      accountId: 'a1',
      folderPath: folder,
      uid: uid,
      subject: '$subject $uid',
      from: const Address('kunde@firma.at', 'Max Kunde'),
      to: const [Address('daniel@example.at')],
      date: DateTime(2026, 10, uid),
      isSeen: seen,
    );

const htmlMail = '''From: "Max Kunde" <kunde@firma.at>
To: daniel@example.at
Subject: =?utf-8?Q?Fotobox_f=C3=BCr_Hochzeit?=
Date: Thu, 29 Oct 2026 10:00:00 +0100
Message-ID: <abc@firma.at>
MIME-Version: 1.0
Content-Type: multipart/alternative; boundary="b1"

--b1
Content-Type: text/plain; charset=utf-8

Hallo Daniel,
ist die Fotobox am 12. Juni frei?
--b1
Content-Type: text/html; charset=utf-8

<p onclick="evil()">Hallo <b>Daniel</b>,</p><img src="https://track.example/pixel.gif"><script>alert(1)</script>
--b1--
''';

void main() {
  test('Verlauf: Betreff ohne Re/AW/Fwd', () {
    expect(MailStore.threadSubject('AW: Re[2]: Termin Freitag'), 'termin freitag');
    expect(MailStore.threadSubject('Fwd: WG: Angebot'), 'angebot');
    expect(MailStore.threadSubject('Reisebericht'), 'reisebericht');
  });

  group('MailStore', () {
    test('Konten, Ordner, Nachrichten und Ungelesen-Zähler', () {
      final store = MailStore.inMemory();
      store.saveAccount(account);
      expect(store.accounts().single.email, 'daniel@example.at');
      store.replaceFolders('a1', const [
        Folder(accountId: 'a1', path: 'Trash', name: 'Papierkorb', role: FolderRole.trash),
        Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
      ]);
      expect(store.folders('a1').first.role, FolderRole.inbox);
      store.upsertMessages([msg(1), msg(2, seen: true), msg(3)]);
      expect(store.folder('a1', 'INBOX')!.unreadCount, 2);
      expect(store.messages('a1', 'INBOX').first.uid, 3);
      store.setFlags(const MessageRef('a1', 'INBOX', 1), seen: true);
      expect(store.folder('a1', 'INBOX')!.unreadCount, 1);
      expect(store.unifiedUnreadCount(), 1);
      store.deleteMessages('a1', 'INBOX', [3]);
      expect(store.folder('a1', 'INBOX')!.unreadCount, 0);
      expect(store.unifiedInbox(), hasLength(2));
    });

    test('Ordner-Abgleich entfernt verschwundene Ordner samt Nachrichten', () {
      final store = MailStore.inMemory()..saveAccount(account);
      store.replaceFolders('a1', const [
        Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
        Folder(accountId: 'a1', path: 'Alt', name: 'Alt', role: FolderRole.other),
      ]);
      store.upsertMessages([msg(1, folder: 'Alt')]);
      store.replaceFolders('a1', const [
        Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
      ]);
      expect(store.folder('a1', 'Alt'), isNull);
      expect(store.messages('a1', 'Alt'), isEmpty);
    });

    test('Offline-Suche über Betreff und Inhalt (FTS)', () {
      final store = MailStore.inMemory()..saveAccount(account);
      store.replaceFolders('a1', const [
        Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
      ]);
      store.upsertMessages([msg(1, subject: 'Angebot'), msg(2, subject: 'Rechnung')]);
      store.storeBody(const MessageRef('a1', 'INBOX', 2), Uint8List.fromList([1, 2, 3]),
          preview: 'p', searchText: 'Bitte Hochzeitsfotobox für Juni reservieren');
      expect(store.hasFts, isTrue);
      expect(store.search('angebot').single.uid, 1);
      expect(store.search('hochzeit').single.uid, 2, reason: 'Präfixsuche im Text');
      expect(store.search('kunde'), hasLength(2), reason: 'Absender');
      expect(store.search('"; DROP TABLE messages; --'), isEmpty);
      expect(store.message(const MessageRef('a1', 'INBOX', 2))!.hasBody, isTrue);
    });

    test('Konto löschen entfernt alles', () {
      final store = MailStore.inMemory()..saveAccount(account);
      store.replaceFolders('a1', const [
        Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
      ]);
      store.upsertMessages([msg(1)]);
      store.deleteAccount('a1');
      expect(store.accounts(), isEmpty);
      expect(store.unifiedInbox(), isEmpty);
    });
  });

  group('MimeUtils', () {
    final mime = MimeMessage.parseFromText(htmlMail);

    test('Vorschau, Text und Betreff-Dekodierung', () {
      expect(MimeUtils.previewOf(mime), startsWith('Hallo Daniel, ist die Fotobox'));
      final s = MimeUtils.summaryFromFetch('a1', 'INBOX', mime..uid = 7);
      expect(s.subject, 'Fotobox für Hochzeit');
      expect(s.from.name, 'Max Kunde');
    });

    test('Mail, die nur aus einem Anhang besteht (DMARC-Bericht als ZIP), lässt sich öffnen', () {
      final m = MimeMessage.parseFromData(File('test/fixtures/dmarc-zip-only.eml').readAsBytesSync());
      final s = MimeUtils.summaryFromFetch('a1', 'INBOX', m..uid = 9);
      final c = MimeUtils.contentOf(s, m);
      final zip = c.attachments.singleWhere((a) => a.fileName.endsWith('.zip'));
      expect(zip.fetchId, isEmpty);
      final data = MimeUtils.partOf(m, zip.fetchId)!.decodeContentBinary()!;
      expect(data.sublist(0, 2), [0x50, 0x4b], reason: 'ZIP-Inhalt');
    });

    test('HTML wird entschärft, Tracking-Bilder blockiert', () {
      final s = MimeUtils.summaryFromFetch('a1', 'INBOX', mime);
      final c = MimeUtils.contentOf(s, mime);
      expect(c.hasRemoteImages, isTrue);
      expect(c.html!.contains('<script'), isFalse);
      expect(c.html!.contains('onclick'), isFalse);
      expect(c.html!.contains('track.example'), isFalse);
      final allowed = MimeUtils.contentOf(s, mime, allowRemote: true);
      expect(allowed.html!.contains('track.example'), isTrue);
    });

    test('Ordnerrollen-Heuristik (deutsch/englisch)', () {
      expect(SyncEngine.roleFromName('Gesendete Objekte'), FolderRole.sent);
      expect(SyncEngine.roleFromName('INBOX.Papierkorb'), FolderRole.trash);
      expect(SyncEngine.roleFromName('Entwürfe'), FolderRole.drafts);
      expect(SyncEngine.roleFromName('Kunden'), FolderRole.other);
    });
  });

  group('MessageComposer', () {
    final original = MimeMessage.parseFromText(htmlMail);
    final summary = MimeUtils.summaryFromFetch('a1', 'INBOX', original..uid = 7);
    final content = MimeUtils.contentOf(summary, original);

    test('Antworten: Empfänger, Betreff, Zitat, Threading-Header', () {
      final p = MessageComposer.prefill(
          mode: ComposeMode.reply, account: account, original: summary, content: content);
      expect(p.subject, 'AW: Fotobox für Hochzeit');
      expect(p.to.single.email, 'kunde@firma.at');
      expect(p.quote, contains('> Hallo Daniel,'));

      final mime = MessageComposer.build(
        account,
        OutgoingMessage(
          accountId: 'a1',
          to: p.to,
          subject: p.subject,
          body: 'Ja, ist frei!${p.quote}',
          mode: ComposeMode.reply,
        ),
        original: original,
        footer: 'Gesendet mit Angaro Mail · https://angaro.io',
      );
      expect(mime.getHeaderValue('in-reply-to'), '<abc@firma.at>');
      final text = mime.decodeTextPlainPart()!;
      expect(text, startsWith('Ja, ist frei!'));
      expect(text.indexOf('danielpainter.at') < text.indexOf('> Hallo'), isTrue,
          reason: 'Signatur steht vor dem Zitat');
      final f = text.indexOf('Gesendet mit Angaro Mail');
      expect(f > text.indexOf('danielpainter.at') && f < text.indexOf('> Hallo'), isTrue,
          reason: 'Angaro-Free-Hinweis nach der Signatur, vor dem Zitat');
    });

    test('HTML-Signatur: Text + HTML, Bild als Inline-Anhang, vor dem Zitat, ohne Skripte', () {
      // 1×1-PNG
      const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
      const sigHtml = '<table><tr><td><img src="data:image/png;base64,$png" alt="Logo" width="80"></td>'
          '<td><b>Daniel Painter</b><br><a href="https://angaro.io" onclick="evil()">angaro.io</a></td></tr></table>'
          '<script>alert(1)</script>';
      final mime = MessageComposer.build(
        account,
        const OutgoingMessage(
          accountId: 'a1',
          to: [Address('kunde@firma.at')],
          subject: 'Re: Termin',
          body: 'Passt!\n\nAm 1.1.2026 schrieb Kunde:\n> Geht Montag?',
          signatureHtml: sigHtml,
          autoSignature: false,
        ),
        footer: 'Gesendet mit Angaro Mail · https://angaro.io',
      );
      final raw = mime.renderMessage();
      final parsed = MimeMessage.parseFromText(raw);
      expect(parsed.mediaType.sub, MediaSubtype.multipartAlternative);
      final plain = parsed.decodeTextPlainPart()!;
      expect(plain.indexOf('-- \n'), lessThan(plain.indexOf('Am 1.1.2026')), reason: 'Signatur vor dem Zitat');
      expect(plain, contains('Daniel Painter'));
      final html = parsed.decodeTextHtmlPart()!;
      expect(html, contains('class="angaro-signature"'));
      expect(html, contains('src="cid:sig1.'));
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains('onclick')));
      expect(html.indexOf('angaro-signature'), lessThan(html.indexOf('Geht Montag')));
      expect(raw, contains('multipart/related'));
      expect(raw.toLowerCase(), contains('content-id: <sig1.'));
      // Konto-Signatur (Text) wird nicht zusätzlich angehängt
      expect('-- '.allMatches(plain).length, 1);
    });

    test('Allen antworten ohne eigene Adresse', () {
      final p = MessageComposer.prefill(
          mode: ComposeMode.replyAll, account: account, original: summary, content: content);
      expect(p.cc.any((a) => a.email == account.email), isFalse);
    });

    test('Neue Nachricht mit Anhang', () {
      final mime = MessageComposer.build(
        account,
        const OutgoingMessage(
          accountId: 'a1',
          to: [Address('kunde@firma.at')],
          subject: 'Angebot',
          body: 'Anbei das Angebot.',
          attachments: [OutgoingAttachment(fileName: 'angebot.pdf', bytes: [37, 80, 68, 70])],
        ),
      );
      final parsed = MimeMessage.parseFromText(mime.renderMessage());
      expect(parsed.hasAttachments(), isTrue);
      final info = parsed.findContentInfo().single;
      expect(info.fileName, 'angebot.pdf');
      expect(parsed.getPart(info.fetchId)!.decodeContentBinary()!.toList(), [37, 80, 68, 70]);
      expect(parsed.decodeTextPlainPart(), contains('Anbei das Angebot.'));
    });
  });

  group('Offline-Warteschlange', () {
    test('Aktionen und Mails warten, bis wieder Verbindung besteht', () {
      final store = MailStore.inMemory();
      const ref = MessageRef('a1', 'INBOX', 7);
      store.addOfflineOp(ref, 'seen');
      store.addOfflineOp(ref, 'move', target: 'Archive');
      store.queueOutgoing('a1', Uint8List.fromList([1, 2, 3]), ['x@example.at', 'y@example.at']);
      expect(store.offlinePending(), (mails: 1, actions: 2));
      final ops = store.offlineOps('a1');
      expect([for (final o in ops) o.kind], ['seen', 'move']);
      expect(ops[1].target, 'Archive');
      expect(store.offlineOps('a2'), isEmpty);
      final q = store.outgoing('a1').single;
      expect(q.recipients, ['x@example.at', 'y@example.at']);
      expect(q.mime, [1, 2, 3]);
      store.deleteOfflineOp(ops[0].id);
      store.deleteOutgoing(q.id);
      expect(store.offlinePending(), (mails: 0, actions: 1));
    });

    test('Erkennt fehlende Verbindung', () {
      expect(MailService.isOfflineError(const SocketException('Failed host lookup: imap.example.at')), isTrue);
      expect(MailService.isOfflineError(TimeoutException('x')), isTrue);
      expect(MailService.isOfflineError(Exception('NO [AUTHENTICATIONFAILED] Invalid credentials')), isFalse);
    });
  });
}
