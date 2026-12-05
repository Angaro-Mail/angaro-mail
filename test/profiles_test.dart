import 'dart:io';

import 'package:angaro/services/profiles.dart';
import 'package:angaro/ui/device_switch.dart' show maskEmail;
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

Account _acc(String id, String email) => Account(id: id, email: email, displayName: email, userName: email,
    imap: const ServerSettings(host: 'h', port: 993), smtp: const ServerSettings(host: 'h', port: 465));

void main() {
  late Directory dir;
  late InMemoryCredentialStore creds;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('profiles');
    creds = InMemoryCredentialStore();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Profiles open() => Profiles.at(dir, credentials: () => creds);

  void addAccount(Profiles p, String profile, String id, String email) {
    final s = MailStore.open(p.dbPath(profile));
    s.saveAccount(_acc(id, email));
    s.close();
  }

  List<String> accountsOf(Profiles p, String profile) {
    if (!p.exists(profile)) return [];
    final s = MailStore.open(p.dbPath(profile));
    try {
      return [for (final a in s.accounts()) a.email];
    } finally {
      s.close();
    }
  }

  test('Bestehende Installation, angemeldet: bisherige Daten werden das Profil dieses Kontos', () {
    final p = open();
    addAccount(p, Profiles.local, 'a1', 'daniel@angaro.io');
    p.migrate(signedInUser: 'user-a', signedInEmail: 'daniel@angaro.io');
    expect(p.active, 'user-a');
    expect(accountsOf(p, 'user-a'), ['daniel@angaro.io']);
    expect(accountsOf(p, Profiles.local), isEmpty);
    expect(open().migrated, isTrue);
  });

  test('Bestehende Installation ohne Anmeldung: bleibt das lokale Profil', () {
    final p = open();
    addAccount(p, Profiles.local, 'l1', 'privat@gmx.at');
    p.migrate(signedInUser: null, signedInEmail: null);
    expect(p.active, Profiles.local);
    expect(accountsOf(p, Profiles.local), ['privat@gmx.at']);
  });

  test('Konten A und B auf einem Gerät sind getrennt; Abmelden löscht nichts', () {
    final p = open()..migrate(signedInUser: null, signedInEmail: null);
    addAccount(p, 'user-a', 'a1', 'daniel@angaro.io');
    p.setActive('user-a', email: 'daniel@angaro.io');
    p.setActive(Profiles.local); // abgemeldet
    addAccount(p, 'user-b', 'b1', 'review@angaro.io');
    p.setActive('user-b', email: 'review@angaro.io');
    expect(accountsOf(p, 'user-b'), ['review@angaro.io']);
    expect(accountsOf(p, 'user-a'), ['daniel@angaro.io']); // A unverändert, aber nicht in B
    expect(p.emails, {'user-a': 'daniel@angaro.io', 'user-b': 'review@angaro.io'});
  });

  test('Gerät ohne Konto: lokale Daten übernehmen (Registrieren/„Übernehmen“)', () {
    final p = open()..migrate(signedInUser: null, signedInEmail: null);
    addAccount(p, Profiles.local, 'l1', 'privat@gmx.at');
    expect(p.localHasData(), isTrue);
    p.adoptLocal('user-c');
    expect(accountsOf(p, 'user-c'), ['privat@gmx.at']);
    expect(p.localHasData(), isFalse);
  });

  test('Profil entfernen löscht Datei und Mail-Passwörter; „Alle Daten löschen“ alles', () async {
    final p = open()..migrate(signedInUser: null, signedInEmail: null);
    addAccount(p, 'user-a', 'a1', 'daniel@angaro.io');
    await creds.writePassword('a1', 'geheim-a');
    addAccount(p, 'user-b', 'b1', 'review@angaro.io');
    await creds.writePassword('b1', 'geheim-b');
    addAccount(p, Profiles.local, 'l1', 'privat@gmx.at');
    await creds.writePassword('l1', 'geheim-l');
    p.setActive('user-a', email: 'daniel@angaro.io');

    await p.wipe('user-a');
    expect(p.exists('user-a'), isFalse);
    expect(await creds.readPassword('a1'), isNull);
    expect(await creds.readPassword('b1'), 'geheim-b');
    expect(p.active, Profiles.local);

    await p.wipeAll();
    expect(p.exists('user-b'), isFalse);
    expect(p.exists(Profiles.local), isFalse);
    expect(await creds.readPassword('b1'), isNull);
    expect(await creds.readPassword('l1'), isNull);
    expect(p.emails, isEmpty);
  });

  test('Lokales Profil zeigt nie Konten eines Angaro-Kontos (Altbestand) – und löscht keine geteilten Passwörter', () async {
    final p = open();
    // Altbestand: lokal liegen Daniels Konten mit denselben IDs wie im Profil von A
    addAccount(p, 'user-a', 'a1', 'daniel@angaro.io');
    addAccount(p, Profiles.local, 'a1', 'daniel@angaro.io');
    await creds.writePassword('a1', 'geheim');
    expect(p.sanitizeLocal(), isTrue);
    expect(accountsOf(p, Profiles.local), isEmpty);
    expect(accountsOf(p, 'user-a'), ['daniel@angaro.io']);
    // Archiv wegräumen: Passwort bleibt, weil A dieselbe Konto-ID nutzt
    final archiv = dir.listSync().map((f) => f.uri.pathSegments.last).firstWhere((n) => n.startsWith('angaro-archiv-') && n.endsWith('.db'));
    await p.wipe(archiv.substring('angaro-'.length, archiv.length - 3));
    expect(await creds.readPassword('a1'), 'geheim');
    // Altbestand mit anderer ID, aber Adresse aus Profil A (vom anderen Gerät abgeglichen) → weg
    addAccount(p, Profiles.local, 'alt9', 'daniel@angaro.io');
    expect(p.sanitizeLocal(), isTrue);
    expect(accountsOf(p, Profiles.local), isEmpty);
    // ohne Anmeldung selbst angelegt (markiert) bleibt – auch mit gleicher Adresse
    addAccount(p, Profiles.local, 'neu1', 'daniel@angaro.io');
    final m = MailStore.open(p.dbPath(Profiles.local))..kvSet('profile.localOwn', 'neu1');
    m.close();
    expect(p.sanitizeLocal(), isFalse);
    expect(accountsOf(p, Profiles.local), ['daniel@angaro.io']);
    // gehört laut Besitzer-Eintrag einem Konto ohne eigenes Profil → wird dessen Profil
    final s = MailStore.open(p.dbPath(Profiles.local))..kvSet('cloud.owner', 'user-b');
    s.close();
    expect(p.sanitizeLocal(), isTrue);
    expect(accountsOf(p, 'user-b'), ['daniel@angaro.io']);
    expect(p.exists(Profiles.local), isFalse);
  });

  test('Ein Angaro-Konto pro Gerät: andere Profile finden, Gerätedaten melden', () {
    final p = open();
    addAccount(p, 'user-a', 'a1', 'daniel@angaro.io');
    p.setActive('user-a', email: 'daniel@angaro.io');
    p.setActive(Profiles.local);
    addAccount(p, Profiles.local, 'l1', 'x@y.at');
    expect(p.accountProfiles(), ['user-a']);
    expect(p.accountProfiles(except: 'user-a'), isEmpty);
    expect(p.accountProfiles(except: 'user-b'), ['user-a']);
    expect(p.offlineOnly('user-a'), isEmpty);
  });

  test('Adresse verdeckt', () {
    expect(maskEmail('erika.muster@gmail.com'), 'e****@****l.com');
    expect(maskEmail('daniel@angaro.io'), 'd****@****o.io');
    expect(maskEmail('kaputt'), '****');
  });
}
