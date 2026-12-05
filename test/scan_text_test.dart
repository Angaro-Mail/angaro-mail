import 'package:angaro/services/scan_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Adressen aus erkanntem Text, auch mit Leerzeichen um @ und Punkt', () {
    expect(ScanText.emailsIn('Max Muster\nkunde @ example.at\nTel. 0664 123'), ['kunde@example.at']);
    expect(ScanText.emailsIn('Office: Office@Firma.Example .com, info@firma.example.com.'), ['office@firma.example.com', 'info@firma.example.com']);
    expect(ScanText.emailsIn('keine Adresse hier'), isEmpty);
  });
}
