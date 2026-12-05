import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Ergebnis beim Anlegen einer Erinnerung
enum ReminderResult { ok, denied, noList, error }

/// Erweiterung „Erinnerungen“: Mails als Apple-Erinnerung (iPhone, iPad, Mac) über EventKit.
/// Auf anderen Geräten gibt es diese Erweiterung nicht – dort bleibt „Erinnern“ (Mail kommt wieder).
class AppleReminders {
  static const _ch = MethodChannel('angaro/reminders');

  /// Nur auf Apple-Geräten
  static bool get supported => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  /// granted | unknown | denied
  static Future<String> status() async {
    if (!supported) return 'denied';
    try {
      return await _ch.invokeMethod<String>('status') ?? 'unknown';
    } catch (_) {
      return 'unknown';
    }
  }

  /// Legt eine Erinnerung in der Standardliste an (fragt beim ersten Mal nach der Erlaubnis).
  static Future<ReminderResult> add({required String title, String? notes, String? url, DateTime? due}) async {
    if (!supported) return ReminderResult.error;
    try {
      final r = await _ch.invokeMethod<String>('add', {
        'title': title,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        if (url != null) 'url': url,
        if (due != null) 'due': due.millisecondsSinceEpoch,
      });
      return switch (r) {
        'ok' => ReminderResult.ok,
        'denied' => ReminderResult.denied,
        'nolist' => ReminderResult.noList,
        _ => ReminderResult.error,
      };
    } catch (_) {
      return ReminderResult.error;
    }
  }
}
