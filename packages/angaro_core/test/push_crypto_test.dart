import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

// Testvektor vom Push-Dienst (push/src/crypto.ts) – Dart muss ihn öffnen können.
void main() {
  const priv = '1Nt_QHfhu1ERiNDYG4a8OIAHxTz0xj2OgpSwztRYtNQ';
  const pub = 'BLmdtKAYoE0FFCC7C9VDIkB3S7Uyo-3lqg1BIQF7Jnsj6dHfqsBzZP5Po8ANNvoEWi4qp1ZN0OA8KaD5Q2Lde4s';
  const sealed = {
    'v': 1,
    'epk': 'BFgBrmBM63zkXxQYgEWbJUArk4yKRLlaOaUEyP3ptQWD49v5eSzsoTau50ow5Q70GWFd_hk0XwI97-f0T85C0Qc',
    'iv': 'u6DKtmt4ZTAXqNkv',
    'ct': 'A4DSFhYZBKckof5bj5HFZPiDzveT9-ROecOu0UuSiIBKg_0kbjiiAZmNqP-5',
  };

  test('öffnet Benachrichtigung vom Push-Dienst', () {
    expect(PushCrypto.publicKeyOf(priv), pub);
    expect(PushCrypto.open(priv, sealed, PushCrypto.infoNotification), '{"f":"Anna","s":"Fotos 📷"}');
    expect(() => PushCrypto.open(priv, sealed, PushCrypto.infoCredentials), throwsA(anything));
  });

  test('versiegeln und wieder öffnen', () {
    final k = PushCrypto.generateKeyPair();
    final s = PushCrypto.seal(k.publicKey, 'geheim ü', PushCrypto.infoCredentials);
    expect(PushCrypto.open(k.privateKey, s, PushCrypto.infoCredentials), 'geheim ü');
  });

  test('hybrid versiegeln (P-256 + ML-KEM-768) für den Push-Dienst', () {
    // ML-KEM-Schlüssel, den der Push-Dienst aus priv ableitet (push/src/crypto.ts: pqPublicKeyOf)
    const pq = 'uzUevtZxmaUBdsGbDkpmCLE9YHBWdRWJrZgLvspGPmxwurUVG8ZrLwg1oZcVqkmCtouNNrYGeLWAKrN3fcGEsIs1WwlnK3G-mrQ8cIhfqHkd9OEHrjYH8gs_x0Yxz1hSkFi4IQNfJHeWPxtizWA13cGyo-K1zFENR0tpesvCuxgFvqqKLKuXFum5c8cQh2iiJkV5NCPBgzjGBikS5OWjW-kGb3Q03HcT6EWmrdamodPFnmvFWFR6NEllRAYsl0hUGGs0s1cvdJwGqWaw_cDJL_aK8Fo2u7ZFKfV-1cuSSghGcTqU2yEjCgkeb7oUpfe6eAqi5Ndz0VV4peKdJPwDT9YSXOUicbFEqakoSfOTn1yuCQQhDhxeHJCt4Oc0yZkwcGSnBJuFRFLBbBYcNTyrSPAAtdGUIrIioLzISbATAqxTY9WpgaKCLmzPBpHMEjMKKoq9oMo0OQSpghxNwIum_JOBibmWoliWtjx5piKbKJO-l2pHU4yYGnxbWVuya9MI6rIqoHqpu5YoVoYkCJiDWaBHS_M1NSCeKJaSAOjMEqudseoy1GQzsQQQ5_m9OSgXQNei66w0N9dOVDxSfpez5KcykpSh01I0SIwL-4eJxJBTkWi1WFBrp1SwkCqFL3gEmtOsAjJkdCIw9HYukhQIessziVtmeRwJawtjYDnPm9nIF5SSnWo_fyshCGcGp5lVVUMyCsEsUnQ752iiq0ZkC6DOivgjRoBywHAmZlEwUmgc4ySR96pOQ_Ve7XegCYQhBIsJLMfK2dgGBZaVdFvJ7XwIkTO_ifCiyPRln6eWjdovI-Ar8RkJimZDZVMuuUa7XeUgBQJ7tXh3QbHB5SNS8uS9iMRTkOCANEZKcjLIp5ibKsSfFDjFk-gnUZwrLwW7IOI2YfMiFZHEAXOkooINNzpYOpyQx-Ua0SEwrcQb7UOnxkAp-YjKyDbGHSsWc6g7psOSaDnPsSAfv_BQneUjjmknNPV6a7NoHYyy8hu6jnNameygZYduTKsY1vgK2HdD62gVIEWchhrPCDeBkYOwnncpuys9OvCClyIv1pBzJFk64eCskmBDkALCDWd_DRYFBPKS6qtjOiZA6PQ-GSSAxOgIECSCpfoX_VKbOso-MRo9MaKCLIvFcUsdc0BnSmZXcwScFIFPs6EUNnOTY4h2VWZp0dI1qNDDsYY8aunGKuexn2dT9AsE5pQqhNxmReaFw7zHX_egCVCdMwY0-RGa0QSYPpBgJKw0k_AGxrRlDzB6uxMcHFrC9ZxDFZoauPqgagErUacGcquIDLKyu5ROgYUB0CAql-ZrtXMWk2BWOSC2ozG9LQIacQGE_te89quFPja6bJqL2HtpBUGDV3RWinG_7lMQYJUddEtHUSa28PRh-WqejjWvAgW-TOqVd2qmCNli1ImVtNuujDux5tG672HB05qHflNU8_nLuLZ3WOB7bAoMs4FEC_SvvfEXCUE57eKr7lx8IeYMPhMYpVts5hgnJ_CVBHoPv8wZJLpcAPcsYsWNGcGw53aRr1U4f1KuLDifbl9AI4T-lbr5Av57uKtfco8rldcCYHHC5I8YSNQ';
    final s = PushCrypto.sealHybrid(pub, pq, 'Zugang', PushCrypto.infoCredentials);
    expect(s['v'], 2);
    expect(PushCrypto.unb64u(s['kem']! as String).length, 1088);
    expect(PushCrypto.sealFor(pub, null, 'x', PushCrypto.infoCredentials)['v'], 1);
    expect(() => PushCrypto.sealHybrid(pub, 'kurz', 'x', PushCrypto.infoCredentials), throwsArgumentError);
  });

  test('Konto-Kennung wie im Webmailer', () {
    expect(PushCrypto.accountId('Daniel@Angaro.test', 'IMAP.example.com'), '-OPoZ9zNxO7xBZtHAExAop');
  });
}
