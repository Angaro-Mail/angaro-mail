import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Zoom: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class Zoom {
  static final _clients = Expando<ZoomClient>();

  static ZoomClient of(AppController c) => _clients[c] ??= ZoomClient(
        load: () {
          final m = c.settingsDoc('integrations')['zoom'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('zoom');
          } else {
            doc['zoom'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Zoom. Zoom erlaubt nur https als Rückleitung: angaro.io/oauth/zoom
  /// leitet anhand des state-Präfixes zurück in die App (a.) bzw. an Windows (w.).
  static Future<void> connect(AppController c) async {
    final loopback = Platform.isWindows || Platform.isLinux;
    final verifier = ZoomClient.random(64);
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: ZoomClient.authorizeUrl(state: state, verifier: verifier, client: await c.cloud.zoomClientId()).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw ZoomException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const ZoomException('state');
    await of(c).finish(code, verifier);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
