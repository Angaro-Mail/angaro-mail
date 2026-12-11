// „Mails geprüft“: gesammelt im Speicher, gespeichert in einem Rutsch (nichts Teures beim Scrollen)
import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  setUp(ProtectStats.resetChecked);

  test('zählt jede Mail einmal und speichert erst beim Flush', () {
    final store = MailStore.inMemory();
    final p = ProtectStats(store);
    p.countChecked('a/INBOX/1');
    p.countChecked('a/INBOX/1');
    p.countChecked('a/INBOX/2');
    expect(store.kvGet('protect.stats'), isNull);
    ProtectStats.flushChecked();
    final days = (jsonDecode(store.kvGet('protect.stats')!) as Map)['days'] as Map;
    expect((days.values.single as Map)['checked'], 2);
    // nach einem Neustart (Speicher geleert) bleibt dieselbe Mail gezählt
    ProtectStats.resetChecked();
    ProtectStats(store).countChecked('a/INBOX/2');
    ProtectStats.flushChecked();
    final again = (jsonDecode(store.kvGet('protect.stats')!) as Map)['days'] as Map;
    expect((again.values.single as Map)['checked'], 2);
  });
}
