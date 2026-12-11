// Safety Check in den Apps: Sperrliste bekannter Phishing-Domains (wie im Webmailer, web/lib/safety.ts).
// Abgefragt werden nur die ersten 8 Zeichen des SHA-256-Werts – Angaro Cloud erfährt keine Links.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show SHA256Digest;

import 'cloud/cloud_api.dart';
import 'trust.dart';
import 'webrisk_expr.dart';

abstract final class SafetyLookup {
  static String sha256hex(String s) =>
      [for (final b in SHA256Digest().process(Uint8List.fromList(utf8.encode(s)))) b.toRadixString(16).padLeft(2, '0')].join();

  // Präfix → bekannte Werte (32 Zeichen), 6 Stunden gemerkt
  static final _cache = <String, ({DateTime at, List<String> hashes})>{};

  // Quelle je Wert (z. B. 'phishingdb', 'google') und je gesperrtem Host – für „Treffer je Quelle“ im Admin
  static final _srcOf = <String, List<String>>{};
  static final _hostSources = <String, Set<String>>{};

  /// Listen, die bei diesen Hosts angeschlagen haben (ohne Doppelte)
  static List<String> sourcesFor(Iterable<String> hosts) => {for (final h in hosts) ...?_hostSources[h]}.toList();

  // Google Web Risk: Präfix → volle Werte (64 Zeichen), 30 Minuten gemerkt
  static final _wrCache = <String, ({DateTime at, List<String> hashes})>{};

  /// Welche dieser Hosts (oder ihre übergeordneten Domains) stehen auf der Sperrliste – und welche Links [urls]
  /// stuft Google Web Risk als gefährlich ein? Liefert die betroffenen Hosts.
  static Future<Set<String>> blockedHosts(CloudApi api, Iterable<String> hosts, [Iterable<String> urls = const []]) async {
    final cands = {for (final h in hosts) ...TrustInfo.hostCandidates(h)}.take(300).toList();
    final exprs = <String, String>{};
    for (final u in urls.take(60)) {
      final h = TrustInfo.linkHost(u);
      if (h == null) continue;
      for (final e in WebRiskExpr.expressions(u)) {
        exprs.putIfAbsent(e, () => h);
      }
    }
    if (cands.isEmpty && exprs.isEmpty) return {};
    final hashed = [for (final h in cands) (host: h, hash: sha256hex(h))];
    final wrHashed = [for (final e in exprs.entries.take(300)) (host: e.value, hash: sha256hex(e.key))];
    final now = DateTime.now();
    bool stale(({DateTime at, List<String> hashes})? c, Duration ttl) => c == null || now.difference(c.at) > ttl;
    final need = {
      for (final x in hashed)
        if (stale(_cache[x.hash.substring(0, 8)], const Duration(hours: 6))) x.hash.substring(0, 8),
    }.toList();
    final wrNeed = {
      for (final x in wrHashed)
        if (stale(_wrCache[x.hash.substring(0, 8)], const Duration(minutes: 30))) x.hash.substring(0, 8),
    }.toList();
    if (need.isNotEmpty || wrNeed.isNotEmpty) {
      try {
        final r = await api.post('/v1/safety/lookup', {'prefixes': need, 'wr': wrNeed});
        final all = ((r['hashes'] as List?) ?? const []).cast<String>();
        final wr = ((r['wr'] as List?) ?? const []).cast<String>();
        final src = (r['src'] as Map?) ?? const {};
        for (final e in src.entries) {
          _srcOf['${e.key}'] = ((e.value as List?) ?? const []).map((x) => '$x').toList();
        }
        if (_srcOf.length > 20000) _srcOf.clear();
        for (final p in need) {
          _cache[p] = (at: now, hashes: [for (final h in all) if (h.startsWith(p)) h]);
        }
        for (final p in wrNeed) {
          _wrCache[p] = (at: now, hashes: [for (final h in wr) if (h.startsWith(p)) h]);
        }
      } catch (_) {
        return {}; // offline – ohne Sperrliste weiter
      }
    }
    final out = <String>{};
    void note(String host, String h, String fallback) {
      out.add(host);
      (_hostSources[host] ??= <String>{}).addAll(_srcOf[h] ?? [fallback]);
    }

    for (final x in hashed) {
      if (_cache[x.hash.substring(0, 8)]?.hashes.contains(x.hash.substring(0, 32)) ?? false) note(x.host, x.hash.substring(0, 32), 'angaro');
    }
    for (final x in wrHashed) {
      if (_wrCache[x.hash.substring(0, 8)]?.hashes.contains(x.hash) ?? false) note(x.host, x.hash, 'google');
    }
    if (_hostSources.length > 5000) _hostSources.clear();
    return out;
  }

  /// Dokument-ID für die gemerkten Bankverbindungen eines Absenders (Hash – der Server sieht keine Adresse)
  static String ibanDocId(String addr) => sha256hex('iban:${addr.trim().toLowerCase()}').substring(0, 32);
}
