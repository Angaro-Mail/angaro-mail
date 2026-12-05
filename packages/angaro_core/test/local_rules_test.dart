import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

MessageSummary mail({String from = 'rechnung@stripe.com', String name = 'Stripe', String subject = 'Ihre Rechnung', List<Address> to = const []}) =>
    MessageSummary(accountId: 'a', folderPath: 'INBOX', uid: 1, subject: subject, from: Address(from, name), to: to, cc: const [],
        date: DateTime(2026, 11, 20));

Map<String, Object?> rule(List<Map<String, Object?>> conds, Map<String, Object?> actions, {String match = 'all', bool enabled = true}) =>
    {'id': 'r', 'name': 'x', 'enabled': enabled, 'match': match, 'conds': conds, 'actions': actions};

void main() {
  test('Betreff enthält → in Ordner verschieben', () {
    final r = [rule([{'field': 'subject', 'op': 'contains', 'value': 'rechnung'}], {'fileinto': 'Buchhaltung'})];
    expect(LocalRules.evaluate(r, mail()).fileinto, 'Buchhaltung');
    expect(LocalRules.evaluate(r, mail(subject: 'Hallo')).isEmpty, isTrue);
  });

  test('Absender ist, alle/irgendeine Bedingung, „nicht enthält“, ausgeschaltet', () {
    final isFrom = rule([{'field': 'from', 'op': 'is', 'value': 'rechnung@stripe.com'}], {'seen': true});
    expect(LocalRules.evaluate([isFrom], mail()).seen, isTrue);
    expect(LocalRules.evaluate([isFrom], mail(from: 'x@stripe.com')).seen, isFalse);
    final all = rule([
      {'field': 'from', 'op': 'contains', 'value': 'stripe'},
      {'field': 'subject', 'op': 'not_contains', 'value': 'werbung'},
    ], {'flag': true});
    expect(LocalRules.evaluate([all], mail()).flag, isTrue);
    expect(LocalRules.evaluate([all], mail(subject: 'Werbung: neu')).flag, isFalse);
    final any = rule([
      {'field': 'to', 'op': 'contains', 'value': 'buero@'},
      {'field': 'subject', 'op': 'contains', 'value': 'dringend'},
    ], {'flag': true}, match: 'any');
    expect(LocalRules.evaluate([any], mail(to: [const Address('buero@firma.at')])).flag, isTrue);
    expect(LocalRules.evaluate([{...isFrom, 'enabled': false}], mail()).isEmpty, isTrue);
    // leere Bedingung trifft nie
    expect(LocalRules.evaluate([rule([{'field': 'subject', 'op': 'contains', 'value': ''}], {'seen': true})], mail()).isEmpty, isTrue);
  });

  test('der Reihe nach, erster Ordner gewinnt, „danach keine weiteren Regeln“', () {
    final rules = [
      rule([{'field': 'from', 'op': 'contains', 'value': 'stripe'}], {'fileinto': 'A', 'stop': true}),
      rule([{'field': 'from', 'op': 'contains', 'value': 'stripe'}], {'fileinto': 'B', 'seen': true}),
    ];
    final a = LocalRules.evaluate(rules, mail());
    expect([a.fileinto, a.seen], ['A', false]);
  });
}
