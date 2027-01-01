import 'dart:async';
import 'dart:convert';

import 'mail_store.dart';

/// Schutz-Statistik (wie im Webmailer, web/lib/protect.ts): nur Summen je Tag – blockierte Zählpixel,
/// entfernte Skripte, Safety Check (auffällig, Gefahr). Keine Absender, Betreffe oder Kennungen.
class ProtectStats {
  ProtectStats(this.store);

  final MailStore store;

  static final _img = RegExp(r'<img\b[^>]*>', caseSensitive: false);
  static final _remote = RegExp(r'''src\s*=\s*["']?\s*(https?:)?//([^"'\s>]*)''', caseSensitive: false);
  static final _tiny = RegExp(r'''\b(width|height)\s*=\s*["']?\s*[0-3]\b|display\s*:\s*none|visibility\s*:\s*hidden|(^|[;\s"'])(width|height)\s*:\s*[0-3]px''', caseSensitive: false);
  static final _trackUrl = RegExp(r'track|pixel|beacon|/open[./?]|/o\.gif|/t\.gif|/wf/open', caseSensitive: false);
  static final _script = RegExp(r'<script\b', caseSensitive: false);

  /// Zählpixel (winzige/unsichtbare oder typische Tracking-Bilder) und Skripte im Original-HTML
  static (int, int) count(String? html) {
    if (html == null || html.isEmpty) return (0, 0);
    var trackers = 0;
    for (final m in _img.allMatches(html)) {
      final tag = m.group(0)!;
      final src = _remote.firstMatch(tag);
      if (src == null) continue;
      if (_tiny.hasMatch(tag) || _trackUrl.hasMatch(src.group(2) ?? '')) trackers++;
    }
    return (trackers, _script.allMatches(html).length);
  }

  static String _today() => DateTime.now().toUtc().toIso8601String().substring(0, 10);

