import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Ersteinschätzung: nachgeahmte Domain und Marke mit Gratis-Adresse sind rot', () {
    expect(TrustInfo.quick(from: 'service@paypa1-secure.com', fromName: 'PayPal', subject: 'Ihr Konto wurde eingeschränkt').verdict, TrustVerdict.danger);
    expect(TrustInfo.quick(from: 'xyz@gmail.com', fromName: 'Sparkasse', subject: 'Sicherheitswarnung').verdict, TrustVerdict.danger);
  });

  test('Ersteinschätzung: echte Absender-Prüfung grün, ohne Befund keine Warnung', () {
    expect(TrustInfo.quick(from: 'meinesendung@post.at', subject: 'Ihre Sendung ist in Verteilung', authResults: 'mx; dkim=pass header.d=post.at; dmarc=pass; spf=pass').verdict, TrustVerdict.ok);
    final plain = TrustInfo.quick(from: 'news@shop.example', fromName: 'Shop', subject: 'Neue Angebote').verdict;
    expect(plain == TrustVerdict.warn || plain == TrustVerdict.danger, isFalse);
  });

  test('Kopfzeilen der Absender-Prüfung werden gespeichert und gelesen', () {
    final head = MessageSummary.packAuthHead('mx; spf=pass', null, 'reply@x.example');
    final m = MessageSummary(accountId: 'a', folderPath: 'INBOX', uid: 1, subject: 's', from: const Address('kunde@example.at'), to: const [], date: DateTime(2026), authHead: head);
    expect(m.authResults, 'mx; spf=pass');
    expect(m.receivedSpf, isNull);
    expect(m.replyToEmail, 'reply@x.example');
  });
}
