import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../l10n/tr.dart';
import 'notifications.dart' show birthdayCategory, birthdayGreetAction, birthdayOkAction;
import 'tones.dart';

/// Einstellung: ein/aus, am Tag oder am Vortag, Uhrzeit (Standard 9:00 am Tag).
class BirthdayPrefs {
  const BirthdayPrefs({this.enabled = true, this.dayBefore = false, this.hour = 9, this.minute = 0, this.tone = NotifyTones.system});

  /// Eigener Ton für Geburtstage (anders als neue Mails), wählbar
  final String tone;
  final bool enabled;
  final bool dayBefore;
  final int hour;
  final int minute;

  factory BirthdayPrefs.fromJson(Map<String, Object?> j) {
    final parts = (j['time'] as String? ?? '09:00').split(':');
    return BirthdayPrefs(
      enabled: j['enabled'] != false,
      dayBefore: j['when'] == 'before',
      hour: (int.tryParse(parts.first) ?? 9).clamp(0, 23),
      minute: (int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0).clamp(0, 59),
      tone: j['tone'] is String ? j['tone'] as String : NotifyTones.system,
    );
  }

  Map<String, Object?> toJson() => {
        'enabled': enabled,
        'when': dayBefore ? 'before' : 'day',
        'time': '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
        'tone': tone,
      };

  BirthdayPrefs copyWith({bool? enabled, bool? dayBefore, int? hour, int? minute, String? tone}) => BirthdayPrefs(
      enabled: enabled ?? this.enabled,
      dayBefore: dayBefore ?? this.dayBefore,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      tone: tone ?? this.tone);
}

