// Sender Guard (Angaro Pro): Mails von unbekannten Absendern warten im Ordner „Sender Guard“, bis man sie
// durchlässt. Ein Schalter für alle Postfächer. Einstellung „sender_guard“ (wie im Webmailer, web/lib/sender-guard.ts).

/// Fester Ordnername am Server (wie „Quarantine“) – in allen Sprachen gleich
const senderGuardFolder = 'Sender Guard';

bool isSenderGuardPath(String path, [String? name]) =>
    name == senderGuardFolder || RegExp(r'(^|[./])Sender Guard$').hasMatch(path);

class GuardPrefs {
  const GuardPrefs({this.on = false, this.since = 0, this.allow = const {}, this.seeded = false});

  final bool on;
  /// eingeschaltet seit (ms) – ältere Mails bleiben, wo sie sind
  final int since;
  /// durchgelassene Adressen (klein) → seit
  final Map<String, int> allow;
  /// bisherige Absender/Empfänger schon übernommen
  final bool seeded;

  factory GuardPrefs.fromJson(Map<String, dynamic> j) => GuardPrefs(
        on: j['on'] == true,
        since: (j['since'] as num?)?.toInt() ?? 0,
        allow: {
          if (j['allow'] is Map)
            for (final e in (j['allow'] as Map).entries)
              if (e.value is num) e.key.toString(): (e.value as num).toInt(),
        },
        seeded: j['seeded'] == true,
      );

  Map<String, Object?> toJson() => {'on': on, 'since': since, 'allow': allow, 'seeded': seeded};

  GuardPrefs copyWith({bool? on, int? since, Map<String, int>? allow, bool? seeded}) =>
      GuardPrefs(on: on ?? this.on, since: since ?? this.since, allow: allow ?? this.allow, seeded: seeded ?? this.seeded);

  /// Adressen zulassen; gibt dieselbe Instanz zurück, wenn sich nichts ändert
  GuardPrefs allowAll(Iterable<String?> emails) {
    final next = {...allow};
    var changed = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in emails) {
      if (e == null || !e.contains('@')) continue;
      final k = e.trim().toLowerCase();
      if (!next.containsKey(k)) {
        next[k] = now;
        changed = true;
      }
    }
    return changed ? copyWith(allow: next) : this;
  }

  GuardPrefs disallow(String email) => copyWith(allow: {...allow}..remove(email.trim().toLowerCase()));

  /// Muss diese Mail warten? Nie: eigene Adressen, Antworten, Kontakte, Durchgelassene, Blockierte (Spam),
  /// schon gelesene und Mails von vor dem Einschalten. Gleiche Regeln wie shouldHold in web/lib/sender-guard.ts.
  bool shouldHold({
    required String fromEmail,
    required DateTime date,
    required bool seen,
    required bool reply,
    required bool Function(String email) known,
  }) {
    if (!on) return false;
    final from = fromEmail.trim().toLowerCase();
    if (from.isEmpty || !from.contains('@')) return false;
    if (seen || reply || date.millisecondsSinceEpoch < since) return false;
    if (allow.containsKey(from) || known(from)) return false;
    return true;
  }
}
