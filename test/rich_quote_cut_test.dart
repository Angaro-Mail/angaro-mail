import 'package:angaro/ui/rich_body.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HTML endet vor dem Zitat (auch mit Emoji)', () {
    final b = RichBody();
    b.text = 'Ja, da hat’s gepasst 😊\nBitte diese auch verwenden \n\nAm 09.12.2026 um 10:10 schrieb "X" <x@example.at>:\n> Hi danke\n> \n> Von: Y';
    final text = b.text;
    var at = text.length;
    for (final m in MessageComposer.quoteMarkers) {
      final i = text.indexOf(m);
      if (i >= 0 && i < at) at = i;
    }
    b.styleQuote(at);
    final h = b.html(end: at);
    expect(h == null || !h.contains('Hi danke'), isTrue);
  });
}
