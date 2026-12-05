import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Erweiterung Box: Mails (.eml) und Anhänge in den Ordner „Angaro Mail“. Box verlangt beim Tausch und bei
/// jeder Erneuerung den Clientschlüssel – das läuft über Angaro Cloud ([cloud]); hochgeladen wird direkt an Box.
/// Der Zugriff gilt 60 Minuten, jede Erneuerung liefert einen neuen Erneuerungs-Token (sofort speichern).
/// Gespeichert verschlüsselt in den Einstellungen (`settings/integrations` → `box`) – wie im Webmailer.
class BoxClient {
  BoxClient({required this.load, required this.save, required this.cloud, this.httpFactory});

  static const redirect = 'https://angaro.io/oauth/box';
  static const folderName = 'Angaro Mail';

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;

  /// Aufruf an Angaro Cloud: `code` oder `token` → {access_token, refresh_token, expires_in} oder {error}
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) cloud;
  final HttpClient Function()? httpFactory;

  bool get connected => (load()?['access_token'] as String?)?.isNotEmpty == true;

  static Uri authorizeUrl({required String state, required String client}) =>
      Uri.https('account.box.com', '/api/oauth2/authorize', {'client_id': client, 'response_type': 'code', 'redirect_uri': redirect, 'state': state});

  /// Dateiname, den Box annimmt (wie boxName in box-util.ts)
  static String safeName(String name) {
    var n = name.replaceAll(RegExp(r'[\\/\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (n.length > 200) {
      final dot = n.lastIndexOf('.');
      final ext = dot > 0 && n.length - dot <= 10 ? n.substring(dot) : '';
      n = n.substring(0, 200 - ext.length).trim() + ext;
    }
    if (n.isEmpty || n == '.' || n == '..') n = 'datei';
    return n;
  }

  /// „Rechnung.pdf“ → „Rechnung (2).pdf“
  static String numbered(String name, int i) {
    if (i <= 1) return name;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? '${name.substring(0, dot)} ($i)${name.substring(dot)}' : '$name ($i)';
  }

  /// Bei „Name schon vergeben“ (409) liefert Box den vorhandenen Ordner mit
  static String? conflictId(Map<String, Object?> j) {
    final c = (j['context_info'] as Map?)?['conflicts'];
    final first = c is List ? (c.isEmpty ? null : c.first) : c;
    final id = first is Map ? first['id'] : null;
    return id is String ? id : null;
  }

  static int? _expiry(Map<String, Object?> t) =>
      t['expires_in'] is num ? DateTime.now().millisecondsSinceEpoch + ((t['expires_in'] as num) * 1000).round() : null;

  Future<void> finish({required String code}) async {
    final t = await cloud('/v1/integrations/box/code', {'code': code});
    if (t['access_token'] is! String) throw BoxException('${t['error'] ?? 'box_error'}');
    save({
      'access_token': t['access_token'],
      if (t['refresh_token'] != null) 'refresh_token': t['refresh_token'],
      if (_expiry(t) != null) 'expires': _expiry(t),
      'since': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void disconnect() => save(null);

  Future<String> _access({bool force = false}) async {
    final d = load();
    if (d == null || d['access_token'] is! String) throw const BoxException('not_connected');
    final exp = d['expires'];
    if (!force && (exp is! num || DateTime.now().millisecondsSinceEpoch < exp - 60000)) return d['access_token'] as String;
    final rt = d['refresh_token'];
    if (rt is! String) throw const BoxException('reconnect');
    Map<String, Object?> t;
    try {
      t = await cloud('/v1/integrations/box/token', {'refresh_token': rt});
    } catch (_) {
      throw const BoxException('network');
    }
    if (t['access_token'] is! String) {
      // ein anderes Gerät hat gerade erneuert? → dessen Zugriff verwenden
      final again = load();
      final e2 = again?['expires'];
      if (again != null && again['refresh_token'] != rt && e2 is num && DateTime.now().millisecondsSinceEpoch < e2 - 60000) return again['access_token'] as String;
      throw const BoxException('reconnect');
    }
    save({...?load(), 'access_token': t['access_token'], 'refresh_token': t['refresh_token'] ?? rt, 'expires': _expiry(t)});
    return t['access_token'] as String;
  }

  Future<(int, Map<String, Object?>)> _send(String method, String url, {List<int>? body, String? contentType}) async {
    Future<(int, Map<String, Object?>)> go(String token) async {
      final client = httpFactory?.call() ?? HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse(url));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (contentType != null) req.headers.set(HttpHeaders.contentTypeHeader, contentType);
        if (body != null) {
          req.contentLength = body.length;
          req.add(body);
        }
        final res = await req.close();
        final text = await utf8.decodeStream(res);
        Map<String, Object?> j = const {};
        try {
          final v = jsonDecode(text);
          if (v is Map) j = v.cast<String, Object?>();
        } catch (_) {}
        return (res.statusCode, j);
      } finally {
        client.close();
      }
    }

    var r = await go(await _access());
    if (r.$1 == 401) r = await go(await _access(force: true));
    if (r.$1 == 401) throw const BoxException('reconnect');
    return r;
  }

  static String _code(Map<String, Object?> j, int status) => j['code'] == 'storage_limit_exceeded'
      ? 'quota'
      : j['code'] == 'file_size_limit_exceeded' || status == 413
          ? 'too_large'
          : '${j['code'] ?? 'http_$status'}';

  /// Ordner „Angaro Mail“ im obersten Ordner finden oder anlegen
  Future<String> _folder({bool renew = false}) async {
    final d = load();
    if (d == null) throw const BoxException('not_connected');
    if (d['folder'] is String && !renew) return d['folder'] as String;
    final (status, j) = await _send('POST', 'https://api.box.com/2.0/folders?fields=id',
        body: utf8.encode(jsonEncode({'name': folderName, 'parent': {'id': '0'}})), contentType: 'application/json');
    final id = status < 300 ? j['id'] as String? : status == 409 ? conflictId(j) : null;
    if (id == null) throw BoxException(_code(j, status));
    save({...?load(), 'folder': id});
    return id;
  }

  static final _rnd = Random.secure();

  /// Datei hochladen; gibt es den Namen schon, wird „(2)“, „(3)“ … angehängt
  Future<void> upload(String name, Uint8List bytes, {String type = 'application/octet-stream'}) async {
    final base = safeName(name);
    var parent = await _folder();
    var renewed = false;
    for (var i = 1; i <= 20; i++) {
      final n = numbered(base, i);
      final boundary = 'angaro${List.generate(16, (_) => _rnd.nextInt(16).toRadixString(16)).join()}';
      final b = BytesBuilder(copy: false)
        ..add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="attributes"\r\n\r\n'))
        ..add(utf8.encode(jsonEncode({'name': n, 'parent': {'id': parent}})))
        ..add(utf8.encode('\r\n--$boundary\r\nContent-Disposition: form-data; name="file"; filename="upload"\r\nContent-Type: $type\r\n\r\n'))
        ..add(bytes)
        ..add(utf8.encode('\r\n--$boundary--\r\n'));
      final (status, j) = await _send('POST', 'https://upload.box.com/api/2.0/files/content?fields=id', body: b.takeBytes(), contentType: 'multipart/form-data; boundary=$boundary');
      if (status < 300) return;
      if (status == 409) continue;
      // Ordner gelöscht? → neu anlegen und noch einmal
      if (status == 404 && !renewed) {
        renewed = true;
        parent = await _folder(renew: true);
        i = 0;
        continue;
      }
      throw BoxException(_code(j, status));
    }
    throw const BoxException('item_name_in_use');
  }
}

class BoxException implements Exception {
  const BoxException(this.code);
  final String code;
  @override
  String toString() => 'BoxException($code)';
}
