// Google Web Risk: Link → Ausdrücke (Host-Varianten × Pfad-Varianten) nach den Regeln von Google.
// Gleiche Regeln wie web/lib/mail/webrisk-expr.ts (gemeinsame Fälle: web/test/webrisk-vectors.json).
// Davon geht nur der SHA-256-Präfix (4 Byte) an Angaro Cloud.

import 'dart:convert';

abstract final class WebRiskExpr {
  static String _bytes(String s) => String.fromCharCodes(utf8.encode(s));

  static String _unescapeAll(String s) {
    final re = RegExp('%([0-9a-fA-F]{2})');
    for (var i = 0; i < 20; i++) {
      final n = s.replaceAllMapped(re, (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
      if (n == s) break;
      s = n;
    }
    return s;
  }

  static String _escape(String s) => s.replaceAllMapped(RegExp(r'[\x00-\x20\x7f-\xff#%]'),
      (m) => '%${m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(2, '0')}');

  /// Kanonische Form: (Host, Pfad, Abfrage oder null) – null, wenn kein http(s)-Link
  static (String, String, String?)? canonical(String url) {
    var u = _bytes(url.trim()).replaceAll(RegExp(r'[\t\r\n]'), '');
    final f = u.indexOf('#');
    if (f >= 0) u = u.substring(0, f);
    final m = RegExp(r'^(https?)://([^/?]*)([^?]*)(?:\?(.*))?$', caseSensitive: false).firstMatch(u);
    if (m == null) return null;
    var host = _unescapeAll(m[2]!);
    host = host
        .substring(host.lastIndexOf('@') + 1)
        .replaceAll(RegExp(r':\d*$'), '')
        .replaceAllMapped(RegExp('[A-Z]'), (x) => x[0]!.toLowerCase())
        .replaceAll(RegExp(r'^\.+|\.+$'), '')
        .replaceAll(RegExp(r'\.{2,}'), '.');
    if (host.isEmpty) return null;
    var path = _unescapeAll((m[3] ?? '').isEmpty ? '/' : m[3]!);
    if (!path.startsWith('/')) path = '/$path';
    final out = <String>[];
    final segs = path.split('/');
    for (var i = 0; i < segs.length; i++) {
      final seg = segs[i];
      if (seg == '.') {
        if (i == segs.length - 1) out.add('');
        continue;
      }
      if (seg == '..') {
        if (out.length > 1) out.removeLast();
        if (i == segs.length - 1) out.add('');
        continue;
      }
      if (seg.isEmpty && i > 0 && i < segs.length - 1) continue;
      out.add(seg);
    }
    path = out.join('/');
    if (path.isEmpty) path = '/';
    if (!path.startsWith('/')) path = '/$path';
    final query = m[4];
    return (_escape(host), _escape(path), query == null ? null : _escape(_unescapeAll(query)));
  }

  /// Alle Ausdrücke eines Links, z. B. „a.b.example.com/x/y.html“, „example.com/“ …
  static List<String> expressions(String url) {
    final c = canonical(url);
    if (c == null) return const [];
    final (host, path, query) = c;
    final hosts = [host];
    if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) {
      final all = host.split('.');
      final parts = all.length > 5 ? all.sublist(all.length - 5) : all;
      for (var k = 0; k < parts.length - 1 && hosts.length < 5; k++) {
        final h = parts.sublist(k).join('.');
        if (!hosts.contains(h)) hosts.add(h);
      }
    }
    final paths = <String>[];
    if (query != null) paths.add('$path?$query');
    paths.add(path);
    final s = path.split('/');
    final segs = s.length > 2 ? s.sublist(1, s.length - 1) : <String>[];
    var acc = '/';
    for (var i = 0; i <= segs.length && paths.length < 6; i++) {
      if (!paths.contains(acc)) paths.add(acc);
      if (i < segs.length) acc += '${segs[i]}/';
      if (i >= 3) break;
    }
    final res = <String>[];
    for (final h in hosts) {
      for (final p in paths) {
        final e = h + p;
        if (!res.contains(e)) res.add(e);
      }
    }
    return res;
  }
}
