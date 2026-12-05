import 'package:angaro/calendar/calendar_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('geteilter Kalender: .ics mit Terminen, „nur belegt“ ohne Titel und Ort', () {
    final ev = [
      CalEvent(uid: 'a@angaro.io', summary: 'Zahnarzt; Kontrolle', location: 'Linz, Hauptplatz', start: DateTime.utc(2026, 11, 25, 8).millisecondsSinceEpoch,
          end: DateTime.utc(2026, 11, 25, 9).millisecondsSinceEpoch, rrule: 'FREQ=WEEKLY'),
      CalEvent(uid: 'b', summary: 'Urlaub', allDay: true, startDate: '2026-12-24', endDate: '2026-12-27', start: 0, end: 0),
      CalEvent(uid: 'c', summary: 'Abgesagt', status: 'CANCELLED', start: 0, end: 0),
    ];
    final full = calendarIcs(ev, busyOnly: false, name: 'Angaro', now: DateTime.utc(2026, 11, 20));
    expect(full, startsWith('BEGIN:VCALENDAR\r\n'));
    expect(full, endsWith('END:VCALENDAR\r\n'));
    expect(full, contains(r'SUMMARY:Zahnarzt\; Kontrolle'));
    expect(full, contains('LOCATION:Linz\\, Hauptplatz'));
    expect(full, contains('DTSTART:20261125T080000Z'));
    expect(full, contains('RRULE:FREQ=WEEKLY'));
    expect(full, contains('DTSTART;VALUE=DATE:20261224'));
    expect(full, isNot(contains('Abgesagt')));
    final busy = calendarIcs(ev, busyOnly: true, name: 'Angaro');
    expect(busy, isNot(contains('Zahnarzt')));
    expect(busy, isNot(contains('Linz')));
    expect(busy, contains('CLASS:PRIVATE'));
  });
}
