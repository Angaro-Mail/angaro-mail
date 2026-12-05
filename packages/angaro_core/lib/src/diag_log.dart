/// Kurzes Protokoll der letzten Fehler im Speicher (für „Problem melden“).
/// Nur auf dem Gerät, geht beim Beenden verloren. Adressen und Geheimnisse werden sofort entfernt.
class DiagLog {
  DiagLog._();

  static const _max = 60;
  static final _entries = <({DateTime at, String text})>[];

  static void add(String text) {
    final t = scrub(text);
    if (t.isEmpty) return;
    // gleiche Meldung direkt hintereinander nur einmal
    if (_entries.isNotEmpty && _entries.last.text == t) return;
    _entries.add((at: DateTime.now(), text: t.length > 400 ? '${t.substring(0, 400)} …' : t));
    if (_entries.length > _max) _entries.removeAt(0);
  }

  /// Neueste zuerst, als „HH:MM:SS Meldung“
  static List<String> recent() => [
        for (final e in _entries.reversed)
          '${e.at.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} ${e.text}',
      ];

  static void clear() => _entries.clear();

  static final _email = RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+');
  static final _secret = RegExp(r'\b(Bearer|token|password|passwort|pass|key|secret)([=:\s]+)\S+', caseSensitive: false);
  static final _userinfo = RegExp(r'://[^@\s/]*@');

  /// E-Mail-Adressen, Tokens und Passwörter aus einem Text entfernen
  static String scrub(String s) => s
      .replaceAll(_email, '<email>')
      .replaceAllMapped(_secret, (m) => '${m[1]}${m[2]}***')
      .replaceAll(_userinfo, '://***@')
      .trim();
}
