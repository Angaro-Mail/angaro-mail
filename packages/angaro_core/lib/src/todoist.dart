import 'dart:convert';
import 'dart:io';

/// Erweiterung Todoist: Mails als Aufgabe anlegen. Recht `task:add` – Angaro kann nur neue Aufgaben
/// anlegen, nichts lesen oder ändern. Den Code tauscht Angaro Cloud ([call], Clientschlüssel),
/// danach geht der Aufruf direkt an Todoist. Der Zugriff läuft nicht ab; er liegt verschlüsselt in den
/// synchronisierten Einstellungen (`settings/integrations` → `todoist`).
class TodoistClient {
  TodoistClient({required this.load, required this.save, required this.call, this.httpFactory});

  /// Einzige Rückleitung – die Seite leitet je nach state weiter (`a.` App, `w.` Windows, sonst Webmailer)
  static const redirect = 'https://angaro.io/oauth/todoist';

  final Map<String, Object?>? Function() load;
  final void Function(Map<String, Object?>? data) save;
  final Future<Map<String, Object?>> Function(String path, Map<String, Object?> body) call;
  final HttpClient Function()? httpFactory;

  bool get connected => (load()?['token'] as String?)?.isNotEmpty == true;

  static Uri authorizeUrl({required String state, required String client}) =>
      Uri.parse('https://app.todoist.com/oauth/authorize').replace(queryParameters: {'client_id': client, 'scope': 'task:add', 'state': state});

  Future<void> finish(String code) async {
    final r = await call('/v1/integrations/todoist/code', {'code': code});
    final token = r['access_token'] as String?;
    if (token == null) throw TodoistException('${r['error'] ?? 'token'}');
    save({'token': token, 'since': DateTime.now().toUtc().toIso8601String()});
  }

  void disconnect() => save(null);

  /// Aufgabe im Eingang von Todoist anlegen
  Future<void> createTask({required String content, String? description, DateTime? due}) async {
    final token = load()?['token'] as String?;
    if (token == null || token.isEmpty) throw const TodoistException('not_connected');
    final client = httpFactory?.call() ?? HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('https://api.todoist.com/api/v1/tasks'));
      req.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'content': content,
        if (description != null && description.isNotEmpty) 'description': description,
        if (due != null) 'due_datetime': due.toUtc().toIso8601String(),
      })));
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode == 401 || res.statusCode == 403) throw const TodoistException('reconnect');
      if (res.statusCode >= 300) throw TodoistException('http_${res.statusCode}');
    } finally {
      client.close();
    }
  }
}

class TodoistException implements Exception {
  const TodoistException(this.code);
  final String code;
  @override
  String toString() => 'TodoistException($code)';
}
