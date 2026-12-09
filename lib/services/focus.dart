import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../l10n/tr.dart';
import 'birthday_reminders.dart';
import 'push.dart';

/// Ruhezeiten (Angaro Pro): in dieser Zeit nichts melden – außer Favoriten, wenn erlaubt.
/// Gleiche Form wie im Webmailer (web/lib/notify.ts).
class QuietHours {
  const QuietHours({this.enabled = false, this.from = '20:00', this.to = '07:00', this.days = const [0, 1, 2, 3, 4, 5, 6], this.allowVip = true});

  final bool enabled;
  final String from;
  final String to;

  /// Wochentage wie in JavaScript: 0 = Sonntag … 6 = Samstag
  final List<int> days;
  final bool allowVip;

  factory QuietHours.fromJson(Map<String, Object?> j) => QuietHours(
        enabled: j['enabled'] == true,
        from: j['from'] as String? ?? '20:00',
        to: j['to'] as String? ?? '07:00',
        days: ((j['days'] as List?) ?? const [0, 1, 2, 3, 4, 5, 6]).whereType<num>().map((n) => n.toInt()).toList(),
        allowVip: j['allowVip'] != false,
      );

  Map<String, Object?> toJson() => {'enabled': enabled, 'from': from, 'to': to, 'days': days, 'allowVip': allowVip};

  QuietHours copyWith({bool? enabled, String? from, String? to, List<int>? days, bool? allowVip}) => QuietHours(
      enabled: enabled ?? this.enabled, from: from ?? this.from, to: to ?? this.to, days: days ?? this.days, allowVip: allowVip ?? this.allowVip);

  static int _min(String hm) {
    final p = hm.split(':');
    return (int.tryParse(p.first) ?? 0) * 60 + (int.tryParse(p.length > 1 ? p[1] : '0') ?? 0);
  }

  /// Liegt der Zeitpunkt in der Ruhezeit? (auch über Mitternacht, z. B. 20:00–07:00)
  bool active([DateTime? now]) {
    if (!enabled) return false;
    final n = now ?? DateTime.now();
    final day = n.weekday % 7; // Dart: 1 = Montag … 7 = Sonntag → 0 = Sonntag
    final cur = n.hour * 60 + n.minute;
    final f = _min(from), t = _min(to);
    if (f == t) return days.contains(day);
    if (f < t) return days.contains(day) && cur >= f && cur < t;
    if (cur >= f) return days.contains(day);
    if (cur < t) return days.contains((day + 6) % 7);
    return false;
  }
}

/// Einstellungen „Ruhezeiten & VIP“ und „An Fristen erinnern“ – je Gerät (wie im Webmailer je Browser)
class FocusPrefs {
  const FocusPrefs({this.vipOnly = false, this.quiet = const QuietHours(), this.reminders = true});

  final bool vipOnly;
  final QuietHours quiet;
  final bool reminders;

  factory FocusPrefs.fromJson(Map<String, Object?> j) => FocusPrefs(
        vipOnly: j['vipOnly'] == true,
        quiet: QuietHours.fromJson(((j['quiet'] as Map?) ?? const {}).cast<String, Object?>()),
        reminders: j['reminders'] != false,
      );

  Map<String, Object?> toJson() => {'vipOnly': vipOnly, 'quiet': quiet.toJson(), 'reminders': reminders};

  FocusPrefs copyWith({bool? vipOnly, QuietHours? quiet, bool? reminders}) =>
      FocusPrefs(vipOnly: vipOnly ?? this.vipOnly, quiet: quiet ?? this.quiet, reminders: reminders ?? this.reminders);

  /// Darf eine Mail dieses Absenders jetzt gemeldet werden?
  bool allows(bool isVip, [DateTime? now]) {
    if (vipOnly && !isVip) return false;
    if (quiet.active(now)) return quiet.allowVip && isVip;
    return true;
  }

