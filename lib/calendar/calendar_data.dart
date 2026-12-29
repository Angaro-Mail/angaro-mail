// Kalender-Daten der App – gleiche Daten wie im Webmailer:
// Angaro-Kalender (Sammlung „events“, verschlüsselt abgeglichen) + Kalender der Mail-Konten
// (CalDAV über angaro.io/api/cal), Einstellungen in „settings/calendar“.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tzlib;

import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../services/home_widgets.dart';
import '../state/app_controller.dart';
import 'holidays.dart';
export 'zones.dart';

const angaroCal = 'angaro';
const angaroColor = Color(0xFF6247FF);

String calKey(String email, String href) => '$email\u001f$href';

/// Eigener Unterkalender im Angaro-Kalender: Kennung `angaro~<id>`
String angaroSubCal(String id) => '$angaroCal~$id';

/// Angaro-Kalender oder einer seiner Unterkalender (lokal, verschlüsselt abgeglichen)
bool isAngaroCal(String calId) => calId == angaroCal || calId.startsWith('$angaroCal~');

/// Unterkalender-Kennung aus `angaro~<id>` (null = Haupt-Kalender)
String? angaroSubOf(String calId) => calId.startsWith('$angaroCal~') ? calId.substring(angaroCal.length + 1) : null;
(String email, String href) splitCal(String id) {
  final i = id.indexOf('\u001f');
  return i < 0 ? (id, '') : (id.substring(0, i), id.substring(i + 1));
}

String angaroIdFor(String uid) {
  final s = uid.replaceAll(RegExp(r'[^\w.@-]'), '_');
  return 'ev-${s.substring(0, math.min(70, s.length))}';
}

/// Adresse eines Termins, den Angaro per CalDAV anlegt (wie am Server)
String hrefFor(String calHref, String uid) {
  final base = Uri.parse(calHref.endsWith('/') ? calHref : '$calHref/');
  return base.resolve('${Uri.encodeComponent(uid.replaceAll(RegExp(r'[^\w.@-]'), '_'))}.ics').toString();
}

