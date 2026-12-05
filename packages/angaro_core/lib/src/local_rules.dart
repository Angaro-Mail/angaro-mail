import 'models.dart';

/// Regeln, die Angaro selbst anwendet – für Mailserver ohne Sieve. Gleiches JSON wie die
/// Server-Regeln (Einstellungen → Regeln): match all/any, Bedingungen auf from/to/subject mit
/// contains/is/not_contains, Aktionen fileinto/seen/flag/stop. Weiterleiten geht nur am Server.
/// Gespeichert verschlüsselt in den Einstellungen („localRules“, je Konto-Adresse).
class LocalRuleActions {
  LocalRuleActions({this.fileinto, this.seen = false, this.flag = false});

  String? fileinto;
  bool seen;
  bool flag;

  bool get isEmpty => fileinto == null && !seen && !flag;
}

class LocalRules {
  LocalRules._();

  static bool _cond(Map<String, Object?> c, MessageSummary m) {
    final value = (c['value'] as String? ?? '').trim().toLowerCase();
    if (value.isEmpty) return false;
    final hay = switch (c['field']) {
      'from' => ['${m.from.email} ${m.from.name ?? ''}'.toLowerCase()],
      'to' => [for (final a in [...m.to, ...m.cc]) '${a.email} ${a.name ?? ''}'.toLowerCase()],
      _ => [m.subject.toLowerCase()],
    };
    final isField = c['field'] == 'from' || c['field'] == 'to';
    return switch (c['op']) {
      'is' => hay.any((h) => isField ? h.split(' ').first == value : h.trim() == value),
      'not_contains' => !hay.any((h) => h.contains(value)),
      _ => hay.any((h) => h.contains(value)),
    };
  }

  static bool matches(Map<String, Object?> rule, MessageSummary m) {
    if (rule['enabled'] == false) return false;
    final conds = [for (final c in (rule['conds'] as List? ?? const [])) if (c is Map) c.cast<String, Object?>()];
    final used = conds.where((c) => (c['value'] as String? ?? '').trim().isNotEmpty).toList();
    if (used.isEmpty) return false;
    return rule['match'] == 'any' ? used.any((c) => _cond(c, m)) : used.every((c) => _cond(c, m));
  }

  /// Was mit einer neuen Mail geschehen soll (der Reihe nach, bis „Danach keine weiteren Regeln“)
  static LocalRuleActions evaluate(List<Object?> rules, MessageSummary m) {
    final out = LocalRuleActions();
    for (final r in rules) {
      if (r is! Map) continue;
      final rule = r.cast<String, Object?>();
      if (!matches(rule, m)) continue;
      final a = (rule['actions'] as Map?)?.cast<String, Object?>() ?? const {};
      final into = a['fileinto'] as String?;
      if (out.fileinto == null && into != null && into.isNotEmpty) out.fileinto = into;
      if (a['seen'] == true) out.seen = true;
      if (a['flag'] == true) out.flag = true;
      if (a['stop'] == true) break;
    }
    return out;
  }
}
