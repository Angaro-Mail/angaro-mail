import 'zoom.dart';

/// Erweiterung Evernote: Mail als Notiz (Notizbuch, Tags) über den offiziellen Evernote-MCP-Server.
/// Anmeldung per OAuth 2.0 (automatische Registrierung, PKCE) – alles läuft über Angaro Cloud ([call]),
/// gespeichert wird dort nichts. Zugriff, Erneuerung und Client-ID liegen verschlüsselt in den
/// Einstellungen (`settings/integrations` → `evernote`).
class EvernoteClient {
  EvernoteClient({required this.load, required this.save, required this.call});

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) call;

  bool get connected => (load()?['access_token'] as String?)?.isNotEmpty == true;

  static EvernoteException _err(Map<String, Object?> r) =>
      EvernoteException(r['detail'] != null ? '${r['error']}: ${r['detail']}' : '${r['error'] ?? 'evernote_error'}');

  /// Schritt 1: Anmelde-Adresse (state steckt in der Rückleitung angaro.io/oauth/evernote)
  Future<({String authorizeUrl, String clientId, String verifier})> start(String state) async {
    final verifier = ZoomClient.random(64);
    final r = await call('/v1/integrations/evernote/start', {'state': state, 'challenge': ZoomClient.challenge(verifier)});
    final url = r['authorize_url'] as String?, id = r['client_id'] as String?;
    if (url == null || id == null) throw _err(r);
    return (authorizeUrl: url, clientId: id, verifier: verifier);
  }

  Map<String, Object?> _conn(Map<String, Object?> t, String clientId, [Map<String, Object?>? prev]) => {
        ...?prev,
        'access_token': t['access_token'],
        'refresh_token': t['refresh_token'] ?? prev?['refresh_token'],
        'client_id': clientId,
        'expires': t['expires_in'] is num ? DateTime.now().millisecondsSinceEpoch + ((t['expires_in'] as num) * 1000).round() : null,
      };

  /// Schritt 2: Code nach der Rückkehr tauschen und speichern
  Future<void> finish({required String code, required String verifier, required String clientId}) async {
    final r = await call('/v1/integrations/evernote/code', {'code': code, 'verifier': verifier, 'client_id': clientId});
    if (r['access_token'] is! String) throw _err(r);
    save({..._conn(r, clientId), 'since': DateTime.now().toUtc().toIso8601String()});
  }

  void disconnect() => save(null);

  Future<Map<String, Object?>> _refresh(Map<String, Object?> e) async {
    final rt = e['refresh_token'] as String?;
    if (rt == null) throw const EvernoteException('reconnect');
    final r = await call('/v1/integrations/evernote/token', {'refresh_token': rt, 'client_id': e['client_id']});
    if (r['access_token'] is! String) throw const EvernoteException('reconnect');
    final next = _conn(r, '${e['client_id']}', e);
    save(next);
    return next;
  }

  /// Aufruf mit gültigem Zugriff: vorab erneuern, wenn abgelaufen; bei „reconnect“ einmal erneuern und wiederholen
  Future<Map<String, Object?>> _withToken(String path, Map<String, Object?> body) async {
    var e = load();
    if (e == null || e['access_token'] == null) throw const EvernoteException('not_connected');
    final exp = e['expires'];
    if (exp is num && DateTime.now().millisecondsSinceEpoch > exp - 60000) e = await _refresh(e);
    var r = await call(path, {...body, 'access_token': e['access_token']});
    if (r['error'] == 'reconnect') {
      e = await _refresh(e);
      r = await call(path, {...body, 'access_token': e['access_token']});
    }
    return r;
  }

  String? get lastNotebook => load()?['notebook'] as String?;
  List<String> get lastTags => [for (final t in (load()?['tags'] as List?) ?? const []) '$t'];

  Future<({List<({String guid, String name, bool isDefault})> notebooks, List<String> tags})> notebooks() async {
    final r = await _withToken('/v1/integrations/evernote/notebooks', {});
    final nbs = r['notebooks'] as List?;
    if (nbs == null) throw _err(r);
    return (
      notebooks: [for (final n in nbs.cast<Map>()) (guid: '${n['guid']}', name: '${n['name']}', isDefault: n['default'] == true)],
      tags: [for (final t in (r['tags'] as List?) ?? const []) '$t'],
    );
  }

  /// Notiz anlegen; Notizbuch und Tags werden für das nächste Mal gemerkt
  Future<void> createNote({required String title, required String text, String? from, String? date, String? link, String? notebookGuid, List<String> tags = const []}) async {
    final r = await _withToken('/v1/integrations/evernote/note', {
      'title': title,
      'text': text,
      if (from != null) 'from': from,
      if (date != null) 'date': date,
      if (link != null) 'link': link,
      if (notebookGuid != null) 'notebookGuid': notebookGuid,
      'tags': tags,
    });
    if (r['ok'] != true) throw _err(r);
    final c = load();
    if (c != null && (c['notebook'] != notebookGuid || lastTags.join(',') != tags.join(','))) save({...c, 'notebook': notebookGuid, 'tags': tags});
  }
}

class EvernoteException implements Exception {
  const EvernoteException(this.code);
  final String code;
  @override
  String toString() => 'EvernoteException($code)';
}
