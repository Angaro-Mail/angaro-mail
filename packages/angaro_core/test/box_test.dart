import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Box: Dateinamen, Nummer bei gleichem Namen, vorhandener Ordner (wie box.test.ts)', () {
    expect(BoxClient.safeName('Re: Rechnung 4/2026.eml'), 'Re: Rechnung 4 2026.eml');
    expect(BoxClient.safeName('  ..  '), 'datei');
    expect(BoxClient.safeName('${'a' * 300}.pdf').length, 200);
    expect(BoxClient.safeName('${'a' * 300}.pdf').endsWith('.pdf'), isTrue);
    expect(BoxClient.numbered('Rechnung.pdf', 1), 'Rechnung.pdf');
    expect(BoxClient.numbered('Rechnung.pdf', 3), 'Rechnung (3).pdf');
    expect(BoxClient.numbered('Notiz', 2), 'Notiz (2)');
    expect(BoxClient.conflictId({'context_info': {'conflicts': [{'type': 'folder', 'id': '123'}]}}), '123');
    expect(BoxClient.conflictId({'context_info': {'conflicts': {'type': 'folder', 'id': '9'}}}), '9');
    expect(BoxClient.conflictId({}), isNull);
    final u = BoxClient.authorizeUrl(state: 'a.x', client: 'k');
    expect(u.host, 'account.box.com');
    expect(u.queryParameters['redirect_uri'], 'https://angaro.io/oauth/box');
  });

  test('Box: Erneuerung speichert den neuen Erneuerungs-Token sofort', () async {
    Map<String, Object?>? doc = {'access_token': 'alt', 'refresh_token': 'r1', 'expires': 0};
    final calls = <String>[];
    final b = BoxClient(load: () => doc, save: (d) => doc = d, cloud: (path, body) async {
      calls.add('$path ${body['refresh_token'] ?? body['code']}');
      return {'access_token': 'neu', 'refresh_token': 'r2', 'expires_in': 3600};
    });
    await b.finish(code: 'c');
    expect(doc!['refresh_token'], 'r2');
    expect(calls, ['/v1/integrations/box/code c']);
    expect(b.connected, isTrue);
    b.disconnect();
    expect(doc, isNull);
  });
}
