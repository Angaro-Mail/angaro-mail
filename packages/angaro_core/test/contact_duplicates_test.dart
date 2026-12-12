import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

Contact _c(String id, {String f = '', String l = '', List<String> e = const [], List<String> p = const [], String notes = ''}) =>
    Contact(id: id, firstName: f, lastName: l, emails: e, phones: p, notes: notes);

void main() {
  test('gleiche E-Mail, Nummer oder Name → eine Gruppe', () {
    final all = [
      _c('1', f: 'Anna', l: 'Berger', e: ['anna@x.at']),
      _c('2', e: ['ANNA@x.at'], p: ['+43 664 1234567']),
      _c('3', f: 'Max', p: ['0664/1234567']),
      _c('4', f: 'Eva', l: 'Kern'),
      _c('5', f: 'eva ', l: 'kern', notes: 'Kollegin'),
      _c('6', f: 'Tom', e: ['tom@y.at']),
    ];
    final g = ContactDuplicates.find(all);
    expect(g.map((x) => x.map((c) => c.id).toList()).toList(), [
      ['1', '2', '3'],
      ['4', '5'],
    ]);
  });

  test('Zusammenführen behält alle Angaben', () {
    final m = ContactDuplicates.merge([
      _c('1', f: 'Anna', l: 'Berger', e: ['anna@x.at']),
      _c('2', e: ['ANNA@x.at', 'a.b@firma.at'], p: ['+43 664 1234567'], notes: 'Notiz'),
    ]);
    expect(m.id, '1');
    expect(m.displayName, 'Anna Berger');
    expect(m.emails, ['anna@x.at', 'a.b@firma.at']);
    expect(m.phones, ['+43 664 1234567']);
    expect(m.notes, 'Notiz');
  });

  test('Adressbuch-Import: nur mit E-Mail oder Geburtstag, vorhandene ergänzen', () {
    final anna = _c('a', f: 'Anna', l: 'Berger', e: ['anna@x.at']);
    final oma = Contact(id: 'o', firstName: 'Oma', lastName: 'Rosa', birthday: Birthday(3, 5, 1940), birthdayOnly: true);
    final r = ContactImport.plan([anna, oma], [
      ImportedContact(firstName: 'Anna', lastName: 'Berger', emails: ['ANNA@x.at'], phones: ['0664 1'], birthday: Birthday(7, 8)),
      ImportedContact(firstName: 'Oma', lastName: 'Rosa', birthday: Birthday(3, 5, 1940)),
      ImportedContact(firstName: 'Nur', lastName: 'Telefon', phones: ['0664 2']),
      ImportedContact(firstName: 'Tom', lastName: 'Kern', emails: ['tom@y.at']),
      ImportedContact(firstName: 'tom', lastName: 'kern', birthday: Birthday(1, 2)),
      ImportedContact(firstName: 'Lisa', lastName: 'Gruber', birthday: Birthday(9, 9)),
    ]);
    expect(r.existing, 1); // Oma ist schon vollständig da
    expect(r.update.single.id, 'a');
    expect(r.update.single.birthday!.month, 8);
    expect(r.update.single.phones, ['0664 1']);
    expect(r.create.map((c) => c.displayName), ['Tom Kern', 'Lisa Gruber']);
    final tom = r.create.first, lisa = r.create.last;
    expect(tom.emails, ['tom@y.at']);
    expect(tom.birthday!.month, 2); // beide Adressbuch-Einträge zusammengefasst
    expect(tom.isBirthdayOnly, false); // → Kontakte und Geburtstage
    expect(lisa.isBirthdayOnly, true); // → nur Geburtstage
  });

  test('Import: entferntes Bild allein bietet den Kontakt nicht wieder an', () {
    final anna = _c('a', f: 'Anna', l: 'Berger', e: ['anna@x.at']);
    final r = ContactImport.plan([anna], [
      const ImportedContact(firstName: 'Anna', lastName: 'Berger', emails: ['anna@x.at'], photo: 'data:image/png;base64,AA'),
    ]);
    expect(r.update, isEmpty);
    expect(r.existing, 1);
  });

  test('Import: alle Telefonnummern, Adressen und Jahrestag kommen an – auch aus Einträgen ohne E-Mail', () {
    final anna = Contact(id: 'a', firstName: 'Anna', lastName: 'Berger', emails: ['anna@x.at'], phones: ['+43 664 1234567'], phoneLabels: ['mobile']);
    final r = ContactImport.plan([anna], [
      const ImportedContact(firstName: 'Anna', lastName: 'Berger', emails: ['anna@x.at'], phones: ['0664 1234567', '01 2345678'], phoneLabels: ['mobile', 'work'],
          addresses: [PostalAddress(label: 'home', street: 'Hauptplatz 1', zip: '9500', city: 'Villach')]),
      ImportedContact(firstName: 'anna', lastName: 'berger', phones: ['04242 999888'], anniversary: Birthday(5, 6, 2010)),
      const ImportedContact(firstName: 'Nur', lastName: 'Telefon', phones: ['0664 2']),
    ]);
    expect(r.create, isEmpty, reason: 'nur Telefonnummer ohne passenden Kontakt → nicht neu anlegen');
    final a = r.update.single;
    expect(a.phones.length, 3, reason: '0664 1234567 = +43 664 1234567');
    expect(a.phones, containsAll(['01 2345678', '04242 999888']));
    expect(a.phoneLabels[a.phones.indexOf('01 2345678')], 'work');
    expect(a.addresses.single.city, 'Villach');
    expect(a.anniversary!.year, 2010);
  });
}