/// Plant Benachrichtigungen für Geburtstage (Zeitpunkt aus den Einstellungen).
///
/// Alle Plattformen (auch Windows) unterstützen geplante Benachrichtigungen;
/// sie erscheinen also auch, wenn Angaro gerade nicht läuft. Bei jeder Änderung
/// am Adressbuch wird neu geplant. iOS erlaubt höchstens 64 – Geburtstage nutzen 20, Termine 36.
class BirthdayReminders {
  BirthdayReminders(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;

  /// Eigener ID-Bereich, damit sich nichts mit Mail-Benachrichtigungen überschneidet.
  static const _idBase = 0x40000000;
  static const _max = 20; // iOS: 64 geplante Mitteilungen je App – Termine nutzen 36

  /// Ton je Einstellung; Android: je Ton ein eigener Kanal (der Ton eines Kanals ist danach fest)
  static NotificationDetails _details(String tone) {
    final t = NotifyTones.normalize(tone);
    final silent = t == NotifyTones.off;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        t == NotifyTones.system ? 'birthdays' : 'birthdays_$t',
        t == NotifyTones.system ? tr('Geburtstage') : '${tr('Geburtstage')} · ${NotifyTones.label(t)}',
        channelDescription: tr('Erinnerung an Geburtstage deiner Kontakte'),
        importance: Importance.defaultImportance,
        playSound: !silent,
        sound: NotifyTones.androidSound(t),
        actions: [
          AndroidNotificationAction(birthdayOkAction, tr('OK'), cancelNotification: true),
          AndroidNotificationAction(birthdayGreetAction, tr('Glückwunsch senden'), showsUserInterface: true, cancelNotification: true),
        ],
      ),
      iOS: DarwinNotificationDetails(threadIdentifier: 'birthdays', categoryIdentifier: birthdayCategory, presentSound: !silent, sound: NotifyTones.darwinSound(t)),
      macOS: DarwinNotificationDetails(threadIdentifier: 'birthdays', categoryIdentifier: birthdayCategory, presentSound: !silent, sound: NotifyTones.darwinSound(t)),
      windows: WindowsNotificationDetails(),
    );
  }

  static tz.Location? _zone;

  /// Zeitzone des Geräts als IANA-Zone. Wichtig für iOS/macOS: Dort wird die Uhrzeit in der
  /// übergebenen Zone als Kalenderzeit geplant – mit UTC kam 9:00 MEZ schon um 8:00.
  /// Ohne Zusatz-Plugin: die Zone suchen, deren Abstand zu UTC im nächsten Jahr Tag für Tag
  /// mit der Gerätezeit übereinstimmt (inkl. Sommerzeit-Umstellungen).
  static tz.Location localZone([DateTime? now]) {
    if (_zone != null) return _zone!;
    tzdata.initializeTimeZones();
    final start = (now ?? DateTime.now()).toUtc();
    final samples = [for (var d = 0; d <= 400; d++) start.add(Duration(days: d))];
    final offsets = [for (final u in samples) u.toLocal().timeZoneOffset.inMinutes];
    bool fits(tz.Location l, int step) {
      for (var i = 0; i < samples.length; i += step) {
        if (l.timeZone(samples[i].millisecondsSinceEpoch).offset.inMinutes != offsets[i]) return false;
      }
      return true;
    }

    final all = tz.timeZoneDatabase.locations.values.where((l) => fits(l, 50) && fits(l, 1)).toList();
    // Bekannte Großstadt-Zonen bevorzugen (z. B. Europe/Vienna statt Etc/…)
    all.sort((a, b) => (a.name.startsWith('Etc/') ? 1 : 0) - (b.name.startsWith('Etc/') ? 1 : 0));
    return _zone = all.isNotEmpty ? all.first : tz.UTC;
  }

  /// Probe: in einer Minute eine Geburtstags-Mitteilung (prüft, ob geplante Mitteilungen auf dem Gerät ankommen)
  Future<void> test({BirthdayPrefs prefs = const BirthdayPrefs()}) async {
    final t = DateTime.now().add(const Duration(minutes: 1));
    await _plugin.zonedSchedule(
      id: _idBase + 0x100,
      scheduledDate: tz.TZDateTime.from(t, localZone()),
      notificationDetails: _details(prefs.tone),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: tr('🎂 {displayName} hat heute Geburtstag', {'displayName': 'Angaro'}),
      body: tr('Schick doch ein paar liebe Worte.'),
    );
  }

  /// Wie viele Mitteilungen sind gerade geplant (alle Arten)?
  Future<int> pending() async => (await _plugin.pendingNotificationRequests()).length;

  Future<void> reschedule(List<Contact> contacts, {DateTime? now, BirthdayPrefs prefs = const BirthdayPrefs()}) async {
    final t = now ?? DateTime.now();
    // Alle eigenen IDs freigeben – auch solche aus früheren App-Starts.
    for (var i = 0; i < 50; i++) { // früher bis zu 50 geplant
      await _plugin.cancel(id: _idBase + i);
    }
    if (!prefs.enabled) return;
    var scheduled = 0;
    final upcoming = Birthdays.upcoming(contacts, now: t, days: 366);
    for (final b in upcoming) {
      if (scheduled >= _max) break;
      final at = DateTime(b.date.year, b.date.month, b.date.day - (prefs.dayBefore ? 1 : 0), prefs.hour, prefs.minute);
      if (!at.isAfter(t)) continue; // Zeitpunkt vorbei → zeigt die App selbst an
      final age = b.age;
      final name = b.contact.displayName;
      await _plugin.zonedSchedule(
        id: _idBase + scheduled,
        scheduledDate: tz.TZDateTime.from(at, localZone(t)),
        notificationDetails: _details(prefs.tone),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: prefs.dayBefore
            ? tr('🎂 {displayName} hat morgen Geburtstag', {'displayName': name})
            : tr('🎂 {displayName} hat heute Geburtstag', {'displayName': name}),
        body: prefs.dayBefore
            ? (age == null ? tr('Denk an ein paar liebe Worte.') : tr('Wird morgen {age}. Denk an ein paar liebe Worte.', {'age': age}))
            : (age == null ? tr('Schick doch ein paar liebe Worte.') : tr('Wird heute {age}. Schick doch ein paar liebe Worte.', {'age': age})),
        payload: 'birthday:${b.contact.id}',
      );
      scheduled++;
    }
  }
}
