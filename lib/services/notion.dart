import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Notion: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class Notion {
  static final _clients = Expando<NotionClient>();

  static NotionClient of(AppController c) => _clients[c] ??= NotionClient(
        load: () {
          final m = c.settingsDoc('integrations')['notion'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('notion');
          } else {
            doc['notion'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Notion (Rückleitung angaro.io/oauth/notion leitet per state zurück)
  static Future<void> connect(AppController c) async {
    final clientId = await c.cloud.notionClientId();
    if (clientId == null || clientId.isEmpty) throw const NotionException('not_configured');
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: NotionClient.authorizeUrl(state: state, client: clientId).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw NotionException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const NotionException('state');
    await of(c).finish(code);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
