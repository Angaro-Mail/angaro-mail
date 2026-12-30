import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:pointycastle/export.dart' show SHA256Digest;
import 'package:synchronized/synchronized.dart';

import 'credential_store.dart';
import 'models.dart';

/// Endpunkte und Berechtigungen für „Mit Google/Microsoft anmelden“ (XOAUTH2).
class OAuthProvider {
  const OAuthProvider({
    required this.method,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    required this.scopes,
    this.extraParams = const {},
  });

  final AuthMethod method;
  final String authorizationEndpoint;
  final String tokenEndpoint;
  final List<String> scopes;
  final Map<String, String> extraParams;

  static const google = OAuthProvider(
    method: AuthMethod.google,
    authorizationEndpoint: 'https://accounts.google.com/o/oauth2/v2/auth',
    tokenEndpoint: 'https://oauth2.googleapis.com/token',
    scopes: ['https://mail.google.com/', 'openid', 'email'],
    // Ohne „consent“ liefert Google beim zweiten Mal keinen Refresh-Token.
    extraParams: {'access_type': 'offline', 'prompt': 'consent'},
  );

  /// Nur Google-Kalender (CalDAV) und -Kontakte (CardDAV) – unter „Kalender verbinden“, eigene Freigabe ohne
  /// Mail-Bereich (gilt bei Google nur als „sensibel“, nicht „eingeschränkt“). Funktioniert auch für Gmail mit
  /// App-Passwort; der Token liegt getrennt vom Mail-Zugang ([MailService.calSecretKey]).
  static const googleCalendar = OAuthProvider(
    method: AuthMethod.google,
    authorizationEndpoint: 'https://accounts.google.com/o/oauth2/v2/auth',
    tokenEndpoint: 'https://oauth2.googleapis.com/token',
    scopes: [
      'openid',
      'email',
      'https://www.googleapis.com/auth/calendar',
      'https://www.googleapis.com/auth/carddav',
    ],
    extraParams: {'access_type': 'offline', 'prompt': 'consent', 'include_granted_scopes': 'true'},
  );

  static const microsoft = OAuthProvider(
    method: AuthMethod.microsoft,
    authorizationEndpoint: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
    tokenEndpoint: 'https://login.microsoftonline.com/common/oauth2/v2.0/token',
    scopes: [
      'https://outlook.office.com/IMAP.AccessAsUser.All',
      'https://outlook.office.com/SMTP.Send',
      'offline_access',
      'openid',
      'email',
      // Nur Zustimmung: Senden über Microsoft Graph, wenn Outlook.com SMTP für das Postfach abgeschaltet hat
      // (der Code-Tausch fordert nur die Exchange-Bereiche an – ein Dienst je Token)
      'https://graph.microsoft.com/Mail.Send',
    ],
    extraParams: {'prompt': 'select_account'},
  );

  /// Nur Microsoft-Kalender und -Kontakte über Microsoft Graph (= Webmailer `MS_CAL_SCOPES`) – unter „Kalender
  /// verbinden“, eigene Freigabe getrennt vom Mail-Zugang ([MailService.calSecretKey]); Cloud/Webmailer erneuern den
  /// Token mit Graph-Bereichen (web/lib/cal/graph.ts).
  static const microsoftCalendar = OAuthProvider(
    method: AuthMethod.microsoft,
    authorizationEndpoint: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
    tokenEndpoint: 'https://login.microsoftonline.com/common/oauth2/v2.0/token',
    scopes: [
      'https://graph.microsoft.com/Calendars.ReadWrite',
      'https://graph.microsoft.com/Contacts.ReadWrite',
      'https://graph.microsoft.com/Mail.Send',
      'offline_access',
      'openid',
      'email',
    ],
    extraParams: {'prompt': 'select_account'},
  );

  static OAuthProvider of(AuthMethod m) => switch (m) {
        AuthMethod.google => google,
        AuthMethod.microsoft => microsoft,
        AuthMethod.password => throw ArgumentError('kein OAuth'),
      };
}

/// App-Zugang beim Anbieter (Client-ID aus der Google- bzw. Azure-Konsole).
class OAuthClient {
  const OAuthClient({required this.clientId, required this.redirectUri, this.clientSecret});

  final String clientId;

  /// Google „Desktop“-Clients haben ein (nicht geheimes) Secret, alle anderen nicht.
  final String? clientSecret;
  final String redirectUri;
}

