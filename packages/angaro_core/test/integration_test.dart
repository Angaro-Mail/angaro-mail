// Ende-zu-Ende-Test gegen einen lokalen Fake-IMAP/SMTP-Server
// (tool/fake_mail_server.py, benötigt python3 + aiosmtpd).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const imapPort = 31143, smtpPort = 31025, ctlPort = 31999;

const account = Account(
  id: 'acc',
  email: 'daniel@example.at',
  displayName: 'Daniel Painter',
  userName: 'daniel@example.at',
  imap: ServerSettings(host: '127.0.0.1', port: imapPort, security: SecurityMode.none),
  smtp: ServerSettings(host: '127.0.0.1', port: smtpPort, security: SecurityMode.none),
);

String _date(int n) {
  final d = DateTime.utc(2026, 10, 1).add(Duration(minutes: n * 7));
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  String two(int v) => v.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]}, ${d.day} Oct 2026 ${two(d.hour)}:${two(d.minute)}:00 +0000';
}

String mail(int n, {String? attachment}) {
  final head = 'From: "Kunde $n" <kunde$n@firma.at>\n'
      'To: daniel@example.at\n'
      'Subject: Anfrage Nummer $n\n'
      'Date: ${_date(n)}\n'
      'Message-ID: <m$n@firma.at>\n'
      'MIME-Version: 1.0\n';
  if (attachment == null) {
    return '${head}Content-Type: text/plain; charset=utf-8\n\nInhalt der Nachricht $n über Fotoboxen.\n';
  }
  return '${head}Content-Type: multipart/mixed; boundary="xx"\n\n'
      '--xx\nContent-Type: text/plain; charset=utf-8\n\nMit Anhang $n\n'
      '--xx\nContent-Type: application/pdf\nContent-Disposition: attachment; filename="$attachment"\n'
      'Content-Transfer-Encoding: base64\n\nJVBERg==\n--xx--\n';
}

