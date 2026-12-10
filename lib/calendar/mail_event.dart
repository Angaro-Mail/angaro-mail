// Termin in einer Mail erkennen: angehängte .ics-Datei oder eine Terminbestätigung im Text
// („Ihr Termin am 12.12.2026 um 10:30 ist bestätigt“). Daraus wird ein Termin-Entwurf, den der
// Kalender-Editor zum Prüfen öffnet – eingetragen wird erst nach „Speichern“.
import 'calendar_data.dart';

/// Ersten Termin (VEVENT) aus einer .ics-Datei lesen. Zeiten mit TZID gelten als Ortszeit des Geräts.
CalEvent? eventFromIcs(String ics) {
  // gefaltete Zeilen zusammenfügen (Fortsetzung beginnt mit Leerzeichen oder Tab)
  final lines = ics.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n[ \t]'), '').split('\n');
  var inEvent = false;
  String? uid, summary, location, description, url, method, status;
  ({int ms, String? date})? start, end;
  CalPerson? organizer;
  for (final raw in lines) {
    final line = raw.trimRight();
    if (line.startsWith('METHOD:')) method = line.substring(7).trim().toUpperCase();
    if (line == 'BEGIN:VEVENT') {
      if (start != null) break; // nur den ersten Termin
      inEvent = true;
      continue;
    }
    if (line == 'END:VEVENT') {
      inEvent = false;
      continue;
    }
    if (!inEvent) continue;
    final colon = _valueColon(line);
    if (colon < 0) continue;
    final head = line.substring(0, colon);
    final value = line.substring(colon + 1);
    final parts = head.split(';');
    final name = parts.first.toUpperCase();
    final params = {for (final p in parts.skip(1)) if (p.contains('=')) p.substring(0, p.indexOf('=')).toUpperCase(): p.substring(p.indexOf('=') + 1)};
    switch (name) {
      case 'UID':
        uid = value.trim();
      case 'SUMMARY':
        summary = _unescape(value);
      case 'LOCATION':
        location = _unescape(value);
      case 'DESCRIPTION':
        description = _unescape(value);
      case 'URL':
        url = value.trim();
      case 'STATUS':
        status = value.trim().toUpperCase();
      case 'DTSTART':
        start = _icsTime(value.trim(), params);
      case 'DTEND':
        end = _icsTime(value.trim(), params);
      case 'ORGANIZER':
        final mail = value.replaceFirst(RegExp('^mailto:', caseSensitive: false), '').trim();
        organizer = CalPerson(_unescape(params['CN']?.replaceAll('"', '') ?? ''), mail.toLowerCase());
    }
  }
  if (start == null || method == 'CANCEL' || status == 'CANCELLED') return null;
  final s = start;
  final allDay = s.date != null;
  var e = end;
  if (e == null || e.ms <= s.ms) {
    e = allDay ? (ms: s.ms + 86400000, date: _dayKey(DateTime.fromMillisecondsSinceEpoch(s.ms).add(const Duration(days: 1)))) : (ms: s.ms + 3600000, date: null);
  }
  return CalEvent(
    uid: (uid != null && uid.isNotEmpty) ? uid : newEventUid(),
    summary: summary ?? '',
    allDay: allDay,
    startDate: s.date,
    endDate: allDay ? e.date : null,
    start: s.ms,
    end: e.ms,
    location: location ?? '',
    description: description ?? '',
    organizer: organizer,
    url: url,
  );
}

/// Doppelpunkt zwischen Name/Parametern und Wert (nicht der in „mailto:“ oder in Anführungszeichen)
int _valueColon(String line) {
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') quoted = !quoted;
    if (ch == ':' && !quoted) return i;
  }
  return -1;
}

