import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  late Map<String, Object?>? stored;
  late List<String> calls;
  var now = DateTime(2026, 12, 1, 9);
  Map<String, Object?> Function(String, Map<String, Object?>) handler = (_, __) => {};
  ZoomClient make() => ZoomClient(
        load: () => stored,
        save: (d) => stored = d,
        now: () => now,
        call: (p, b) async {
          calls.add(p);
          return handler(p, b);
        },
      );

  setUp(() {
    stored = null;
    calls = [];
    now = DateTime(2026, 12, 1, 9);
  });

  test('Anmeldung speichert Zugriff, Ablauf und Adresse', () async {
    handler = (p, b) => {'access_token': 'a1', 'refresh_token': 'r1', 'expires_in': 3600, 'email': 'd@example.at'};
    final z = make();
    await z.finish('c', 'v');
    expect(z.connected, isTrue);
    expect(z.email, 'd@example.at');
    expect(stored!['access'], 'a1');
  });

  test('gültiger Zugriff wird weiterverwendet, abgelaufener erneuert (Token rotiert)', () async {
    stored = {'refresh': 'r1', 'access': 'a1', 'exp': now.add(const Duration(minutes: 30)).millisecondsSinceEpoch};
    handler = (p, b) {
      if (p.endsWith('/token')) return {'access_token': 'a2', 'refresh_token': 'r2', 'expires_in': 3600};
      expect(b['start_time'], '2026-12-02T10:00:00');
      expect(b['timezone'], 'Europe/Vienna');
      return {'join_url': 'https://zoom.us/j/1?pwd=${b['access_token']}'};
    };
    final z = make();
    expect(await z.createMeeting(topic: 'T', start: DateTime(2026, 12, 2, 10), minutes: 30, timezone: 'Europe/Vienna'), endsWith('pwd=a1'));
    expect(calls, ['/v1/integrations/zoom/meeting']);
    now = now.add(const Duration(hours: 1));
    expect(await z.createMeeting(topic: 'T', start: DateTime(2026, 12, 2, 10), minutes: 30, timezone: 'Europe/Vienna'), endsWith('pwd=a2'));
    expect(stored!['refresh'], 'r2');
  });

  test('abgelaufene Verbindung → reconnect', () async {
    stored = {'refresh': 'r1'};
    handler = (p, b) => {'error': 'invalid_grant'};
    expect(() => make().createMeeting(topic: 'T', start: now, minutes: 30), throwsA(isA<ZoomException>().having((e) => e.code, 'code', 'reconnect')));
  });

  test('Autorisierungs-Adresse mit PKCE und Rückleitung', () {
    final u = ZoomClient.authorizeUrl(state: 'a.x', verifier: 'v' * 50);
    expect(u.queryParameters['redirect_uri'], 'https://angaro.io/oauth/zoom');
    expect(u.queryParameters['code_challenge_method'], 'S256');
    expect(u.queryParameters['state'], 'a.x');
  });
}
