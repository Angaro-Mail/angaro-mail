import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Microsoft-Erweiterungen (OneDrive, OneNote, To Do, Teams): Verbindung in den
/// synchronisierten Einstellungen (verschlüsselt) – einmal verbinden, alle Geräte.
class Microsoft {
  static final _graphs = Expando<MicrosoftGraph>();

  static MicrosoftGraph of(AppController c) => _graphs[c] ??= MicrosoftGraph(
        load: () {
          final m = c.settingsDoc('integrations')['microsoft'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('microsoft');
          } else {
            doc['microsoft'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        tokenProxy: (form) => c.cloud.microsoftToken(form['refresh_token']!, web: form['kind'] == 'web'),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Microsoft – mit [teams] zusätzlich das Recht für Teams-Besprechungen
  static Future<void> connect(AppController c, {bool teams = false}) async {
    final loopback = Platform.isWindows || Platform.isLinux;
    final client = OAuthClient(
      clientId: MicrosoftGraph.clientId,
      redirectUri: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : '${OAuthSignIn.appScheme}://auth',
    );
    final flow = OAuthFlow(MicrosoftGraph.provider(teams: teams), client, loginHint: of(c).email);
    final callback = await FlutterWebAuth2.authenticate(
      url: flow.authorizationUrl.toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final r = await flow.complete(Uri.parse(callback));
    final g = of(c);
    g.connect(r.token, email: r.email, teams: teams || (g.load()?['teams'] == true));
    // App-Anmeldung ersetzt eine Webmailer-Verbindung (kind wird nicht übernommen)
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
