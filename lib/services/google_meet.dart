import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Google Meet: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class GoogleMeet {
  static final _clients = Expando<GoogleMeetClient>();

  static GoogleMeetClient of(AppController c) => _clients[c] ??= GoogleMeetClient(
        load: () {
          final m = c.settingsDoc('integrations')['google'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('google');
          } else {
            doc['google'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Google (Web-Client, Rückleitung angaro.io/oauth/google)
  /// leitet anhand des state-Präfixes zurück in die App (a.) bzw. an Windows (w.).
  static Future<void> connect(AppController c) async {
    final loopback = Platform.isWindows || Platform.isLinux;
    final clientId = await c.cloud.googleClientId();
    if (clientId == null || clientId.isEmpty) throw const GoogleMeetException('not_configured');
    final verifier = GoogleMeetClient.random(64);
    final state = '${loopback ? 'w' : 'a'}.${GoogleMeetClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: GoogleMeetClient.authorizeUrl(state: state, verifier: verifier, client: clientId).toString(),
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
