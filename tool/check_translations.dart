// Prüft, dass jeder Text mit tr('…') / trN(…) eine englische Übersetzung hat
// und dass die Platzhalter übereinstimmen.
//
//   dart run tool/check_translations.dart          → Prüfung (Exit 1 bei Fehlern)
//   dart run tool/check_translations.dart --list   → fehlende Schlüssel ausgeben
import 'dart:convert';
import 'dart:io';

import 'package:angaro/l10n/en.dart';
import 'package:angaro/l10n/tr.dart' show Tr;

final _call = RegExp(r"""\btr\(\s*'((?:[^'\\]|\\.)*)'""");
final _plural = RegExp(r"""\btrN\([^,]+,\s*'((?:[^'\\]|\\.)*)'\s*,\s*'((?:[^'\\]|\\.)*)'""");
final _placeholder = RegExp(r'\{(\w+)\}');

void main(List<String> args) {
  final keys = <String>{};
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart') || f.path.contains('l10n${Platform.pathSeparator}')) continue;
    final src = f.readAsStringSync();
    for (final m in _call.allMatches(src)) {
      keys.add(_unescape(m.group(1)!));
    }
    for (final m in _plural.allMatches(src)) {
      keys
        ..add(_unescape(m.group(1)!))
        ..add(_unescape(m.group(2)!));
    }
  }
  final missing = keys.where((k) => !en.containsKey(k)).toList()..sort();
  final unused = en.keys.where((k) => !keys.contains(k)).toList()..sort();
  final badPlaceholders = <String>[];
  for (final k in keys.where(en.containsKey)) {
    final a = _placeholder.allMatches(k).map((m) => m.group(1)).toSet();
    final b = _placeholder.allMatches(en[k]!).map((m) => m.group(1)).toSet();
    if (a.length != b.length || !a.containsAll(b)) badPlaceholders.add(k);
  }
  if (args.contains('--list')) {
    stdout.writeln(jsonEncode(missing));
    return;
  }
  stdout.writeln('${keys.length} Texte, ${missing.length} ohne Übersetzung, '
      '${badPlaceholders.length} mit falschen Platzhaltern, ${unused.length} unbenutzt');
  for (final k in missing) {
    stdout.writeln('  fehlt: $k');
  }
  for (final k in badPlaceholders) {
    stdout.writeln('  Platzhalter: $k → ${en[k]}');
  }
  for (final k in unused) {
    stdout.writeln('  unbenutzt: $k');
  }
  // Weitere Sprachen (wie angaro.io): vollständig und mit gleichen Platzhaltern
  var otherErrors = 0;
  for (final MapEntry(key: lang, value: table) in Tr.tables.entries) {
    if (lang == 'en') continue;
    final miss = keys.where((k) => !table.containsKey(k)).toList()..sort();
    final bad = [
      for (final k in keys.where(table.containsKey))
        if (!_samePlaceholders(k, table[k]!)) k,
    ];
    stdout.writeln('$lang: ${miss.length} fehlen, ${bad.length} mit falschen Platzhaltern');
    for (final k in miss.take(20)) {
      stdout.writeln('  fehlt: $k');
    }
    for (final k in bad) {
      stdout.writeln('  Platzhalter: $k → ${table[k]}');
    }
    otherErrors += miss.length + bad.length;
  }
  if (missing.isNotEmpty || badPlaceholders.isNotEmpty || otherErrors > 0) exit(1);
}

String _unescape(String s) => s.replaceAll(r"\'", "'").replaceAll(r'\n', '\n').replaceAll(r'\\', '\\');

bool _samePlaceholders(String a, String b) {
  final x = _placeholder.allMatches(a).map((m) => m.group(1)).toSet();
  final y = _placeholder.allMatches(b).map((m) => m.group(1)).toSet();
  return x.length == y.length && x.containsAll(y);
}
