import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Bezeichnungen überstehen vCard hin und zurück (Apple X-ABLabel, gleich wie Web)', () {
    final c = Contact(
      firstName: 'Anna',
      lastName: 'Muster',
      emails: ['a@example.at', 'b@example.at', 'c@example.at'],
      emailLabels: ['school', 'icloud', 'Verein'],
      phones: ['+43 1', '+43 2', '+43 3', '+43 4'],
      phoneLabels: ['iphone', 'watch', 'main', 'other'],
      addresses: [const PostalAddress(label: 'school', street: 'Weg 1', city: 'Villach', zip: '9500')],
    );
    final vcf = VcfExport.write(c);
    expect(vcf, contains(r'X-ABLabel:_$!<School>!$_'));
    expect(vcf, contains('TEL;TYPE=IPHONE:'));
    final back = VcfImport.parse(vcf).single;
    expect(back.emailLabels, ['school', 'icloud', 'Verein']);
    expect(back.phoneLabels, ['iphone', 'watch', 'main', 'other']);
    expect(back.addresses.single.label, 'school');
  });

  test('Jahrestag in Apple-Schreibweise (X-ABDATE + Anniversary), hin und zurück', () {
    const apple = 'BEGIN:VCARD\r\nVERSION:3.0\r\nN:Berger;Anna;;;\r\nitem1.X-ABDATE;type=pref:2010-06-12\r\n'
        'item1.X-ABLabel:_\$!<Anniversary>!\$_\r\nitem2.X-ABDATE:2015-03-01\r\nitem2.X-ABLabel:Kennengelernt\r\nEND:VCARD';
    final a = VcfImport.parse(apple).single.anniversary!;
    expect([a.day, a.month, a.year], [12, 6, 2010]);
    final c = Contact(firstName: 'Anna', lastName: 'Berger', anniversary: const Birthday(1, 5));
    final vcf = VcfExport.write(c);
    expect(vcf, contains('X-ABDATE;X-APPLE-OMIT-YEAR=1604;type=pref:1604-05-01'));
    final back = VcfImport.parse(vcf).single.anniversary!;
    expect([back.day, back.month, back.year], [1, 5, null]);
  });
}
