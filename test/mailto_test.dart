import 'package:angaro/services/mailto_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mailto: Empfänger, Kopie, Betreff und Text', () {
    final r = MailtoRequest.parse('mailto:info@diefotobox.at,max%40example.com?cc=a@b.at&bcc=c@d.at&subject=Hallo%20Welt&body=Zeile%201%0D%0AZeile+2')!;
    expect([for (final a in r.to) a.email], ['info@diefotobox.at', 'max@example.com']);
    expect(r.cc.single.email, 'a@b.at');
    expect(r.bcc.single.email, 'c@d.at');
    expect(r.subject, 'Hallo Welt');
    expect(r.body, 'Zeile 1\nZeile+2', reason: 'RFC 6068: + bleibt +');
  });

  test('mailto: leer, groß geschrieben, Android-Extras', () {
    expect(MailtoRequest.parse('https://angaro.io'), isNull);
    expect(MailtoRequest.parse('MAILTO:')!.to, isEmpty);
    final r = MailtoRequest.fromChannel({'url': 'mailto:x@y.at', 'subject': 'Rechnung', 'body': 'Hi', 'to': ['z@y.at']})!;
    expect([for (final a in r.to) a.email], ['x@y.at', 'z@y.at']);
    expect(r.subject, 'Rechnung');
    expect(r.body, 'Hi');
    expect(MailtoRequest.parse('mailto:?to=a@b.at&to=c@d.at&subject=%ZZ')!.subject, '%ZZ', reason: 'kaputte Kodierung bleibt lesbar');
  });
}
