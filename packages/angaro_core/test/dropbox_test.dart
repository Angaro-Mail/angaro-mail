import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Dropbox: Kopf nur ASCII, Dateinamen ohne verbotene Zeichen', () {
    expect(DropboxClient.headerJson({'path': '/Größe € 😀.eml'}), r'{"path":"/Gr\u00f6\u00dfe \u20ac \ud83d\ude00.eml"}');
    expect(jsonDecode(DropboxClient.headerJson({'path': '/Größe.eml'})), {'path': '/Größe.eml'});
    expect(DropboxClient.safeName('Re: Rechnung 4/2026 <dringend>.eml'), 'Re Rechnung 4 2026 dringend .eml');
    expect(DropboxClient.safeName('..geheim'), '_geheim');
    expect(DropboxClient.safeName('   '), 'datei');
    final u = DropboxClient.authorizeUrl(state: 'a.x', client: 'k', verifier: 'v' * 64);
    expect(u.queryParameters['token_access_type'], 'offline');
    expect(u.queryParameters['redirect_uri'], 'https://angaro.io/oauth/dropbox');
  });
}
