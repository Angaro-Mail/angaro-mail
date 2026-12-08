import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('vCard 3.0 und 2.1 lesen (Faltung, quoted-printable, Geburtstag, Foto)', () {
    const vcf = 'BEGIN:VCARD\r\nVERSION:3.0\r\nN:Berger;Anna;;;\r\nFN:Anna Berger\r\nEMAIL;TYPE=INTERNET:Anna@Berger.Example\r\n'
        'TEL;TYPE=CELL:+43 664 1234567\r\nORG:Büro Berger;\r\nBDAY:1985-05-21\r\nPHOTO;ENCODING=b;TYPE=JPEG:/9j/4AAQSkZJRgABAQAAAQABAAD\r\n END\r\nEND:VCARD\r\n'
        'BEGIN:VCARD\r\nVERSION:2.1\r\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:M=C3=BCller;J=C3=BC=\r\nrgen\r\nEMAIL:juergen@example.at\r\nBDAY:--0712\r\nEND:VCARD\r\n'
        'BEGIN:VCARD\r\nVERSION:4.0\r\nFN:Nur Telefon\r\nTEL:0664 999\r\nEND:VCARD\r\n';
    final list = VcfImport.parse(vcf);
    expect(list, hasLength(3));
    expect(list[0].firstName, 'Anna');
    expect(list[0].lastName, 'Berger');
    expect(list[0].emails, ['anna@berger.example']);
    expect(list[0].company, 'Büro Berger');
    expect(list[0].birthday!.year, 1985);
    expect(list[0].photo, startsWith('data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAADEND'));
    expect(list[1].lastName, 'Müller');
    expect(list[1].firstName, 'Jürgen');
    expect(list[1].birthday!.month, 7);
    expect(list[1].birthday!.year, isNull);
    expect(list[2].firstName, 'Nur');
  });

  test('Import gleicht mit vorhandenen Kontakten ab (keine Doppelten)', () {
    final have = [Contact(firstName: 'Anna', lastName: 'Berger', emails: ['anna@berger.example'])];
    final found = VcfImport.parse('BEGIN:VCARD\nN:Berger;Anna\nEMAIL:anna@berger.example\nEMAIL:anna.privat@example.at\nEND:VCARD\n'
        'BEGIN:VCARD\nN:Berger;Anna\nEMAIL:anna@berger.example\nEND:VCARD\n'
        'BEGIN:VCARD\nN:Hofer;Markus\nEMAIL:markus@example.at\nEND:VCARD\n');
    final plan = ContactImport.plan(have, found);
    expect(plan.create.map((c) => c.lastName), ['Hofer']);
    expect(plan.update, hasLength(1));
    expect(plan.update.first.id, have.first.id);
    expect(plan.update.first.emails, containsAll(['anna@berger.example', 'anna.privat@example.at']));
  });

  test('vCard: Bezeichnungen, Adressen, Abteilung, Position, Jahrestag, Gruppen', () {
    const vcf = 'BEGIN:VCARD\r\nVERSION:3.0\r\nN:Berger;Anna;;;\r\nEMAIL;TYPE=WORK:anna@firma.example\r\nEMAIL;TYPE=HOME:anna@privat.example\r\n'
        'TEL;TYPE=CELL:+43 660 1\r\nTEL;TYPE=WORK,FAX:+43 1 2\r\nADR;TYPE=WORK:;;Hauptplatz 1;Klagenfurt;Kärnten;9020;Österreich\r\n'
        'ORG:Fotobox GmbH;Vertrieb\r\nTITLE:Leitung\r\nANNIVERSARY:2010-06-12\r\nCATEGORIES:Team,Favoriten\r\nEND:VCARD\r\n';
    final c = VcfImport.parse(vcf).single;
    expect(c.emailLabels, ['work', 'home']);
    expect(c.phoneLabels, ['mobile', 'fax']);
    expect(c.addresses.single.label, 'work');
    expect(c.addresses.single.city, 'Klagenfurt');
    expect(c.addresses.single.zip, '9020');
    expect(c.department, 'Vertrieb');
    expect(c.position, 'Leitung');
    expect(c.anniversary!.month, 6);
    expect(c.tags, ['Team']);
  });

  test('vCard schreiben und wieder lesen (Visitenkarte)', () {
    final c = Contact(
      firstName: 'Anna', lastName: 'Berger', company: 'Muster; GmbH', position: 'Leitung',
      emails: ['anna@example.at'], emailLabels: ['work'], phones: ['+43 1 234'], phoneLabels: ['mobile'],
      addresses: [const PostalAddress(label: 'work', street: 'Hauptplatz 1', zip: '9020', city: 'Klagenfurt', country: 'Österreich')],
      notes: 'geheim', tags: ['Team'],
    );
    final short = VcfExport.write(c, compact: true);
    expect(short, isNot(contains('geheim')));
    final back = VcfImport.parse(VcfExport.write(c)).single;
    expect(back.lastName, 'Berger');
    expect(back.emails, ['anna@example.at']);
    expect(back.emailLabels, ['work']);
    expect(back.phoneLabels, ['mobile']);
    expect(back.addresses.single.city, 'Klagenfurt');
    expect(back.position, 'Leitung');
    expect(back.tags, ['Team']);
  });
}

