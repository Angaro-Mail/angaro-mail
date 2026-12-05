import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/tr.dart';
import 'birthday_reminders.dart';

/// Wöchentlicher Schutz-Bericht: eine lokale Benachrichtigung am Sonntag um 18 Uhr mit den
/// Zählern der Woche (Zählpixel, Skripte, auffällige und gefährliche Mails). Nichts verlässt das Gerät.
/// Wird bei jeder neuen Zählung neu geplant, damit die Zahlen stimmen – auch wenn Angaro geschlossen ist.
class WeeklyReport {
  WeeklyReport(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;
  static const id = 0x40000100;
  static const payloadPrefix = 'protect_report:';

  /// Zahlen und Zeitpunkt aus dem Payload der Mitteilung
  static (DateTime, Map<String, int>)? decode(String? payload) {
    if (payload == null || !payload.startsWith(payloadPrefix)) return null;
    try {
      final j = (jsonDecode(payload.substring(payloadPrefix.length)) as Map).cast<String, Object?>();
      final at = DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt());
      return (at, {for (final k in const ['pixels', 'scripts', 'links', 'warned', 'danger']) k: (j[k] as num?)?.toInt() ?? 0});
    } catch (_) {
      return null;
    }
  }

  static NotificationDetails _details(String title, String body) => NotificationDetails(
        android: AndroidNotificationDetails('protect_report', tr('Schutz-Bericht'),
            channelDescription: tr('Wöchentliche Übersicht, wovor Angaro dich geschützt hat'), importance: Importance.low,
            // ausklappbar: jede Zahl in einer eigenen Zeile statt einer abgeschnittenen Zeile
            styleInformation: BigTextStyleInformation(body, contentTitle: title)),
        iOS: const DarwinNotificationDetails(threadIdentifier: 'protect_report'),
        macOS: const DarwinNotificationDetails(threadIdentifier: 'protect_report'),
        windows: WindowsNotificationDetails(),
      );

  /// Sonntag 18:00 der laufenden Woche
  static DateTime nextSlot(DateTime now) {
    final d = DateTime(now.year, now.month, now.day + (7 - now.weekday));
    return DateTime(d.year, d.month, d.day, 18);
  }

  /// Text des Berichts – null, wenn diese Woche nichts zu melden ist
  static (String, String)? text(Map<String, int> w) {
    final parts = [
      if (w['pixels']! > 0) tr('Zählpixel blockiert: {n}', {'n': w['pixels']!}),
      if (w['scripts']! > 0) tr('Skripte blockiert: {n}', {'n': w['scripts']!}),
      if ((w['links'] ?? 0) > 0) tr('Tracking-Links entschärft: {n}', {'n': w['links']!}),
      if (w['warned']! > 0) tr('Auffällige Mails markiert: {n}', {'n': w['warned']!}),
      if (w['danger']! > 0) tr('Gefährliche Mails erkannt: {n}', {'n': w['danger']!}),
    ];
    if (parts.isEmpty) return null;
    return (tr('🛡️ Dein Schutz-Bericht dieser Woche'), parts.join('\n'));
  }

  Future<void> reschedule(MailStore store, {required bool enabled, DateTime? now}) async {
    final t = now ?? DateTime.now();
    await _plugin.cancel(id: id);
    if (!enabled) return;
    final at = nextSlot(t);
    if (!at.isAfter(t)) return;
    final week = ProtectStats(store).week(t);
    final msg = text(week);
    if (msg == null) return;
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: tz.TZDateTime.from(at, BirthdayReminders.localZone(t)),
      notificationDetails: _details(msg.$1, msg.$2),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: msg.$1,
      body: msg.$2,
      // Zahlen mitgeben: das Fenster zeigt genau diese Woche, auch wenn man erst später tippt
      payload: '$payloadPrefix${jsonEncode({'at': at.millisecondsSinceEpoch, ...week})}',
    );
  }
}
