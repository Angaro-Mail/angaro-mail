import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Absender-Hash wie im Push-Dienst und Webmailer', () {
    expect(quietHash(' Still@Ruhe.example '), 'c4766ed330051fff9474eacc71efa7e8');
  });
}
