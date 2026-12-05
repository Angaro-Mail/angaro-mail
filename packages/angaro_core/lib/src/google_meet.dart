import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show SHA256Digest;
import 'package:synchronized/synchronized.dart';

/// Erweiterung Google Meet: Besprechungsraum (Meet-Link) im Kalender anlegen – Meet REST API,
/// nur das Recht `meetings.space.created`. Tausch und Erneuerung brauchen den Clientschlüssel
/// des Web-Clients – darum laufen sie über Angaro Cloud ([call]). Die Verbindung liegt verschlüsselt
/// in den synchronisierten Einstellungen (`settings/integrations` → `google`).
class GoogleMeetClient {
  GoogleMeetClient({required this.load, required this.save, required this.call, DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Einzige Rückleitung – die Seite leitet je nach state weiter:
  /// `a.` → App (io.angaro.mail://auth), `w.` → Windows (localhost), sonst Webmailer
  static const redirect = 'https://angaro.io/oauth/google';
  static const scopes = ['openid', 'email', 'https://www.googleapis.com/auth/meetings.space.created'];

  /// Google Drive: nur Dateien, die Angaro selbst anlegt
  static const driveScopes = ['openid', 'email', 'https://www.googleapis.com/auth/drive.file'];

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;

  /// Aufruf an Angaro Cloud: (Pfad, Inhalt) → Antwort
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) call;
  final DateTime Function() _now;
  final _lock = Lock();

  bool get connected => (load()?['refresh'] as String?)?.isNotEmpty == true;
  String? get email => load()?['email'] as String?;

  static String random(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static String challenge(String verifier) =>
      base64Url.encode(SHA256Digest().process(utf8.encode(verifier))).replaceAll('=', '');

  static Uri authorizeUrl({required String state, required String verifier, required String client, List<String> scopes = scopes}) =>
      Uri.parse('https://accounts.google.com/o/oauth2/v2/auth').replace(queryParameters: {
        'response_type': 'code',
        'client_id': client,
        'redirect_uri': redirect,
        'scope': scopes.join(' '),
        'access_type': 'offline',
        'prompt': 'consent',
        'state': state,
        'code_challenge': challenge(verifier),
        'code_challenge_method': 'S256',
      });

  /// Nach der Rückkehr: Code (mit PKCE) über die Cloud tauschen und Verbindung speichern
  Future<void> finish(String code, String verifier) async {
    final r = await call('/v1/integrations/google/code', {'code': code, 'verifier': verifier});
    final access = r['access_token'] as String?;
    final refresh = r['refresh_token'] as String?;
    if (access == null || refresh == null) throw GoogleMeetException('${r['error'] ?? 'token'}');
    save({
      'refresh': refresh,
      'access': access,
      'exp': _expiry(r['expires_in']),
      'email': r['email'] is String && (r['email'] as String).isNotEmpty ? r['email'] : null,
      'since': _now().toUtc().toIso8601String(),
    });
  }

  void disconnect() => save(null);

  int _expiry(Object? seconds) => _now().add(Duration(seconds: (seconds as num?)?.toInt() ?? 3600)).millisecondsSinceEpoch;

  Future<String> _accessToken({bool force = false}) => _lock.synchronized(() async {
        var cur = load();
        if (cur == null || (cur['refresh'] as String?)?.isNotEmpty != true) throw const GoogleMeetException('not_connected');
        final exp = (cur['exp'] as num?)?.toInt() ?? 0;
        if (!force && cur['access'] is String && _now().millisecondsSinceEpoch < exp - 120000) return cur['access'] as String;
        for (var attempt = 0; attempt < 2; attempt++) {
          final refresh = cur!['refresh'] as String;
          final r = await call('/v1/integrations/google/token', {'refresh_token': refresh});
          final access = r['access_token'] as String?;
          if (access != null) {
            save({...cur, 'access': access, 'exp': _expiry(r['expires_in']), if (r['refresh_token'] is String) 'refresh': r['refresh_token']});
            return access;
          }
          // Ein anderes Gerät hat inzwischen erneuert (Token rotiert) → dessen Stand nehmen
          final now = load();
          if (r['error'] == 'invalid_grant' && now != null && now['refresh'] != refresh) {
            cur = now;
            final e = (now['exp'] as num?)?.toInt() ?? 0;
            if (now['access'] is String && _now().millisecondsSinceEpoch < e - 120000) return now['access'] as String;
            continue;
          }
          if (r['error'] == 'invalid_grant') throw const GoogleMeetException('reconnect');
          throw GoogleMeetException('${r['error'] ?? 'token'}');
        }
        throw const GoogleMeetException('reconnect');
      });

  /// Besprechungsraum anlegen – liefert den Meet-Link
  Future<String> createMeeting() async {
    var r = await call('/v1/integrations/google/meet', {'access_token': await _accessToken()});
    if (r['error'] == 'unauthorized') r = await call('/v1/integrations/google/meet', {'access_token': await _accessToken(force: true)});
    final url = r['join_url'] as String?;
    if (url == null) throw GoogleMeetException('${r['error'] ?? 'google_error'}');
    return url;
  }
}

class GoogleMeetException implements Exception {
  const GoogleMeetException(this.code);
  final String code;
  @override
  String toString() => 'GoogleMeetException($code)';
}


/// Erweiterung Google Drive: Mails (.eml) und Anhänge in den Ordner „Angaro Mail“. Recht `drive.file` –
/// Angaro sieht nur Dateien, die es selbst angelegt hat. Anmeldung und Erneuerung wie bei Meet über die
/// Cloud, hochgeladen wird direkt an Google. Eigene Verbindung (`settings/integrations` → `gdrive`).
class GoogleDriveClient extends GoogleMeetClient {
  GoogleDriveClient({required super.load, required super.save, required super.call, super.now, this.httpFactory});

  static const folderName = 'Angaro Mail';
  final HttpClient Function()? httpFactory;

  Future<(int, String, HttpHeaders)> _send(String method, Uri url, {String? token, Map<String, String> headers = const {}, List<int>? body}) async {
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.openUrl(method, url);
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      headers.forEach(req.headers.set);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close();
      return (res.statusCode, await utf8.decodeStream(res), res.headers);
    } finally {
      client.close();
    }
  }

  /// Mit Zugriff aufrufen; bei 401 einmal erneuern
  Future<(int, String, HttpHeaders)> _authed(String method, Uri url, {Map<String, String> headers = const {}, List<int>? body}) async {
    var r = await _send(method, url, token: await _accessToken(), headers: headers, body: body);
    if (r.$1 == 401) r = await _send(method, url, token: await _accessToken(force: true), headers: headers, body: body);
    if (r.$1 == 401) throw const GoogleMeetException('reconnect');
    return r;
  }

  static Never _fail(int status, String body) {
    String? reason;
    try {
      final e = (jsonDecode(body) as Map)['error'] as Map?;
      reason = ((e?['errors'] as List?)?.firstOrNull as Map?)?['reason'] as String? ?? e?['message'] as String?;
    } catch (_) {}
    throw GoogleMeetException(status == 403 && reason == 'storageQuotaExceeded' ? 'quota' : reason ?? 'http_$status');
  }

  /// Ordner „Angaro Mail“ finden oder anlegen (mit drive.file sieht Angaro nur eigene Ordner)
  Future<String> _folder({bool renew = false}) async {
    final cur = load();
    if (cur == null) throw const GoogleMeetException('not_connected');
    if (!renew && cur['folder'] is String) return cur['folder'] as String;
    final q = "name='$folderName' and mimeType='application/vnd.google-apps.folder' and trashed=false";
    final found = await _authed('GET', Uri.https('www.googleapis.com', '/drive/v3/files', {'q': q, 'fields': 'files(id)', 'spaces': 'drive', 'pageSize': '1'}));
    if (found.$1 >= 300) _fail(found.$1, found.$2);
    var id = (((jsonDecode(found.$2) as Map)['files'] as List?)?.firstOrNull as Map?)?['id'] as String?;
    if (id == null) {
      final made = await _authed('POST', Uri.parse('https://www.googleapis.com/drive/v3/files?fields=id'),
          headers: {'content-type': 'application/json'}, body: utf8.encode(jsonEncode({'name': folderName, 'mimeType': 'application/vnd.google-apps.folder'})));
      if (made.$1 >= 300) _fail(made.$1, made.$2);
      id = (jsonDecode(made.$2) as Map)['id'] as String;
    }
    final now = load();
    if (now != null) save({...now, 'folder': id});
    return id;
  }

  /// Datei hochladen (fortsetzbar – auch für große Anhänge); fehlt der Ordner, wird er neu angelegt
  Future<void> upload(String name, Uint8List bytes, {String type = 'application/octet-stream'}) async {
    Future<bool> go(String parent) async {
      final start = await _authed('POST', Uri.parse('https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id'),
          headers: {'content-type': 'application/json; charset=UTF-8', 'x-upload-content-type': type, 'x-upload-content-length': '${bytes.length}'},
          body: utf8.encode(jsonEncode({'name': name.isEmpty ? 'datei' : (name.length > 250 ? name.substring(0, 250) : name), 'parents': [parent]})));
      if (start.$1 == 404) return false;
      if (start.$1 >= 300) _fail(start.$1, start.$2);
      final loc = start.$3.value('location');
      if (loc == null) throw const GoogleMeetException('upload');
      final put = await _send('PUT', Uri.parse(loc), headers: {'content-type': type}, body: bytes);
      if (put.$1 >= 300) _fail(put.$1, put.$2);
      return true;
    }

    if (!await go(await _folder())) await go(await _folder(renew: true));
  }
}