class OAuthException implements Exception {
  OAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Gespeicherte Anmeldung. Liegt statt eines Passworts im [CredentialStore]
/// und wird – verschlüsselt – mit dem Angaro-Konto abgeglichen.
class OAuthToken {
  OAuthToken({
    required this.method,
    required this.clientId,
    required this.refreshToken,
    this.clientSecret,
    this.accessToken,
    this.expiresAt,
  });

  final AuthMethod method;
  final String clientId;
  final String? clientSecret;
  final String refreshToken;
  final String? accessToken;
  final DateTime? expiresAt;

  bool get isFresh =>
      accessToken != null &&
      expiresAt != null &&
      expiresAt!.isAfter(DateTime.now().add(const Duration(minutes: 2)));

  static bool looksLike(String? stored) => stored != null && stored.startsWith('{"oauth":');

  static OAuthToken? tryParse(String? stored) {
    if (!looksLike(stored)) return null;
    final j = (jsonDecode(stored!) as Map<String, Object?>)['oauth']! as Map<String, Object?>;
    return OAuthToken.fromJson(j);
  }

  factory OAuthToken.fromJson(Map<String, Object?> j) => OAuthToken(
        method: AuthMethod.fromName(j['provider'] as String?),
        clientId: j['clientId']! as String,
        clientSecret: j['clientSecret'] as String?,
        refreshToken: j['refreshToken']! as String,
        accessToken: j['accessToken'] as String?,
        expiresAt: j['expiresAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['expiresAt']! as int),
      );

  /// Für den Abgleich ohne kurzlebigen Zugriffs-Token.
  Map<String, Object?> toJson({bool withAccess = true}) => {
        'provider': method.name,
        'clientId': clientId,
        if (clientSecret != null) 'clientSecret': clientSecret,
        'refreshToken': refreshToken,
        if (withAccess && accessToken != null) 'accessToken': accessToken,
        if (withAccess && expiresAt != null) 'expiresAt': expiresAt!.millisecondsSinceEpoch,
      };

  String encode() => jsonEncode({'oauth': toJson()});

  OAuthToken copyWith({String? accessToken, DateTime? expiresAt, String? refreshToken}) => OAuthToken(
        method: method,
        clientId: clientId,
        clientSecret: clientSecret,
        refreshToken: refreshToken ?? this.refreshToken,
        accessToken: accessToken ?? this.accessToken,
        expiresAt: expiresAt ?? this.expiresAt,
      );
}

/// Ablauf mit PKCE: URL öffnen → Code zurück → Tokens holen.
class OAuthFlow {
  OAuthFlow(this.provider, this.client, {this.loginHint, String Function(int)? random})
      : verifier = (random ?? _random)(64),
        state = (random ?? _random)(24);

  final OAuthProvider provider;
  final OAuthClient client;
  final String? loginHint;
  final String verifier;
  final String state;

  static String _random(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  String get challenge {
    final digest = SHA256Digest().process(utf8.encode(verifier));
    return base64Url.encode(digest).replaceAll('=', '');
  }

  Uri get authorizationUrl => Uri.parse(provider.authorizationEndpoint).replace(queryParameters: {
        'client_id': client.clientId,
        'redirect_uri': client.redirectUri,
        'response_type': 'code',
        'scope': provider.scopes.join(' '),
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        if (loginHint != null && loginHint!.isNotEmpty) 'login_hint': loginHint!,
        ...provider.extraParams,
      });

  /// [callback]: die vollständige Rückleitungs-URL mit `code` und `state`.
  Future<({OAuthToken token, String? email})> complete(Uri callback, {HttpClient? http}) async {
    final p = callback.queryParameters;
    if (p['error'] != null) throw OAuthException(p['error_description'] ?? p['error']!);
    if (p['state'] != state) throw OAuthException('state stimmt nicht überein');
    final code = p['code'];
    if (code == null) throw OAuthException('kein Code erhalten');
    final r = await _post(provider.tokenEndpoint, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': client.redirectUri,
      'client_id': client.clientId,
      'code_verifier': verifier,
      if (client.clientSecret != null) 'client_secret': client.clientSecret!,
      if (provider.method == AuthMethod.microsoft)
        // Mail-Anmeldung: nur die Exchange-Bereiche tauschen (ein Dienst je Token); Kalender-Freigabe: nur Graph
        'scope': (provider.scopes.any((s) => s.startsWith('https://outlook.office.com/'))
                ? provider.scopes.where((s) => !s.startsWith('https://graph.microsoft.com/'))
                : provider.scopes)
            .join(' '),
    }, http: http);
    final refresh = r['refresh_token'] as String?;
    if (refresh == null) throw OAuthException('kein Refresh-Token erhalten');
    return (
      token: OAuthToken(
        method: provider.method,
        clientId: client.clientId,
        clientSecret: client.clientSecret,
        refreshToken: refresh,
        accessToken: r['access_token'] as String?,
        expiresAt: DateTime.now().add(Duration(seconds: (r['expires_in'] as num?)?.toInt() ?? 3600)),
      ),
      email: _emailFromIdToken(r['id_token'] as String?),
    );
  }