Future<void> control(String command, [String body = '']) async {
  final s = await Socket.connect('127.0.0.1', ctlPort);
  s.add(utf8.encode('$command\n$body'));
  await s.flush();
  await s.close();
  await s.drain<void>();
}

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('Bedingung nicht erfüllt');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  late Process server;
  late MailStore store;
  late InMemoryCredentialStore creds;
  late MailService service;

  setUpAll(() async {
    final script = '${Directory.current.path}/tool/fake_mail_server.py';
    server = await Process.start('python3', [script, '$imapPort', '$smtpPort', '$ctlPort']);
    final ready = Completer<void>();
    server.stdout.transform(utf8.decoder).listen((l) {
      if (l.contains('ready') && !ready.isCompleted) ready.complete();
    });
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    await ready.future.timeout(const Duration(seconds: 15));

    // 160 Nachrichten → Erstsync lädt nur das Fenster der neuesten 150.
    for (var i = 1; i <= 160; i++) {
      await control('INJECT INBOX', mail(i, attachment: i == 160 ? 'angebot.pdf' : null));
    }
    store = MailStore.inMemory();
    creds = InMemoryCredentialStore();
    service = MailService(store: store, credentials: creds);
  });

  tearDownAll(() => server.kill());

  test('Falsches Passwort wird verständlich gemeldet', () async {
    try {
      await service.addAccount(account, 'falsch');
      throw StateError('hätte fehlschlagen müssen');
    } on MailConnectionException catch (e) {
      expect(e.kind, MailErrorKind.authentication);
    }
  });

  test('Konto anlegen + Erstsync', () async {
    service.startWatching(); // noch ohne Konto – neues Konto muss automatisch überwacht werden
    await service.addAccount(account, 'secret');
    final report = await service.sync('acc');
    expect(report.errors, isEmpty);
    final inbox = store.folderByRole('acc', FolderRole.inbox)!;
    expect(store.folderByRole('acc', FolderRole.sent)!.path, 'Sent');
    expect(store.folderByRole('acc', FolderRole.trash)!.path, 'Trash');
    expect(store.messages('acc', inbox.path, limit: 1000), hasLength(150));
    expect(inbox.unreadCount, 150);
    expect(report.newInboxMessages, isEmpty, reason: 'Erstsync meldet keine "neuen" Mails');
    final newest = store.messages('acc', 'INBOX').first;
    expect(newest.subject, 'Anfrage Nummer 160');
    expect(newest.from.name, 'Kunde 160');
    expect(newest.hasAttachments, isTrue);
    expect(newest.hasBody, isTrue, reason: 'kleine Mails werden vorab geladen');
  });

  test('Ältere Nachrichten nachladen', () async {
    final added = await service.loadOlder('acc', 'INBOX');
    expect(added, 10);
    expect(store.messages('acc', 'INBOX', limit: 1000), hasLength(160));
  });

  test('Inhalt lesen, Anhang laden, offline durchsuchen', () async {
    final ref = store.messages('acc', 'INBOX').first.ref;
    final content = await service.content(ref);
    expect(content.plainText, contains('Mit Anhang 160'));
    expect(content.attachments.single.fileName, 'angebot.pdf');
    final bytes = await service.attachment(ref, content.attachments.single.fetchId);
    expect(utf8.decode(bytes!), '%PDF');
    expect(store.search('Fotoboxen').isNotEmpty, isTrue);
    // Umlaute müssen den Cache-Roundtrip überstehen (8bit-UTF-8 vom Server).
    final cached = await service.content(const MessageRef('acc', 'INBOX', 150));
    expect(cached.plainText, contains('über Fotoboxen'));
  });

  test('Gelesen/Markiert wird zum Server übertragen und zurück-synchronisiert', () async {
    final ref = store.messages('acc', 'INBOX').first.ref;
    await service.setSeen(ref, true);
    await service.setFlagged(ref, true);
    // Server-seitig ändert ein anderes Gerät ein Flag:
    await control('SETFLAG INBOX 159 \\Seen');
    await service.sync('acc');
    expect(store.message(ref)!.isSeen, isTrue);
    expect(store.message(ref)!.isFlagged, isTrue);
    expect(store.message(const MessageRef('acc', 'INBOX', 159))!.isSeen, isTrue);
    expect(store.folder('acc', 'INBOX')!.unreadCount, 158);
  });

  test('Löschen verschiebt in den Papierkorb, serverseitiges Löschen wird übernommen', () async {
    const ref = MessageRef('acc', 'INBOX', 158);
    await service.delete(ref);
    expect(store.message(ref), isNull);
    await service.syncFolder('acc', 'Trash');
    expect(store.messages('acc', 'Trash').single.subject, 'Anfrage Nummer 158');
    // Aus dem Papierkorb endgültig löschen:
    await service.delete(store.messages('acc', 'Trash').single.ref);
    await service.syncFolder('acc', 'Trash');
    expect(store.messages('acc', 'Trash'), isEmpty);

    await control('DELETE INBOX 157');
    await service.sync('acc');
    expect(store.message(const MessageRef('acc', 'INBOX', 157)), isNull);
  });

  test('Papierkorb leeren: alle Mails endgültig gelöscht', () async {
    await service.delete(const MessageRef('acc', 'INBOX', 156));
    await service.delete(const MessageRef('acc', 'INBOX', 155));
    await service.syncFolder('acc', 'Trash');
    expect(store.messages('acc', 'Trash'), hasLength(2));
    final n = await service.emptyFolder('acc', 'Trash', toTrash: false);
    expect(n, 2);
    expect(store.messages('acc', 'Trash'), isEmpty);
    await service.syncFolder('acc', 'Trash');
    expect(store.messages('acc', 'Trash'), isEmpty);
    await service.syncFolder('acc', 'INBOX');
    expect(store.message(const MessageRef('acc', 'INBOX', 154)), isNotNull, reason: 'Posteingang unberührt');
  });

  test('Neue Mail per IMAP IDLE (Push) inkl. Benachrichtigungs-Event', () async {
    final events = <SyncReport>[];
    final sub = service.newMail.listen(events.add);
    await Future<void>.delayed(const Duration(seconds: 1));
    await control('INJECT INBOX', mail(500));
    await waitFor(() => events.isNotEmpty);
    expect(events.first.newInboxMessages.single.subject, 'Anfrage Nummer 500');
    expect(store.messages('acc', 'INBOX').first.subject, 'Anfrage Nummer 500');
    await service.stopWatching();
    await sub.cancel();
  });

  test('Antworten per SMTP inkl. Kopie in "Gesendet" und \\Answered', () async {
    final original = store.messages('acc', 'INBOX').first;
    final content = await service.content(original.ref);
    final p = MessageComposer.prefill(
        mode: ComposeMode.reply, account: account, original: original, content: content);
    await service.send(OutgoingMessage(
      accountId: 'acc',
      to: p.to,
      subject: p.subject,
      body: 'Gerne, die Fotobox ist frei.${p.quote}',
      mode: ComposeMode.reply,
      original: original.ref,
      attachments: const [OutgoingAttachment(fileName: 'preise.txt', bytes: [72, 105])],
    ));
    await service.syncFolder('acc', 'Sent');
    final sent = store.messages('acc', 'Sent').single;
    expect(sent.subject, 'AW: Anfrage Nummer 500');
    expect(sent.isSeen, isTrue);
    expect(store.message(original.ref)!.isAnswered, isTrue);
    // Die SMTP-Seite des Fake-Servers stellt in den INBOX zu:
    await service.sync('acc');
    final delivered = store.messages('acc', 'INBOX').first;
    expect(delivered.subject, 'AW: Anfrage Nummer 500');
    final c = await service.content(delivered.ref);
    expect(c.attachments.single.fileName, 'preise.txt');
    expect(c.plainText, contains('> Inhalt der Nachricht 500'));
  });


  test('Newsletter & Updates werden einsortiert, Abmelden per One-Click', () async {
    final posts = <String>[];
    final http = await HttpServer.bind('127.0.0.1', 0);
    http.listen((req) async {
      posts.add('${req.method} ${req.uri.path} ${await utf8.decodeStream(req)}');
      req.response.statusCode = 200;
      await req.response.close();
    });
    await control('INJECT INBOX', 'From: Shop News <news@shop.at>\nTo: daniel@example.at\n'
        'Subject: 20 % Rabatt\nDate: ${_date(600)}\nMessage-ID: <n1@shop.at>\n'
        'List-Unsubscribe: <mailto:off@shop.at>, <http://127.0.0.1:${http.port}/unsub>\n'
        'List-Unsubscribe-Post: List-Unsubscribe=One-Click\nMIME-Version: 1.0\n'
        'Content-Type: text/plain\n\nAngebote!\n');
    await control('INJECT INBOX', 'From: Stripe <noreply@stripe.com>\nTo: daniel@example.at\n'
        'Subject: Zahlung erhalten\nDate: ${_date(601)}\nMessage-ID: <s1@stripe.com>\n'
        'MIME-Version: 1.0\nContent-Type: text/plain\n\n349 EUR\n');
    await service.sync('acc');
    final news = store.unifiedInbox(category: MailCategory.newsletter).single;
    expect(news.subject, '20 % Rabatt');
    expect(news.unsubscribe!.oneClick, isTrue);
    expect(store.unifiedInbox(category: MailCategory.updates).single.subject, 'Zahlung erhalten');
    expect(store.unifiedInbox(category: MailCategory.people).first.category, MailCategory.people);

    final result = await service.unsubscribe(news);
    expect(result.outcome, UnsubscribeOutcome.done);
    expect(posts.single, 'POST /unsub List-Unsubscribe=One-Click');
    expect(store.isUnsubscribed('news@shop.at'), isTrue);
    await http.close(force: true);
  });

  test('Abmelden per mailto, wenn kein One-Click angeboten wird', () async {
    await control('INJECT INBOX', 'From: Verein <info@verein.at>\nTo: daniel@example.at\n'
        'Subject: Vereinsnews\nDate: ${_date(602)}\nMessage-ID: <v1@verein.at>\n'
        'List-Unsubscribe: <mailto:leave@verein.at?subject=abmelden>\n'
        'MIME-Version: 1.0\nContent-Type: text/plain\n\nNews\n');
    await service.sync('acc');
    final news = store.unifiedInbox(category: MailCategory.newsletter)
        .firstWhere((m) => m.subject == 'Vereinsnews');
    expect((await service.unsubscribe(news)).outcome, UnsubscribeOutcome.done);
    await service.sync('acc');
    // Der Testserver stellt SMTP-Mails in den Posteingang zu:
    expect(store.unifiedInbox().any((m) => m.subject == 'abmelden'), isTrue);
  });

  test('Erledigt legt bei Bedarf einen Archiv-Ordner an', () async {
    expect(store.folderByRole('acc', FolderRole.archive), isNull);
    final ref = store.messages('acc', 'INBOX').first.ref;
    await service.done(ref);
    final archive = store.folderByRole('acc', FolderRole.archive)!;
    expect(archive.path, 'Archiv');
    expect(store.message(ref), isNull);
    await service.syncFolder('acc', 'Archiv');
    expect(store.messages('acc', 'Archiv'), hasLength(1));
  });

  test('Ordner: Standardordner übersetzt, umbenennen (Anzeigename bzw. am Server)', () async {
    await control('INJECT Kunden', mail(900));
    await service.sync('acc');
    final trash = store.folderByRole('acc', FolderRole.trash)!;
    expect(trash.name, 'Trash');
    expect(trash.label, 'Papierkorb');

    // Standardordner: nur Anzeigename, Pfad am Server bleibt
    await service.renameFolder('acc', trash.path, 'Mistkübel');
    expect(store.folderByRole('acc', FolderRole.trash)!.label, 'Mistkübel');
    expect(store.folderByRole('acc', FolderRole.trash)!.path, 'Trash');
    expect(store.pendingSync().any((p) => p.collection == 'folder_names'), isTrue);
    await service.renameFolder('acc', trash.path, 'Papierkorb'); // Standardname → eigener Name weg
    expect(store.folderByRole('acc', FolderRole.trash)!.customName, isNull);

    // Eigener Ordner: am Server umbenannt, Nachrichten bleiben lokal erhalten
    expect(store.folder('acc', 'Kunden'), isNotNull);
    await service.syncFolder('acc', 'Kunden');
    final before = store.messages('acc', 'Kunden').length;
    expect(before, 1);
    await service.renameFolder('acc', 'Kunden', 'Kunden 2026');
    expect(store.folder('acc', 'Kunden'), isNull);
    expect(store.folder('acc', 'Kunden 2026')!.label, 'Kunden 2026');
    expect(store.messages('acc', 'Kunden 2026').length, before);
    final report = await service.sync('acc');
    expect(report.errors, isEmpty);
    await service.syncFolder('acc', 'Kunden 2026');
    expect(store.messages('acc', 'Kunden 2026').length, before);

    CoreText.current = const CoreTextEn();
    expect(store.folderByRole('acc', FolderRole.sent)!.label, 'Sent');
    CoreText.current = const CoreTextDe();
  });

  test('Wartet auf Antwort: eigene Frage bis zur Antwort des Kunden', () async {
    await service.send(const OutgoingMessage(
      accountId: 'acc',
      to: [Address('hotel@seerose.at', 'Hotel Seerose')],
      subject: 'Silvester-Gala',
      body: 'Wie viele Gäste erwarten Sie?',
    ));
    await service.syncFolder('acc', 'Sent');
    final waiting = service.awaitingReplies(minAge: Duration.zero);
    final mine = waiting.singleWhere((a) => a.message.subject == 'Silvester-Gala');
    expect(store.isContact('hotel@seerose.at'), isTrue);

    await control('INJECT INBOX', 'From: Hotel Seerose <hotel@seerose.at>\nTo: daniel@example.at\n'
        'Subject: AW: Silvester-Gala\nDate: ${_date(700)}\nMessage-ID: <r1@seerose.at>\n'
        'In-Reply-To: ${mine.message.messageId}\nReferences: ${mine.message.messageId}\n'
        'MIME-Version: 1.0\nContent-Type: text/plain\n\nCa. 200 Gäste.\n');
    await service.sync('acc');
    expect(service.awaitingReplies(minAge: Duration.zero)
        .any((a) => a.message.subject == 'Silvester-Gala'), isFalse);
    // Antwort vom Kontakt landet bei "Personen".
    expect(store.unifiedInbox().first.category, MailCategory.people);
  });

  test('Später: ausblenden, aufwecken, auf dem Server wieder ungelesen', () async {
    final m = store.messages('acc', 'INBOX').firstWhere((m) => m.subject == 'AW: Silvester-Gala');
    await service.setSeen(m.ref, true);
    final events = <SyncReport>[];
    final sub = service.newMail.listen(events.add);
    service.snooze(m.ref, DateTime.now().add(const Duration(hours: 1)));
    expect(store.messages('acc', 'INBOX').any((x) => x.ref == m.ref), isFalse);
    await service.sync('acc'); // Sync darf verschobene Mails nicht verlieren
    expect(store.snoozed().single.ref, m.ref);

    final woken = service.wakeSnoozes(DateTime.now().add(const Duration(hours: 2)));
    expect(woken.single.ref, m.ref);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(events.single.newInboxMessages.single.ref, m.ref);
    await service.sync('acc');
    expect(store.message(m.ref)!.isSeen, isFalse, reason: 'auf dem Server ungelesen');
    expect(store.messages('acc', 'INBOX').first.ref, m.ref);
    await sub.cancel();
  });


  test('Lesebestätigung: anfordern, beantworten, als gelesen anzeigen', () async {
    await service.send(const OutgoingMessage(
      accountId: 'acc', to: [Address('daniel@example.at')], subject: 'Vertrag', body: 'Bitte prüfen.',
      requestReadReceipt: true));
    await service.sync('acc');
    // Der Testserver stellt die Mail in den eigenen Posteingang zu → wir spielen den Empfänger.
    final incoming = store.messages('acc', 'INBOX').firstWhere((m) => m.subject == 'Vertrag');
    expect(incoming.readReceiptPending, isTrue);
    expect(incoming.category, MailCategory.people);
    await service.sendReadReceipt(incoming.ref);
    expect(store.message(incoming.ref)!.readReceiptPending, isFalse);

    await service.syncFolder('acc', 'Sent');
    await service.sync('acc');
    final receipt = store.messages('acc', 'INBOX').firstWhere((m) => m.subject.startsWith('Gelesen:'));
    expect(receipt.category, isNot(equals(MailCategory.people)), reason: 'keine Benachrichtigung für Berichte');
    final sent = store.messages('acc', 'Sent').firstWhere((m) => m.subject == 'Vertrag');
    expect(sent.readAt, isNotNull);
  });

  test('Einzelne Mail sofort holen (Tippen auf Benachrichtigung), Abgleich meldet sie nicht erneut', () async {
    final next = store.knownUids('acc', 'INBOX').last + 1;
    await control('INJECT INBOX', mail(777));
    final ref = MessageRef('acc', 'INBOX', next);
    expect(await service.fetchOne(ref), isTrue);
    expect(store.message(ref)?.subject, 'Anfrage Nummer 777');
    expect(store.rawBody(ref), isNotNull);
    final events = <SyncReport>[];
    final sub = service.newMail.listen(events.add);
    await service.syncFolder('acc', 'INBOX');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(events.expand((e) => e.newInboxMessages).where((m) => m.uid == next), isEmpty);
    expect(await service.fetchOne(MessageRef('acc', 'INBOX', next + 1000)), isFalse);
    await sub.cancel();
  });

  test('Konto entfernen räumt auf', () async {
    await service.removeAccount('acc');
    expect(store.accounts(), isEmpty);
    expect(await creds.readPassword('acc'), isNull);
    await service.dispose();
  });
}
