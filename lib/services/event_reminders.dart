import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import '../calendar/calendar_data.dart';
import '../ui/format.dart' show clockTime, dayMonth;
import '../l10n/tr.dart';
import 'birthday_reminders.dart' show BirthdayReminders;

/// Erinnerungen an Termine (VALARM: „15 Minuten vorher“ …) als geplante Mitteilungen.
///
/// Geplant werden höchstens 24 auf einmal – iOS erlaubt 64 geplante Mitteilungen je App,
/// den Rest teilen sich Geburtstage und Schutz-Bericht. Die App rechnet die nächsten [days] Tage aus
/// und merkt sich alle Erinnerungen ([plan], kv `events.reminders`); der Hintergrund-Abruf plant daraus
/// ohne Netz nach ([scheduleFrom]) – sonst endeten die Erinnerungen, wenn die App länger nicht offen war.
/// Neu gerechnet wird beim Start, beim Zurückkommen, nach jeder Änderung im Kalender.
class EventReminders {
  EventReminders(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;

  static const _idBase = 0x50000000;
  static const max = 24; // iOS: 64 je App – Geburtstage 20, Termine 24, Fristen 16
  static const days = 60;
  static const kvKey = 'events.reminders';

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

  /// Alle künftigen Erinnerungen als speicherbare Liste (Zeitpunkt, Titel, Text, Termin) – höchstens 200
  static List<Map<String, Object>> plan(Iterable<CalEvent> events, DateTime now) => [
        for (final (at, e, m) in due(events, now).take(200))
          {
            'at': at.millisecondsSinceEpoch,
            'title': e.summary.isEmpty ? tr('Termin') : e.summary,
            'body': [when(e, m), if (e.location.isNotEmpty) e.location].join(' · '),
            'uid': e.uid,
          },
      ];

  static String encode(List<Map<String, Object>> p) => jsonEncode(p);

  static List<Map<String, Object?>> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [for (final x in jsonDecode(raw) as List) (x as Map).cast<String, Object?>()];
    } catch (_) {
      return const [];
    }
  }

  /// Rechnet neu und gibt die Liste zum Merken zurück ([save] z. B. in den kv-Speicher)
  Future<void> reschedule(List<CalEvent> events, {DateTime? now, void Function(String raw)? save}) async {
    final t = now ?? DateTime.now();
    final p = plan(events, t);
    save?.call(encode(p));
    await scheduleFrom(p, now: t);
  }

  /// Plant die nächsten [max] noch nicht vergangenen Erinnerungen aus einer gemerkten Liste
  Future<void> scheduleFrom(List<Map<String, Object?>> plan, {DateTime? now}) async {
    final t = now ?? DateTime.now();
    // bis 40 freigeben: dieser Bereich wurde früher auch von den Fristen benutzt
    for (var i = 0; i < 40; i++) {
      await _plugin.cancel(id: _idBase + i);
    }
    var n = 0;
    for (final x in plan) {
      if (n >= max) break;
      final ms = x['at'];
      if (ms is! int) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(ms);
      if (!at.isAfter(t)) continue;
      await _plugin.zonedSchedule(
        id: _idBase + n,
        scheduledDate: tz.TZDateTime.from(at, BirthdayReminders.localZone(t)),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: '${x['title'] ?? tr('Termin')}',
        body: '${x['body'] ?? ''}',
        payload: 'event:${x['uid'] ?? ''}',
      );
      n++;
    }
  }
}
