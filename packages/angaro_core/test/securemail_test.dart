import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

/// Im Browser (web/lib/securemail.ts) verschlüsselt – muss die App lesen können, und umgekehrt
const webVector = r'''{"ct":"qe07Op4sELVpcqpb1VGhBeS6FLREh8peOqADzZHHUV8aMIZ+90CPK/NTCQ9BqbSIdLe4VS1eY+MMyne3gdiamwHktQNFId3LEuFifUeov/LIJgDtHe+FlCJcCdXvvefJ4pzLrhf8//2AO4tcDq06KU9KCvk2ALKupaGwG+veef/CXSxoQowzq80pv5d/TNdkrGl5FV/0GuQwdJvWv2c=","salt":"gkqIdlR03OR6ulvxGgevng==","iv":"ceWXusxz1TdEdlIa","iter":310000,"fragment":"oFNtrStVR6rU1lgngD2Hl6-UxNYrRdmPNWSZ-HDfWVs","password":"geheim-123"}''';

void main() {
  test('Web-Verschlüsselung lässt sich in der App öffnen', () {
    final v = jsonDecode(webVector) as Map<String, dynamic>;
    final p = SecureMail.decryptSync((ct: v['ct'] as String, salt: v['salt'] as String, iv: v['iv'] as String, iter: v['iter'] as int), v['fragment'] as String, v['password'] as String);
    expect(p['subject'], 'Vertrag');
    expect(p['text'], 'Hallo ✓');
    expect((p['attachments'] as List).single['name'], 'a.pdf');
    expect(() => SecureMail.decryptSync((ct: v['ct'] as String, salt: v['salt'] as String, iv: v['iv'] as String, iter: v['iter'] as int), v['fragment'] as String, 'falsch'), throwsA(anything));
  });

  test('App verschlüsselt, App entschlüsselt; Passwort-Vorschlag', () async {
    final e = await SecureMail.encrypt({'v': 1, 'subject': 'S', 'text': 'T', 'from': 'x', 'attachments': <Object>[]}, 'pw-123');
    final p = SecureMail.decryptSync((ct: e.ct, salt: e.salt, iv: e.iv, iter: e.iter), e.fragment, 'pw-123');
    expect(p['text'], 'T');
    expect(SecureMail.newPassword(), matches(RegExp(r'^[A-Za-z0-9]{4}(-[A-Za-z0-9]{4}){3}$')));
    // für die Gegenrichtung (Browser liest App)
    print(jsonEncode({'ct': e.ct, 'salt': e.salt, 'iv': e.iv, 'iter': e.iter, 'fragment': e.fragment, 'password': 'pw-123'}));
  });
}
