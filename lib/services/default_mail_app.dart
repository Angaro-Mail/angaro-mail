// Angaro als Standard-Mail-App: gelegentlich nachfragen und auf Wunsch in die Einstellungen springen.
//
// iPhone/iPad: iOS sagt Apps nicht, ob sie Standard-Mail-App sind (die Abfrage gibt es nur für Browser).
//   Deshalb einmal fragen; „Später“ fragt nach 30 Tagen wieder, „Zu den Einstellungen“ und
//   „Nicht mehr fragen“ beenden das Nachfragen.
// Android: Wir sehen, welche App mailto:-Links öffnet. Nur wenn eine andere App fest eingestellt ist,
//   fragen wir (Android selbst zeigt sonst ohnehin die Auswahl mit „Immer“). Höchstens alle 30 Tage.
// Mac/Windows/Linux: nichts.
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DefaultMailStatus {
  const DefaultMailStatus({this.isDefault, this.package, this.label});

  /// true = Angaro, false = andere App fest eingestellt, null = unbekannt bzw. keine festgelegt
  final bool? isDefault;
  final String? package;
  final String? label;
}

class DefaultMailApp {
  static const _ch = MethodChannel('angaro/default_mail');
  static const _gap = Duration(days: 30);
  static const _firstDelay = Duration(days: 1);
  static const kNever = 'defmail.never';
  static const kNext = 'defmail.next';

  static bool get supported => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  static Future<DefaultMailStatus> status() async {
    if (kIsWeb || !Platform.isAndroid) return const DefaultMailStatus();
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('status') ?? const {};
      return DefaultMailStatus(
          isDefault: m['isDefault'] as bool?, package: m['package'] as String?, label: m['label'] as String?);
    } catch (_) {
      return const DefaultMailStatus();
    }
  }

  /// iOS: Standard-Apps in den Einstellungen; Android: App-Infos der App, die gerade mailto: öffnet
  static Future<void> openSettings({String? package}) async {
    try {
      await _ch.invokeMethod('open', {if (package != null) 'package': package});
    } catch (_) {/* Einstellungen nicht erreichbar – nichts weiter */}
  }

  /// Ist jetzt ein Zeitpunkt zum Fragen? Beim allerersten Aufruf wird nur der Termin gemerkt (ein Tag später).
  static bool due(MailStore store, {required DateTime now}) {
    if (store.kvGet(kNever) == '1') return false;
    final next = int.tryParse(store.kvGet(kNext) ?? '');
    if (next == null) {
      store.kvSet(kNext, '${now.add(_firstDelay).millisecondsSinceEpoch}');
      return false;
    }
    return now.millisecondsSinceEpoch >= next;
  }

  static void later(MailStore store, {DateTime? now}) =>
      store.kvSet(kNext, '${(now ?? DateTime.now()).add(_gap).millisecondsSinceEpoch}');

  static void never(MailStore store) => store.kvSet(kNever, '1');
}
