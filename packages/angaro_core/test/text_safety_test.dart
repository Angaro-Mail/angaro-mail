import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('cutText zerteilt kein Emoji', () {
    const s = 'Hallo 📷 Welt';
    // „📷“ besteht aus zwei UTF-16-Einheiten (Index 6 und 7)
    expect(cutText(s, 7), 'Hallo ');
    expect(cutText(s, 8), 'Hallo 📷');
    expect(cutText('kurz', 10), 'kurz');
  });

  test('wellFormed entfernt einzelne Ersatzzeichen', () {
    final broken = 'Fotos ${String.fromCharCode(0xD83D)}';
    expect(wellFormed(broken), 'Fotos ');
    expect(wellFormed('${String.fromCharCode(0xDCF7)}x'), 'x');
    expect(wellFormed('ok 📷'), 'ok 📷');
  });
}
