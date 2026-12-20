import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const book = 'https://dav.example.at/book/';
Contact base(String id, {String first = 'Anna', List<String> emails = const ['anna@example.at']}) =>
    Contact(id: id, firstName: first, lastName: 'Berger', emails: emails, modifiedAt: DateTime.fromMillisecondsSinceEpoch(1000));
RemoteCard card(Contact c, [String etag = 'e1']) => RemoteCard('$book${c.id}.vcf', etag, ContactSync.cardOf(c));
Contact linked(Contact c, [String etag = 'e1']) => ContactSync.withDav(c, ContactSync.dav(book, '$book${c.id}.vcf', etag, ContactSync.hashOf(c)));

void main() {
  test('Prüfsumme Fassung 2 = gemeinsame Fälle mit dem Webmailer', () {
    final f = File('test/vectors/contact-hash-vectors.json');
    final vectors = (jsonDecode(f.readAsStringSync()) as List).cast<Map<String, Object?>>();
    for (final v in vectors) {
      final j = (v['contact'] as Map).cast<String, Object?>();
      expect(ContactSync.hashOf(Contact.fromJson(j['id'] as String, j)), v['hash'], reason: '${j['id']}');
    }
  });

  test('neue Karte wird Kontakt, neuer Kontakt wird hochgeladen', () {
    final p = ContactSync.plan([base('a')], [card(base('b', first: 'Ben', emails: ['ben@example.at']))], book, () => 'x');
    expect(p.put.single.href, isNull);
    expect(p.save.single.firstName, 'Ben');
    expect(p.save.single.id, 'b');
    expect(p.save.single.dav!['hash'], startsWith('2:'));
  });

  test('nur dort geändert → übernehmen; hier geändert → hochladen', () {
    final a = linked(base('a'));
    final remote = card(base('a', first: 'Anni'), 'e2');
    var p = ContactSync.plan([a], [remote], book, () => 'x');
    expect(p.save.single.firstName, 'Anni');
    expect(p.put, isEmpty);
    final edited = ContactSync.withDav(base('a', first: 'Hanna'), a.dav);
    p = ContactSync.plan([edited], [remote], book, () => 'x');
    expect(p.put.single.contact.firstName, 'Hanna');
    expect(p.put.single.etag, 'e2');
  });

  test('Löschen in beide Richtungen', () {
    final a = linked(base('a'));
    var p = ContactSync.plan([a], [], book, () => 'x');
    expect(p.trash.single.id, 'a');
    final del = ContactSync.withDav(base('a').copyWith(deletedAt: DateTime.now()), a.dav);
    p = ContactSync.plan([del], [card(base('a'))], book, () => 'x');
    expect(p.remove.single.href, '${book}a.vcf');
  });

  test('alte Prüfsumme: unverändert seit dem letzten Abgleich → umstellen, danach bearbeitet → hochladen', () {
    final old = ContactSync.withDav(base('a'), ContactSync.dav(book, '${book}a.vcf', 'e1', 'abc123'));
    var p = ContactSync.plan([old], [card(base('a'))], book, () => 'x', lastSync: 5000);
    expect(p.put, isEmpty);
    expect(p.upgrade.single.dav!['hash'], startsWith('2:'));
    p = ContactSync.plan([old], [card(base('a'))], book, () => 'x', lastSync: 500);
    expect(p.put.single.contact.id, 'a');
  });

  test('nur Name + Geburtstag bleibt bei Angaro', () {
    final c = Contact(id: 'g', firstName: 'Oma', birthday: const Birthday(1, 2));
    expect(ContactSync.plan([c], [], book, () => 'x').put, isEmpty);
  });

  test('mergeCard behält unbekannte Felder (gleich wie im Webmailer)', () {
    const apple = 'BEGIN:VCARD\r\nVERSION:3.0\r\nUID:apple-1\r\nN:Berger;Anna;;;\r\nFN:Anna Berger\r\nEMAIL;type=INTERNET:anna@example.at\r\n'
        'item1.X-ABDATE;type=pref:2010-06-12\r\nitem1.X-ABLabel:_\$!<Anniversary>!\$_\r\nitem2.X-ABDATE:2015-03-01\r\nitem2.X-ABLabel:Kennengelernt\r\n'
        'NICKNAME:Anni\r\nitem3.URL:https://example.at\r\nitem3.X-ABLabel:_\$!<HomePage>!\$_\r\nPHOTO;ENCODING=b;TYPE=JPEG:AAAA\r\nEND:VCARD';
    final c = ContactSync.contactFrom(const RemoteCard('${book}apple-1.vcf', 'e1', apple), book, id: 'apple-1')!;
    expect([c.anniversary!.day, c.anniversary!.month, c.anniversary!.year], [12, 6, 2010]);
    final merged = ContactSync.mergeCard(ContactSync.cardOf(c), apple);
    expect(merged, contains('NICKNAME:Anni'));
    expect(merged, contains('PHOTO;ENCODING=b;TYPE=JPEG:AAAA'));
    expect(merged, matches(RegExp(r'keep\d\.URL:https://example\.at')));
    expect(merged, matches(RegExp(r'keep\d\.X-ABLabel:Kennengelernt')));
    expect('EMAIL'.allMatches(merged).length, 1);
    expect(merged.trimRight(), endsWith('END:VCARD'));
  });

  test('uidOf', () {
    expect(ContactSync.uidOf('BEGIN:VCARD\r\nUID:urn:uuid:abc-1\r\nEND:VCARD'), 'abc-1');
  });
}
