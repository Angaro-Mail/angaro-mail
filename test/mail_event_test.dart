import 'package:angaro/calendar/mail_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 7, 12);

  test('ics: Termin mit Uhrzeit (UTC) und gefalteten Zeilen', () {
    const ics = 'BEGIN:VCALENDAR\r\nMETHOD:PUBLISH\r\nBEGIN:VEVENT\r\nUID:abc@x\r\nSUMMARY:Zahnarzt\\, Kontrolle\r\n'
        'DTSTART:20261212T093000Z\r\nDTEND:20261212T101500Z\r\nLOCATION:Praxis Dr. Huber\r\n'
        'DESCRIPTION:Bitte 10 Minuten\r\n  früher kommen\r\nORGANIZER;CN="Praxis Huber":mailto:info@huber.example\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
    final ev = eventFromIcs(ics)!;
    expect(ev.uid, 'abc@x');
    expect(ev.summary, 'Zahnarzt, Kontrolle');
    expect(ev.allDay, false);
    expect(ev.start, DateTime.utc(2026, 12, 12, 9, 30).millisecondsSinceEpoch);
    expect(ev.end - ev.start, 45 * 60000);
    expect(ev.location, 'Praxis Dr. Huber');
    expect(ev.description, 'Bitte 10 Minuten früher kommen');
    expect(ev.organizer?.email, 'info@huber.example');
  });

  test('ics: ganztägig, abgesagt', () {
    final ev = eventFromIcs('BEGIN:VEVENT\nDTSTART;VALUE=DATE:20261224\nSUMMARY:Heiligabend\nEND:VEVENT')!;
    expect(ev.allDay, true);
    expect(ev.startDate, '2026-12-24');
    expect(ev.endDate, '2026-12-25');
    expect(eventFromIcs('METHOD:CANCEL\nBEGIN:VEVENT\nDTSTART:20261224T100000\nEND:VEVENT'), isNull);
  });

  test('Text: Terminbestätigung mit Datum und Uhrzeit', () {
    final ev = eventFromText('Terminbestätigung Friseur', 'Hallo Daniel,\nIhr Termin am 15.12.2026 um 10:30 Uhr ist bestätigt.\nOrt: Hauptplatz 3, Klagenfurt', now: now)!;
    expect(DateTime.fromMillisecondsSinceEpoch(ev.start), DateTime(2026, 12, 15, 10, 30));
    expect(ev.end - ev.start, 3600000);
    expect(ev.location, 'Hauptplatz 3, Klagenfurt');
    expect(ev.summary, 'Terminbestätigung Friseur');
  });

  test('Text: ausgeschriebener Monat, Uhrzeitspanne, Englisch', () {
    final de = eventFromText('Ihre Buchung', 'Wir bestätigen Ihre Buchung für den 3. Jänner 2027, 14:00–15:30.', now: now)!;
    expect(DateTime.fromMillisecondsSinceEpoch(de.start), DateTime(2027, 1, 3, 14));
    expect(de.end - de.start, 90 * 60000);
    final en = eventFromText('Appointment confirmed', 'Your appointment on December 20, 2026 at 3:30 pm is confirmed.', now: now)!;
    expect(DateTime.fromMillisecondsSinceEpoch(en.start), DateTime(2026, 12, 20, 15, 30));
  });

  test('Text: ohne Bestätigung oder vergangen → nichts', () {
    expect(eventFromText('Newsletter', 'Am 15.12.2026 um 10:30 gibt es Angebote.', now: now), isNull);
    expect(eventFromText('Termin bestätigt', 'Ihr Termin am 01.12.2026 um 10:30 ist bestätigt.', now: now), isNull);
  });
}
