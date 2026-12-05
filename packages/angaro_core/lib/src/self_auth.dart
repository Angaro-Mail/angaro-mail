// Eigene Absenderprüfung in den Apps (gleiches Ziel wie web/lib/mail/selfauth.ts):
// Nur wenn der Mailserver kein Ergebnis mitliefert, prüft Angaro DKIM-Signaturen und DMARC selbst.
// DNS-Einträge (DKIM-Schlüssel, DMARC) holt der Aufrufer – in der App über Angaro Cloud, kein fremder Dienst.
//
// DKIM nach RFC 6376 (rsa-sha256/rsa-sha1, simple/relaxed, l=). DMARC: gültige DKIM-Signatur, deren Domain
// zum Absender passt (relaxed: gleiche Hauptdomain, adkim=s: exakt) → pass. SPF wird hier nicht geprüft,
// darum gibt es ohne passende Signatur kein „fail“, sondern kein Ergebnis.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import 'trust.dart';

typedef TxtLookup = Future<List<String>?> Function(String name);

class SelfAuthResult {
  const SelfAuthResult({this.dkim, this.dmarc, this.dkimDomain});
  final String? dkim;
  final String? dmarc;
  final String? dkimDomain;
  bool get any => dkim != null || dmarc != null;
}

class SelfAuth {
  SelfAuth._();

  /// Prüft eine Mail im Original. [txt] liefert TXT-Einträge (Teile zusammengefügt) oder null.
  static Future<SelfAuthResult> check(Uint8List raw, String? from, TxtLookup txt) async {
    final msg = _split(raw);
    if (msg == null) return const SelfAuthResult();
    final sigs = [for (final h in msg.headers) if (h.name.toLowerCase() == 'dkim-signature') h];
    if (sigs.isEmpty) return const SelfAuthResult();
    final passed = <String>[];
    var failed = false;
    for (final s in sigs.take(5)) {
      final r = await _verify(s, msg, txt);
      if (r == true) passed.add(_tags(s.value)['d']!.toLowerCase());
      if (r == false) failed = true;
    }
    final dkim = passed.isNotEmpty ? 'pass' : failed ? 'fail' : null;
    final fromDomain = from != null && from.contains('@') ? from.split('@').last.trim().toLowerCase() : null;
    String? dmarc;
    if (fromDomain != null && passed.isNotEmpty) {
      final policy = await _dmarcRecord(fromDomain, txt);
      if (policy != null) {
        final strict = RegExp(r'(^|;)\s*adkim\s*=\s*s\b', caseSensitive: false).hasMatch(policy);
        final aligned = passed.any((d) => strict ? d == fromDomain : TrustInfo.baseDomain(d) == TrustInfo.baseDomain(fromDomain));
        if (aligned) dmarc = 'pass';
      }
    }
    return SelfAuthResult(dkim: dkim, dmarc: dmarc, dkimDomain: passed.firstOrNull);
  }

  static Future<String?> _dmarcRecord(String domain, TxtLookup txt) async {
    for (final d in {domain, TrustInfo.baseDomain(domain)}) {
      final recs = await txt('_dmarc.$d');
      final r = recs?.firstWhere((x) => x.trimLeft().toLowerCase().startsWith('v=dmarc1'), orElse: () => '');
      if (r != null && r.isNotEmpty) return r;
    }
    return null;
  }

  /// true = gültig, false = ungültig (Signatur/Text verändert), null = nicht prüfbar (Schlüssel fehlt, Verfahren unbekannt)
  static Future<bool?> _verify(_Header sig, _Msg msg, TxtLookup txt) async {
    final t = _tags(sig.value);
    final d = t['d']?.toLowerCase(), s = t['s'], b = t['b'], bh = t['bh'], h = t['h'];
    final a = (t['a'] ?? '').toLowerCase();
    if (d == null || s == null || b == null || bh == null || h == null) return null;
    if (a != 'rsa-sha256' && a != 'rsa-sha1') return null;
    if (!h.toLowerCase().split(':').map((x) => x.trim()).contains('from')) return false;
    final x = int.tryParse(t['x'] ?? '');
    if (x != null && x < DateTime.now().millisecondsSinceEpoch ~/ 1000) return null; // abgelaufen → nicht werten
    final c = (t['c'] ?? 'simple/simple').toLowerCase().split('/');
    final hc = c[0], bc = c.length > 1 ? c[1] : 'simple';
    // Text
    var body = bc == 'relaxed' ? _bodyRelaxed(msg.body) : _bodySimple(msg.body);
    final l = int.tryParse(t['l'] ?? '');
    if (l != null && l < body.length) body = Uint8List.sublistView(body, 0, l);
    final Digest digest = a == 'rsa-sha256' ? SHA256Digest() : SHA1Digest();
    final bodyHash = base64.encode(digest.process(body));
    if (bodyHash != bh.replaceAll(RegExp(r'\s'), '')) return false;
    // Kopf: je Name von unten nach oben, dann die Signatur selbst ohne b=
    final used = <_Header>{};
    final out = BytesBuilder();
    for (final name in h.split(':').map((x) => x.trim().toLowerCase())) {
      final hit = msg.headers.reversed.where((x) => x.name.toLowerCase() == name && !used.contains(x)).firstOrNull;
      if (hit == null) continue;
      used.add(hit);
      out.add(latin1.encode(hc == 'relaxed' ? '${_headerRelaxed(hit.name, hit.value)}\r\n' : '${hit.raw}\r\n'));
    }
    final withoutB = sig.raw.replaceFirstMapped(RegExp(r'(\bb\s*=)[^;]*', caseSensitive: false), (m) => m[1]!);
    final self = hc == 'relaxed' ? _headerRelaxed(sig.name, withoutB.substring(withoutB.indexOf(':') + 1)) : withoutB;
    out.add(latin1.encode(self));
    // Schlüssel
    final recs = await txt('$s._domainkey.$d');
    final rec = recs?.firstWhere((r) => RegExp(r'(^|;)\s*p\s*=', caseSensitive: false).hasMatch(r), orElse: () => '');
    if (rec == null || rec.isEmpty) return null;
    final kt = _tags(rec);
    if ((kt['k'] ?? 'rsa').toLowerCase() != 'rsa') return null;
    final p = (kt['p'] ?? '').replaceAll(RegExp(r'\s'), '');
    if (p.isEmpty) return false; // Schlüssel widerrufen
    final key = _rsaKey(base64.decode(p));
    if (key == null) return null;
    try {
      final signer = a == 'rsa-sha256' ? RSASigner(SHA256Digest(), '0609608648016503040201') : RSASigner(SHA1Digest(), '06052b0e03021a');
      signer.init(false, PublicKeyParameter<RSAPublicKey>(key));
      return signer.verifySignature(out.toBytes(), RSASignature(base64.decode(b.replaceAll(RegExp(r'\s'), ''))));
    } catch (_) {
      return false;
    }
  }

