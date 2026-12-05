import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_badge_plus/app_badge_plus.dart';

import 'push.dart';

/// Zahl ungelesener Mails am App-Symbol (iPhone, iPad, Android, Mac).
///
/// iPhone/iPad/Mac: Läuft die App nicht, zählt die Notification Service Extension bei jeder neuen Mail
/// selbst eins dazu (platform_overlay/…/NotificationService.swift). Dafür legt die App hier den
/// aktuellen Stand im gemeinsamen Schlüsselbund ab (push.badge: Zahl + schon mitgezählte Meldungen).
class AppBadge {
  AppBadge._();

  static String? _lastSig;
  static DateTime _lastAt = DateTime(2000);

  static bool get _supported => Platform.isIOS || Platform.isAndroid || Platform.isMacOS;

  /// [have]: ungelesene Mails, die schon in [unread] stecken (lokale Konto-ID, UID) – kommt dafür noch
  /// eine Meldung an, zählt die Extension sie nicht ein zweites Mal
  static void set(int unread, [List<(String, int)> have = const []]) {
    if (!_supported) return;
    final n = unread < 0 ? 0 : unread;
    // Gleicher Wert: höchstens alle 30 Sekunden erneut setzen – die Extension kann die Zahl inzwischen erhöht haben
    final sig = '$n/${have.length}/${have.isEmpty ? '' : have.first.$2}';
    if (sig == _lastSig && DateTime.now().difference(_lastAt) < const Duration(seconds: 30)) return;
    _lastSig = sig;
    _lastAt = DateTime.now();
    unawaited(AppBadgePlus.updateBadge(n).catchError((_) {}));
    if (Platform.isIOS || Platform.isMacOS) {
      unawaited(_store(n, have));
    }
  }

  static Future<void> _store(int n, List<(String, int)> have) async {
    try {
      // Meldungen tragen die Push-Kennung des Kontos → lokale IDs zurückübersetzen
      final map = (jsonDecode(await PushNotifications.storage.read(key: PushNotifications.kMap) ?? '{}') as Map).cast<String, String>();
      final toPush = {for (final e in map.entries) e.value: e.key};
      final keys = [for (final (a, u) in have) if (toPush[a] != null) '${toPush[a]}/$u'];
      await PushNotifications.storage.write(key: PushNotifications.kBadge, value: jsonEncode({'n': n, 'ids': <String>[], 'have': keys}));
    } catch (_) {}
  }
}
