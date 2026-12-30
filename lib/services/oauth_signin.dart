import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

/// „Mit Google / Microsoft anmelden“ für Gmail und Outlook.
///
/// Die App-Zugänge (Client-IDs) kommen beim Bauen per `--dart-define`
/// (siehe README → „Mit Google/Microsoft anmelden“). Fehlen sie, wird die
/// Schaltfläche nicht angezeigt – Gmail geht dann mit App-Passwort.
class OAuthSignIn {
  /// Google „iOS“-Client: iPhone, iPad, Mac und Android (Rückleitung über
  /// die umgekehrte Client-ID).
  static const googleMobileId = String.fromEnvironment('GOOGLE_CLIENT_ID_MOBILE');

  /// Google „Desktop“-Client: Windows und Linux (Rückleitung an localhost).
  static const googleDesktopId = String.fromEnvironment('GOOGLE_CLIENT_ID_DESKTOP');
  static const googleDesktopSecret = String.fromEnvironment('GOOGLE_CLIENT_SECRET_DESKTOP');

  /// Microsoft (Entra) – öffentlicher Client „Mobile & Desktop“.
  static const microsoftId = String.fromEnvironment('MICROSOFT_CLIENT_ID');

  static const desktopPort = 47123;
  static const appScheme = 'io.angaro.mail';

  static bool get _loopback => Platform.isWindows || Platform.isLinux;

  static OAuthClient? clientFor(AuthMethod m) {
    switch (m) {
      case AuthMethod.google:
        if (_loopback) {
          if (googleDesktopId.isEmpty) return null;
          return OAuthClient(
            clientId: googleDesktopId,
            clientSecret: googleDesktopSecret.isEmpty ? null : googleDesktopSecret,
            redirectUri: 'http://localhost:$desktopPort',
          );
        }
        if (googleMobileId.isEmpty) return null;
        final reversed = googleMobileId.split('.').reversed.join('.');
        return OAuthClient(clientId: googleMobileId, redirectUri: '$reversed:/oauth2redirect');
      case AuthMethod.microsoft:
        if (microsoftId.isEmpty) return null;
        return OAuthClient(
          clientId: microsoftId,
          redirectUri: _loopback ? 'http://localhost:$desktopPort' : '$appScheme://auth',
        );
      case AuthMethod.password:
        return null;
    }
  }

  static bool isAvailable(AuthMethod m) => clientFor(m) != null;

  /// Öffnet die Anmeldeseite des Anbieters und liefert Token + E-Mail-Adresse.
  /// [calendar]: nur Kalender und Kontakte freigeben lassen (Google CalDAV/CardDAV, Microsoft Graph).
  static Future<({OAuthToken token, String? email})> signIn(AuthMethod method, {String? loginHint, bool calendar = false}) async {
    final client = clientFor(method);
    if (client == null) throw OAuthException('not configured');
    final provider = !calendar
        ? OAuthProvider.of(method)
        : method == AuthMethod.google
            ? OAuthProvider.googleCalendar
            : OAuthProvider.microsoftCalendar;
    final flow = OAuthFlow(provider, client, loginHint: loginHint);
    final callback = await FlutterWebAuth2.authenticate(
      url: flow.authorizationUrl.toString(),
      callbackUrlScheme: _loopback ? 'http://localhost:$desktopPort' : Uri.parse(client.redirectUri).scheme,
      options: const FlutterWebAuth2Options(preferEphemeral: true, useWebview: false),
    );
    return flow.complete(Uri.parse(callback));
  }
}