  /// E-Mail-Adresse aus dem ID-Token (ohne Signaturprüfung – nur zum Vorausfüllen).
  static String? _emailFromIdToken(String? idToken) {
    if (idToken == null) return null;
    final parts = idToken.split('.');
    if (parts.length < 2) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      return (payload['email'] ?? payload['preferred_username']) as String?;
    } catch (_) {
      return null;
    }
  }
}

/// Liefert das Geheimnis für die Anmeldung am Mailserver: das Passwort oder
/// einen gültigen Zugriffs-Token (wird bei Bedarf erneuert und gespeichert).
class MailSecrets {
  MailSecrets(this.store, {String Function(AuthMethod)? tokenEndpoint, this.httpFactory})
      : _tokenEndpoint = tokenEndpoint ?? ((m) => OAuthProvider.of(m).tokenEndpoint);

  final CredentialStore store;
  final String Function(AuthMethod) _tokenEndpoint;
  final HttpClient Function()? httpFactory;
  final _locks = <String, Lock>{};

  Future<String?> secretFor(Account a) async {
    final stored = await store.readPassword(a.id);
    if (!a.auth.isOAuth) return stored;
    return _locks.putIfAbsent(a.id, Lock.new).synchronized(() async {
      final current = OAuthToken.tryParse(await store.readPassword(a.id));
      if (current == null) return null;
      if (current.isFresh) return current.accessToken;
      final r = await _post(_tokenEndpoint(current.method), {
        'grant_type': 'refresh_token',
        'refresh_token': current.refreshToken,
        'client_id': current.clientId,
        if (current.clientSecret != null) 'client_secret': current.clientSecret!,
        // Microsoft: Zugriff ausdrücklich für Exchange (IMAP/SMTP) anfordern (wie Webmailer, web/lib/mail/oauth.ts)
        if (current.method == AuthMethod.microsoft)
          'scope': 'https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send offline_access',
      }, http: httpFactory?.call());
      final next = current.copyWith(
        accessToken: r['access_token'] as String?,
        expiresAt: DateTime.now().add(Duration(seconds: (r['expires_in'] as num?)?.toInt() ?? 3600)),
        // Microsoft gibt bei jeder Erneuerung einen neuen Refresh-Token aus.
        refreshToken: r['refresh_token'] as String?,
      );
      await store.writePassword(a.id, next.encode());
      return next.accessToken;
    });
  }
}

extension GraphToken on MailSecrets {
  /// Kurzlebiger Zugriff auf Microsoft Graph (Mail.Send) aus dem gespeicherten Refresh-Token – für den Versand,
  /// wenn Outlook.com SMTP abgeschaltet hat. Null ohne Zustimmung (Konto dann neu anmelden).
  Future<String?> graphSendToken(Account a) async {
    if (a.auth != AuthMethod.microsoft) return null;
    final current = OAuthToken.tryParse(await store.readPassword(a.id));
    if (current == null) return null;
    try {
      final r = await _post(_tokenEndpoint(current.method), {
        'grant_type': 'refresh_token',
        'refresh_token': current.refreshToken,
        'client_id': current.clientId,
        'scope': 'https://graph.microsoft.com/Mail.Send offline_access',
      }, http: httpFactory?.call());
      return r['access_token'] as String?;
    } on OAuthException {
      return null;
    }
  }
}

Future<Map<String, Object?>> _post(String url, Map<String, String> form, {HttpClient? http}) async {
  final client = http ?? HttpClient();
  try {
    final req = await client.postUrl(Uri.parse(url));
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.write(Uri(queryParameters: form).query);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    final json = body.isEmpty ? <String, Object?>{} : jsonDecode(body) as Map<String, Object?>;
    if (res.statusCode != 200) {
      throw OAuthException((json['error_description'] ?? json['error'] ?? 'HTTP ${res.statusCode}').toString());
    }
    return json;
  } finally {
    if (http == null) client.close();
  }
}
