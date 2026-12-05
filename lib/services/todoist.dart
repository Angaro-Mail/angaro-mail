import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../state/app_controller.dart';
import 'oauth_signin.dart';

/// Erweiterung Todoist: Verbindung in den synchronisierten Einstellungen (verschlüsselt) –
/// einmal verbinden, alle Geräte. Alle Aufrufe laufen über Angaro Cloud.
class Todoist {
  static final _clients = Expando<TodoistClient>();

  static TodoistClient of(AppController c) => _clients[c] ??= TodoistClient(
        load: () {
          final m = c.settingsDoc('integrations')['todoist'];
          return m is Map ? m.cast<String, Object?>() : null;
        },
        save: (data) {
          final doc = {...c.settingsDoc('integrations')};
          if (data == null) {
            doc.remove('todoist');
          } else {
            doc['todoist'] = data;
          }
          c.setSettingsDoc('integrations', doc);
        },
        call: (path, body) => c.cloud.zoom(path, body),
      );

  static bool connected(AppController c) => of(c).connected;

  /// Anmeldung bei Todoist (Rückleitung angaro.io/oauth/todoist leitet per state zurück)
  static Future<void> connect(AppController c) async {
    final clientId = await c.cloud.todoistClientId();
    if (clientId == null || clientId.isEmpty) throw const TodoistException('not_configured');
    final loopback = Platform.isWindows || Platform.isLinux;
    final state = '${loopback ? 'w' : 'a'}.${ZoomClient.random(24)}';
    final callback = await FlutterWebAuth2.authenticate(
      url: TodoistClient.authorizeUrl(state: state, client: clientId).toString(),
      callbackUrlScheme: loopback ? 'http://localhost:${OAuthSignIn.desktopPort}' : OAuthSignIn.appScheme,
      options: const FlutterWebAuth2Options(preferEphemeral: false, useWebview: false),
    );
    final q = Uri.parse(callback).queryParameters;
    if (q['error'] != null) throw TodoistException(q['error']!);
    final code = q['code'];
    if (code == null || q['state'] != state) throw const TodoistException('state');
    await of(c).finish(code);
  }

  static void disconnect(AppController c) => of(c).disconnect();
}
