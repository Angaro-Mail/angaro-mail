import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import '../calendar/calendar_data.dart';
import '../ui/format.dart' show clockTime, dayMonth;
import '../l10n/tr.dart';
import 'birthday_reminders.dart' show BirthdayReminders;

/// Erinnerungen an Termine (VALARM: „15 Minuten vorher“ …) als geplante Mitteilungen.
///
/// Geplant werden die nächsten 14 Tage, höchstens 24 – iOS erlaubt 64 geplante Mitteilungen je App,
/// den Rest teilen sich Geburtstage und Schutz-Bericht. Neu geplant wird beim Start, nach jeder
/// Änderung im Kalender und beim Öffnen des Kalenders.
class EventReminders {
  EventReminders(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;

  static const _idBase = 0x50000000;
  static const max = 24; // iOS: 64 je App – Geburtstage 20, Termine 24, Fristen 16
  static const days = 14;

  static NotificationDetails get _details => NotificationDetails(
        android: AndroidNotificationDetails('events', tr('Termine'),
            channelDescription: tr('Erinnerung an Termine im Kalender'), importance: Importance.high, category: AndroidNotificationCategory.reminder),
        iOS: const DarwinNotificationDetails(threadIdentifier: 'events', interruptionLevel: InterruptionLevel.timeSensitive),
        macOS: const DarwinNotificationDetails(threadIdentifier: 'events'),
        windows: WindowsNotificationDetails(),
      );

  /// Alle Erinnerungen der Termine im Zeitraum (Zeitpunkt, Termin, Minuten vorher), nächste zuerst
  static List<(DateTime, CalEvent, int)> due(Iterable<CalEvent> events, DateTime now) {
    final out = <(DateTime, CalEvent, int)>[];
    final seen = <String>{};
    for (final e in events) {
      if (e.status == 'CANCELLED') continue;
      for (final m in e.alarms) {
        // ganztägig: Erinnerung relativ zu 9:00 am Tag (wie Apple/Google bei „am Tag des Termins“)
        final start = e.allDay ? DateTime(e.startLocal.year, e.startLocal.month, e.startLocal.day, 9) : e.startLocal;
        final at = start.subtract(Duration(minutes: m));
        if (!at.isAfter(now)) continue;
        if (seen.add('${e.uid}|${e.start}|$m')) out.add((at, e, m));
      }
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// „in 15 Minuten“, „morgen um 9:00“ …
  static String when(CalEvent e, int minutes) {
    if (e.allDay) return minutes < 24 * 60 ? tr('Heute, ganztägig') : tr('Am {v}, ganztägig', {'v': dayMonth(e.startLocal)});
    final time = clockTime(e.startLocal);
    if (minutes == 0) return tr('Jetzt · {v}', {'v': time});
    if (minutes < 60) return tr('In {n} Minuten · {v}', {'n': minutes, 'v': time});
    if (minutes < 24 * 60) return tr('Um {v}', {'v': time});
    return tr('{d} um {v}', {'d': dayMonth(e.startLocal), 'v': time});
  }

  Future<void> reschedule(List<CalEvent> events, {DateTime? now}) async {
    final t = now ?? DateTime.now();
    // bis 40 freigeben: dieser Bereich wurde früher auch von den Fristen benutzt
    for (var i = 0; i < 40; i++) {
      await _plugin.cancel(id: _idBase + i);
    }
    var n = 0;
    for (final (at, e, m) in due(events, t)) {
      if (n >= max) break;
      await _plugin.zonedSchedule(
        id: _idBase + n,
        scheduledDate: tz.TZDateTime.from(at, BirthdayReminders.localZone(t)),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: e.summary.isEmpty ? tr('Termin') : e.summary,
        body: [when(e, m), if (e.location.isNotEmpty) e.location].join(' · '),
        payload: 'event:${e.uid}',
      );
      n++;
    }
  }
}
