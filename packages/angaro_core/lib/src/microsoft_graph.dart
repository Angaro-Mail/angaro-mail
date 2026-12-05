import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:synchronized/synchronized.dart';

import 'models.dart';
import 'oauth.dart';

/// Erweiterungen von Microsoft (OneDrive, OneNote, To Do, Teams) über Microsoft Graph.
///
/// Eine Anmeldung für alle Geräte: der Refresh-Token liegt verschlüsselt in den
/// synchronisierten Einstellungen (`settings/integrations` → `microsoft`).
/// Öffentlicher Client ohne Geheimnis (App-Registrierung „Angaro Mail“ in Entra).
class MicrosoftGraph {
  MicrosoftGraph({required this.load, required this.save, this.httpFactory, this.tokenProxy});

  /// Anwendungs-ID (Client) – kein Geheimnis
  static const clientId = '6107d90f-6a3a-4114-ac42-c45f648bc3f0';
  static const _token = 'https://login.microsoftonline.com/common/oauth2/v2.0/token';
  static const _graph = 'https://graph.microsoft.com/v1.0';

  /// Grundrechte bei der Anmeldung; Teams (nur Firmen- und Schulkonten) wird bei Bedarf nachgefragt
  static const baseScopes = ['offline_access', 'openid', 'email', 'User.Read', 'Files.ReadWrite', 'Notes.ReadWrite', 'Tasks.ReadWrite'];
  static const teamsScope = 'OnlineMeetings.ReadWrite';

  static OAuthProvider provider({bool teams = false}) => OAuthProvider(
        method: AuthMethod.microsoft,
        authorizationEndpoint: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
        tokenEndpoint: _token,
        scopes: [...baseScopes, if (teams) teamsScope],
        extraParams: const {'prompt': 'select_account'},
      );

  /// Gespeicherte Verbindung: {refresh, email, name, teams}
  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final HttpClient Function()? httpFactory;

  /// Erneuerung über Angaro Cloud – für Verbindungen aus dem Webmailer (`kind: web`, mit Clientschlüssel)
  final Future<Map<String, Object?>> Function(Map<String, String> form)? tokenProxy;

  final _lock = Lock();
  String? _access;
  DateTime _expires = DateTime(2000);

  bool get connected => (load()?['refresh'] as String?)?.isNotEmpty == true;
  String? get email => load()?['email'] as String?;

  /// Nach der Anmeldung: Verbindung speichern
  void connect(OAuthToken t, {String? email, bool teams = false}) {
    _access = t.accessToken;
    _expires = t.expiresAt ?? DateTime.now().add(const Duration(minutes: 50));
    save({'refresh': t.refreshToken, 'email': email, 'teams': teams, 'since': DateTime.now().toUtc().toIso8601String()});
  }

  void disconnect() {
    _access = null;
    save(null);
  }

  Future<String> _accessToken() => _lock.synchronized(() async {
        if (_access != null && DateTime.now().isBefore(_expires.subtract(const Duration(minutes: 2)))) return _access!;
        final cur = load();
        final refresh = cur?['refresh'] as String?;
        if (refresh == null || refresh.isEmpty) throw const GraphException('not_connected');
        final form = {'grant_type': 'refresh_token', 'refresh_token': refresh, 'client_id': clientId};
        // Im Webmailer verbunden (vertraulicher Client): Erneuerung nur über Angaro Cloud
        final web = cur?['kind'] == 'web';
        if (web && tokenProxy == null) throw const GraphException('reconnect');
        final r = web ? await tokenProxy!({...form, 'kind': 'web'}) : await _form(_token, form);
        final access = r['access_token'] as String?;
        if (access == null) {
          final err = '${r['error'] ?? ''}';
          // abgelaufen oder widerrufen → neu verbinden
          if (err == 'invalid_grant' || err == 'interaction_required') throw const GraphException('reconnect');
          throw GraphException(err.isEmpty ? 'token' : err);
        }
        _access = access;
        _expires = DateTime.now().add(Duration(seconds: (r['expires_in'] as num?)?.toInt() ?? 3600));
        final next = r['refresh_token'] as String?;
        if (next != null && next != refresh) save({...?cur, 'refresh': next});
        return access;
      });

