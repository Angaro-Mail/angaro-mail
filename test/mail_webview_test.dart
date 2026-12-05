import 'dart:io';

import 'package:angaro/ui/mail_webview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Dokument: CSP sperrt fremde Skripte und Bilder, Mess-Skript mit Nonce', () {
    final doc = MailWebView.document('<p>Hallo</p><script>alert(1)</script>', allowRemote: false, nonce: 'n0nce');
    expect(doc, contains("script-src 'nonce-n0nce'"));
    expect(doc, contains("img-src data:;"));
    expect(doc, isNot(contains('img-src data: https:')));
    expect(doc, contains('<script nonce="n0nce">'));
    final open = MailWebView.document('<p>x</p>', allowRemote: true, nonce: 'n');
    expect(open, contains('img-src data: https: http:'));
    final out = Platform.environment['MAIL_DOC_OUT'];
    if (out != null) {
      File(out).writeAsStringSync(MailWebView.document(File('/tmp/wv/mail.html').readAsStringSync(), allowRemote: false, nonce: 'abc'));
    }
  });
}
