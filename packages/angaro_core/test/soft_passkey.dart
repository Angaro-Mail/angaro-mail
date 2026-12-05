// Software-Passkey für Tests: ein minimaler WebAuthn-Authenticator (ES256, Attestation „none“,
// PRF als HMAC über das Salz) – damit der ganze Ablauf gegen den echten Server läuft.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:pointycastle/export.dart';

class _Cred {
  _Cred(this.id, this.priv, this.userId, this.prfSecret);
  final Uint8List id;
  final ECPrivateKey priv;
  final String userId;
  final Uint8List prfSecret;
  int counter = 0;
}

class SoftPasskey implements PasskeyClient {
  SoftPasskey({this.origin = 'https://angaro.io', this.prfAtCreate = false, this.withPrf = true});

  final String origin;

  /// false: PRF-Ergebnis erst bei der Anmeldung (wie manche Systeme) → Kern fragt nach
  final bool prfAtCreate;
  final bool withPrf;
  final _creds = <_Cred>[];
  final _rnd = Random.secure();

  Uint8List _bytes(int n) => Uint8List.fromList(List.generate(n, (_) => _rnd.nextInt(256)));
  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  static Uint8List _unb64(String s) => base64Url.decode(base64Url.normalize(s));
  static Uint8List _sha(List<int> b) => SHA256Digest().process(Uint8List.fromList(b));

  String? _prf(_Cred c, String salt) =>
      withPrf ? _b64((HMac(SHA256Digest(), 64)..init(KeyParameter(c.prfSecret))).process(_unb64(salt))) : null;

  @override
  Future<PasskeyResult> create(Map<String, Object?> options, String prfSalt) async {
    final rp = (options['rp']! as Map)['id']! as String;
    final user = (options['user']! as Map)['id']! as String;
    final gen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(ECCurve_secp256r1()),
          FortunaRandom()..seed(KeyParameter(_bytes(32)))));
    final pair = gen.generateKeyPair();
    final pub = pair.publicKey;
    final c = _Cred(_bytes(16), pair.privateKey, user, _bytes(32));
    _creds.add(c);
    final x = _fixed(pub.Q!.x!.toBigInteger()!), y = _fixed(pub.Q!.y!.toBigInteger()!);
    final cose = _cbor({1: 2, 3: -7, -1: 1, -2: x, -3: y});
    final authData = [
      ..._sha(utf8.encode(rp)), 0x45, 0, 0, 0, 0, ...List.filled(16, 0),
      c.id.length >> 8, c.id.length & 0xff, ...c.id, ...cose,
    ];
    final clientData = utf8.encode(jsonEncode({'type': 'webauthn.create', 'challenge': options['challenge'], 'origin': origin, 'crossOrigin': false}));
    final att = _cbor({'fmt': 'none', 'attStmt': <Object, Object>{}, 'authData': Uint8List.fromList(authData)});
    return (
      response: <String, Object?>{
        'id': _b64(c.id), 'rawId': _b64(c.id), 'type': 'public-key',
        'response': {'clientDataJSON': _b64(clientData), 'attestationObject': _b64(att), 'transports': ['internal']},
        'clientExtensionResults': <String, Object?>{},
      },
      prf: prfAtCreate ? _prf(c, prfSalt) : null,
    );
  }

  @override
  Future<PasskeyResult> get(Map<String, Object?> options, String prfSalt, {String? credentialId}) async {
    if (_creds.isEmpty) throw PasskeyException('cancelled');
    final c = credentialId == null ? _creds.last : _creds.firstWhere((x) => _b64(x.id) == credentialId);
    final rp = options['rpId'] as String? ?? Uri.parse(origin).host;
    c.counter++;
    final authData = Uint8List.fromList([..._sha(utf8.encode(rp)), 0x05, c.counter >> 24 & 0xff, c.counter >> 16 & 0xff, c.counter >> 8 & 0xff, c.counter & 0xff]);
    final clientData = utf8.encode(jsonEncode({'type': 'webauthn.get', 'challenge': options['challenge'], 'origin': origin, 'crossOrigin': false}));
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))..init(true, PrivateKeyParameter<ECPrivateKey>(c.priv));
    final sig = signer.generateSignature(Uint8List.fromList([...authData, ..._sha(clientData)])) as ECSignature;
    return (
      response: <String, Object?>{
        'id': _b64(c.id), 'rawId': _b64(c.id), 'type': 'public-key',
        'response': {'clientDataJSON': _b64(clientData), 'authenticatorData': _b64(authData), 'signature': _b64(_der(sig)), 'userHandle': c.userId},
        'clientExtensionResults': <String, Object?>{},
      },
      prf: _prf(c, prfSalt),
    );
  }

  static Uint8List _fixed(BigInt v) {
    final out = Uint8List(32);
    for (var i = 31; i >= 0; i--, v >>= 8) {
      out[i] = (v & BigInt.from(0xff)).toInt();
    }
    return out;
  }

  static List<int> _derInt(BigInt v) {
    var b = _fixed(v).toList();
    while (b.length > 1 && b[0] == 0 && b[1] < 0x80) {
      b = b.sublist(1);
    }
    if (b[0] >= 0x80) b = [0, ...b];
    return [0x02, b.length, ...b];
  }

  static Uint8List _der(ECSignature s) {
    final body = [..._derInt(s.r), ..._derInt(s.s)];
    return Uint8List.fromList([0x30, body.length, ...body]);
  }

  // Minimaler CBOR-Kodierer (Ganzzahlen, Texte, Bytes, Maps)
  static List<int> _head(int major, int n) {
    if (n < 24) return [major << 5 | n];
    if (n < 256) return [major << 5 | 24, n];
    return [major << 5 | 25, n >> 8, n & 0xff];
  }

  static Uint8List _cbor(Object v) {
    final out = <int>[];
    void enc(Object v) {
      if (v is int) {
        out.addAll(v >= 0 ? _head(0, v) : _head(1, -1 - v));
      } else if (v is String) {
        final b = utf8.encode(v);
        out
          ..addAll(_head(3, b.length))
          ..addAll(b);
      } else if (v is Uint8List) {
        out
          ..addAll(_head(2, v.length))
          ..addAll(v);
      } else if (v is Map) {
        out.addAll(_head(5, v.length));
        v.forEach((k, x) {
          enc(k as Object);
          enc(x as Object);
        });
      } else {
        throw ArgumentError(v);
      }
    }

    enc(v);
    return Uint8List.fromList(out);
  }
}
