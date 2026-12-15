import 'package:angaro_core/src/mime_utils.dart';
import 'package:test/test.dart';

void main() {
  test('htmlToText entschlüsselt benannte Zeichen einmal', () {
    expect(MimeUtils.htmlToText('<p>f&uuml;r Sie&thinsp;</p><p>&euro; 5 &ndash; &#x2713; &amp;uuml; &foo;</p>'),
        'für Sie \n€ 5 – ✓ &uuml; &foo;');
  });
}