String newEventUid() {
  final r = math.Random.secure();
  String h(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  return '${h(8)}-${h(4)}-4${h(3)}-${h(4)}-${h(12)}@angaro.io';
}

Color hexColor(String? hex, [Color fallback = const Color(0xFF5F6B7A)]) {
  final m = RegExp(r'^#?([0-9a-fA-F]{6})').firstMatch(hex ?? '');
  return m == null ? fallback : Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
}

class CalPerson {
  const CalPerson(this.name, this.email, [this.partstat]);

  factory CalPerson.fromJson(Map<String, Object?> j) =>
      CalPerson(j['name'] as String? ?? '', (j['email'] as String? ?? '').toLowerCase(), j['partstat'] as String?);

  final String name;
  final String email;

  /// NEEDS-ACTION, ACCEPTED, DECLINED, TENTATIVE
  final String? partstat;

  Map<String, Object?> toJson() => {'name': name, 'email': email, if (partstat != null) 'partstat': partstat};
}

/// Termin (gleiches JSON wie `CalEvent` im Webmailer)
class CalEvent {
  CalEvent({
    required this.uid,
    this.summary = '',
    this.allDay = false,
    this.startDate,
    this.endDate,
    required this.start,
    required this.end,
    this.location = '',
    this.description = '',
    this.organizer,
    this.attendees = const [],
    this.status,
    this.rrule,
    this.sequence = 0,
    this.recurrenceId,
    this.url,
    this.cal,
    this.alarms = const [],
    this.show,
    this.tz,
    this.exdates = const [],
  });

  factory CalEvent.fromJson(Map<String, Object?> j) => CalEvent(
        uid: j['uid'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        allDay: j['allDay'] == true,
        startDate: j['startDate'] as String?,
        endDate: j['endDate'] as String?,
        start: (j['start'] as num?)?.toInt() ?? 0,
        end: (j['end'] as num?)?.toInt() ?? 0,
        location: j['location'] as String? ?? '',
        description: j['description'] as String? ?? '',
        organizer: j['organizer'] is Map ? CalPerson.fromJson((j['organizer'] as Map).cast()) : null,
        attendees: [for (final a in (j['attendees'] as List? ?? const [])) CalPerson.fromJson((a as Map).cast())],
        status: j['status'] as String?,
        rrule: j['rrule'] as String?,
        sequence: (j['sequence'] as num?)?.toInt() ?? 0,
        recurrenceId: (j['recurrenceId'] as num?)?.toInt(),
        url: j['url'] as String?,
        cal: j['cal'] as String?,
        alarms: [for (final x in (j['alarms'] as List? ?? const [])) if (x is num) x.toInt()],
        show: j['show'] as String?,
        tz: j['tz'] as String?,
        exdates: [for (final x in (j['exdates'] as List? ?? const [])) if (x is num) x.toInt()],
      );

  final String uid;

  /// eigener Unterkalender im Angaro-Kalender (null = Haupt-Kalender)
  String? cal;
  String summary;
  bool allDay;

  /// ganztägig: JJJJ-MM-TT, Ende exklusiv
  String? startDate;
  String? endDate;

  /// mit Uhrzeit: Millisekunden UTC
  int start;
  int end;
  String location;
  String description;
  CalPerson? organizer;
  List<CalPerson> attendees;
  String? status;
  String? rrule;
  int sequence;
  int? recurrenceId;
  String? url;

  /// Erinnerungen: Minuten vor Beginn (0 = zu Beginn)
  List<int> alarms;

  /// Anzeige als: busy, free, tentative, oof (null = beschäftigt)
  String? show;

  /// Zeitzone des Termins (IANA), null = Gerätezeit
  String? tz;

  /// Ausgelassene Vorkommen einer Serie (Beginn in ms)
  List<int> exdates;

  Map<String, Object?> toJson() => {
        'uid': uid,
        'summary': summary,
        'allDay': allDay,
        if (startDate != null) 'startDate': startDate,
        if (endDate != null) 'endDate': endDate,
        'start': start,
        'end': end,
        'location': location,
        'description': description,
        'organizer': organizer?.toJson(),
        'attendees': [for (final a in attendees) a.toJson()],
        'status': status,
        'rrule': rrule,
        'sequence': sequence,
        if (recurrenceId != null) 'recurrenceId': recurrenceId,
        'url': url,
        if (cal != null) 'cal': cal,
        if (alarms.isNotEmpty) 'alarms': alarms,
        if (show != null) 'show': show,
        if (tz != null) 'tz': tz,
        if (exdates.isNotEmpty) 'exdates': exdates,
      };

  CalEvent copy() => CalEvent.fromJson(toJson());

  DateTime get startLocal => allDay && startDate != null ? parseDay(startDate!) : DateTime.fromMillisecondsSinceEpoch(start);
  DateTime get endLocal => allDay && endDate != null ? parseDay(endDate!) : DateTime.fromMillisecondsSinceEpoch(end);

  /// Tage (JJJJ-MM-TT), die der Termin belegt
  List<String> days() {
    final out = <String>[];
    if (allDay && startDate != null) {
      final last = endDate ?? startDate!;
      for (var d = parseDay(startDate!); out.isEmpty || dayKey(d).compareTo(last) < 0; d = DateTime(d.year, d.month, d.day + 1)) {
        out.add(dayKey(d));
        if (out.length > 60) break;
      }
      return out;
    }
    final endD = DateTime.fromMillisecondsSinceEpoch(math.max(start, end - 1));
    for (var d = DateTime.fromMillisecondsSinceEpoch(start); dayKey(d).compareTo(dayKey(endD)) <= 0; d = DateTime(d.year, d.month, d.day + 1)) {
      out.add(dayKey(d));
      if (out.length > 60) break;
    }
    return out;
  }

  String? myPartstat(Iterable<String> emails) {
    for (final a in attendees) {
      if (emails.contains(a.email)) return a.partstat ?? 'NEEDS-ACTION';
    }
    return null;
  }
}

DateTime parseDay(String k) => DateTime(int.parse(k.substring(0, 4)), int.parse(k.substring(5, 7)), int.parse(k.substring(8, 10)));

extension on DateTime {
  /// Tag als 00:00 UTC in ms (EXDATE bei ganztägigen Serien)
  int toUtcDay() => DateTime.utc(year, month, day).millisecondsSinceEpoch;
}

/// ISO-Kalenderwoche (Montag als erster Tag, Woche mit dem ersten Donnerstag ist KW 1)
int isoWeek(DateTime d) {
  final day = DateTime.utc(d.year, d.month, d.day);
  final thursday = day.add(Duration(days: 4 - day.weekday));
  final first = DateTime.utc(thursday.year, 1, 1);
  return 1 + thursday.difference(first).inDays ~/ 7;
}

/// Überschneidet sich [e] mit einem anderen (beschäftigten) Termin? Ganztägige, freie und abgelehnte zählen nicht.
UiEvent? conflictOf(CalEvent e, Iterable<UiEvent> others, {String? ignoreUid}) {
  if (e.allDay || e.show == 'free') return null;
  for (final o in others) {
    final x = o.ev;
    if (x.allDay || x.uid == (ignoreUid ?? e.uid) || x.show == 'free' || o.mine == 'DECLINED' || x.status == 'CANCELLED') continue;
    if (x.start < e.end && x.end > e.start) return o;
  }
  return null;
}

// ------------------------------------------------------------ Zeitzonen

bool _tzReady = false;

/// IANA-Zone (null = unbekannt)
tzlib.Location? zoneOf(String? name) {
  if (name == null || name.isEmpty) return null;
  if (!_tzReady) {
    tzdata.initializeTimeZones();
    _tzReady = true;
  }
  try {
    return tzlib.getLocation(name == 'Europe/Kyiv' && !tzlib.timeZoneDatabase.locations.containsKey(name) ? 'Europe/Kiev' : name);
  } catch (_) {
    return null;
  }
}

/// Wanduhrzeit in [zone] → Zeitpunkt (ms)
int zonedMs(DateTime wall, String zone) {
  final l = zoneOf(zone);
  if (l == null) return wall.millisecondsSinceEpoch;
  return tzlib.TZDateTime(l, wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch;
}

/// Zeitpunkt (ms) → Wanduhrzeit in [zone] (als lokales DateTime zum Bearbeiten)
DateTime zonedWall(int ms, String zone) {
  final l = zoneOf(zone);
  if (l == null) return DateTime.fromMillisecondsSinceEpoch(ms);
  final t = tzlib.TZDateTime.fromMillisecondsSinceEpoch(l, ms);
  return DateTime(t.year, t.month, t.day, t.hour, t.minute);
}

/// Wiederholungsregel (RFC 5545, Teilmenge wie Angaro sie anlegt): FREQ, INTERVAL, BYDAY (Wochentage bzw. n-ter Wochentag im Monat), COUNT, UNTIL
class RRule {
  RRule({this.freq = 'WEEKLY', this.interval = 1, List<int>? byDay, this.nth, this.count, this.until}) : byDay = byDay ?? [];

  static const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  /// DAILY, WEEKLY, MONTHLY, YEARLY
  String freq;
  int interval;

  /// Wochentage 1 (Mo) … 7 (So) – bei WEEKLY
  List<int> byDay;

  /// n-ter Wochentag im Monat (1–4, -1 = letzter) – bei MONTHLY, Wochentag in [byDay]
  int? nth;
  int? count;

  /// letzter Tag (lokal)
  DateTime? until;

  static RRule? parse(String? rule) {
    if (rule == null || rule.isEmpty) return null;
    final p = {for (final part in rule.split(';')) if (part.contains('=')) part.split('=')[0].toUpperCase(): part.split('=')[1].toUpperCase()};
    final r = RRule(freq: p['FREQ'] ?? 'DAILY', interval: math.max(1, int.tryParse(p['INTERVAL'] ?? '1') ?? 1), count: int.tryParse(p['COUNT'] ?? ''));
    final u = p['UNTIL'];
    if (u != null && u.length >= 8) r.until = DateTime(int.parse(u.substring(0, 4)), int.parse(u.substring(4, 6)), int.parse(u.substring(6, 8)));
    for (final d in (p['BYDAY'] ?? '').split(',')) {
      final m = RegExp(r'^([+-]?\d)?(MO|TU|WE|TH|FR|SA|SU)$').firstMatch(d.trim());
      if (m == null) continue;
      r.byDay.add(days.indexOf(m.group(2)!) + 1);
      if (m.group(1) != null) r.nth = int.parse(m.group(1)!);
    }
    return r;
  }

  /// Einfache Regel (täglich/wöchentlich/monatlich/jährlich ohne Extras)?
  bool simpleFor(DateTime start) =>
      interval == 1 && count == null && until == null && nth == null && (byDay.isEmpty || (freq == 'WEEKLY' && byDay.length == 1 && byDay.first == start.weekday));

  String build({bool allDay = false}) {
    final parts = ['FREQ=$freq'];
    if (interval > 1) parts.add('INTERVAL=$interval');
    if (freq == 'WEEKLY' && byDay.isNotEmpty) parts.add('BYDAY=${([...byDay]..sort()).map((d) => days[d - 1]).join(',')}');
    if (freq == 'MONTHLY' && nth != null && byDay.isNotEmpty) parts.add('BYDAY=$nth${days[byDay.first - 1]}');
    if (count != null) {
      parts.add('COUNT=$count');
    } else if (until != null) {
      final u = until!;
      final d = '${u.year}${u.month.toString().padLeft(2, '0')}${u.day.toString().padLeft(2, '0')}';
      if (allDay) {
        parts.add('UNTIL=$d');
      } else {
        final z = DateTime(u.year, u.month, u.day, 23, 59, 59).toUtc();
        parts.add('UNTIL=${z.year}${z.month.toString().padLeft(2, '0')}${z.day.toString().padLeft(2, '0')}T${z.hour.toString().padLeft(2, '0')}${z.minute.toString().padLeft(2, '0')}${z.second.toString().padLeft(2, '0')}Z');
      }
    }
    return parts.join(';');
  }

  /// n-ter Wochentag des Datums (für „Am gleichen Wochentag“): 1–4 oder -1 (letzter)
  static int nthOf(DateTime d) {
    final n = (d.day + 6) ~/ 7;
    return d.add(const Duration(days: 7)).month != d.month ? -1 : n;
  }

  /// Vorkommen ab [s0] (in Reihenfolge, ohne COUNT/UNTIL)
  Iterable<DateTime> occurrences(DateTime s0) sync* {
    DateTime at(int y, int m, int d) => DateTime(y, m, d, s0.hour, s0.minute);
    if (freq == 'WEEKLY' && byDay.isNotEmpty) {
      final sorted = [...byDay]..sort();
      final monday = DateTime(s0.year, s0.month, s0.day - (s0.weekday - 1));
      for (var w = 0; w < 5000; w += interval) {
        for (final d in sorted) {
          final x = at(monday.year, monday.month, monday.day + w * 7 + d - 1);
          if (!x.isBefore(s0)) yield x;
        }
      }
      return;
    }
    if (freq == 'MONTHLY' && nth != null && byDay.isNotEmpty) {
      final wd = byDay.first;
      for (var m = 0; m < 5000; m += interval) {
        final first = DateTime(s0.year, s0.month + m, 1);
        DateTime x;
        if (nth! > 0) {
          final off = (wd - first.weekday + 7) % 7;
          x = at(first.year, first.month, 1 + off + (nth! - 1) * 7);
          if (x.month != first.month) continue;
        } else {
          final last = DateTime(first.year, first.month + 1, 0);
          x = at(last.year, last.month, last.day - (last.weekday - wd + 7) % 7);
        }
        if (!x.isBefore(s0)) yield x;
      }
      return;
    }
    for (var i = 0; i < 5000; i++) {
      final n = i * interval;
      final s = switch (freq) {
        'WEEKLY' => at(s0.year, s0.month, s0.day + 7 * n),
        'MONTHLY' => at(s0.year, s0.month + n, s0.day),
        'YEARLY' => at(s0.year + n, s0.month, s0.day),
        _ => at(s0.year, s0.month, s0.day + n),
      };
      // 31. im Monat ohne 31. Tag: überspringen (wie RFC 5545)
      if ((freq == 'MONTHLY' || freq == 'YEARLY') && s.day != s0.day) continue;
      yield s;
    }
  }
}

/// Vorkommen einer Serie im Zeitraum (DAILY/WEEKLY/MONTHLY/YEARLY, INTERVAL, BYDAY, COUNT, UNTIL) – wie sie Angaro anlegt
List<CalEvent> expand(CalEvent e, DateTime from, DateTime to) {
  bool hits(CalEvent x) => x.endLocal.isAfter(from) && x.startLocal.isBefore(to);
  final r = RRule.parse(e.rrule);
  if (r == null) return hits(e) ? [e] : [];
  final until = r.until == null ? null : DateTime(r.until!.year, r.until!.month, r.until!.day, 23, 59, 59);
  final s0 = e.startLocal;
  final dur = e.endLocal.difference(s0);
  final out = <CalEvent>[];
  var i = 0;
  for (final s in r.occurrences(s0)) {
    if (r.count != null && i >= r.count!) break;
    i++;
    if (until != null && s.isAfter(until)) break;
    if (!s.isBefore(to)) break;
    // ausgelassenes Vorkommen (gelöscht oder verschoben)
    if (e.exdates.contains(e.allDay ? DateTime.utc(s.year, s.month, s.day).millisecondsSinceEpoch : s.millisecondsSinceEpoch)) continue;
    final x = e.copy()..recurrenceId = s.millisecondsSinceEpoch;
    if (e.allDay && e.startDate != null) {
      x.startDate = dayKey(s);
      x.endDate = dayKey(s.add(dur));
      x.start = DateTime.utc(s.year, s.month, s.day).millisecondsSinceEpoch;
      x.end = x.start + dur.inMilliseconds;
    } else {
      x.start = s.millisecondsSinceEpoch;
      x.end = s.add(dur).millisecondsSinceEpoch;
    }
    if (hits(x)) out.add(x);
  }
  return out;
}

class AccountCal {
  AccountCal({required this.href, required this.name, this.color, this.readOnly = false, this.visible = true});

  factory AccountCal.fromJson(Map<String, Object?> j) => AccountCal(
        href: j['href'] as String? ?? '',
        name: j['name'] as String? ?? '',
        color: j['color'] as String?,
        readOnly: j['readOnly'] == true,
        visible: j['visible'] != false,
      );

  final String href;
  final String name;
  String? color;
  final bool readOnly;
  bool visible;

  Map<String, Object?> toJson() => {'href': href, 'name': name, 'color': color, 'readOnly': readOnly, 'visible': visible};
}

class AccountCalConf {
  AccountCalConf({this.enabled = false, this.url, this.calendars = const []});

  factory AccountCalConf.fromJson(Map<String, Object?> j) => AccountCalConf(
        enabled: j['enabled'] == true,
        url: j['url'] as String?,
        calendars: [for (final c in (j['calendars'] as List? ?? const [])) AccountCal.fromJson((c as Map).cast())],
      );

  bool enabled;
  String? url;
  List<AccountCal> calendars;

  Map<String, Object?> toJson() => {'enabled': enabled, 'url': url, 'calendars': [for (final c in calendars) c.toJson()]};
}

/// Abonnierter Kalender (webcal), nur lesen – gleiche Liste wie im Webmailer
class CalFeed {
  CalFeed({required this.id, required this.url, required this.name, required this.color, this.visible = true});

  factory CalFeed.fromJson(Map<String, Object?> j) => CalFeed(
        id: j['id'] as String? ?? '',
        url: j['url'] as String? ?? '',
        name: j['name'] as String? ?? '',
        color: j['color'] as String? ?? '#3a7bd5',
        visible: j['visible'] != false,
      );

  final String id;
  final String url;
  String name;
  String color;
  bool visible;

  Map<String, Object?> toJson() => {'id': id, 'url': url, 'name': name, 'color': color, 'visible': visible};
}

/// Kalender-ID eines Abos (wie im Webmailer)
String feedCal(String id) => 'feed:$id';

/// Farben zur Wahl für Geburtstage (die erste ist der Standard)
const birthdayColors = ['#d9822b', '#d4537e', '#8e5bd0', '#3a7bd5', '#2e9e6a', '#c9a227', '#b3412e', '#5f6b7a'];

/// #rrggbb → Farbe
Color colorOfHex(String hex) => Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));

/// Farben für neue Abos (der Reihe nach, wie im Webmailer)
const feedColors = ['#3a7bd5', '#2e9e6a', '#8e5bd0', '#d0573b', '#c9a227', '#3aa6b9', '#c2477f'];

/// Eigener Unterkalender (Arbeit, Familie, Sport …) – Termine liegen im Angaro-Kalender mit `cal: id`
class AngaroSub {
  AngaroSub({required this.id, required this.name, required this.color, this.visible = true});

  factory AngaroSub.fromJson(Map<String, Object?> j) =>
      AngaroSub(id: j['id'] as String? ?? '', name: j['name'] as String? ?? '', color: j['color'] as String? ?? '#3a7bd5', visible: j['visible'] != false);

  final String id;
  String name;
  String color;
  bool visible;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'color': color, 'visible': visible};
}

