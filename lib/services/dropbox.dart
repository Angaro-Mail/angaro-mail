import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Dropbox: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Hochladen geht direkt an Dropbox.
class Dropbox {
  static final _clients = Expando<DropboxClient>();

  static DropboxClient of(AppController c) => _clients[c] ??= DropboxClient(
        load: () {
          final m = c.settingsDoc('integrations')['dropbox'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('dropbox');
          } else {
            doc['dropbox'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Dropbox (Rückleitung angaro.io/oauth/dropbox leitet per state zurück)
  static Future<void> connect(AppController c) async {
    final clientId = await c.cloud.dropboxClientId();
    if (clientId == null || clientId.isEmpty) throw const DropboxException('not_configured');
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final verifier = ZoomClient.random(64);
    final callback = await FlutterWebAuth2.authenticate(
      url: DropboxClient.authorizeUrl(state: state, client: clientId, verifier: verifier).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw DropboxException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const DropboxException('state');
    await of(c).finish(code: code, verifier: verifier, clientId: clientId);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
