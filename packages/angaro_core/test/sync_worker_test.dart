// Abgleich im eigenen Isolate gegen den lokalen Fake-IMAP/SMTP-Server (tool/fake_mail_server.py).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const imapPort = 32143, smtpPort = 32025, ctlPort = 32999;

const account = Account(
  id: 'acc',
  email: 'daniel@example.at',
  displayName: 'Daniel Painter',
  userName: 'daniel@example.at',
  imap: ServerSettings(host: '127.0.0.1', port: imapPort, security: SecurityMode.none),
  smtp: ServerSettings(host: '127.0.0.1', port: smtpPort, security: SecurityMode.none),
);

String mail(int n) => 'From: "Kunde $n" <kunde$n@firma.at>\n'
    'To: daniel@example.at\n'
    'Subject: Anfrage Nummer $n\n'
    'Date: Thu, 1 Oct 2026 10:${(n % 60).toString().padLeft(2, '0')}:00 +0000\n'
    'Message-ID: <w$n@firma.at>\n'
    'MIME-Version: 1.0\n'
    'Content-Type: text/plain; charset=utf-8\n\nInhalt $n\n';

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
  late Directory dir;
  late MailStore store;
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
    for (var i = 1; i <= 5; i++) {
      await control('INJECT INBOX', mail(i));
    }
    dir = await Directory.systemTemp.createTemp('angaro-worker');
    final path = '${dir.path}/angaro.db';
    store = MailStore.open(path);
    service = MailService(store: store, credentials: InMemoryCredentialStore());
    await service.credentials.writePassword('acc', 'secret');
    store.saveAccount(account);
    service.worker = await SyncWorker.spawn(dbPath: path, main: service);
  });

  tearDownAll(() async {
    await service.dispose();
    store.close();
    server.kill();
    await dir.delete(recursive: true);
  });

  test('Abgleich im Worker: Mails landen in der Datenbank, Änderungen kommen an', () async {
    final changes = <StoreChange>[];
    final sub = store.changes.listen(changes.add);
    final report = await service.sync('acc');
    expect(report.errors, isEmpty);
    final inbox = store.folderByRole('acc', FolderRole.inbox)!;
    expect(store.messages('acc', inbox.path).length, 5);
    await waitFor(() => changes.isNotEmpty);
    await sub.cancel();
  });

  test('Neue Mail per Ordner-Abgleich wird gemeldet, Passwort kommt aus dem Haupt-Isolate', () async {
    final reports = <SyncReport>[];
    final sub = service.newMail.listen(reports.add);
    await control('INJECT INBOX', mail(6));
    final inbox = store.folderByRole('acc', FolderRole.inbox)!;
    await service.syncFolder('acc', inbox.path);
    expect(store.messages('acc', inbox.path).length, 6);
    await waitFor(() => reports.isNotEmpty);
    expect(reports.first.newInboxMessages.single.subject, 'Anfrage Nummer 6');
    await sub.cancel();
  });

  test('Überwachung im Worker: neue Mail kommt ohne Abruf an', () async {
    service.startWatching();
    final inbox = store.folderByRole('acc', FolderRole.inbox)!;
    await Future<void>.delayed(const Duration(seconds: 1));
    await control('INJECT INBOX', mail(7));
    await waitFor(() => store.messages('acc', inbox.path).length == 7, timeout: const Duration(seconds: 20));
    await service.stopWatching();
  });
}
