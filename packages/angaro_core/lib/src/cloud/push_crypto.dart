import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:pqcrypto/pqcrypto.dart';

import 'crypto.dart';

/// Versiegeln für einen öffentlichen P-256-Schlüssel (ECIES) – identisch zum
/// Push-Dienst (push/src/crypto.ts), zum Webmailer (WebCrypto) und zur
/// iOS/macOS-Extension (CryptoKit):
///   ECDH(ephemer, Empfänger) → HKDF-SHA256(salt = epk ‖ Empfänger, info) → AES-256-GCM
class PushCrypto {
  PushCrypto._();

  static const infoCredentials = 'angaro-push-credentials-v1';
  static const infoNotification = 'angaro-push-notification-v1';
  /// Senden planen: fertige Mail samt SMTP-Zugang für den Push-Dienst
  static const infoScheduled = 'angaro-push-scheduled-v1';

  static final _domain = ECDomainParameters('prime256v1');

  static String b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  static Uint8List unb64u(String s) => base64Url.decode(s + '=' * ((4 - s.length % 4) % 4));

  static Uint8List _bigToBytes(BigInt v, int len) {
    final out = Uint8List(len);
    var x = v;
    for (var i = len - 1; i >= 0; i--) {
      out[i] = (x & BigInt.from(0xff)).toInt();
      x = x >> 8;
    }
    return out;
  }

  static BigInt _bytesToBig(List<int> b) => b.fold(BigInt.zero, (a, x) => (a << 8) | BigInt.from(x));

  /// Neues Schlüsselpaar: (privat 32 Byte, öffentlich 65 Byte unkomprimiert), base64url.
  static ({String privateKey, String publicKey}) generateKeyPair() {
    final d = _randomScalar();
    final q = (_domain.G * d)!;
    return (privateKey: b64u(_bigToBytes(d, 32)), publicKey: b64u(q.getEncoded(false)));
  }

  static String publicKeyOf(String privateKey) => b64u((_domain.G * _bytesToBig(unb64u(privateKey)))!.getEncoded(false));

  static BigInt _randomScalar() {
    while (true) {
      final d = _bytesToBig(AngaroCrypto.randomBytes(32));
      if (d > BigInt.zero && d < _domain.n) return d;
    }
  }

  static Uint8List _shared(BigInt d, Uint8List peer) {
    final p = _domain.curve.decodePoint(peer);
    if (p == null) throw ArgumentError('Ungültiger Schlüssel');
    final s = (p * d)!;
    return _bigToBytes(s.x!.toBigInteger()!, 32);
  }

  static Uint8List _key(Uint8List shared, Uint8List epk, Uint8List recipient, String info) {
    final h = HKDFKeyDerivator(SHA256Digest())
      ..init(HkdfParameters(shared, 32, Uint8List.fromList([...epk, ...recipient]), Uint8List.fromList(utf8.encode(info))));
    final out = Uint8List(32);
    h.deriveKey(null, 0, out, 0);
    return out;
  }

  static Map<String, Object> seal(String recipientPublicKey, String plaintext, String info) {
    final recipient = unb64u(recipientPublicKey);
    if (recipient.length != 65 || recipient[0] != 4) throw ArgumentError('Ungültiger öffentlicher Schlüssel');
    final e = _randomScalar();
    final epk = (_domain.G * e)!.getEncoded(false);
    final k = _key(_shared(e, recipient), epk, recipient, info);
    final iv = AngaroCrypto.randomBytes(12);
    final gcm = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(k), 128, iv, Uint8List(0)));
    final ct = gcm.process(Uint8List.fromList(utf8.encode(plaintext)));
    return {'v': 1, 'epk': b64u(epk), 'iv': b64u(iv), 'ct': b64u(ct)};
  }

  /// Hybrid versiegeln (v2): P-256 + ML-KEM-768 (FIPS 203). Bleibt geschützt, solange eines der beiden
  /// Verfahren hält – auch gegen künftige Quantencomputer. Gleich wie push/src/crypto.ts (sealHybrid/open).
  ///   Schlüssel = HKDF-SHA256(ECDH ‖ ML-KEM, salt = epk ‖ Empfänger, info)
  static Map<String, Object> sealHybrid(String recipientPublicKey, String pqPublicKey, String plaintext, String info) {
    final recipient = unb64u(recipientPublicKey);
    if (recipient.length != 65 || recipient[0] != 4) throw ArgumentError('Ungültiger öffentlicher Schlüssel');
    final pq = unb64u(pqPublicKey);
    if (pq.length != 1184) throw ArgumentError('Ungültiger ML-KEM-Schlüssel');
    final e = _randomScalar();
    final epk = (_domain.G * e)!.getEncoded(false);
    final (kemCt, kemSs) = PqcKem.kyber768.encapsulate(pq);
    final k = _key(Uint8List.fromList([..._shared(e, recipient), ...kemSs]), epk, recipient, info);
    final iv = AngaroCrypto.randomBytes(12);
    final gcm = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(k), 128, iv, Uint8List(0)));
    final ct = gcm.process(Uint8List.fromList(utf8.encode(plaintext)));
    return {'v': 2, 'epk': b64u(epk), 'kem': b64u(kemCt), 'iv': b64u(iv), 'ct': b64u(ct)};
  }

  /// Mit ML-KEM, wenn der Push-Dienst einen Schlüssel meldet – sonst wie bisher.
  static Map<String, Object> sealFor(String recipientPublicKey, String? pqPublicKey, String plaintext, String info) =>
      pqPublicKey == null ? seal(recipientPublicKey, plaintext, info) : sealHybrid(recipientPublicKey, pqPublicKey, plaintext, info);

  /// Wirft bei falschem Schlüssel oder veränderten Daten.
  static String open(String privateKey, Map<String, Object?> sealed, String info) {
    if (sealed['v'] != 1) throw ArgumentError('Unbekanntes Format');
    final d = _bytesToBig(unb64u(privateKey));
    final recipient = (_domain.G * d)!.getEncoded(false);
    final epk = unb64u(sealed['epk']! as String);
    final k = _key(_shared(d, epk), epk, recipient, info);
    final gcm = GCMBlockCipher(AESEngine())
      ..init(false, AEADParameters(KeyParameter(k), 128, unb64u(sealed['iv']! as String), Uint8List(0)));
    return utf8.decode(gcm.process(unb64u(sealed['ct']! as String)));
  }

  /// Kennung eines Postfachs beim Push-Dienst (gleich wie im Webmailer).
  static String accountId(String email, String imapHost) =>
      b64u(SHA256Digest().process(Uint8List.fromList(utf8.encode('${email.toLowerCase()}|${imapHost.toLowerCase()}')))).substring(0, 22);
}

/// Kennung einer Mail-Benachrichtigung – gleich auf Push-Server (noteId, apns-collapse-id) und Gerät,
/// damit eine Meldung zurückgezogen werden kann, wenn die Mail woanders gelöscht oder gelesen wurde.
/// FNV-1a (32 Bit) über „Konto:UID“, auf 31 Bit gekürzt.
int pushNoteId(String account, int uid) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode('$account:$uid')) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h & 0x7fffffff;
}