  // ---------- HTTP ----------

  Future<Map<String, Object?>> _form(String url, Map<String, String> form) async {
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: form).query);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await utf8.decodeStream(res);
      return body.isEmpty ? {} : (jsonDecode(body) as Map).cast<String, Object?>();
    } finally {
      client.close();
    }
  }

  Future<Map<String, Object?>> _request(String method, String url, {Object? json, Uint8List? bytes, String? contentType, bool auth = true}) async {
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.openUrl(method, Uri.parse(url.startsWith('http') ? url : '$_graph$url'));
      if (auth) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${await _accessToken()}');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (json != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(json)));
      } else if (bytes != null) {
        req.headers.set(HttpHeaders.contentTypeHeader, contentType ?? 'application/octet-stream');
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(const Duration(seconds: 120));
      final body = await utf8.decodeStream(res);
      final data = body.isEmpty ? <String, Object?>{} : (jsonDecode(body) as Map).cast<String, Object?>();
      if (res.statusCode >= 400) {
        final e = data['error'];
        final code = e is Map ? '${e['code']}' : '$e';
        if (res.statusCode == 401) _access = null;
        throw GraphException(code, status: res.statusCode);
      }
      return data;
    } finally {
      client.close();
    }
  }

  Future<Map<String, Object?>> _rawPost(String url, String body, String contentType) async {
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$_graph$url'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${await _accessToken()}');
      req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      req.add(utf8.encode(body));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final text = await utf8.decodeStream(res);
      final data = text.isEmpty ? <String, Object?>{} : (jsonDecode(text) as Map).cast<String, Object?>();
      if (res.statusCode >= 400) {
        final e = data['error'];
        throw GraphException(e is Map ? '${e['code']}' : '$e', status: res.statusCode);
      }
      return data;
    } finally {
      client.close();
    }
  }

  // ---------- Funktionen ----------

  /// Konto des Benutzers (Name und Adresse für „Verbunden als …“)
  Future<({String? name, String? email})> me() async {
    final r = await _request('GET', '/me?\$select=displayName,mail,userPrincipalName');
    return (name: r['displayName'] as String?, email: (r['mail'] ?? r['userPrincipalName']) as String?);
  }

  /// OneDrive: Datei im Ordner „Angaro Mail“ ablegen – liefert den Link zur Datei
  Future<String?> saveToOneDrive(String fileName, Uint8List bytes, {String folder = 'Angaro Mail'}) async {
    final path = '${Uri.encodeComponent(folder)}/${Uri.encodeComponent(safeFileName(fileName))}';
    if (bytes.length <= 4 * 1024 * 1024) {
      final r = await _request('PUT', '/me/drive/root:/$path:/content?@microsoft.graph.conflictBehavior=rename', bytes: bytes);
      return r['webUrl'] as String?;
    }
    // große Dateien in Teilen (Upload-Sitzung)
    final s = await _request('POST', '/me/drive/root:/$path:/createUploadSession', json: {
      'item': {'@microsoft.graph.conflictBehavior': 'rename'}
    });
    final url = s['uploadUrl'] as String;
    const chunk = 5 * 320 * 1024 * 4; // Vielfaches von 320 KiB
    Map<String, Object?> last = {};
    for (var start = 0; start < bytes.length; start += chunk) {
      final end = (start + chunk < bytes.length ? start + chunk : bytes.length);
      final client = httpFactory?.call() ?? HttpClient();
      try {
        final req = await client.putUrl(Uri.parse(url));
        req.headers.set('Content-Range', 'bytes $start-${end - 1}/${bytes.length}');
        req.contentLength = end - start;
        req.add(bytes.sublist(start, end));
        final res = await req.close().timeout(const Duration(seconds: 180));
        final text = await utf8.decodeStream(res);
        if (res.statusCode >= 400) throw GraphException('upload', status: res.statusCode);
        if (text.isNotEmpty) last = (jsonDecode(text) as Map).cast<String, Object?>();
      } finally {
        client.close();
      }
    }
    return last['webUrl'] as String?;
  }

  /// OneNote: Seite im Standard-Abschnitt anlegen – liefert den Link zur Seite
  Future<String?> createOneNotePage(String title, String bodyHtml) async {
    final html = '<!DOCTYPE html><html><head><title>${_esc(title)}</title><meta charset="utf-8"></head><body>$bodyHtml</body></html>';
    final r = await _rawPost('/me/onenote/pages', html, 'text/html');
    final links = r['links'];
    if (links is Map) {
      final web = links['oneNoteWebUrl'];
      if (web is Map) return web['href'] as String?;
    }
    return null;
  }

  /// To Do: Aufgabe in der Standardliste („Aufgaben“) mit Fälligkeit und Erinnerung
  Future<void> createTodoTask({required String title, String? notes, DateTime? due, String? link, String? linkTitle}) async {
    final lists = await _request('GET', '/me/todo/lists');
    final all = (lists['value'] as List? ?? const []).cast<Map>();
    final list = all.firstWhere((l) => l['wellknownListName'] == 'defaultList', orElse: () => all.isEmpty ? const {} : all.first);
    final id = list['id'];
    if (id == null) throw const GraphException('no_list');
    String iso(DateTime d) => d.toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+Z$'), '.0000000');
    await _request('POST', '/me/todo/lists/$id/tasks', json: {
      'title': title,
      if (notes != null) 'body': {'content': notes, 'contentType': 'text'},
      if (due != null) 'dueDateTime': {'dateTime': iso(due), 'timeZone': 'UTC'},
      if (due != null) 'isReminderOn': true,
      if (due != null) 'reminderDateTime': {'dateTime': iso(due), 'timeZone': 'UTC'},
      if (link != null)
        'linkedResources': [
          {'webUrl': link, 'applicationName': 'Angaro Mail', 'displayName': linkTitle ?? title}
        ],
    });
  }

  /// Teams: Besprechung anlegen (nur Firmen- und Schulkonten) – liefert den Beitreten-Link
  Future<String?> createTeamsMeeting({required String subject, required DateTime start, required DateTime end}) async {
    final r = await _request('POST', '/me/onlineMeetings', json: {
      'subject': subject,
      'startDateTime': start.toUtc().toIso8601String(),
      'endDateTime': end.toUtc().toIso8601String(),
    });
    return r['joinWebUrl'] as String?;
  }

  static String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  /// Für OneNote: Kopf mit Absender, Datum und Link, darunter der Inhalt der Mail
  static String noteHtml({required String from, required String date, String? link, String? linkLabel, String? html, String? text}) {
    final head = '<p style="color:#6b6b80">${_esc(from)} · ${_esc(date)}'
        '${link == null ? '' : ' · <a href="${_esc(link)}">${_esc(linkLabel ?? 'Angaro Mail')}</a>'}</p>';
    final body = html != null && html.trim().isNotEmpty ? _stripActive(html) : '<pre>${_esc(text ?? '')}</pre>';
    return '$head<div>$body</div>';
  }

  /// Skripte, Stile und Formulare entfernen – OneNote braucht nur den Inhalt
  static String _stripActive(String html) {
    var s = html;
    for (final tag in ['script', 'style', 'head', 'form', 'iframe', 'object']) {
      s = s.replaceAll(RegExp('<$tag[\\s\\S]*?</$tag>', caseSensitive: false), '');
    }
    s = s.replaceAll(RegExp(r'\son\w+="[^"]*"', caseSensitive: false), '');
    final body = RegExp(r'<body[^>]*>([\s\S]*)</body>', caseSensitive: false).firstMatch(s);
    return body?.group(1) ?? s;
  }

  static String safeFileName(String name) {
    final s = name.replaceAll(RegExp(r'[\\/:*?"<>|#%\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.isEmpty ? 'datei' : s;
  }
}

class GraphException implements Exception {
  const GraphException(this.code, {this.status});

  /// not_connected, reconnect, no_list, upload, Fehlercode von Microsoft
  final String code;
  final int? status;

  @override
  String toString() => 'Microsoft: $code${status == null ? '' : ' ($status)'}';
}
