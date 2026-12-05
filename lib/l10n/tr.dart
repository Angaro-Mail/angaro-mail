import 'en.dart';
import 'langs/it.dart';
import 'langs/fr.dart';
import 'langs/es.dart';
import 'langs/pt.dart';
import 'langs/nl.dart';
import 'langs/pl.dart';
import 'langs/tr.dart';
import 'langs/uk.dart';
import 'langs/cs.dart';
import 'langs/sv.dart';
import 'langs/da.dart';


/// Übersetzung der App-Texte.
///
/// Im Code steht der deutsche Text; [tr] liefert ihn in der aktiven Sprache.
/// Platzhalter in geschweiften Klammern: `tr('Hallo {name}', {'name': n})`.
/// Weitere Sprachen: eine Datei wie `en.dart` anlegen und in [Tr.tables] eintragen.
/// `dart run tool/check_translations.dart` prüft, dass keine Übersetzung fehlt.
class Tr {
  Tr._();

  /// Aktive Sprache (wird beim Start aus der Gerätesprache gesetzt).
  static String lang = 'de';

  /// Gleiche Sprachen wie angaro.io
  static const supported = ['de', 'en', 'it', 'fr', 'es', 'pt', 'nl', 'pl', 'tr', 'uk', 'cs', 'sv', 'da'];

  static Map<String, Map<String, String>> tables = {
    'en': en, 'it': itTexts, 'fr': frTexts, 'es': esTexts, 'pt': ptTexts, 'nl': nlTexts, 'pl': plTexts,
    'tr': trTexts, 'uk': ukTexts, 'cs': csTexts, 'sv': svTexts, 'da': daTexts,
  };

  /// Unterstützte Sprache des Geräts, sonst Englisch (internationaler Standard).
  static String resolve(String languageCode) {
    final c = languageCode.toLowerCase().split(RegExp('[-_]')).first;
    return supported.contains(c) ? c : 'en';
  }

  static bool get isGerman => lang == 'de';
}

String tr(String de, [Map<String, Object?> args = const {}]) {
  // Fehlende Übersetzung → Englisch → Deutsch. „Text|Zusammenhang“: gleicher deutscher Text,
  // aber eigene Übersetzung (z. B. „Zusagen|Termin“ = annehmen, „Zusagen“ = Reiter).
  final shown = de.contains('|') ? de.substring(0, de.indexOf('|')) : de;
  var s = Tr.lang == 'de' ? shown : (Tr.tables[Tr.lang]?[de] ?? en[de] ?? shown);
  if (args.isNotEmpty) {
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  }
  return s;
}

/// Einzahl/Mehrzahl: `trN(n, '1 Anhang', '{n} Anhänge')`.
String trN(int n, String one, String many) => n == 1 ? tr(one, {'n': n}) : tr(many, {'n': n});

/// Zahl mit Tausendertrennzeichen der aktiven Sprache (1.234 · 1,234 · 1 234)
String groupDigits(int n) {
  final sep = switch (Tr.lang) {
    'en' => ',',
    'fr' || 'pl' || 'uk' || 'cs' || 'sv' => '\u202f',
    _ => '.',
  };
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(sep);
    b.write(s[i]);
  }
  return b.toString();
}
