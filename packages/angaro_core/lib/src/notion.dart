/// Erweiterung Notion: Mail als Seite in einer Datenbank. Notion erlaubt keine direkten Aufrufe aus
/// Browsern, darum läuft alles über Angaro Cloud ([call]) – gespeichert wird dort nichts. Der Zugriff
/// liegt verschlüsselt in den Einstellungen (`settings/integrations` → `notion`).
class NotionClient {
  NotionClient({required this.load, required this.save, required this.call});

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) call;

  static const redirect = 'https://angaro.io/oauth/notion';

  static Uri authorizeUrl({required String state, required String client}) => Uri.https('api.notion.com', '/v1/oauth/authorize', {
        'client_id': client,
        'response_type': 'code',
        'owner': 'user',
        'redirect_uri': redirect,
        'state': state,
      });

  bool get connected => (load()?['access_token'] as String?)?.isNotEmpty == true;
  String? get lastDatabase => load()?['database'] as String?;

  Future<void> finish(String code) async {
    final r = await call('/v1/integrations/notion/code', {'code': code});
    if (r['access_token'] is! String) throw NotionException('${r['error'] ?? 'token'}');
    save({
      'access_token': r['access_token'],
      if (r['refresh_token'] != null) 'refresh_token': r['refresh_token'],
      if (r['workspace'] != null) 'workspace': r['workspace'],
      'since': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void disconnect() => save(null);

  /// Aufruf mit gespeichertem Zugriff; bei „reconnect“ einmal erneuern (falls Notion ein Erneuerungs-Token gab)
  Future<Map<String, Object?>> _withToken(String path, Map<String, Object?> body) async {
    var n = load();
    if (n == null || n['access_token'] == null) throw const NotionException('not_connected');
    var r = await call(path, {...body, 'access_token': n['access_token']});
    if (r['error'] == 'reconnect' && n['refresh_token'] is String) {
      final t = await call('/v1/integrations/notion/token', {'refresh_token': n['refresh_token']});
      if (t['access_token'] is! String) throw const NotionException('reconnect');
      n = {...n, 'access_token': t['access_token'], 'refresh_token': t['refresh_token'] ?? n['refresh_token']};
      save(n);
      r = await call(path, {...body, 'access_token': n['access_token']});
    }
    if (r['error'] != null) throw NotionException('${r['error']}');
    return r;
  }

  Future<List<({String id, String name, String? icon})>> databases() async {
    final r = await _withToken('/v1/integrations/notion/databases', {});
    return [
      for (final d in ((r['databases'] as List?) ?? const []).cast<Map>()) (id: '${d['id']}', name: '${d['name']}', icon: d['icon'] as String?),
    ];
  }

  /// Seite anlegen; die Datenbank wird für das nächste Mal gemerkt. Liefert die Adresse der Seite.
  Future<String?> createPage({required String dataSourceId, required String title, required String text, String? from, String? fromAddress, String? date, DateTime? dateTime, String? link, String? linkLabel}) async {
    final r = await _withToken('/v1/integrations/notion/page', {
      'dataSourceId': dataSourceId,
      'title': title,
      'text': text,
      if (from != null) 'from': from,
      if (fromAddress != null) 'fromAddress': fromAddress,
      if (date != null) 'date': date,
      if (dateTime != null) 'dateIso': dateTime.toUtc().toIso8601String(),
      if (link != null) 'link': link,
      if (linkLabel != null) 'linkLabel': linkLabel,
    });
    final c = load();
    if (c != null && c['database'] != dataSourceId) save({...c, 'database': dataSourceId});
    return r['url'] as String?;
  }
}

class NotionException implements Exception {
  const NotionException(this.code);
  final String code;
  @override
  String toString() => 'NotionException($code)';
}
