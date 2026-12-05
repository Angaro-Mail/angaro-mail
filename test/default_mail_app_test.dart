import 'package:angaro/services/default_mail_app.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Standard-Mail-App: erst einen Tag nach dem ersten Start, „Später“ = 30 Tage, „Nie“ = nie', () {
    final store = MailStore.inMemory();
    final t = DateTime(2026, 1, 1);
    expect(DefaultMailApp.due(store, now: t), isFalse, reason: 'erster Start merkt nur den Termin');
    expect(DefaultMailApp.due(store, now: t.add(const Duration(hours: 12))), isFalse);
    expect(DefaultMailApp.due(store, now: t.add(const Duration(days: 2))), isTrue);
    DefaultMailApp.later(store, now: t.add(const Duration(days: 2)));
    expect(DefaultMailApp.due(store, now: t.add(const Duration(days: 20))), isFalse);
    expect(DefaultMailApp.due(store, now: t.add(const Duration(days: 33))), isTrue);
    DefaultMailApp.never(store);
    expect(DefaultMailApp.due(store, now: t.add(const Duration(days: 400))), isFalse);
  });
}
