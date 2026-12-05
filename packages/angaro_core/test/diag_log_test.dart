import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('DiagLog entfernt Adressen und Geheimnisse, begrenzt die Länge', () {
    DiagLog.clear();
    DiagLog.add('LOGIN failed for kunde@example.at password=geheim123 token: abc');
    DiagLog.add('LOGIN failed for kunde@example.at password=geheim123 token: abc');
    DiagLog.add('imaps://user:pw@imap.example.at');
    final r = DiagLog.recent();
    expect(r.length, 2);
    expect(r.join('\n'), isNot(contains('kunde@example.at')));
    expect(r.join('\n'), isNot(contains('geheim123')));
    expect(r.join('\n'), isNot(contains('user:pw')));
    expect(r.last, contains('<email>'));
    for (var i = 0; i < 100; i++) {
      DiagLog.add('Fehler $i');
    }
    expect(DiagLog.recent().length, 60);
    expect(DiagLog.recent().first, endsWith('Fehler 99'));
  });
}
