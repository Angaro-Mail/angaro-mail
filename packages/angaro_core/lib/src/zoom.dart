import 'dart:convert';
import 'dart:math';

import 'package:pointycastle/export.dart' show SHA256Digest;
import 'package:synchronized/synchronized.dart';

/// Erweiterung Zoom: Besprechungen im Kalender anlegen.
///
/// Zoom verlangt bei jedem Token-Tausch den Clientschlüssel – darum laufen Anmeldung,
/// Erneuerung und das Anlegen über Angaro Cloud ([call]). Die Verbindung liegt verschlüsselt
/// in den synchronisierten Einstellungen (`settings/integrations` → `zoom`).
/// Zoom erneuert den Refresh-Token bei jeder Erneuerung – der Zugriff wird deshalb samt
/// Ablaufzeit mitgespeichert, damit andere Geräte ihn weiterverwenden statt neu zu erneuern.
class ZoomClient {
  ZoomClient({required this.load, required this.save, required this.call, DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Client-ID der Zoom-App „Angaro Mail“ – kein Geheimnis
  static const clientId = 'DME_v2uaSO5OqPeMGOiZg';

  /// Einzige Rückleitung (Zoom erlaubt nur https) – die Seite leitet je nach state weiter:
  /// `a.` → App (io.angaro.mail://auth), `w.` → Windows (localhost), sonst Webmailer
  static const redirect = 'https://angaro.io/oauth/zoom';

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

  static Uri authorizeUrl({required String state, required String verifier, String? client}) =>
      Uri.parse('https://zoom.us/oauth/authorize').replace(queryParameters: {
        'response_type': 'code',
        'client_id': client ?? clientId,
        'redirect_uri': redirect,
        'state': state,
        'code_challenge': challenge(verifier),
        'code_challenge_method': 'S256',
      });

  /// Nach der Rückkehr: Code (mit PKCE) über die Cloud tauschen und Verbindung speichern
  Future<void> finish(String code, String verifier) async {
    final r = await call('/v1/integrations/zoom/code', {'code': code, 'verifier': verifier});
    final access = r['access_token'] as String?;
    final refresh = r['refresh_token'] as String?;
    if (access == null || refresh == null) throw ZoomException('${r['error'] ?? 'token'}');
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
        if (cur == null || (cur['refresh'] as String?)?.isNotEmpty != true) throw const ZoomException('not_connected');
        final exp = (cur['exp'] as num?)?.toInt() ?? 0;
        if (!force && cur['access'] is String && _now().millisecondsSinceEpoch < exp - 120000) return cur['access'] as String;
        for (var attempt = 0; attempt < 2; attempt++) {
          final refresh = cur!['refresh'] as String;
          final r = await call('/v1/integrations/zoom/token', {'refresh_token': refresh});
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
          if (r['error'] == 'invalid_grant') throw const ZoomException('reconnect');
          throw ZoomException('${r['error'] ?? 'token'}');
        }
        throw const ZoomException('reconnect');
      });

  /// Besprechung anlegen – liefert den Beitreten-Link. [start] in Ortszeit, [timezone] als IANA-Name.
  Future<String> createMeeting({required String topic, required DateTime start, required int minutes, String? timezone}) async {
    String two(int v) => v.toString().padLeft(2, '0');
    final local = '${start.year}-${two(start.month)}-${two(start.day)}T${two(start.hour)}:${two(start.minute)}:00';
    final body = <String, Object?>{
      'topic': topic,
      // ohne Zeitzone erwartet Zoom UTC
      'start_time': timezone == null ? '${start.toUtc().toIso8601String().substring(0, 19)}Z' : local,
      'duration': minutes,
      if (timezone != null) 'timezone': timezone,
    };
    var r = await call('/v1/integrations/zoom/meeting', {...body, 'access_token': await _accessToken()});
    if (r['error'] == 'unauthorized') {
      r = await call('/v1/integrations/zoom/meeting', {...body, 'access_token': await _accessToken(force: true)});
    }
    final url = r['join_url'] as String?;
    if (url == null) throw ZoomException('${r['error'] ?? 'zoom_error'}');
    return url;
  }
}

class ZoomException implements Exception {
  const ZoomException(this.code);
  final String code;
  @override
  String toString() => 'ZoomException($code)';
}
