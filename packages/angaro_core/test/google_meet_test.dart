import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Meet: Anmeldung, Erneuerung ohne neuen Refresh-Token, Link', () async {
    Map<String, Object?>? stored;
    var now = DateTime(2026, 12, 1, 9);
    final calls = <String>[];
    final g = GoogleMeetClient(
      load: () => stored,
      save: (d) => stored = d,
      now: () => now,
      call: (p, b) async {
        calls.add(p);
        if (p.endsWith('/code')) return {'access_token': 'a1', 'refresh_token': 'r1', 'expires_in': 3600, 'email': 'd@gmail.com'};
        if (p.endsWith('/token')) return {'access_token': 'a2', 'expires_in': 3600};
        return {'join_url': 'https://meet.google.com/x-${b['access_token']}'};
      },
    );
    await g.finish('c', 'v');
    expect(g.email, 'd@gmail.com');
    expect(await g.createMeeting(), endsWith('x-a1'));
    now = now.add(const Duration(hours: 2));
    expect(await g.createMeeting(), endsWith('x-a2'));
    expect(stored!['refresh'], 'r1');
    final u = GoogleMeetClient.authorizeUrl(state: 'a.x', verifier: 'v' * 50, client: 'id');
    expect(u.queryParameters['scope'], contains('meetings.space.created'));
    expect(u.queryParameters['access_type'], 'offline');
  });
}