/// Einstellungen → Kalender (gleiches JSON wie im Webmailer)
class CalendarSettings {
  CalendarSettings(Map<String, Object?> j)
      : declined = j['declined'] == 'hide' ? 'hide' : 'show',
        defaultCal = j['defaultCal'] as String? ?? angaroCal,
        mirrorTo = j['mirrorTo'] as String?,
        holidays = (j['holidays'] as Map?)?.cast<String, Object?>(),
        birthdays = (j['birthdays'] as Map?)?.cast<String, Object?>(),
        share = (j['share'] as Map?)?.cast<String, Object?>(),
        subscriptions = [for (final x in (j['subscriptions'] as List? ?? const [])) if (x is Map) CalFeed.fromJson(x.cast())],
        accounts = {
          for (final e in ((j['accounts'] as Map?) ?? const {}).entries)
            e.key as String: AccountCalConf.fromJson((e.value as Map).cast()),
        },
        _raw = {...j};

  final Map<String, Object?> _raw;
  String declined;
  String defaultCal;
  String? mirrorTo;
  Map<String, Object?>? holidays;

  /// Geburtstage aus den Kontakten im Kalender (nur Anzeige), Standard aus – wie im Webmailer
  Map<String, Object?>? birthdays;

  /// Angaro-Kalender per Link geteilt (webcal): {on, busyOnly, url} – Adresse verschlüsselt auf allen Geräten
  Map<String, Object?>? share;
  bool get shared => share?['on'] == true && share?['url'] is String;
  bool get shareBusyOnly => share?['busyOnly'] == true;
  String? get shareUrl => share?['url'] as String?;
  Map<String, AccountCalConf> accounts;