  /// Für die Push-Meldungen (Android: Dart, Apple: Notification Service Extension) im
  /// gemeinsamen Schlüsselbund ablegen – mit den Hashes der Favoriten statt ihrer Adressen.
  static Future<void> publish(FocusPrefs? prefs, Iterable<String> vipEmails) async {
    try {
      if (prefs == null || (!prefs.vipOnly && !prefs.quiet.enabled)) {
        await PushNotifications.storage.delete(key: kKey);
        return;
      }
      await PushNotifications.storage.write(
        key: kKey,
        value: jsonEncode({...prefs.toJson(), 'vip': [for (final e in vipEmails) quietHash(e)]}),
      );
    } catch (_) {}
  }

  static const kKey = 'push.focus';

  /// Prüfung für eine Push-Meldung (Android) anhand der abgelegten Einstellung
  static Future<bool> allowsPush(String? fromAddress) async {
    try {
      final raw = await PushNotifications.storage.read(key: kKey);
      if (raw == null) return true;
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      final vip = ((j['vip'] as List?) ?? const []).cast<String>().toSet();
      final isVip = fromAddress != null && vip.contains(quietHash(fromAddress));
      return FocusPrefs.fromJson(j).allows(isVip);
    } catch (_) {
      return true;
    }
  }
}

/// Erinnerungen an Fristen und eigene Erinnerungen bei offenen Zusagen (Angaro Pro).
/// Wie im Webmailer: Vortag 9:00 und Fälligkeitstag 8:00, dazu eigene Erinnerungszeit.
/// Als geplante Benachrichtigungen – kommen also auch, wenn Angaro gerade nicht läuft.
class CommitmentReminders {
  CommitmentReminders(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;
  // eigener Bereich (früher 0x50000000 – derselbe wie die Termin-Erinnerungen, die sich gegenseitig löschten)
  static const _idBase = 0x60000000;
  static const _max = 16;

  static NotificationDetails get _details => NotificationDetails(
        android: AndroidNotificationDetails('reminders', tr('Erinnerungen'), importance: Importance.high),
        iOS: const DarwinNotificationDetails(threadIdentifier: 'reminders'),
        macOS: const DarwinNotificationDetails(threadIdentifier: 'reminders'),
        windows: const WindowsNotificationDetails(),
      );

  /// [docs]: Sammlung „commitments“ (id, Daten); [auto]: an Fristen erinnern
  Future<void> reschedule(Iterable<(String, Map<String, Object?>)> docs, {required bool enabled, required bool auto, DateTime? now}) async {
    final t = now ?? DateTime.now();
    for (var i = 0; i < _max; i++) {
      await _plugin.cancel(id: _idBase + i);
    }
    if (!enabled) return;
    final due = <(DateTime, String, Map<String, Object?>)>[];
    for (final (_, c) in docs) {
      if ((c['status'] as String? ?? 'open') != 'open') continue;
      final remindAt = (c['remindAt'] as num?)?.toInt();
      if (remindAt != null) due.add((DateTime.fromMillisecondsSinceEpoch(remindAt), 'custom', c));
      final d = (c['due'] as num?)?.toInt();
      if (auto && d != null) {
        final day = DateTime.fromMillisecondsSinceEpoch(d);
        due.add((DateTime(day.year, day.month, day.day - 1, 9), 'tomorrow', c));
        due.add((DateTime(day.year, day.month, day.day, 8), 'today', c));
      }
    }
    due.removeWhere((x) => !x.$1.isAfter(t));
    due.sort((a, b) => a.$1.compareTo(b.$1));
    var n = 0;
    for (final (at, kind, c) in due.take(_max)) {
      final title = switch (kind) {
        'custom' => tr('Erinnerung'),
        'tomorrow' => tr('Frist morgen'),
        _ => tr('Frist heute'),
      };
      final who = (c['who'] as String? ?? '').trim();
      final text = (c['text'] as String? ?? '').trim();
      final body = (who.isEmpty ? text : '$who: $text');
      await _plugin.zonedSchedule(
        id: _idBase + n++,
        scheduledDate: tz.TZDateTime.from(at, BirthdayReminders.localZone(t)),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body.length > 180 ? '${body.substring(0, 179)}…' : body,
      );
    }
  }
}
