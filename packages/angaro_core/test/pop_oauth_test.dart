// POP3-Konten und „Mit Google/Microsoft anmelden“ (XOAUTH2) gegen den
// Fake-Server (tool/fake_mail_server.py) und einen Fake-Token-Endpunkt.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const imapPort = 32143, smtpPort = 32025, ctlPort = 32999, popPort = 32110;

Future<String> control(String command, [String body = '']) async {
  final s = await Socket.connect('127.0.0.1', ctlPort);
  s.add(utf8.encode('$command\n$body'));
  await s.flush();
  await s.close();
  return utf8.decode(await s.fold<List<int>>([], (a, b) => a..addAll(b)));
}

String mail(int n, {String from = 'kunde'}) => 'From: "Kunde $n" <$from$n@firma.at>\n'
    'To: daniel@example.at\n'
    'Subject: POP-Anfrage $n\n'
    'Date: Thu, ${n + 1} Oct 2026 10:00:00 +0000\n'
    'Message-ID: <pop$n@firma.at>\n'
    'MIME-Version: 1.0\n'
    'Content-Type: text/plain; charset=utf-8\n\n'
    'Grüße zur Fotobox $n.\n'
    '.Zeile mit Punkt am Anfang\n';

Future<({List<String> onServer, List<String> deleted})> popState() async {
  final r = (await control('POPSTATE')).trim().substring(3).split('|');
  List<String> split(String x) => x.trim().isEmpty ? [] : x.trim().split(',');
  return (onServer: split(r[0]), deleted: split(r[1]));
}

const pop = Account(
  id: 'pop',
  email: 'daniel@example.at',
  displayName: 'Daniel',
  userName: 'daniel@example.at',
  imap: ServerSettings(host: '127.0.0.1', port: popPort, security: SecurityMode.none),
  smtp: ServerSettings(host: '127.0.0.1', port: smtpPort, security: SecurityMode.none),
  protocol: IncomingProtocol.pop3,
);