  /// Abonnierte Kalender (webcal)
  List<CalFeed> subscriptions;

  bool get showBirthdays => birthdays?['show'] == true;

  /// Farbe der Geburtstage (#rrggbb), Standard Orange – wie im Webmailer
  String get birthdayColor {
    final c = birthdays?['color'];
    return c is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(c) ? c : birthdayColors.first;
  }

  bool get showHolidays => holidays?['show'] != false;

  /// Arbeitstage (1 = Montag … 7 = Sonntag) und Arbeitszeit („08:00“–„17:00“) – Arbeitswoche, Schattierung
  List<int> get workDays {
    final v = _raw['workDays'];
    final l = v is List ? [for (final x in v) if (x is int && x >= 1 && x <= 7) x] : <int>[];
    return l.isEmpty ? const [1, 2, 3, 4, 5] : (l..sort());
  }

  set workDays(List<int> v) => _raw['workDays'] = v;
  String get workStart => _raw['workStart'] is String ? _raw['workStart'] as String : '08:00';
  set workStart(String v) => _raw['workStart'] = v;
  String get workEnd => _raw['workEnd'] is String ? _raw['workEnd'] as String : '17:00';
  set workEnd(String v) => _raw['workEnd'] = v;

  /// Unterkalender „Angaro“ (eigene Termine) ein-/ausgeblendet – im Kalender umschaltbar
  bool get showAngaro => _raw['angaroVisible'] != false;
  set showAngaro(bool v) => _raw['angaroVisible'] = v;

  /// Farbe des Angaro-Kalenders (#rrggbb), im Kalender änderbar
  String get angaroHex {
    final v = _raw['angaroColor'];
    return v is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v) ? v : '#6247ff';
  }

  set angaroHex(String v) => _raw['angaroColor'] = v;

  /// Weitere eigene Kalender (verschlüsselt wie der Angaro-Kalender): [{id, name, color, visible}]
  List<AngaroSub> get angaroSubs => [for (final x in (_raw['angaroCals'] as List? ?? const [])) if (x is Map) AngaroSub.fromJson(x.cast())];
  set angaroSubs(List<AngaroSub> v) => _raw['angaroCals'] = [for (final x in v) x.toJson()];
  String? get holidayCountry => holidays?['country'] as String?;
  String? get holidayRegion => holidays?['region'] as String?;

  Map<String, Object?> toJson() => {
        ..._raw,
        'declined': declined,
        'defaultCal': defaultCal,
        'mirrorTo': mirrorTo,
        'holidays': holidays,
        'birthdays': birthdays,
        'share': share,
        'subscriptions': [for (final f in subscriptions) f.toJson()],
        'accounts': {for (final e in accounts.entries) e.key: e.value.toJson()},
      };
}

/// Termin in der Anzeige
class UiEvent {
  UiEvent({
    required this.key,
    required this.ev,
    required this.calId,
    required this.calName,
    required this.color,
    required this.readOnly,
    this.id,
    this.href,
    this.etag,
    this.account,
    this.mine,
  });

  final String key;
  final CalEvent ev;
  final String calId;
  final String calName;
  final Color color;
  final bool readOnly;

  /// Angaro: Datensatz-ID
  final String? id;

  /// CalDAV: Adresse und ETag
  final String? href;
  final String? etag;
  final String? account;
  String? mine;
}

class WritableCal {
  const WritableCal(this.id, this.name, this.color, this.account, {this.hidden = false});

  /// In der Kalenderliste ausgeblendet – im Termin-Editor markiert, nicht vorausgewählt
  final bool hidden;

  final String id;
  final String name;
  final Color color;
  final String? account;
}

/// Lesen und Schreiben – Angaro-Kalender lokal (wird abgeglichen), Konto-Kalender über angaro.io
class CalendarRepo {
  CalendarRepo(this.c);

  final AppController c;

  CalendarSettings settings() => CalendarSettings(c.settingsDoc('calendar'));
  void saveSettings(CalendarSettings s) => c.setSettingsDoc('calendar', s.toJson());

  Set<String> get ownEmails => {for (final a in c.allAccounts) a.email.toLowerCase()};

  List<(String, CalEvent)> angaroEvents() => [for (final (id, j) in c.store.docs('events')) (id, CalEvent.fromJson(j))];

  bool get canUseCloud => c.cloud.isSignedIn;

  // ------------------------------------------------------------ Teilen (webcal)

  /// Angaro-Kalender als .ics für den geteilten Link (busyOnly: nur „Belegt“, keine Titel/Orte)
  String shareIcs({required bool busyOnly}) => calendarIcs([for (final (_, e) in angaroEvents()) e], busyOnly: busyOnly, name: tr('Angaro-Kalender'));

