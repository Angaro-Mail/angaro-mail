// Zitat als eigene Karte beim Antworten – wie web/test/quote.test.ts
import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Antwort: Kopfzeile klein, Text in der Karte ohne Zitatzeichen, ältere Ebene eingerückt, clear:both', () {
    final h = MessageComposer.quoteCardHtml('Am 26.11.2026 schrieb Seb <seb@x.example>:\n> Hi Daniel,\n> > older');
    expect(h, startsWith('<div class="angaro-quote" style="clear:both;'));
    expect(h, contains('schrieb Seb &lt;seb@x.example&gt;:</div>'));
    expect(h, matches(RegExp(r'<div>Hi Daniel,<blockquote style="[^"]+">older</blockquote></div>')));
    expect(h, isNot(contains('&gt; Hi')));
  });

  test('Weiterleiten: Kopfblock bis zur Leerzeile, danach der Text', () {
    final h = MessageComposer.quoteCardHtml('---------- Weitergeleitete Nachricht ----------\nVon: A <a@b.c>\n\nText hier');
    expect(h, contains('Weitergeleitete Nachricht ----------<br>Von: A &lt;a@b.c&gt;</div><div>Text hier</div>'));
  });
}
