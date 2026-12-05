import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Slack: Verbindung in den synchronisierten Einstellungen (verschlüsselt) – einmal verbinden,
/// alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class Slack {
  static final _clients = Expando<SlackClient>();

  static SlackClient of(AppController c) => _clients[c] ??= SlackClient(
        load: () {
          final m = c.settingsDoc('integrations')['slack'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('slack');
          } else {
            doc['slack'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Slack (Rückleitung angaro.io/oauth/slack leitet per state zurück in die App)
  static Future<void> connect(AppController c) async {
    final cfg = await c.cloud.slackConfig();
    final clientId = cfg.clientId;
    if (clientId == null || clientId.isEmpty) throw const SlackException('not_configured');
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: SlackClient.authorizeUrl(state: state, client: clientId, scopes: cfg.scopes ?? SlackClient.defaultScopes).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw SlackException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const SlackException('state');
    await of(c).finish(code);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
