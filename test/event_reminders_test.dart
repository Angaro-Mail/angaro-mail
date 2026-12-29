import 'package:angaro/calendar/calendar_data.dart';
import 'package:angaro/services/event_reminders.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Erinnerungen: über 14 Tage hinaus gemerkt, vergangene fallen weg, Liste übersteht Speichern', () {
    final now = DateTime(2027, 1, 4, 8);
    CalEvent ev(String id, DateTime s, List<int> alarms) => CalEvent(
        uid: id, summary: id, start: s.millisecondsSinceEpoch, end: s.add(const Duration(hours: 1)).millisecondsSinceEpoch)
      ..alarms = alarms;
    final list = [
      ev('vorbei', DateTime(2027, 1, 3, 9), [15]),
      ev('bald', DateTime(2027, 1, 4, 10), [15, 60]),
      ev('in40Tagen', DateTime(2027, 2, 13, 9), [30]),
    ];
    final p = EventReminders.plan(list, now);
    expect(p.map((x) => x['uid']), ['bald', 'bald', 'in40Tagen']);
    final back = EventReminders.decode(EventReminders.encode(p));
    expect(back.length, 3);
    expect(back.first['at'], DateTime(2027, 1, 4, 9).millisecondsSinceEpoch);
    expect(EventReminders.decode('kaputt'), isEmpty);
  });
}
