import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Google Drive: eigene Verbindung (Recht drive.file) in den synchronisierten Einstellungen –
/// einmal verbinden, alle Geräte. Anmeldung über Angaro Cloud, Hochladen direkt an Google.
class GoogleDrive {
  static final _clients = Expando<GoogleDriveClient>();

  static GoogleDriveClient of(AppController c) => _clients[c] ??= GoogleDriveClient(
        load: () {
          final m = c.settingsDoc('integrations')['gdrive'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('gdrive');
          } else {
            doc['gdrive'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  static Future<void> connect(AppController c) async {
    final loopback = Platform.isWindows || Platform.isLinux;
    final clientId = await c.cloud.googleClientId();
    if (clientId == null || clientId.isEmpty) throw const GoogleMeetException('not_configured');
    final verifier = GoogleMeetClient.random(64);
    final state = '${loopback ? 'w' : 'a'}.${GoogleMeetClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: GoogleMeetClient.authorizeUrl(state: state, verifier: verifier, client: clientId, scopes: GoogleMeetClient.driveScopes).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw GoogleMeetException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const GoogleMeetException('state');
    await of(c).finish(code, verifier);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
