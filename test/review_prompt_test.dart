import 'package:angaro/services/review_prompt.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Bewertung: erst nach 5 Tagen und 5 Mails, dann höchstens alle 120 Tage, max. 3-mal', () async {
    final store = MailStore.inMemory();
    var asked = 0;
    Future<void> ask() async => asked++;
    final start = DateTime(2026, 1, 1);
    ReviewPrompt.markFirstUse(store, now: start);
    for (var i = 0; i < 10; i++) {
      await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 2)), ask: ask);
    }
    expect(asked, 0, reason: 'zu früh');
    await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 6)), ask: ask);
    expect(asked, 1);
    await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 60)), ask: ask);
    expect(asked, 1, reason: 'Abstand 120 Tage');
    await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 130)), ask: ask);
    await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 260)), ask: ask);
    await ReviewPrompt.afterSent(store, now: start.add(const Duration(days: 400)), ask: ask);
    expect(asked, 3, reason: 'höchstens 3-mal');
  });
}
