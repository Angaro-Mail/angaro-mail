// Safety Check in den Apps: Sperrliste bekannter Phishing-Domains (wie im Webmailer, web/lib/safety.ts).
// Abgefragt werden nur die ersten 8 Zeichen des SHA-256-Werts – Angaro Cloud erfährt keine Links.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show SHA256Digest;

import 'cloud/cloud_api.dart';
import 'trust.dart';

abstract final class SafetyLookup {
  static String sha256hex(String s) =>
      [for (final b in SHA256Digest().process(Uint8List.fromList(utf8.encode(s)))) b.toRadixString(16).padLeft(2, '0')].join();

  // Präfix → bekannte Werte (32 Zeichen), 6 Stunden gemerkt
  static final _cache = <String, ({DateTime at, List<String> hashes})>{};

  /// Welche dieser Hosts (oder ihre übergeordneten Domains) stehen auf der Sperrliste?
  static Future<Set<String>> blockedHosts(CloudApi api, Iterable<String> hosts) async {
    final cands = {for (final h in hosts) ...TrustInfo.hostCandidates(h)}.take(300).toList();
    if (cands.isEmpty) return {};
    final hashed = [for (final h in cands) (host: h, hash: sha256hex(h))];
    final now = DateTime.now();
    final need = {
      for (final x in hashed)
        if (_cache[x.hash.substring(0, 8)] == null || now.difference(_cache[x.hash.substring(0, 8)]!.at) > const Duration(hours: 6))
          x.hash.substring(0, 8),
    }.toList();
    if (need.isNotEmpty) {
      try {
        final r = await api.post('/v1/safety/lookup', {'prefixes': need});
        final all = ((r['hashes'] as List?) ?? const []).cast<String>();
        for (final p in need) {
          _cache[p] = (at: now, hashes: [for (final h in all) if (h.startsWith(p)) h]);
        }
      } catch (_) {
        return {}; // offline – ohne Sperrliste weiter
      }
    }
    return {
      for (final x in hashed)
        if (_cache[x.hash.substring(0, 8)]?.hashes.contains(x.hash.substring(0, 32)) ?? false) x.host,
    };
  }

  /// Dokument-ID für die gemerkten Bankverbindungen eines Absenders (Hash – der Server sieht keine Adresse)
  static String ibanDocId(String addr) => sha256hex('iban:${addr.trim().toLowerCase()}').substring(0, 32);
}
