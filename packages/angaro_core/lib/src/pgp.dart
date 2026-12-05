// PGP (Angaro Pro) – wie im Webmailer (web/lib/pgp.ts), damit Schlüssel und Mails zwischen
// Apps und Browser zusammenpassen: Sammlungen „pgp_keys“ (eigene, privat – nur Ende-zu-Ende
// verschlüsselt im Angaro-Konto) und „pgp_public“ (Schlüssel der Kontakte).
// Eigene Schlüssel liegen ohne Passwort im Konto (geschützt durch die Verschlüsselung des Kontos).

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dart_pg/dart_pg.dart';
// Schnittstellen-Typen exportiert dart_pg nicht über die Hauptdatei
// ignore_for_file: implementation_imports
import 'package:dart_pg/src/type/key.dart';
import 'package:dart_pg/src/type/packet.dart';

class PgpOwnKey {
  const PgpOwnKey({
    required this.email,
    required this.name,
    required this.armoredPrivate,
    required this.armoredPublic,
    required this.fingerprint,
    required this.createdAt,
  });

  final String email;
  final String name;
  final String armoredPrivate;
  final String armoredPublic;
  final String fingerprint;
  final int createdAt;

  factory PgpOwnKey.fromJson(Map<String, Object?> j) => PgpOwnKey(
        email: (j['email'] as String? ?? '').toLowerCase(),
        name: j['name'] as String? ?? '',
        armoredPrivate: j['armoredPrivate'] as String? ?? '',
        armoredPublic: j['armoredPublic'] as String? ?? '',
        fingerprint: j['fingerprint'] as String? ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => {
        'email': email,
        'name': name,
        'armoredPrivate': armoredPrivate,
        'armoredPublic': armoredPublic,
        'fingerprint': fingerprint,
        'createdAt': createdAt,
      };
}

/// Herkunft eines Kontakt-Schlüssels: 'autocrypt' | 'attachment' | 'lookup' | 'manual'
class PgpPeerKey {
  const PgpPeerKey({
    required this.email,
    required this.armored,
    required this.fingerprint,
    required this.source,
    required this.addedAt,
  });

  final String email;
  final String armored;
  final String fingerprint;
  final String source;
  final int addedAt;

  factory PgpPeerKey.fromJson(Map<String, Object?> j) => PgpPeerKey(
        email: (j['email'] as String? ?? '').toLowerCase(),
        armored: j['armored'] as String? ?? '',
        fingerprint: j['fingerprint'] as String? ?? '',
        source: j['source'] as String? ?? 'manual',
        addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => {
        'email': email,
        'armored': armored,
        'fingerprint': fingerprint,
        'source': source,
        'addedAt': addedAt,
      };
}

/// Signatur einer entschlüsselten Mail
enum PgpSig { valid, invalid, unknown, none }

class PgpException implements Exception {
  const PgpException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Gefundene PGP-Teile einer Mail (verschlüsselter Inhalt, mitgeschickte Schlüssel, Autocrypt)
class PgpParts {
  const PgpParts({this.encrypted, this.keys = const [], this.autocrypt});
  final String? encrypted;
  final List<String> keys;
  final String? autocrypt;
  static const none = PgpParts();
}

abstract final class Pgp {
  static String _low(String e) => e.trim().toLowerCase();

