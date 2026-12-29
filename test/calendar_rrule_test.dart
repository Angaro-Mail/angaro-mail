import 'dart:convert';
import 'dart:io';

import 'package:angaro/calendar/calendar_data.dart';
import 'package:angaro/calendar/holidays.dart' show dayKey;
import 'package:flutter_test/flutter_test.dart';

void main() {
  CalEvent ev(DateTime s, String rule) => CalEvent(uid: 'x', start: s.millisecondsSinceEpoch, end: s.add(const Duration(hours: 1)).millisecondsSinceEpoch, rrule: rule);
  List<String> days(List<CalEvent> l) => [for (final e in l) dayKey(e.startLocal)];

  test('Regel lesen und schreiben', () {
    final r = RRule.parse('FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=6')!;
    expect(r.interval, 2);
    expect(r.byDay, [1, 3]);
    expect(r.count, 6);
    expect(r.build(), 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=6');
    expect(RRule(freq: 'MONTHLY', byDay: [2], nth: 2).build(), 'FREQ=MONTHLY;BYDAY=2TU');
    expect(RRule.parse('FREQ=WEEKLY')!.simpleFor(DateTime(2026, 12, 7)), isTrue);
    expect(RRule.nthOf(DateTime(2026, 12, 8)), 2);
    expect(RRule.nthOf(DateTime(2026, 12, 29)), -1);
  });

  test('alle zwei Wochen Mo und Mi, sechs Mal', () {
    final l = expand(ev(DateTime(2026, 12, 7, 9), 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=6'), DateTime(2026, 12, 1), DateTime(2027, 3, 1));
    expect(days(l), ['2026-12-07', '2026-12-09', '2026-12-21', '2026-12-23', '2027-01-04', '2027-01-06']);
    expect(l.first.startLocal.hour, 9);
  });

  test('jeden 2. Dienstag und letzten Freitag im Monat', () {
    expect(days(expand(ev(DateTime(2026, 12, 8, 10), 'FREQ=MONTHLY;BYDAY=2TU'), DateTime(2026, 12, 1), DateTime(2027, 3, 1))),
        ['2026-12-08', '2027-01-12', '2027-02-09']);
    expect(days(expand(ev(DateTime(2026, 12, 25, 10), 'FREQ=MONTHLY;BYDAY=-1FR'), DateTime(2026, 12, 1), DateTime(2027, 3, 1))),
        ['2026-12-25', '2027-01-29', '2027-02-26']);
  });

  test('bis zu einem Datum', () {
    expect(days(expand(ev(DateTime(2026, 12, 8, 10), 'FREQ=DAILY;INTERVAL=3;UNTIL=20261215T225959Z'), DateTime(2026, 12, 1), DateTime(2027, 1, 1))),
        ['2026-12-08', '2026-12-11', '2026-12-14']);
  });

  // Gemeinsame Fälle mit dem Webmailer (web/test/cal-rrule.test.ts liest dieselbe Datei)
  test('gemeinsame Fälle (web/test/rrule-vectors.json)', () {
    final cases = jsonDecode(File('web/test/rrule-vectors.json').readAsStringSync()) as List;
    for (final c in cases.cast<Map<String, dynamic>>()) {
      final l = expand(ev(DateTime.parse(c['start'] as String), c['rule'] as String), DateTime.parse(c['from'] as String), DateTime.parse(c['to'] as String));
      expect(days(l), (c['days'] as List).cast<String>(), reason: c['name'] as String);
      if (c['hour'] != null) {
        for (final e in l) {
          expect(e.startLocal.hour, c['hour'], reason: '${c['name']}: Uhrzeit');
        }
      }
    }
  });
}