void main() {
  late Process server;
  late HttpServer tokens;
  final tokenRequests = <Map<String, String>>[];
  late MailStore store;
  late InMemoryCredentialStore creds;
  late MailService service;

  setUpAll(() async {
    server = await Process.start(
        'python3', ['${Directory.current.path}/tool/fake_mail_server.py', '$imapPort', '$smtpPort', '$ctlPort', '$popPort']);
    final ready = Completer<void>();
    server.stdout.transform(utf8.decoder).listen((l) {
      if (l.contains('ready') && !ready.isCompleted) ready.complete();
    });
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    await ready.future.timeout(const Duration(seconds: 15));

    // Fake-Token-Endpunkt: Code → Tokens, Refresh → neuer Zugriffs-Token
    tokens = await HttpServer.bind('127.0.0.1', 0);
    tokens.listen((req) async {
      final form = Uri.splitQueryString(await utf8.decoder.bind(req).join());
      tokenRequests.add(form);
      final payload = base64Url.encode(utf8.encode(jsonEncode({'email': 'daniel@example.at'}))).replaceAll('=', '');
      final body = switch (form['grant_type']) {
        'authorization_code' when form['code'] == 'abc' && form['code_verifier'] != null =>
          {'access_token': 'good-token', 'refresh_token': 'refresh-1', 'expires_in': 3600, 'id_token': 'x.$payload.y'},
        'refresh_token' when form['refresh_token'] == 'refresh-1' =>
          {'access_token': 'good-token', 'expires_in': 3600, 'refresh_token': 'refresh-2'},
        _ => null,
      };
      req.response.statusCode = body == null ? 400 : 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body ?? {'error': 'invalid_grant'}));
      await req.response.close();
    });

    for (var i = 1; i <= 3; i++) {
      await control('POPINJECT uidl-$i', mail(i));
    }
    store = MailStore.inMemory();
    creds = InMemoryCredentialStore();
    service = MailService(
      store: store,
      credentials: creds,
      secrets: MailSecrets(creds, tokenEndpoint: (_) => 'http://127.0.0.1:${tokens.port}/token'),
    );
  });

  tearDownAll(() async {
    server.kill();
    await tokens.close(force: true);
  });

  test('POP3: Konto anlegen, abholen, nichts doppelt', () async {
    await service.addAccount(pop, 'secret');
    expect(store.folders('pop').map((f) => f.label).toList(), ['Posteingang', 'Entwürfe', 'Gesendet', 'Archiv', 'Papierkorb']);
    final r = await service.sync('pop');
    expect(r.newInboxMessages.length, 3);
    final inbox = store.messages('pop', 'INBOX');
    expect(inbox.map((m) => m.subject).toList()..sort(), ['POP-Anfrage 1', 'POP-Anfrage 2', 'POP-Anfrage 3']);
    expect(store.folder('pop', 'INBOX')!.unreadCount, 3);
    final again = await service.sync('pop');
    expect(again.newInboxMessages, isEmpty);
    expect(store.messages('pop', 'INBOX').length, 3);
    expect((await popState()).onServer.length, 3, reason: 'bleibt standardmäßig am Server');

    final first = inbox.firstWhere((m) => m.subject == 'POP-Anfrage 1');
    final content = await service.content(first.ref);
    expect(content.plainText, contains('Grüße zur Fotobox 1.'));
    expect(content.plainText, contains('.Zeile mit Punkt'));
  });

  test('POP3: Gelesen, Erledigt und Löschen lokal – endgültig gelöscht auch am Server', () async {
    final m = store.messages('pop', 'INBOX').firstWhere((m) => m.subject == 'POP-Anfrage 2');
    await service.setSeen(m.ref, true);
    expect(store.message(m.ref)!.isSeen, isTrue);
    await service.done(m.ref);
    expect(store.messages('pop', 'Archive').single.subject, 'POP-Anfrage 2');

    final m3 = store.messages('pop', 'INBOX').firstWhere((m) => m.subject == 'POP-Anfrage 3');
    await service.delete(m3.ref);
    final inTrash = store.messages('pop', 'Trash').single;
    expect(inTrash.subject, 'POP-Anfrage 3');
    await service.delete(inTrash.ref); // aus dem Papierkorb → endgültig
    expect(store.messages('pop', 'Trash'), isEmpty);
    await service.sync('pop');
    final state = await popState();
    expect(state.deleted, ['uidl-3']);
    expect(state.onServer, ['uidl-1', 'uidl-2']);
    expect(store.messages('pop', 'Archive').single.subject, 'POP-Anfrage 2', reason: 'Archiv bleibt');
  });

  test('POP3: Senden per SMTP, Kopie in „Gesendet“ (lokal)', () async {
    await service.send(const OutgoingMessage(
      accountId: 'pop', to: [Address('kunde@firma.at')], subject: 'Antwort per POP-Konto', body: 'Hallo!'));
    expect(store.messages('pop', 'Sent').single.subject, 'Antwort per POP-Konto');
  });

  test('POP3: „Vom Server löschen“ entfernt nach dem Abholen', () async {
    await service.updateAccount(store.account('pop')!.copyWith(popKeepOnServer: false));
    await control('POPINJECT uidl-9', mail(9));
    final r = await service.sync('pop');
    expect(r.newInboxMessages.map((m) => m.subject).toList(), ['POP-Anfrage 9']);
    expect((await popState()).onServer, isNot(contains('uidl-9')));
  });

  test('OAuth: Anmelde-URL mit PKCE, Code gegen Tokens tauschen', () async {
    final provider = OAuthProvider(
      method: AuthMethod.google,
      authorizationEndpoint: 'https://accounts.example/auth',
      tokenEndpoint: 'http://127.0.0.1:${tokens.port}/token',
      scopes: const ['https://mail.google.com/'],
      extraParams: const {'access_type': 'offline'},
    );
    final flow = OAuthFlow(provider, const OAuthClient(clientId: 'cid', redirectUri: 'io.angaro.mail:/oauth'),
        loginHint: 'daniel@example.at');
    final url = flow.authorizationUrl;
    expect(url.queryParameters['code_challenge_method'], 'S256');
    expect(url.queryParameters['code_challenge']!.length, 43);
    expect(url.queryParameters['login_hint'], 'daniel@example.at');

    var failed = false;
    try {
      await flow.complete(Uri.parse('io.angaro.mail:/oauth?code=abc&state=falsch'));
    } on OAuthException {
      failed = true;
    }
    expect(failed, isTrue, reason: 'falscher state wird abgelehnt');

    final r = await flow.complete(Uri.parse('io.angaro.mail:/oauth?code=abc&state=${flow.state}'));
    expect(r.email, 'daniel@example.at');
    expect(r.token.refreshToken, 'refresh-1');
    expect(tokenRequests.last['code_verifier'], flow.verifier);
  });

  test('OAuth: IMAP + SMTP per XOAUTH2, abgelaufener Token wird erneuert', () async {
    const account = Account(
      id: 'gmail',
      email: 'daniel@example.at',
      displayName: 'Daniel',
      userName: 'daniel@example.at',
      imap: ServerSettings(host: '127.0.0.1', port: imapPort, security: SecurityMode.none),
      smtp: ServerSettings(host: '127.0.0.1', port: smtpPort, security: SecurityMode.none),
      auth: AuthMethod.google,
    );
    final expired = OAuthToken(
      method: AuthMethod.google, clientId: 'cid', refreshToken: 'refresh-1',
      accessToken: 'alt', expiresAt: DateTime.now().subtract(const Duration(minutes: 5)));
    await service.addAccount(account, expired.encode());
    final stored = OAuthToken.tryParse(await creds.readPassword('gmail'))!;
    expect(stored.accessToken, 'good-token');
    expect(stored.refreshToken, 'refresh-2', reason: 'neuer Refresh-Token wird übernommen');
    final r = await service.sync('gmail');
    expect(r.errors, isEmpty);
    await service.send(const OutgoingMessage(
      accountId: 'gmail', to: [Address('kunde@firma.at')], subject: 'Per OAuth gesendet', body: 'Hallo'));

    // Ungültiger Refresh-Token → verständlicher Fehler, Konto wird nicht angelegt
    final bad = OAuthToken(method: AuthMethod.google, clientId: 'cid', refreshToken: 'kaputt');
    var failed = false;
    try {
      await service.addAccount(account.copyWith(id: 'gmail2'), bad.encode());
    } on OAuthException {
      failed = true;
    }
    expect(failed, isTrue);
    expect(await creds.readPassword('gmail2'), isNull);
  });
}