  static String _hex(Uint8List b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join().toUpperCase();

  static String _randomPass() {
    final r = Random.secure();
    return base64Url.encode(List.generate(24, (_) => r.nextInt(256)));
  }

  static bool _ownsEmail(KeyInterface key, String email) =>
      key.users.map((u) => u.userID.toLowerCase()).join(' ').contains(_low(email));

  /// Privaten Schlüssel ohne Passwort neu verpacken (wie openpgp.js `decryptKey` + `armor`)
  static PrivateKeyInterface _unlocked(PrivateKeyInterface key) {
    final out = <PacketInterface>[];
    for (final p in key.packetList.packets) {
      if (p is SecretSubkeyPacket) {
        final m = p.secretKeyMaterial;
        if (m == null) throw const PgpException('Schlüssel ist noch gesperrt');
        out.add(SecretSubkeyPacket(p.publicKey as PublicSubkeyPacket, m.toBytes, secretKeyMaterial: m));
      } else if (p is SecretKeyPacket) {
        final m = p.secretKeyMaterial;
        if (m == null) throw const PgpException('Schlüssel ist noch gesperrt');
        out.add(SecretKeyPacket(p.publicKey, m.toBytes, secretKeyMaterial: m));
      } else {
        out.add(p);
      }
    }
    return PrivateKey(PacketList(out));
  }

  static PgpOwnKey _own(PrivateKeyInterface key, String email, String name) => PgpOwnKey(
        email: _low(email),
        name: name,
        armoredPrivate: key.armor(),
        armoredPublic: key.publicKey.armor(),
        fingerprint: _hex(key.fingerprint),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );

  /// Neues Schlüsselpaar (Ed25519/Curve25519 wie im Webmailer)
  static PgpOwnKey generate(String name, String email) {
    final uid = name.trim().isEmpty ? '<${_low(email)}>' : '${name.trim()} <${_low(email)}>';
    final pass = _randomPass();
    final key = OpenPGP.generateKey([uid], pass, type: KeyType.ecc, curve: Ecc.ed25519).decrypt(pass);
    return _own(_unlocked(key), email, name.trim().isEmpty ? email : name.trim());
  }

  /// Vorhandenen privaten Schlüssel übernehmen; das Passwort wird entfernt
  static PgpOwnKey importPrivate(String email, String armored, String passphrase) {
    PrivateKeyInterface key;
    try {
      key = OpenPGP.readPrivateKey(armored.trim());
    } catch (_) {
      throw const PgpException('Kein gültiger privater Schlüssel');
    }
    if (!key.isDecrypted) {
      try {
        key = key.decrypt(passphrase);
      } catch (_) {
        throw const PgpException('Passwort falsch');
      }
    }
    if (!_ownsEmail(key, email)) throw PgpException('Der Schlüssel gehört nicht zu $email');
    final users = key.users;
    return _own(_unlocked(key), email, users.isEmpty ? email : users.first.userID);
  }

  /// Öffentlichen Schlüssel eines Kontakts prüfen – nur wenn er zu der Adresse gehört
  static PgpPeerKey? peer(String email, {String? armored, Uint8List? binary, required String source}) {
    try {
      final key = armored != null
          ? OpenPGP.readPublicKey(armored.trim())
          : PublicKey(PacketList.decode(binary ?? Uint8List(0))) as KeyInterface;
      if (!_ownsEmail(key, email)) return null;
      final pub = key.publicKey;
      return PgpPeerKey(
        email: _low(email),
        armored: pub.armor(),
        fingerprint: _hex(pub.fingerprint),
        source: source,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }

  /// Autocrypt-Kopfzeile lesen: addr=…; keydata=…
  static ({String addr, String keydata})? parseAutocrypt(String h) {
    final addr = RegExp(r'(?:^|;)\s*addr=([^;\s]+)', caseSensitive: false).firstMatch(h)?.group(1);
    final kd = RegExp(r'keydata=([A-Za-z0-9+/=\s]+)', caseSensitive: false).firstMatch(h)?.group(1)?.replaceAll(RegExp(r'\s+'), '');
    if (addr == null || kd == null || kd.isEmpty) return null;
    return (addr: _low(addr), keydata: kd);
  }

  /// Binärschlüssel (Base64) für die eigene Autocrypt-Kopfzeile
  static String autocryptKeydata(String armoredPublic) =>
      base64.encode(OpenPGP.readPublicKey(armoredPublic).packetList.encode());

  /// Autocrypt-Kopfzeile für ausgehende Mails
  static String autocryptHeader(String email, String keydata) {
    final kd = RegExp(r'.{1,76}').allMatches(keydata).map((m) => m.group(0)).join('\r\n ');
    return 'addr=${_low(email)}; prefer-encrypt=mutual; keydata=$kd';
  }

  // ------------------------------------------------------------ MIME (innerer Teil)

  static String _b64Lines(List<int> bytes) =>
      RegExp(r'.{1,76}').allMatches(base64.encode(bytes)).map((m) => '${m.group(0)}\r\n').join();

  static String _encWord(String s) =>
      RegExp(r'^[\x20-\x7e]*$').hasMatch(s) ? s.replaceAll('"', '') : '=?UTF-8?B?${base64.encode(utf8.encode(s))}?=';

  /// Inhalt der verschlüsselten Mail: Text, Anhänge und (geschützt) der echte Betreff
  static String buildMime(String text, List<({String name, String type, List<int> data})> attachments, {String? subject}) {
    final r = Random.secure();
    final boundary = 'angaro-${r.nextInt(1 << 32)}${r.nextInt(1 << 32)}';
    final head = subject != null
        ? 'Content-Type: multipart/mixed; boundary="$boundary"; protected-headers="v1"\r\nSubject: ${_encWord(subject)}\r\n'
        : 'Content-Type: multipart/mixed; boundary="$boundary"\r\n';
    final out = StringBuffer('$head\r\n--$boundary\r\nContent-Type: text/plain; charset=utf-8\r\n'
        'Content-Transfer-Encoding: base64\r\n\r\n${_b64Lines(utf8.encode(text))}');
    for (final a in attachments) {
      final type = a.type.isEmpty ? 'application/octet-stream' : a.type;
      out.write('--$boundary\r\nContent-Type: $type; name="${_encWord(a.name)}"\r\n'
          'Content-Disposition: attachment; filename="${_encWord(a.name)}"\r\n'
          'Content-Transfer-Encoding: base64\r\n\r\n${_b64Lines(a.data)}');
    }
    out.write('--$boundary--\r\n');
    return out.toString();
  }

  /// Verschlüsseln für alle Empfänger und dich selbst, mit deinem Schlüssel signiert
  static String encrypt(String mime, List<String> recipientKeys, PgpOwnKey own) {
    final keys = [for (final k in [own.armoredPublic, ...recipientKeys]) OpenPGP.readPublicKey(k)];
    final signer = OpenPGP.readPrivateKey(own.armoredPrivate);
    return OpenPGP.encrypt(
      OpenPGP.createLiteralMessage(Uint8List.fromList(utf8.encode(mime))),
      encryptionKeys: keys,
      signingKeys: [signer],
    ).armor();
  }

  /// Entschlüsseln mit allen eigenen Schlüsseln; Signatur prüfen, wenn der Absender-Schlüssel bekannt ist
  static ({String mime, PgpSig sig}) decrypt(String armored, List<PgpOwnKey> own, {PgpPeerKey? sender}) {
    if (own.isEmpty) throw const PgpException('Kein eigener Schlüssel');
    final keys = [for (final k in own) OpenPGP.readPrivateKey(k.armoredPrivate)];
    // nur der Block selbst, mit einheitlichen Zeilenenden (Mails kommen mit CRLF und Rändern)
    final block = RegExp(r'-----BEGIN PGP MESSAGE-----[\s\S]*?-----END PGP MESSAGE-----').firstMatch(armored)?.group(0) ?? armored;
    final msg = OpenPGP.decrypt(block.replaceAll('\r\n', '\n').trim(), decryptionKeys: keys) as LiteralMessage;
    final text = utf8.decode(msg.literalData.binary, allowMalformed: true);
    var sig = PgpSig.none;
    if (msg.signature.packets.isNotEmpty) {
      if (sender == null) {
        sig = PgpSig.unknown;
      } else {
        try {
          final v = msg.verify([OpenPGP.readPublicKey(sender.armored)]);
          sig = v.any((x) => x.isVerified) ? PgpSig.valid : PgpSig.invalid;
        } catch (_) {
          sig = PgpSig.invalid;
        }
      }
    }
    return (mime: text, sig: sig);
  }
}
