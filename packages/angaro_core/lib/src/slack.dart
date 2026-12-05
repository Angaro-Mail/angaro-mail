/// Erweiterung Slack: Mail in einen Kanal teilen (als die Person selbst, Benutzer-Token läuft nicht ab).
/// Anmeldung, Kanalliste und Senden laufen über Angaro Cloud ([call]) – gespeichert wird dort nichts.
/// Der Zugriff liegt verschlüsselt in den Einstellungen (`settings/integrations` → `slack`).
class SlackClient {
  SlackClient({required this.load, required this.save, required this.call});

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) call;

  static const redirect = 'https://angaro.io/oauth/slack';
  static const defaultScopes = 'chat:write,channels:read,groups:read';

  static Uri authorizeUrl({required String state, required String client, String scopes = defaultScopes}) =>
      Uri.https('slack.com', '/oauth/v2/authorize', {'client_id': client, 'user_scope': scopes, 'redirect_uri': redirect, 'state': state});

  bool get connected => (load()?['access_token'] as String?)?.isNotEmpty == true;
  String? get team => load()?['team'] as String?;
  String? get lastChannel => load()?['channel'] as String?;

  Future<void> finish(String code) async {
    final r = await call('/v1/integrations/slack/code', {'code': code});
    if (r['access_token'] is! String) throw SlackException('${r['error'] ?? 'token'}');
    save({
      'access_token': r['access_token'],
      if (r['team'] != null) 'team': r['team'],
      'since': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void disconnect() => save(null);

  Future<Map<String, Object?>> _withToken(String path, Map<String, Object?> body) async {
    final s = load();
    if (s == null || s['access_token'] is! String) throw const SlackException('not_connected');
    final r = await call(path, {...body, 'access_token': s['access_token']});
    if (r['error'] != null) throw SlackException('${r['error']}');
    return r;
  }

  /// Kanäle, in denen die Person Mitglied ist
  Future<List<({String id, String name, bool private})>> channels() async {
    final r = await _withToken('/v1/integrations/slack/channels', {});
    return [
      for (final c in ((r['channels'] as List?) ?? const []).whereType<Map>()) (id: '${c['id']}', name: '${c['name']}', private: c['private'] == true),
    ];
  }

  /// Mail teilen; der Kanal wird für das nächste Mal gemerkt. Liefert den Link zur Nachricht.
  Future<String?> share({required String channel, String? note, required String subject, required String text, String? from, String? fromLabel, String? date, String? link, String? linkLabel}) async {
    final r = await _withToken('/v1/integrations/slack/post', {
      'channel': channel,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'subject': subject,
      'text': text,
      if (from != null) 'from': from,
      if (fromLabel != null) 'fromLabel': fromLabel,
      if (date != null) 'date': date,
      if (link != null) 'link': link,
      if (linkLabel != null) 'linkLabel': linkLabel,
    });
    final s = load();
    if (s != null && s['channel'] != channel) save({...s, 'channel': channel});
    return r['url'] as String?;
  }
}

class SlackException implements Exception {
  const SlackException(this.code);
  final String code;
  @override
  String toString() => 'SlackException($code)';
}
