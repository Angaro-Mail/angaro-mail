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
}
