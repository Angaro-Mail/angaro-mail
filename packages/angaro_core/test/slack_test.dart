import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Slack: Anmeldung über die Cloud, Kanal wird gemerkt', () async {
    final u = SlackClient.authorizeUrl(state: 'a.x', client: 'k');
    expect(u.host, 'slack.com');
    expect(u.queryParameters['user_scope'], SlackClient.defaultScopes);
    expect(u.queryParameters['redirect_uri'], 'https://angaro.io/oauth/slack');
    Map<String, Object?>? doc;
    final sent = <Map<String, Object?>>[];
    final s = SlackClient(load: () => doc, save: (d) => doc = d, call: (path, body) async {
      sent.add({'path': path, ...body});
      if (path.endsWith('/code')) return {'access_token': 'xoxp-1', 'team': 'dieFotobox'};
      if (path.endsWith('/channels')) return {'channels': [{'id': 'C1', 'name': 'team', 'private': false}]};
      return {'ok': true, 'url': 'https://x.slack.com/p1'};
    });
    await s.finish('c');
    expect(s.team, 'dieFotobox');
    expect((await s.channels()).single.name, 'team');
    expect(await s.share(channel: 'C1', note: '  ', subject: 'Hallo', text: 'Text'), 'https://x.slack.com/p1');
    expect(sent.last.containsKey('note'), isFalse);
    expect(sent.last['access_token'], 'xoxp-1');
    expect(s.lastChannel, 'C1');
  });
}
