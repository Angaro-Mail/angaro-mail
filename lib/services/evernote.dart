import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Evernote: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class Evernote {
  static final _clients = Expando<EvernoteClient>();

  static EvernoteClient of(AppController c) => _clients[c] ??= EvernoteClient(
        load: () {
          final m = c.settingsDoc('integrations')['evernote'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('evernote');
          } else {
            doc['evernote'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Evernote (OAuth 2.0 über Angaro Cloud; Rückleitung angaro.io/oauth/evernote)
  static Future<void> connect(AppController c) async {
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final req = await of(c).start(state);
    final callback = await FlutterWebAuth2.authenticate(
      url: req.authorizeUrl,
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    final code = q['code'];
    if (code == null) throw EvernoteException(q['error'] ?? 'denied');
    if (q['state'] != state) throw const EvernoteException('state');
    await of(c).finish(code: code, verifier: req.verifier, clientId: req.clientId);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
