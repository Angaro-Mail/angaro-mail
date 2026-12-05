import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'zoom.dart';

/// Erweiterung Dropbox: Mails (.eml) und Anhänge in den App-Ordner „Apps/Angaro Mail“. Anmeldung mit
/// Prüfcode (PKCE) ohne Clientschlüssel; danach spricht das Gerät direkt mit Dropbox. Der Zugriff läuft
/// nach einigen Stunden ab und wird mit dem Erneuerungs-Token ersetzt. Gespeichert verschlüsselt in den
/// Einstellungen (`settings/integrations` → `dropbox`).
class DropboxClient {
  DropboxClient({required this.load, required this.save, this.httpFactory});

  static const redirect = 'https://angaro.io/oauth/dropbox';

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final HttpClient Function()? httpFactory;

  bool get connected => (load()?['access_token'] as String?)?.isNotEmpty == true;

  static Uri authorizeUrl({required String state, required String client, required String verifier}) =>
      Uri.https('www.dropbox.com', '/oauth2/authorize', {
        'client_id': client,
        'response_type': 'code',
        'token_access_type': 'offline',
        'redirect_uri': redirect,
        'code_challenge': ZoomClient.challenge(verifier),
        'code_challenge_method': 'S256',
        'state': state,
      });

  /// Dropbox verlangt im Kopf reines ASCII – alles andere als \uXXXX
  static String headerJson(Object v) =>
      jsonEncode(v).replaceAllMapped(RegExp(r'[\u007f-\uffff]'), (m) => '\\u${m[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}');

  /// Dateiname ohne Zeichen, die Dropbox nicht mag
  static String safeName(String name) {
    var n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (n.length > 200) n = n.substring(0, 200);
    if (n.isEmpty) n = 'datei';
    return n.replaceFirst(RegExp(r'^\.+'), '_');
  }

  Future<Map<String, Object?>> _token(Map<String, String> form) async {
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('https://api.dropboxapi.com/oauth2/token'));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: form).query);
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      final j = (jsonDecode(body.isEmpty ? '{}' : body) as Map).cast<String, Object?>();
      if (res.statusCode >= 300 || j['access_token'] is! String) throw DropboxException('${j['error'] ?? 'http_${res.statusCode}'}');
      return j;
    } finally {
      client.close();
    }
  }

  Future<void> finish({required String code, required String verifier, required String clientId}) async {
    final t = await _token({'code': code, 'grant_type': 'authorization_code', 'client_id': clientId, 'code_verifier': verifier, 'redirect_uri': redirect});
    save({
      'access_token': t['access_token'],
      if (t['refresh_token'] != null) 'refresh_token': t['refresh_token'],
      'client_id': clientId,
      if (t['expires_in'] is num) 'expires': DateTime.now().millisecondsSinceEpoch + ((t['expires_in'] as num) * 1000).round(),
      'since': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void disconnect() => save(null);

  Future<String> _access({bool force = false}) async {
    final d = load();
    if (d == null || d['access_token'] is! String) throw const DropboxException('not_connected');
    final exp = d['expires'];
    if (!force && (exp is! num || DateTime.now().millisecondsSinceEpoch < exp - 60000)) return d['access_token'] as String;
    final rt = d['refresh_token'];
    if (rt is! String) throw const DropboxException('reconnect');
    final Map<String, Object?> t;
    try {
      t = await _token({'grant_type': 'refresh_token', 'refresh_token': rt, 'client_id': '${d['client_id']}'});
    } on DropboxException {
      throw const DropboxException('reconnect');
    }
    save({
      ...d,
      'access_token': t['access_token'],
      'expires': t['expires_in'] is num ? DateTime.now().millisecondsSinceEpoch + ((t['expires_in'] as num) * 1000).round() : null,
    });
    return t['access_token'] as String;
  }

  /// Datei in den App-Ordner hochladen; gibt es den Namen schon, hängt Dropbox eine Nummer an
  Future<void> upload(String name, Uint8List bytes) async {
    Future<(int, String)> send(String token) async {
      final client = httpFactory?.call() ?? HttpClient();
      try {
        final req = await client.postUrl(Uri.parse('https://content.dropboxapi.com/2/files/upload'));
        req.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
          ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
          ..set('Dropbox-API-Arg', headerJson({'path': '/${safeName(name)}', 'mode': 'add', 'autorename': true, 'mute': false}));
        req.add(bytes);
        final res = await req.close();
        return (res.statusCode, await utf8.decodeStream(res));
      } finally {
        client.close();
      }
    }

    var (status, body) = await send(await _access());
    if (status == 401) (status, body) = await send(await _access(force: true));
    if (status == 401) throw const DropboxException('reconnect');
    if (status == 413) throw const DropboxException('too_large');
    if (status >= 300) {
      String? summary;
      try {
        summary = (jsonDecode(body) as Map)['error_summary'] as String?;
      } catch (_) {}
      throw DropboxException(summary?.replaceFirst(RegExp(r'/\.*$'), '') ?? 'http_$status');
    }
  }
}

class DropboxException implements Exception {
  const DropboxException(this.code);
  final String code;
  @override
  String toString() => 'DropboxException($code)';
}