  /// DER: SubjectPublicKeyInfo oder RSAPublicKey (PKCS#1)
  static RSAPublicKey? _rsaKey(Uint8List der) {
    try {
      var seq = ASN1Parser(der).nextObject() as ASN1Sequence;
      if (seq.elements!.first is ASN1Sequence) {
        final bits = seq.elements![1] as ASN1BitString;
        seq = ASN1Parser(Uint8List.fromList(bits.stringValues!)).nextObject() as ASN1Sequence;
      }
      final n = (seq.elements![0] as ASN1Integer).integer!;
      final e = (seq.elements![1] as ASN1Integer).integer!;
      if (n.bitLength < 1024) return null;
      return RSAPublicKey(n, e);
    } catch (_) {
      return null;
    }
  }

  static Map<String, String> _tags(String v) {
    final out = <String, String>{};
    for (final part in v.split(';')) {
      final i = part.indexOf('=');
      if (i <= 0) continue;
      out[part.substring(0, i).trim().toLowerCase()] = part.substring(i + 1).trim();
    }
    return out;
  }

  static String _headerRelaxed(String name, String value) {
    final v = value.replaceAll(RegExp(r'\r?\n(?=[ \t])'), '').replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    return '${name.trim().toLowerCase()}:$v';
  }

  static Uint8List _bodySimple(Uint8List b) {
    var end = b.length;
    while (end >= 2 && b[end - 2] == 13 && b[end - 1] == 10) {
      end -= 2;
    }
    final out = BytesBuilder()..add(Uint8List.sublistView(b, 0, end))..add(const [13, 10]);
    return out.toBytes();
  }

  static Uint8List _bodyRelaxed(Uint8List b) {
    final lines = <List<int>>[];
    var start = 0;
    for (var i = 0; i < b.length; i++) {
      if (b[i] == 10) {
        lines.add(Uint8List.sublistView(b, start, i > start && b[i - 1] == 13 ? i - 1 : i));
        start = i + 1;
      }
    }
    if (start < b.length) lines.add(Uint8List.sublistView(b, start));
    final norm = [
      for (final l in lines)
        latin1.encode(latin1.decode(l).replaceAll(RegExp(r'[ \t]+'), ' ').replaceFirst(RegExp(r' $'), '')),
    ];
    while (norm.isNotEmpty && norm.last.isEmpty) {
      norm.removeLast();
    }
    final out = BytesBuilder();
    for (final l in norm) {
      out..add(l)..add(const [13, 10]);
    }
    return out.toBytes();
  }

  /// Kopf und Text trennen; Zeilenenden auf CRLF (Cache kann nur LF enthalten)
  static _Msg? _split(Uint8List raw) {
    var bytes = raw;
    if (!_hasCrlf(bytes)) bytes = Uint8List.fromList(latin1.encode(latin1.decode(bytes).replaceAll('\n', '\r\n')));
    var i = -1;
    for (var k = 0; k + 3 < bytes.length; k++) {
      if (bytes[k] == 13 && bytes[k + 1] == 10 && bytes[k + 2] == 13 && bytes[k + 3] == 10) {
        i = k;
        break;
      }
    }
    if (i < 0) return null;
    final head = latin1.decode(Uint8List.sublistView(bytes, 0, i));
    final headers = <_Header>[];
    for (final line in head.split('\r\n')) {
      if (line.isEmpty) continue;
      if ((line.startsWith(' ') || line.startsWith('\t')) && headers.isNotEmpty) {
        final last = headers.removeLast();
        headers.add(_Header(last.name, '${last.value}\r\n$line', '${last.raw}\r\n$line'));
      } else {
        final c = line.indexOf(':');
        if (c <= 0) continue;
        headers.add(_Header(line.substring(0, c), line.substring(c + 1), line));
      }
    }
    return _Msg(headers, Uint8List.sublistView(bytes, i + 4));
  }

  static bool _hasCrlf(Uint8List b) {
    for (var k = 0; k + 1 < b.length && k < 65536; k++) {
      if (b[k] == 13 && b[k + 1] == 10) return true;
    }
    return false;
  }
}

class _Header {
  _Header(this.name, this.value, this.raw);
  final String name;
  final String value;
  final String raw;
}

class _Msg {
  _Msg(this.headers, this.body);
  final List<_Header> headers;
  final Uint8List body;
}
