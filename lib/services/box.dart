import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Box: Verbindung in den synchronisierten Einstellungen (verschlüsselt) – einmal verbinden,
/// alle Geräte. Anmeldung und Erneuerung über Angaro Cloud, hochgeladen wird direkt an Box.
class BoxCloud {
  static final _clients = Expando<BoxClient>();

  static BoxClient of(AppController c) => _clients[c] ??= BoxClient(
        load: () {
          final m = c.settingsDoc('integrations')['box'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('box');
          } else {
            doc['box'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        cloud: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Box (Rückleitung angaro.io/oauth/box leitet per state zurück in die App)
  static Future<void> connect(AppController c) async {
    final clientId = await c.cloud.boxClientId();
    if (clientId == null || clientId.isEmpty) throw const BoxException('not_configured');
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: BoxClient.authorizeUrl(state: state, client: clientId).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw BoxException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const BoxException('state');
    await of(c).finish(code: code);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
