import 'dart:io';
import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  group('Geburtstage', () {
    test('Import aus dem Adressbuch: neu als Geburtstag, vorhandene überspringen oder ergänzen', () {
      final anna = Contact(firstName: 'Anna', lastName: 'Berger', emails: ['anna@x.at']);
      final max = Contact(firstName: 'Max', lastName: 'Muster', birthday: const Birthday(1, 2));
      final r = BirthdayImport.plan([anna, max], const [
        ImportedBirthday(firstName: 'Oma', lastName: 'Rosa', birthday: Birthday(3, 5, 1940)),
        ImportedBirthday(firstName: 'oma ', lastName: 'rosa', birthday: Birthday(3, 5, 1940)), // doppelt
        ImportedBirthday(firstName: 'A.', lastName: 'Berger', emails: ['ANNA@x.at'], birthday: Birthday(7, 8)),
        ImportedBirthday(firstName: 'Max', lastName: 'Muster', birthday: Birthday(1, 2)),
        ImportedBirthday(firstName: '', lastName: '', birthday: Birthday(1, 1)),
      ]);
      expect(r.create.map((c) => c.displayName), ['Oma Rosa']);
      expect(r.create.single.isBirthdayOnly, isTrue);
      expect(r.create.single.birthday!.year, 1940);
      expect(r.update.single.id, anna.id);
      expect(r.update.single.birthday!.day, 7);
      expect(r.update.single.isBirthdayOnly, isFalse);
      expect(r.existing.single.displayName, 'Max Muster');
      expect(r.count, 2);
    });

    test('Versionsvergleich für Update-Hinweis', () {
      expect(CloudService.isNewer('0.3.1', '0.3.0'), isTrue);
      expect(CloudService.isNewer('0.10.0', '0.9.9'), isTrue);
      expect(CloudService.isNewer('0.3.0', '0.3.0'), isFalse);
      expect(CloudService.isNewer('0.2.9', '0.3.0'), isFalse);
    });

    test('Versionen der Apps stimmen mit versions.json überein (tools/bump_version.py)', () {
      final v = jsonDecode(File('../../versions.json').readAsStringSync()) as Map<String, Object?>;
      for (final p in ['ios', 'macos', 'android', 'windows']) {
        final e = v[p]! as Map<String, Object?>;
        expect(angaroAppVersions[p], (e['version'], e['build']), reason: p);
      }
    });

    test('nächstes Vorkommen, Alter, Schaltjahr', () {
      const b = Birthday(12, 6, 1990);
      expect(b.nextOccurrence(DateTime(2026, 10, 30)), DateTime(2027, 6, 12));
      expect(b.nextOccurrence(DateTime(2026, 6, 12, 23)), DateTime(2026, 6, 12), reason: 'heute zählt');
      expect(b.ageOn(DateTime(2027, 6, 12)), 37);
      const leap = Birthday(29, 2);
      expect(leap.nextOccurrence(DateTime(2027, 1, 1)), DateTime(2027, 2, 28));
      expect(leap.nextOccurrence(DateTime(2028, 1, 1)), DateTime(2028, 2, 29));
      expect(leap.ageOn(DateTime(2028)), isNull);
    });

    test('bevorstehende Geburtstage sortiert, heute zuerst', () {
      final now = DateTime(2026, 10, 30, 9);
      final list = Birthdays.upcoming([
        Contact(firstName: 'Anna', birthday: const Birthday(30, 10, 1996)),
        Contact(firstName: 'Max', birthday: const Birthday(5, 11)),
        Contact(firstName: 'Zoe', birthday: const Birthday(1, 3)),
        Contact(firstName: 'Ohne'),
      ], now: now);
      expect(list.map((b) => b.contact.firstName).toList(), ['Anna', 'Max']);
      expect(list.first.isToday, isTrue);
      expect(list.first.age, 30);
      expect(list[1].daysAway, 6);
    });
  });

  group('Adressbuch', () {
    test('Kontakte speichern, Mail-Adresse → Personen, Vorschläge', () {
      final store = MailStore.inMemory()
        ..saveAccount(const Account(
            id: 'a', email: 'me@x.at', displayName: 'Me', userName: 'me@x.at',
            imap: ServerSettings(host: 'h', port: 993), smtp: ServerSettings(host: 'h', port: 465)))
        ..replaceFolders('a', const [
          Folder(accountId: 'a', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
        ]);
      final data = UserData(store);
      store.upsertMessages([
        MessageSummary(
          accountId: 'a', folderPath: 'INBOX', uid: 1, subject: 'Hi', from: const Address('oma@web.at'),
          to: const [], date: DateTime(2026), signal: MailSignal.automated),
      ]);
      expect(store.message(const MessageRef('a', 'INBOX', 1))!.category, MailCategory.updates);

      final c = Contact(firstName: 'Rosa', lastName: 'Painter', emails: ['Oma@Web.at'],
          birthday: const Birthday(3, 3, 1950));
      data.saveContact(c);
      expect(store.message(const MessageRef('a', 'INBOX', 1))!.category, MailCategory.people,
          reason: 'Adressbuch → Personen');
      expect(data.contactForEmail('oma@web.at')!.displayName, 'Rosa Painter');
      expect(store.suggestAddresses('rosa').single.email, 'Oma@Web.at');
      // Konto (für Webmailer/andere Geräte) und Kontakt warten auf den Abgleich
      expect((store.pendingSync().map((p) => p.collection).toList()..sort()), ['contacts', 'mail_accounts']);

      data.deleteContact(c.id);
      expect(data.contacts(), isEmpty);
      expect(store.message(const MessageRef('a', 'INBOX', 1))!.category, MailCategory.updates);
    });

    test('Kontakt-JSON hin und zurück', () {
      final c = Contact(firstName: 'A', phones: ['+43 660 1'], birthday: const Birthday(1, 1), favorite: true);
      final back = Contact.fromJson(c.id, jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>);
      expect(back.phones, ['+43 660 1']);
      expect(back.birthday.toString(), '1.1.');
      expect(back.favorite, isTrue);
    });

    test('Kontaktbild übersteht JSON, kaputte Bilder werden verworfen', () {
      const png = 'data:image/png;base64,iVBORw0KGgo=';
      final c = Contact(firstName: 'Anna', emails: ['anna@x.at'], photo: png);
      final back = Contact.fromJson(c.id, jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>);
      expect(back.photo, png);
      expect(Contact.photoBytes(back.photo)!.length, 8);
      expect(back.copyWith(notes: 'x').photo, png);
      expect(back.copyWith(clearPhoto: true).photo, isNull);
      expect(Contact.fromJson('1', {'photo': 'javascript:alert(1)'}).photo, isNull);
      expect(Contact.photoBytes('data:image/png;base64,###'), isNull);
    });
  });

  group('Erweiterungen & Verschlüsselung', () {
    test('Freischaltungen aus /me', () {
      final e = Entitlements.fromMe({
        'extensions': ['ai', 'themes', 'unbekannt'],
        'pro': true,
        'purchases': [{'product': 'pro', 'expiresAt': 1900000000000}],
      });
      expect(e.has(Extension.ai), isTrue);
      expect(e.has(Extension.templates), isFalse);
      expect(e.accountLimit, isNull); // Konten sind immer unbegrenzt
      expect(e.proExpiresAt!.year, 2030);
      expect(Entitlements.free.unlocked, isEmpty);
      // Admin-Freischaltung ohne Ablauf + App-Store-Abo: unbefristet
      final both = Entitlements.fromMe({
        'pro': true,
        'purchases': [
          {'product': 'pro', 'source': 'revenuecat', 'expiresAt': 1900000000000},
          {'product': 'pro', 'source': 'manual', 'expiresAt': null},
        ],
      });
      expect(both.proExpiresAt, isNull);
    });

    test('geplante Mail mit Anhang übersteht JSON', () {
      final m = ScheduledMail(
        accountEmail: 'me@x.at',
        sendAt: DateTime(2026, 11, 2, 8),
        message: const OutgoingMessage(
          accountId: 'lokal', to: [Address('k@x.at', 'Kunde')], subject: 'Angebot', body: 'Hallo',
          requestReadReceipt: true,
          attachments: [OutgoingAttachment(fileName: 'a.pdf', bytes: [1, 2, 3])]),
      );
      final back = ScheduledMail.fromJson(m.id, jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>);
      final msg = back.message.withAccount('anderes-geraet');
      expect(msg.accountId, 'anderes-geraet');
      expect(msg.to.single.name, 'Kunde');
      expect(msg.attachments.single.bytes, [1, 2, 3]);
      expect(msg.requestReadReceipt, isTrue);
    });

    test('falscher Schlüssel wird erkannt, Wiederherstellungscode tolerant', () {
      final k1 = AngaroCrypto.randomBytes(32);
      final k2 = AngaroCrypto.randomBytes(32);
      final c = AngaroCrypto.encryptJson(k1, {'x': 1});
      expect(AngaroCrypto.decryptJson(k1, c), {'x': 1});
      var failed = false;
      try {
        AngaroCrypto.decrypt(k2, c);
      } on CryptoException {
        failed = true;
      }
      expect(failed, isTrue);
      final code = AngaroCrypto.newRecoveryCode();
      expect(AngaroCrypto.recoveryKey(code.toLowerCase().replaceAll('-', ' ')), AngaroCrypto.recoveryKey(code));
    });
  });
}