  /// Teilen beginnen oder neue Adresse; liefert die Adresse
  Future<String> startShare({required bool busyOnly}) async {
    final ics = shareIcs(busyOnly: busyOnly);
    final r = await c.cloud.calShareStart(ics);
    final url = r['url'] as String;
    final cfg = settings()..share = {'on': true, 'busyOnly': busyOnly, 'url': url};
    saveSettings(cfg);
    c.store.kvSet('cal.share.hash', '${ics.hashCode}');
    return url;
  }

  Future<void> stopShare() async {
    try {
      await c.cloud.calShareStop();
    } finally {
      saveSettings(settings()..share = null);
      c.store.kvSet('cal.share.hash', '');
    }
  }

  /// Nur Titel ein/aus: sofort neu hochladen
  Future<void> setShareBusyOnly(bool v) async {
    final cfg = settings();
    if (!cfg.shared) return;
    saveSettings(cfg..share = {...cfg.share!, 'busyOnly': v});
    await syncShare(force: true);
  }

  /// Geänderte Termine in den geteilten Kalender übernehmen (auch Änderungen von anderen Geräten)
  Future<void> syncShare({bool force = false}) async {
    final cfg = settings();
    if (!cfg.shared || !canUseCloud) return;
    final ics = shareIcs(busyOnly: cfg.shareBusyOnly);
    final h = '${ics.hashCode}';
    if (!force && c.store.kvGet('cal.share.hash') == h) return;
    try {
      final ok = await c.cloud.calShareUpdate(ics);
      if (ok) {
        c.store.kvSet('cal.share.hash', h);
      } else {
        saveSettings(settings()..share = null); // an anderem Gerät beendet
      }
    } catch (_) {
      // nächster Versuch beim nächsten Laden
    }
  }

