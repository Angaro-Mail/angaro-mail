import 'package:angaro/services/weekly_report.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Schutz-Bericht: Wochenzähler, Text, Sonntag 18 Uhr', () {
    final store = MailStore.inMemory();
    final p = ProtectStats(store);
    p.countMail('a/1', trackers: 3, scripts: 1, links: 2);
    p.countMail('a/2', danger: true);
    p.countMail('a/2', danger: true); // gleiche Mail zählt einmal
    final w = p.week();
    expect(w, {'pixels': 3, 'scripts': 1, 'warned': 0, 'danger': 1, 'links': 2});
    expect(p.week(DateTime.now().add(const Duration(days: 8)))['pixels'], 0, reason: 'neue Woche');
    final t = WeeklyReport.text(w)!;
    expect(t.$2, contains('3'));
    expect(t.$2, contains('Tracking-Links entschärft: 2'));
    expect(WeeklyReport.text({'pixels': 0, 'scripts': 0, 'warned': 0, 'danger': 0}), isNull);
    expect(WeeklyReport.nextSlot(DateTime(2026, 11, 13, 20)), DateTime(2026, 11, 15, 18)); // Freitag → Sonntag
    expect(WeeklyReport.nextSlot(DateTime(2026, 11, 15, 9)), DateTime(2026, 11, 15, 18));
  });
  test('Payload der Mitteilung wird gelesen', () {
    const p = 'protect_report:{"at":1796576400000,"pixels":4,"scripts":1,"links":0,"warned":2,"danger":0}';
    final d = WeeklyReport.decode(p)!;
    expect(d.$2['pixels'], 4);
    expect(d.$2['warned'], 2);
    expect(WeeklyReport.decode('protect_report'), isNull);
    expect(WeeklyReport.decode(null), isNull);
  });
}
