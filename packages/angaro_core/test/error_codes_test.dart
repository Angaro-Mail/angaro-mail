import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Fehlercodes wie im Webmailer', () {
    expect(ErrorCodes.of('URLBlocked (sendmail via Proxy)'), 'E203');
    expect(ErrorCodes.of('ImapException: NO [AUTHENTICATIONFAILED] Invalid credentials'), 'E101');
    expect(ErrorCodes.of(const SocketException('Failed host lookup: imap.example')), 'E201');
    expect(ErrorCodes.of(TimeoutException('connect')), 'E202');
    expect(ErrorCodes.of(const HandshakeException('CERTIFICATE_VERIFY_FAILED')), 'E204');
    expect(ErrorCodes.of('SmtpException: 552 5.3.4 Message size exceeds fixed limit'), 'E506');
    expect(ErrorCodes.of('NO [OVERQUOTA] Mailbox is full'), 'E504');
    expect(ErrorCodes.of('550 5.1.1 User unknown'), 'E505');
    expect(ErrorCodes.of('NO Folder name not allowed'), 'E501');
    expect(ErrorCodes.of(''), 'E999');
    expect(ErrorCodes.of(MailConnectionException(MailErrorKind.authentication, 'Anmeldung bei x abgelehnt')), 'E101');
    expect(ErrorCodes.of(MailConnectionException(MailErrorKind.network, 'x', const SocketException('Failed host lookup'))), 'E201');
    expect(ErrorCodes.reason('ImapException: NO   Mailbox  already exists'), 'NO Mailbox already exists');
  });

  test('Schutz-Statistik zählt Zählpixel und Skripte (wie der Webmailer)', () {
    const html = '<p>Hi</p><img src="https://t.example/open.gif?id=1" width="1" height="1">'
        '<img src="https://cdn.example/logo.png" width="120"><img src="https://x.example/a.png" style="display:none">'
        '<script>alert(1)</script><img src="cid:abc" width="1">';
    expect(ProtectStats.count(html), (2, 1));
    expect(ProtectStats.count(null), (0, 0));
  });
}
