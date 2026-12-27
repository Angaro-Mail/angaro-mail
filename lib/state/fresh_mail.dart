/// Während die App läuft angekommene Mails: ihr Rand in der Liste pulsiert beim ersten Anzeigen dreimal
/// (`UnreadGlow.fresh`), alle anderen ungelesenen haben einen ruhigen Rand – wie im Webmailer.
class FreshMail {
  FreshMail._();

  static final Map<String, DateTime> _arrived = {};
  static DateTime? _since;

  /// Beim Start der App aufrufen (Nachholabgleich danach zählt nicht als „gerade angekommen“)
  static void start() => _since ??= DateTime.now();

  static String keyOf(String account, String folder, int uid) => '$account\u001f$folder\u001f$uid';

  /// Neue Mails melden (aus dem Abgleich). Die ersten 15 s nach dem Start zählen nicht – das ist der Nachholabgleich.
  static void note(Iterable<String> keys) {
    final now = DateTime.now();
    if (now.difference(_since ??= now).inSeconds < 15) return;
    _arrived.removeWhere((_, t) => now.difference(t).inMinutes > 10);
    for (final k in keys) {
      _arrived[k] = now;
    }
  }

  /// Einmal abfragen: true, wenn die Mail gerade angekommen ist (danach nicht mehr)
  static bool take(String key) => _arrived.remove(key) != null;
}