  Map<String, Object?> _read() {
    try {
      return (jsonDecode(store.kvGet('protect.stats') ?? '{}') as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  /// Einmal je Mail zählen (nur ein kurzer Hash der lokalen Kennung bleibt auf dem Gerät)
  /// [warned] = Safety Check gelb (auffällig), [danger] = rot (Gefahr)
  void countMail(String key, {int trackers = 0, int scripts = 0, bool warned = false, bool danger = false, int links = 0}) {
    if (trackers == 0 && scripts == 0 && !warned && !danger && links == 0) return;
    if (danger) {
      // Für die Widgets: rot markierte Mails (nur die lokale Kennung, die letzten 200)
      final keys = dangerKeys().toList()..remove(key);
      store.kvSet('protect.dangerKeys', jsonEncode([...keys.length > 199 ? keys.sublist(keys.length - 199) : keys, key]));
    }
    final h = key.hashCode;
    final seen = (jsonDecode(store.kvGet('protect.seen') ?? '[]') as List).cast<int>();
    if (seen.contains(h)) return;
    store.kvSet('protect.seen', jsonEncode([...seen.length > 499 ? seen.sublist(seen.length - 499) : seen, h]));
    final all = _read();
    final days = ((all['days'] as Map?) ?? {}).cast<String, Object?>();
    final d = ((days[_today()] as Map?) ?? {'pixels': 0, 'scripts': 0, 'warned': 0}).cast<String, Object?>();
    d['pixels'] = (d['pixels'] as int? ?? 0) + trackers;
    d['scripts'] = (d['scripts'] as int? ?? 0) + scripts;
    d['warned'] = (d['warned'] as int? ?? 0) + (warned ? 1 : 0);
    d['danger'] = (d['danger'] as int? ?? 0) + (danger ? 1 : 0);
    d['links'] = (d['links'] as int? ?? 0) + links;
    days[_today()] = d;
    all['days'] = days;
    store.kvSet('protect.stats', jsonEncode(all));
    // Wochenzähler für den Schutz-Bericht (bleibt auf dem Gerät, unabhängig von der Meldung an die Cloud)
    final w = week();
    w['pixels'] = w['pixels']! + trackers;
    w['scripts'] = w['scripts']! + scripts;
    w['warned'] = w['warned']! + (warned ? 1 : 0);
    w['danger'] = w['danger']! + (danger ? 1 : 0);
    w['links'] = w['links']! + links;
    store.kvSet('protect.week', jsonEncode({'start': weekStart(), ...w}));
  }

  // Bereits gezählte Mails (kurze Hashes): einmal je Programmlauf aus dem Speicher geladen, dann nur noch im Arbeitsspeicher.
  // Neue Zählungen werden gesammelt und erst nach ein paar Sekunden in einem Rutsch gespeichert –
  // so passiert beim Scrollen durch die Liste nichts Teures (kein JSON, keine Datenbank pro Zeile).
  static List<int>? _seenList;
  static Set<int>? _seen;
  static int _pending = 0;
  static Timer? _flushTimer;
  static MailStore? _flushStore;

  /// „Mails geprüft“: einmal je Mail und Gerät, sobald der Safety Check sie bewertet hat –
  /// bei Pro schon in der Liste (nur neue Mails, siehe [recent]), sonst beim Öffnen.
  /// [key] = Konto/Ordner/UID (nur ein kurzer Hash bleibt auf dem Gerät).
  void countChecked(String key) {
    final h = key.hashCode;
    if (_seen == null) {
      try {
        _seenList = (jsonDecode(store.kvGet('protect.checkedSeen') ?? '[]') as List).cast<int>().toList();
      } catch (_) {
        _seenList = [];
      }
      _seen = _seenList!.toSet();
    }
    if (!_seen!.add(h)) return;
    _seenList!.add(h);
    _pending++;
    _flushStore = store;
    _flushTimer ??= Timer(const Duration(seconds: 4), flushChecked);
  }

  /// Gesammelte Zählungen speichern (auch beim Melden an die Cloud und beim Beenden aufrufen)
  static void flushChecked() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final st = _flushStore;
    if (st == null || _pending == 0) return;
    final n = _pending;
    _pending = 0;
    if (_seenList!.length > 3000) {
      _seenList = _seenList!.sublist(_seenList!.length - 3000);
      _seen = _seenList!.toSet();
    }
    try {
      st.kvSet('protect.checkedSeen', jsonEncode(_seenList));
    } catch (e) {
      // Datenbank kurz gesperrt (z. B. Abgleich im Hintergrund) → später erneut
      if (!'$e'.contains('locked') && !'$e'.contains('busy')) rethrow;
      _pending += n;
      _flushTimer ??= Timer(const Duration(seconds: 15), flushChecked);
      return;
    }
    final ps = ProtectStats(st);
    final all = ps._read();
    final days = ((all['days'] as Map?) ?? {}).cast<String, Object?>();
    final d = ((days[_today()] as Map?) ?? {'pixels': 0, 'scripts': 0, 'warned': 0}).cast<String, Object?>();
    d['checked'] = (d['checked'] as int? ?? 0) + n;
    days[_today()] = d;
    all['days'] = days;
    try {
      st.kvSet('protect.stats', jsonEncode(all));
    } catch (e) {
      if (!'$e'.contains('locked') && !'$e'.contains('busy')) rethrow;
      _pending += n;
      _flushTimer ??= Timer(const Duration(seconds: 15), flushChecked);
    }
  }

  /// nur für Tests
  static void resetChecked() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _seen = null;
    _seenList = null;
    _pending = 0;
    _flushStore = null;
  }

  static bool recent(DateTime date) => DateTime.now().difference(date).inHours < 72;

  /// Lokale Kennungen (Konto/Ordner/UID) der Mails, die der Safety Check rot markiert hat
  Set<String> dangerKeys() {
    try {
      return {...(jsonDecode(store.kvGet('protect.dangerKeys') ?? '[]') as List).cast<String>()};
    } catch (_) {
      return {};
    }
  }

  /// Montag der laufenden Woche (Ortszeit) als JJJJ-MM-TT
  static String weekStart([DateTime? now]) {
    final t = now ?? DateTime.now();
    final m = DateTime(t.year, t.month, t.day - (t.weekday - 1));
    return '${m.year}-${m.month.toString().padLeft(2, '0')}-${m.day.toString().padLeft(2, '0')}';
  }

  /// Zähler der laufenden Woche (neue Woche → alles 0)
  Map<String, int> week([DateTime? now]) {
    final out = {'pixels': 0, 'scripts': 0, 'warned': 0, 'danger': 0, 'links': 0};
    try {
      final j = (jsonDecode(store.kvGet('protect.week') ?? '{}') as Map).cast<String, Object?>();
      if (j['start'] != weekStart(now)) return out;
      for (final k in out.keys.toList()) {
        out[k] = (j[k] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    return out;
  }

  /// Zu meldende Tage (höchstens alle 2 Minuten); [sent] nach erfolgreicher Meldung aufrufen
  /// Sender Guard: so viele Mails hat dieses Gerät selbst zurückgehalten (Monatsrückblick, nur die Zahl)
  void countHeld(int n) {
    if (n <= 0) return;
    final all = _read();
    final days = ((all['days'] as Map?) ?? {}).cast<String, Object?>();
    final d = ((days[_today()] as Map?) ?? {'pixels': 0, 'scripts': 0, 'warned': 0}).cast<String, Object?>();
    d['held'] = (d['held'] as int? ?? 0) + n;
    days[_today()] = d;
    all['days'] = days;
    store.kvSet('protect.stats', jsonEncode(all));
  }

  List<Map<String, Object?>>? pending() {
    final all = _read();
    final at = all['sentAt'] as int? ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - at < 2 * 60 * 1000) return null;
    final days = ((all['days'] as Map?) ?? {}).cast<String, Object?>();
    final out = [
      for (final e in days.entries) {'day': e.key, ...(e.value! as Map).cast<String, Object?>()},
    ];
    return out.isEmpty ? null : out;
  }

  void sent() => store.kvSet('protect.stats', jsonEncode({'days': {}, 'sentAt': DateTime.now().millisecondsSinceEpoch}));
}
