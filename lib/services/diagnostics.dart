import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/services.dart';

import '../l10n/tr.dart';
import '../state/app_controller.dart';
import 'notifications.dart';
import 'push.dart';
import 'runtime.dart';

/// Diagnosedaten für „Problem melden“. Bewusst ohne Mail-Inhalte, Betreffs, Kontakte, Passwörter,
/// Tokens und E-Mail-Adressen – nur, was zum Eingrenzen technischer Fehler nötig ist.
class Diagnostics {
  Diagnostics._();

  static const _device = MethodChannel('angaro/device');

  static Future<Map<String, Object?>> collect(AppController c) async {
    final store = c.service.store;
    Map<String, Object?>? device;
    if (Platform.isAndroid) {
      try {
        final info = await _device.invokeMapMethod<String, Object?>('info');
        device = {'model': info?['model'], 'sdk': info?['sdk'], 'playServices': info?['playServices']};
      } catch (_) {}
    }
    int? dbBytes;
    try {
      final env = AppRuntime.env;
      dbBytes = File(env.profiles.dbPath(env.profile)).lengthSync();
    } catch (_) {}
    final check = MailNotifications.instance.lastCheck;
    return {
      'app': {
        'version': AngaroVersion.current,
        'build': AngaroVersion.build,
        'platform': CloudApi.clientPlatform,
        'os': Platform.operatingSystemVersion,
        'language': Tr.lang,
        if (device != null) 'device': device,
      },
      'angaroAccount': {'signedIn': c.cloud.isSignedIn, 'pro': c.isPro},
      'mailAccounts': [
        for (final a in c.accounts)
          {
            'protocol': a.protocol.name,
            'auth': a.auth.name,
            'provider': a.provider,
            'incoming': '${a.imap.host}:${a.imap.port} ${a.imap.security.name}',
            'outgoing': '${a.smtp.host}:${a.smtp.port} ${a.smtp.security.name}',
            'ownSmtpUser': a.smtp.user != null,
            if (a.isPop) 'popKeepOnServer': a.popKeepOnServer,
            'folders': _safe(() => store.folders(a.id).length),
            'messages': _safe(() => store.messageCountOf(a.id)),
          },
      ],
      'sync': {
        'running': c.isSyncing,
        if (check != null) 'lastCheck': check.at.toIso8601String().substring(0, 19),
        if (check?.error != null) 'lastCheckError': DiagLog.scrub(check!.error!),
      },
      'push': PushNotifications.instance.status.value.name,
      'storage': {'databaseKB': dbBytes == null ? null : dbBytes ~/ 1024},
      'recentErrors': DiagLog.recent(),
    };
  }

  static int? _safe(int Function() f) {
    try {
      return f();
    } catch (_) {
      return null;
    }
  }
}
