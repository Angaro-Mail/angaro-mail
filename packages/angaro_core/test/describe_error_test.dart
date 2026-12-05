import 'package:angaro_core/angaro_core.dart';
import 'package:enough_mail/enough_mail.dart';
import 'package:test/test.dart';

void main() {
  test('Timeout vom Server gilt als Netzproblem', () {
    final e = describeError(ImapException(ImapClient(), 'timeout'), 'imap.example.at');
    expect(e.kind, MailErrorKind.network);
  });

  test('Anmeldefehler bleibt Anmeldefehler', () {
    final e = describeError(Exception('AUTHENTICATIONFAILED'), 'imap.example.at');
    expect(e.kind, MailErrorKind.authentication);
  });
}