  // ---------------------------------------------------------------- Zwischenspeicher
  // Termine der Konten und Abos dauern beim Laden ein paar Sekunden (Server → Anbieter). Die letzte Antwort
  // je Quelle liegt auf dem Gerät: der Kalender zeigt sie sofort und ersetzt sie, sobald die neue da ist.
  // Je Quelle bis zu 8 Zeiträume (Monat, Woche …), der älteste fällt heraus.
  String _cacheKey(String source) => 'cal.cache.$source';
  Map<String, Object?> _cacheMap(String source) {
    final raw = c.store.kvGet(_cacheKey(source));
    if (raw == null || raw.isEmpty) return {};
    try {
      return (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  void _cachePut(String source, String range, Object? data) {
    try {
      final m = _cacheMap(source)..remove(range);
      m[range] = data;
      while (m.length > 8) {
        m.remove(m.keys.first);
      }
      c.store.kvSet(_cacheKey(source), jsonEncode(m));
    } catch (_) {
      // zu groß o. ä. – dann eben ohne Zwischenspeicher
    }
  }

  Object? _cacheGet(String source, String range) => _cacheMap(source)[range];

  /// [cachedOnly]: ohne Netz, nur Angaro-Termine und der Zwischenspeicher (für die sofortige Anzeige)
  Future<(List<UiEvent>, List<String>)> loadRange(DateTime from, DateTime to, {bool cachedOnly = false}) async {
    unawaited(syncShare());
    final cfg = settings();
    final own = ownEmails;
    final range = '${from.millisecondsSinceEpoch}-${to.millisecondsSinceEpoch}';
    final out = <UiEvent>[];
    final errors = <String>[];
    final all = angaroEvents();
    final subs = {for (final x in cfg.angaroSubs) x.id: x};
    for (final (id, a) in all) {
      // eigener Unterkalender (gelöscht → Haupt-Kalender)
      final sub = subs[a.cal];
      if (sub == null ? !cfg.showAngaro : !sub.visible) continue;
      for (final ev in expand(a, from, to)) {
        out.add(UiEvent(
          key: 'a:$id:${ev.start}',
          ev: ev,
          calId: sub == null ? angaroCal : angaroSubCal(sub.id),
          calName: sub?.name ?? 'Angaro',
          color: sub == null ? colorOfHex(cfg.angaroHex) : colorOfHex(sub.color),
          readOnly: false,
          id: id,
          mine: ev.myPartstat(own),
        ));
      }
    }
    if (canUseCloud) {
      await Future.wait([
        // Abonnierte Kalender (webcal) – parallel zu den Konto-Kalendern
        for (final f in cfg.subscriptions.where((x) => x.visible))
          () async {
            try {
              final List events;
              if (cachedOnly) {
                events = _cacheGet('feed:${f.id}', range) as List? ?? const [];
              } else {
                final r = await c.cloud.calFeed(f.url, from.millisecondsSinceEpoch, to.millisecondsSinceEpoch);
                events = r['events'] as List? ?? const [];
                _cachePut('feed:${f.id}', range, events);
              }
              for (final x in events) {
                final ev = CalEvent.fromJson((x as Map).cast());
                out.add(UiEvent(key: 'f:${f.id}:${ev.uid}:${ev.start}', ev: ev, calId: feedCal(f.id), calName: f.name, color: hexColor(f.color), readOnly: true));
              }
            } catch (e) {
              errors.add('${f.name}: $e');
            }
          }(),
        for (final acc in c.allAccounts)
          if (cfg.accounts[acc.email]?.enabled == true)
            () async {
              final cals = cfg.accounts[acc.email]!.calendars.where((x) => x.visible).toList();
              if (cals.isEmpty) return;
              try {
                final List calendars;
                if (cachedOnly) {
                  calendars = _cacheGet('acc:${acc.email.toLowerCase()}', range) as List? ?? const [];
                } else {
                  final r = await c.cloud.webCal('list', acc.email, {
                    'calendars': [for (final x in cals) x.href],
                    'from': from.millisecondsSinceEpoch,
                    'to': to.millisecondsSinceEpoch,
                  });
                  calendars = r['calendars'] as List? ?? const [];
                  // nur fehlerfreie Kalender merken (sonst würde ein kurzer Ausfall den Stand leeren)
                  if (!calendars.any((x) => (x as Map)['error'] != null)) _cachePut('acc:${acc.email.toLowerCase()}', range, calendars);
                }
                for (final cc in calendars) {
                  final m = (cc as Map).cast<String, Object?>();
                  final info = cals.where((x) => x.href == m['calendar']).firstOrNull;
                  if (info == null && cachedOnly) continue; // inzwischen ausgeblendet
                  if (m['error'] != null && !cachedOnly) errors.add('${acc.email} · ${info?.name ?? ''}: ${m['error']}');
                  for (final it in (m['items'] as List? ?? const [])) {
                    final item = (it as Map).cast<String, Object?>();
                    final ev = CalEvent.fromJson((item['event'] as Map).cast());
                    out.add(UiEvent(
                      key: 'c:${item['href']}:${ev.start}',
                      ev: ev,
                      calId: calKey(acc.email, m['calendar'] as String),
                      calName: info?.name ?? acc.email,
                      color: hexColor(info?.color),
                      readOnly: info?.readOnly ?? false,
                      href: item['href'] as String?,
                      etag: item['etag'] as String?,
                      account: acc.email,
                      mine: ev.myPartstat(own),
                    ));
                  }
                }
              } catch (e) {
                errors.add('${acc.email}: $e');
              }
            }(),
      ]);
    }
    // Übertragene Kopien der Angaro-Termine nicht doppelt zeigen
    final ownUids = {for (final (_, a) in all) a.uid};
    var list = cfg.mirrorTo == null ? out : out.where((e) => !(e.calId == cfg.mirrorTo && ownUids.contains(e.ev.uid))).toList();
    if (cfg.declined == 'hide') list = list.where((e) => e.mine != 'DECLINED').toList();
    list.sort((x, y) => x.ev.start != y.ev.start ? x.ev.start.compareTo(y.ev.start) : (y.ev.allDay ? 1 : 0) - (x.ev.allDay ? 1 : 0));
    return (list, errors);
  }

  /// Kalender für einen neuen Termin: der gewünschte, solange er eingeblendet ist – sonst der erste sichtbare (= Web pickNewCal)
  static String pickNewCal(List<WritableCal> cals, String? wanted, String fallback) {
    for (final c in cals) {
      if (c.id == wanted && !c.hidden) return c.id;
    }
    for (final c in cals) {
      if (!c.hidden) return c.id;
    }
    return cals.any((c) => c.id == wanted) ? wanted! : fallback;
  }

  List<WritableCal> writable() {
    final cfg = settings();
    final out = [
      WritableCal(angaroCal, 'Angaro', colorOfHex(cfg.angaroHex), null, hidden: !cfg.showAngaro),
      for (final x in cfg.angaroSubs) WritableCal(angaroSubCal(x.id), x.name, colorOfHex(x.color), null, hidden: !x.visible),
    ];
    for (final a in c.allAccounts) {
      final conf = cfg.accounts[a.email];
      if (conf?.enabled != true) continue;
      for (final cal in conf!.calendars) {
        if (!cal.readOnly) out.add(WritableCal(calKey(a.email, cal.href), '${cal.name} · ${a.email}', hexColor(cal.color), a.email, hidden: !cal.visible));
      }
    }
    return out;
  }

  Future<void> _mirrorPut(CalEvent ev) async {
    final m = settings().mirrorTo;
    if (m == null || m == angaroCal || !canUseCloud) return;
    final (email, href) = splitCal(m);
    await c.cloud.webCal('put', email, {'calendar': href, 'event': ev.toJson(), 'href': hrefFor(href, ev.uid), 'etag': null, 'overwrite': true});
  }

  Future<void> _mirrorDelete(String uid) async {
    final m = settings().mirrorTo;
    if (m == null || m == angaroCal || !canUseCloud) return;
    final (email, href) = splitCal(m);
    try {
      await c.cloud.webCal('delete', email, {'href': hrefFor(href, uid)});
    } catch (_) {}
  }

  /// Neu oder geändert – im Angaro-Kalender oder per CalDAV
  Future<void> save(String calId, CalEvent ev, UiEvent? prev) async {
    // Wechsel zwischen Angaro-Unterkalendern: nur das Feld „cal“ ändert sich, nicht löschen
    if (prev != null && prev.calId != calId && !(isAngaroCal(prev.calId) && isAngaroCal(calId))) await delete(prev, trash: false);
    if (isAngaroCal(calId)) {
      final id = prev != null && isAngaroCal(prev.calId) && prev.id != null ? prev.id! : angaroIdFor(ev.uid);
      ev.cal = angaroSubOf(calId);
      c.store.putDoc('events', id, ev.toJson());
      c.dataChanged();
      await _mirrorPut(ev);
      unawaited(syncShare());
      return;
    }
    final (email, href) = splitCal(calId);
    final same = prev != null && prev.calId == calId;
    await c.cloud.webCal('put', email, {
      'calendar': href,
      'event': ev.toJson(),
      'href': same ? prev.href : null,
      'etag': same ? prev.etag : null,
      'overwrite': !same,
    });
    unawaited(HomeWidgets.calendarChanged(c, force: true));
    c.scheduleEventReminders();
  }

  // ------------------------------------------------------------ Papierkorb (30 Tage, alle Geräte)

  /// Gelöschter Termin: Kopie mit Kalender und Zeitpunkt (Webmailer nutzt dieselbe Sammlung „cal_trash“)
  void _toTrash(UiEvent e) {
    final ev = e.ev.copy()..recurrenceId = null;
    // Serie im Angaro-Kalender: den Haupttermin sichern, nicht das Vorkommen
    if (isAngaroCal(e.calId) && e.id != null) {
      final m = c.store.doc('events', e.id!);
      if (m != null) {
        c.store.putDoc('cal_trash', newEventUid(), {'event': m, 'calId': e.calId, 'deletedAt': DateTime.now().millisecondsSinceEpoch});
        return;
      }
    }
    c.store.putDoc('cal_trash', newEventUid(), {'event': ev.toJson(), 'calId': e.calId, 'deletedAt': DateTime.now().millisecondsSinceEpoch});
  }

  /// Papierkorb (neueste zuerst); älter als 30 Tage wird endgültig entfernt
  List<(String, CalEvent, String, DateTime)> trash() {
    final limit = DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final out = <(String, CalEvent, String, DateTime)>[];
    for (final (id, j) in c.store.docs('cal_trash')) {
      final at = (j['deletedAt'] as num?)?.toInt() ?? 0;
      if (at < limit || j['event'] is! Map) {
        c.store.deleteDoc('cal_trash', id);
        continue;
      }
      out.add((id, CalEvent.fromJson((j['event'] as Map).cast()), j['calId'] as String? ?? angaroCal, DateTime.fromMillisecondsSinceEpoch(at)));
    }
    return out..sort((a, b) => b.$4.compareTo(a.$4));
  }

  /// Wiederherstellen: in den alten Kalender (gibt es ihn nicht mehr → Angaro-Kalender)
  Future<void> restore(String trashId) async {
    final t = trash().where((x) => x.$1 == trashId).firstOrNull;
    if (t == null) return;
    final cal = writable().any((w) => w.id == t.$3) ? t.$3 : angaroCal;
    await save(cal, t.$2, null);
    c.store.deleteDoc('cal_trash', trashId);
  }

  void purge(String trashId) => c.store.deleteDoc('cal_trash', trashId);

  /// Nur ein Vorkommen einer Serie im Angaro-Kalender löschen (EXDATE im Haupttermin)
  Future<void> deleteOccurrence(UiEvent e) async {
    if (!isAngaroCal(e.calId) || e.id == null) return delete(e);
    final j = c.store.doc('events', e.id!);
    if (j == null) return;
    final m = CalEvent.fromJson(j);
    m.exdates = {...m.exdates, e.ev.allDay && e.ev.startDate != null ? parseDay(e.ev.startDate!).toUtcDay() : e.ev.start}.toList();
    c.store.putDoc('events', e.id!, m.toJson());
    c.dataChanged();
    await _mirrorPut(m);
    unawaited(syncShare());
  }

  /// Unterkalender entfernen – seine Termine wandern in den Angaro-Kalender (nichts geht verloren)
  void removeSub(String id) {
    final cfg = settings();
    cfg.angaroSubs = cfg.angaroSubs.where((x) => x.id != id).toList();
    if (cfg.defaultCal == angaroSubCal(id)) cfg.defaultCal = angaroCal;
    for (final (docId, ev) in angaroEvents()) {
      if (ev.cal == id) c.store.putDoc('events', docId, (ev..cal = null).toJson());
    }
    saveSettings(cfg);
    c.dataChanged();
  }

  Future<void> delete(UiEvent e, {bool trash = true}) async {
    if (trash) _toTrash(e);
    if (isAngaroCal(e.calId) && e.id != null) {
      c.store.deleteDoc('events', e.id!);
      c.dataChanged();
      await _mirrorDelete(e.ev.uid);
      unawaited(syncShare());
      return;
    }
    if (e.account != null && e.href != null) await c.cloud.webCal('delete', e.account!, {'href': e.href, 'etag': e.etag});
    unawaited(HomeWidgets.calendarChanged(c, force: true));
    c.scheduleEventReminders();
  }

  /// Eigener Termin mit Personen: Einladungen per Mail (iMIP) über den Webmailer-Dienst verschicken.
  /// Neu oder geändert → alle bekommen eine (aktualisierte) Einladung, sonst nur neu hinzugekommene;
  /// Entfernte bzw. alle beim Löschen ([ev] null) bekommen eine Absage. Liefert die Zahl der Empfänger.
  Future<int> sendInvites(String? from, CalEvent? ev, CalEvent? prev, String Function(CalEvent) when) async {
    final own = ownEmails;
    bool mine(CalEvent? e) => e != null && (e.organizer == null || own.contains(e.organizer!.email));
    if (ev != null ? !mine(ev) : !mine(prev)) return 0;
    final acc = c.allAccounts.where((a) => a.email == from).firstOrNull?.email ??
        c.allAccounts.where((a) => a.email.toLowerCase() == (ev ?? prev)?.organizer?.email).firstOrNull?.email;
    if (acc == null) return 0;
    List<String> others(CalEvent? e) => e != null && mine(e) ? [for (final a in e.attendees) if (!own.contains(a.email)) a.email] : const [];
    final now = others(ev);
    final before = others(prev);
    final removed = [for (final x in before) if (!now.contains(x)) x];
    var sent = 0;
    if (ev != null && now.isNotEmpty) {
      final changed = prev == null || prev.start != ev.start || prev.end != ev.end || prev.allDay != ev.allDay ||
          prev.startDate != ev.startDate || prev.endDate != ev.endDate || prev.summary != ev.summary ||
          prev.location != ev.location || prev.description != ev.description || prev.rrule != ev.rrule;
      final to = changed ? now : [for (final x in now) if (!before.contains(x)) x];
      if (to.isNotEmpty) {
        await c.cloud.webCal('invite', acc, {
          'event': ev.toJson(), 'to': to, 'method': 'REQUEST', 'update': prev != null && changed && before.isNotEmpty, 'when': when(ev), 'lang': Tr.lang,
        });
        sent += to.length;
      }
    }
    final cancelTo = ev != null ? removed : before;
    final base = ev ?? prev;
    if (cancelTo.isNotEmpty && base != null) {
      final cancel = base.copy()
        ..attendees = [for (final a in prev?.attendees ?? const <CalPerson>[]) if (cancelTo.contains(a.email)) a]
        ..sequence = base.sequence + (ev == null ? 1 : 0);
      await c.cloud.webCal('invite', acc, {'event': cancel.toJson(), 'to': cancelTo, 'method': 'CANCEL', 'when': when(base), 'lang': Tr.lang});
      sent += cancelTo.length;
    }
    return sent;
  }

  /// Einladung beantworten: Antwort an den Organisator und eigenen Status im Termin speichern
  Future<void> answer(UiEvent u, String partstat) async {
    final own = ownEmails;
    final acc = u.account ??
        c.allAccounts.where((a) => u.ev.attendees.any((x) => x.email == a.email.toLowerCase())).firstOrNull?.email ??
        c.allAccounts.firstOrNull?.email;
    if (acc == null) return;
    await c.cloud.webCal('reply', acc, {'event': u.ev.toJson(), 'partstat': partstat, 'lang': Tr.lang});
    final ev = u.ev.copy()
      ..attendees = [for (final a in u.ev.attendees) own.contains(a.email) ? CalPerson(a.name, a.email, partstat) : a];
    if (isAngaroCal(u.calId)) {
      if (u.id != null) {
        final master = c.store.doc('events', u.id!);
        if (master != null) {
          final m = CalEvent.fromJson(master)
            ..attendees = [for (final a in CalEvent.fromJson(master).attendees) own.contains(a.email) ? CalPerson(a.name, a.email, partstat) : a];
          c.store.putDoc('events', u.id!, m.toJson());
          c.dataChanged();
        }
      }
    } else if (!u.readOnly && u.ev.recurrenceId == null) {
      await save(u.calId, ev, u);
    }
    u.mine = partstat;
  }

  /// Kalender eines Kontos suchen und eintragen (wie „Kalender verbinden“ im Webmailer)
  /// Kalender per Adresse abonnieren (webcal://…, https://….ics): prüfen, Namen lesen, eintragen
  Future<CalFeed> subscribe(String url) async {
    final clean = url.trim();
    final cfg = settings();
    final known = cfg.subscriptions.where((f) => f.url == clean).firstOrNull;
    if (known != null) return known;
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = await c.cloud.calFeed(clean, now - 30 * 86400000, now + 365 * 86400000);
    final host = Uri.tryParse(clean.replaceFirst(RegExp(r'^webcals?:', caseSensitive: false), 'https:'))?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '';
    final name = (r['name'] as String? ?? '').trim();
    final f = CalFeed(
      id: newEventUid().substring(0, 8),
      url: clean,
      name: name.isNotEmpty ? name : (host.isNotEmpty ? host : tr('Abonnierter Kalender')),
      color: feedColors[cfg.subscriptions.length % feedColors.length],
    );
    cfg.subscriptions.add(f);
    saveSettings(cfg);
    return f;
  }

  void removeFeed(String id) {
    final cfg = settings();
    cfg.subscriptions.removeWhere((f) => f.id == id);
    saveSettings(cfg);
  }

  Future<void> connect(String email, {String? url}) async {
    final cfg = settings();
    final r = await c.cloud.webCal('discover', email, {'url': (url ?? '').trim().isEmpty ? null : url!.trim()});
    final prev = cfg.accounts[email]?.calendars ?? const <AccountCal>[];
    cfg.accounts[email] = AccountCalConf(
      enabled: true,
      url: (url ?? '').trim().isEmpty ? r['url'] as String? : url!.trim(),
      calendars: [
        for (final x in (r['calendars'] as List? ?? const []))
          () {
            final m = (x as Map).cast<String, Object?>();
            final href = m['href'] as String? ?? '';
            return AccountCal(
              href: href,
              name: m['name'] as String? ?? '',
              // im Kalender gewählte Farbe behalten
              color: prev.where((p) => p.href == href).firstOrNull?.color ?? m['color'] as String?,
              readOnly: m['readOnly'] == true,
              visible: prev.where((p) => p.href == href).firstOrNull?.visible ?? true,
            );
          }(),
      ],
    );
    saveSettings(cfg);
  }

  /// Konto entfernt: Kalender ganz aus den Einstellungen nehmen (sonst stehen sie weiter in der Kalenderliste des Webmailers)
  void forgetAccount(String email) {
    final cfg = settings();
    final key = cfg.accounts.keys.where((k) => k.toLowerCase() == email.toLowerCase()).firstOrNull;
    if (key == null) return;
    if (cfg.defaultCal.startsWith('$key\u001f')) cfg.defaultCal = angaroCal;
    if (cfg.mirrorTo?.startsWith('$key\u001f') ?? false) cfg.mirrorTo = null;
    cfg.accounts.remove(key);
    saveSettings(cfg);
  }

  void disconnect(String email) {
    final cfg = settings();
    final conf = cfg.accounts[email];
    if (cfg.defaultCal.startsWith('$email\u001f')) cfg.defaultCal = angaroCal;
    if (cfg.mirrorTo?.startsWith('$email\u001f') ?? false) cfg.mirrorTo = null;
    cfg.accounts[email] = AccountCalConf(enabled: false, url: conf?.url, calendars: conf?.calendars ?? const []);
    saveSettings(cfg);
  }

  /// Feiertage im Zeitraum (Land aus den Einstellungen oder geraten)
  /// Geburtstage der Kontakte zwischen [from] und [to] als ganztägige Termine (nicht änderbar).
  List<UiEvent> birthdaysFor(DateTime from, DateTime to) {
    final cfg = settings();
    if (!cfg.showBirthdays) return const [];
    final color = colorOfHex(cfg.birthdayColor);
    String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final start = DateTime(from.year, from.month, from.day);
    final out = <UiEvent>[];
    for (final ct in c.contacts) {
      final b = ct.birthday;
      if (b == null) continue;
      final name = ct.displayName.trim();
      if (name.isEmpty) continue;
      for (var y = start.year; y <= to.year; y++) {
        final leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
        final d = (b.month == 2 && b.day == 29 && !leap) ? DateTime(y, 2, 28) : DateTime(y, b.month, b.day);
        if (d.isBefore(start) || !d.isBefore(to)) continue;
        final next = DateTime(d.year, d.month, d.day + 1);
        final age = b.year != null && y > b.year! ? y - b.year! : null;
        out.add(UiEvent(
          key: 'bday:${ct.id}:$y',
          ev: CalEvent(
            uid: 'bday-${ct.id}-$y',
            summary: age != null ? tr('🎂 {name} ({age})', {'name': name, 'age': '$age'}) : tr('🎂 {name}', {'name': name}),
            allDay: true,
            startDate: key(d),
            endDate: key(next),
            start: d.millisecondsSinceEpoch,
            end: next.millisecondsSinceEpoch,
          ),
          calId: 'birthdays',
          calName: tr('Geburtstage'),
          color: color,
          readOnly: true,
        ));
      }
    }
    return out;
  }

  Map<String, String> holidaysFor(DateTime from, DateTime to, String lang, String? systemCountry) {
    final cfg = settings();
    if (!cfg.showHolidays) return const {};
    return holidaysBetween(cfg.holidayCountry ?? guessCountry(lang, systemCountry), from, to, cfg.holidayRegion);
  }
}


// ------------------------------------------------------------------ iCalendar (für den geteilten Link)

String _icsText(String v) => v.replaceAll('\\', '\\\\').replaceAll(';', '\\;').replaceAll(',', '\\,').replaceAll(RegExp(r'\r?\n'), '\\n');

/// Zeilen nach RFC 5545 auf 75 Zeichen falten
String _fold(String line) {
  if (line.length <= 74) return line;
  final b = StringBuffer(line.substring(0, 74));
  for (var i = 74; i < line.length; i += 73) {
    b.write('\r\n ${line.substring(i, math.min(line.length, i + 73))}');
  }
  return b.toString();
}

String _utc(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  String p(int n) => n.toString().padLeft(2, '0');
  return '${d.year}${p(d.month)}${p(d.day)}T${p(d.hour)}${p(d.minute)}${p(d.second)}Z';
}

/// Termine als VCALENDAR (busyOnly: nur „Belegt“ ohne Titel, Ort und Notizen)
String calendarIcs(List<CalEvent> events, {required bool busyOnly, required String name, DateTime? now}) {
  final stamp = _utc((now ?? DateTime.now()).millisecondsSinceEpoch);
  final l = <String>['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Angaro//Angaro Mail//DE', 'CALSCALE:GREGORIAN', 'X-WR-CALNAME:${_icsText(name)}',
    'X-PUBLISHED-TTL:PT15M'];
  for (final e in events) {
    if (e.status == 'CANCELLED') continue;
    l.add('BEGIN:VEVENT');
    l.add('UID:${_icsText(e.uid)}');
    l.add('DTSTAMP:$stamp');
    if (e.allDay && e.startDate != null) {
      l.add('DTSTART;VALUE=DATE:${e.startDate!.replaceAll('-', '')}');
      if (e.endDate != null) l.add('DTEND;VALUE=DATE:${e.endDate!.replaceAll('-', '')}');
    } else {
      l.add('DTSTART:${_utc(e.start)}');
      l.add('DTEND:${_utc(e.end)}');
    }
    if (busyOnly) {
      l.add('SUMMARY:${_icsText(tr('Belegt'))}');
      l.add('CLASS:PRIVATE');
    } else {
      l.add('SUMMARY:${_icsText(e.summary)}');
      if (e.location.isNotEmpty) l.add('LOCATION:${_icsText(e.location)}');
      if (e.description.isNotEmpty) l.add('DESCRIPTION:${_icsText(e.description)}');
      if (e.url != null && e.url!.isNotEmpty) l.add('URL:${_icsText(e.url!)}');
    }
    if (e.rrule != null && e.rrule!.isNotEmpty) l.add('RRULE:${e.rrule}');
    // gleicher Werttyp wie DTSTART: ganztägig als Datum
    if (e.recurrenceId != null) l.add(e.allDay ? 'RECURRENCE-ID;VALUE=DATE:${_utc(e.recurrenceId!).substring(0, 8)}' : 'RECURRENCE-ID:${_utc(e.recurrenceId!)}');
    l.add('END:VEVENT');
  }
  l.add('END:VCALENDAR');
  return '${l.map(_fold).join('\r\n')}\r\n';
}
