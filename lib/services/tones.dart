import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/tr.dart';

/// Benachrichtigungstöne: eigene Angaro-Töne (assets/sounds, erzeugt mit tools/tones.py),
/// der Systemton oder aus. Gilt je Gerät.
///
/// - iOS/macOS: Die Töne liegen in Library/Sounds der App – dort sucht das System eigene Töne.
///   Für Push trägt der Push-Dienst den Dateinamen ein (Gerät meldet den Ton mit an).
/// - Android: Töne als res/raw (tool/configure_platforms.dart); je Ton ein eigener Kanal,
///   weil Android den Ton eines Kanals nach dem Anlegen nicht mehr ändert.
/// - Windows: nur Systemton oder aus.
class NotifyTones {
  static const off = 'off';
  static const system = 'system';
  static const custom = ['kristall', 'glocke', 'tropfen', 'harfe', 'marimba', 'pling'];

  static bool get customSupported => Platform.isIOS || Platform.isMacOS || Platform.isAndroid;

  static List<String> get choices => [off, system, if (customSupported) ...custom];

  static String label(String id) => switch (id) {
        off => tr('Kein Ton'),
        system => tr('Systemton'),
        'kristall' => tr('Kristall'),
        'glocke' => tr('Glocke'),
        'tropfen' => tr('Tropfen'),
        'harfe' => tr('Harfe'),
        'marimba' => tr('Marimba'),
        'pling' => tr('Pling'),
        _ => id,
      };

  static String normalize(String? id) => id != null && choices.contains(id) ? id : system;

  static String? _file(String id) => custom.contains(id) ? 'angaro_$id' : null;

  static String androidChannel(String id) => id == off ? 'new_mail_silent' : id == system ? 'new_mail' : 'new_mail_$id';

  static String androidChannelName(String id) =>
      id == system ? tr('Neue E-Mails') : '${tr('Neue E-Mails')} · ${label(id)}';

  static AndroidNotificationSound? androidSound(String id) {
    final f = _file(id);
    return f == null ? null : RawResourceAndroidNotificationSound(f);
  }

  static String? darwinSound(String id) {
    final f = _file(id);
    return f == null ? null : '$f.wav';
  }

  /// iOS/macOS: Töne nach Library/Sounds kopieren (einmalig bzw. wenn sie fehlen).
  static Future<void> install() async {
    if (!Platform.isIOS && !Platform.isMacOS) return;
    try {
      final dir = Directory('${(await getLibraryDirectory()).path}/Sounds');
      await dir.create(recursive: true);
      for (final id in custom) {
        final name = '${_file(id)}.wav';
        final f = File('${dir.path}/$name');
        final data = await rootBundle.load('assets/sounds/$name');
        if (f.existsSync() && f.lengthSync() == data.lengthInBytes) continue;
        await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      }
    } catch (_) {
      // ohne eigene Töne spielt das System den Standardton
    }
  }
}