String _unescape(String v) => v.replaceAll(r'\n', '\n').replaceAll(r'\N', '\n').replaceAll(r'\,', ',').replaceAll(r'\;', ';').replaceAll(r'\\', r'\').trim();

String _dayKey(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

({int ms, String? date})? _icsTime(String v, Map<String, String> params) {
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$').firstMatch(v);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  if (m[4] == null || params['VALUE']?.toUpperCase() == 'DATE') {
    final day = DateTime(y, mo, d);
    return (ms: day.millisecondsSinceEpoch, date: _dayKey(day));
  }
  final h = int.parse(m[4]!), mi = int.parse(m[5]!), se = int.parse(m[6] ?? '0');
  final t = m[7] == 'Z' ? DateTime.utc(y, mo, d, h, mi, se) : DateTime(y, mo, d, h, mi, se);
  return (ms: t.millisecondsSinceEpoch, date: null);
}

// ------------------------------------------------------------ Terminbestätigung im Text

final _confirm = RegExp(
    r'bestätig|confirm|confermat|confirmad|confirmé|bevestig|potwierdz|onaylan|підтвердж|potvrz|bekräft|bekræft|gebucht|booked|reserviert|reserved',
    caseSensitive: false);
final _kind = RegExp(
    r'termin|appointment|buchung|booking|reservierung|reservation|tisch|table|sprechstunde|behandlung|besichtigung|'
    r'appuntamento|prenotazione|rendez-vous|réservation|cita|reserva|marcação|afspraak|reservering|wizyta|rezerwacja|randevu|rezervasyon|'
    r'запис|бронювання|schůzk|rezervac|bokning|tid hos|aftale|booking',
    caseSensitive: false);

const _months = {
  'januar': 1, 'jänner': 1, 'jaenner': 1, 'january': 1, 'jan': 1,
  'februar': 2, 'feber': 2, 'february': 2, 'feb': 2,
  'märz': 3, 'maerz': 3, 'march': 3, 'mär': 3, 'mar': 3,
  'april': 4, 'apr': 4,
  'mai': 5, 'may': 5,
  'juni': 6, 'june': 6, 'jun': 6,
  'juli': 7, 'july': 7, 'jul': 7,
  'august': 8, 'aug': 8,
  'september': 9, 'sept': 9, 'sep': 9,
  'oktober': 10, 'october': 10, 'okt': 10, 'oct': 10,
  'november': 11, 'nov': 11,
  'dezember': 12, 'december': 12, 'dez': 12, 'dec': 12,
};

/// Terminbestätigung erkennen und Datum/Uhrzeit aus dem Text lesen. Nur zukünftige Termine (ab heute).
CalEvent? eventFromText(String subject, String text, {DateTime? now}) {
  final head = '$subject\n${text.length > 1500 ? text.substring(0, 1500) : text}';
  if (!_confirm.hasMatch(head) || !_kind.hasMatch(head)) return null;
  final when = findDateTime(text.length > 4000 ? text.substring(0, 4000) : text, now: now) ?? findDateTime(subject, now: now);
  if (when == null) return null;
  final start = when.time ?? DateTime(when.day.year, when.day.month, when.day.day);
  final allDay = when.time == null;
  final loc = RegExp(r'^(?:\s*)(?:Ort|Adresse|Location|Address|Wo|Where)\s*:\s*(.{3,120})$', caseSensitive: false, multiLine: true).firstMatch(text)?[1]?.trim();
  return CalEvent(
    uid: newEventUid(),
    summary: subject.replaceFirst(RegExp(r'^\s*((re|aw|fwd?|wg)\s*:\s*)+', caseSensitive: false), '').trim(),
    allDay: allDay,
    startDate: allDay ? _dayKey(start) : null,
    endDate: allDay ? _dayKey(start.add(const Duration(days: 1))) : null,
    start: start.millisecondsSinceEpoch,
    end: allDay ? start.add(const Duration(days: 1)).millisecondsSinceEpoch : start.add(Duration(minutes: when.minutes ?? 60)).millisecondsSinceEpoch,
    location: loc ?? '',
  );
}

/// Erstes Datum (mit Uhrzeit, falls vorhanden) im Text: 12.12.2026, 12. Dezember 2026, 2026-12-12, December 12, 2026 –
/// jeweils mit „um 10:30“, „10.30 Uhr“, „10:30–11:15“ oder „at 3:30 pm“.
({DateTime day, DateTime? time, int? minutes})? findDateTime(String text, {DateTime? now}) {
  final today = DateTime(now?.year ?? DateTime.now().year, now?.month ?? DateTime.now().month, now?.day ?? DateTime.now().day);
  const timeRe = r'(?:\s*(?:,|um|at|ab|von|from|à|alle|a las|om|o|saat|о|v|kl\.?|klokken)?\s*(\d{1,2})[:.](\d{2})\s*(am|pm|uhr|h)?(?:\s*(?:-|–|bis|to)\s*(\d{1,2})[:.](\d{2}))?)?';
  final patterns = <(RegExp, DateTime? Function(RegExpMatch))>[
    (RegExp(r'\b(\d{1,2})\.\s?(\d{1,2})\.\s?(\d{4}|\d{2})\b' + timeRe, caseSensitive: false), (m) {
      final y = int.parse(m[3]!);
      return _date(y < 100 ? 2000 + y : y, int.parse(m[2]!), int.parse(m[1]!));
    }),
    (RegExp(r'\b(\d{1,2})\.?\s+([A-Za-zÄÖÜäöüé]{3,10})\.?\s+(\d{4})\b' + timeRe, caseSensitive: false), (m) {
      final mo = _months[m[2]!.toLowerCase()];
      return mo == null ? null : _date(int.parse(m[3]!), mo, int.parse(m[1]!));
    }),
    (RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b' + timeRe, caseSensitive: false), (m) => _date(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))),
    (RegExp(r'\b([A-Za-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})\b' + timeRe, caseSensitive: false), (m) {
      final mo = _months[m[1]!.toLowerCase()];
      return mo == null ? null : _date(int.parse(m[3]!), mo, int.parse(m[2]!));
    }),
  ];
  ({DateTime day, DateTime? time, int? minutes})? best;
  var bestAt = 1 << 30;
  for (final (re, toDay) in patterns) {
    for (final m in re.allMatches(text)) {
      final day = toDay(m);
      if (day == null || day.isBefore(today) || day.difference(today).inDays > 800) continue;
      if (m.start >= bestAt) break;
      final n = m.groupCount;
      DateTime? time;
      int? minutes;
      final hs = m[n - 4], ms = m[n - 3], ap = m[n - 2]?.toLowerCase();
      if (hs != null && ms != null) {
        var h = int.parse(hs);
        final mi = int.parse(ms);
        if (ap == 'pm' && h < 12) h += 12;
        if (ap == 'am' && h == 12) h = 0;
        if (h < 24 && mi < 60) {
          time = DateTime(day.year, day.month, day.day, h, mi);
          final eh = m[n - 1], em = m[n];
          if (eh != null && em != null) {
            final end = DateTime(day.year, day.month, day.day, int.parse(eh), int.parse(em));
            if (end.isAfter(time)) minutes = end.difference(time).inMinutes;
          }
        }
      }
      best = (day: day, time: time, minutes: minutes);
      bestAt = m.start;
      break;
    }
  }
  return best;
}

DateTime? _date(int y, int m, int d) {
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final t = DateTime(y, m, d);
  return t.month == m ? t : null;
}

// ------------------------------------------------------------------ PEYK
// Termin bzw. Zahlungserinnerung, die PEYK aus der Mail gelesen hat – als Entwurf für den Kalender-Editor
// (gleich wie im Webmailer, web/lib/cal/aiEvent.ts). Datum und Uhrzeit sind Ortszeit.

DateTime? _localAt(String day, [String hm = '00:00']) {
  final d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(day);
  final t = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(hm);
  if (d == null || t == null) return null;
  return DateTime(int.parse(d[1]!), int.parse(d[2]!), int.parse(d[3]!), int.parse(t[1]!), int.parse(t[2]!));
}

/// Termin aus PEYK; null, wenn das Datum nicht lesbar ist
CalEvent? eventFromAi({required String title, required String date, String? start, String? end, String? endDate, String? location, String description = ''}) {
  if (start != null) {
    final s = _localAt(date, start);
    if (s == null) return null;
    var e = end == null ? null : _localAt(endDate ?? date, end);
    if (e == null || !e.isAfter(s)) e = s.add(const Duration(hours: 1));
    return CalEvent(uid: newEventUid(), summary: title, start: s.millisecondsSinceEpoch, end: e.millisecondsSinceEpoch, location: location ?? '', description: description);
  }
  final s = _localAt(date);
  if (s == null) return null;
  final last = (endDate != null && endDate.compareTo(date) >= 0 ? _localAt(endDate) : null) ?? s;
  final next = DateTime(last.year, last.month, last.day + 1);
  return CalEvent(
    uid: newEventUid(),
    summary: title,
    allDay: true,
    startDate: _dayKey(s),
    endDate: _dayKey(next),
    start: s.millisecondsSinceEpoch,
    end: next.millisecondsSinceEpoch,
    location: location ?? '',
    description: description,
  );
}

/// Zahlungserinnerung am Fälligkeitstag (vorbei oder ohne Fälligkeit: morgen) um 9:00, Erinnerung zu Beginn
CalEvent reminderFromInvoice({required String title, String? due, required List<String> lines, DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = _dayKey(n);
  final day = due != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(due) && due.compareTo(today) >= 0 ? due : _dayKey(DateTime(n.year, n.month, n.day + 1));
  final s = _localAt(day, '09:00')!;
  return CalEvent(
    uid: newEventUid(),
    summary: title,
    start: s.millisecondsSinceEpoch,
    end: s.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
    description: lines.where((l) => l.isNotEmpty).join('\n'),
    alarms: [0],
  );
}

/// Heutiges Datum als JJJJ-MM-TT (Ortszeit) – für PEYK, damit „morgen“ oder „Dienstag“ stimmt
String localToday([DateTime? now]) => _dayKey(now ?? DateTime.now());
