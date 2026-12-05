/// Online-Besprechungen erkennen (Teams, Zoom, Google Meet, Webex, GoTo, Jitsi, Whereby) – für „Beitreten“
/// in Mails und Terminen. Gleiche Regeln wie web/lib/meetings.ts (web/test/meeting-vectors.json).
class MeetingLink {
  const MeetingLink(this.provider, this.url);

  /// teams, zoom, meet, webex, goto, jitsi, whereby
  final String provider;
  final String url;

  String get name => meetingNames[provider] ?? provider;

  @override
  bool operator ==(Object other) => other is MeetingLink && other.provider == provider && other.url == url;

  @override
  int get hashCode => Object.hash(provider, url);

  @override
  String toString() => '$provider $url';
}

const meetingNames = {
  'teams': 'Microsoft Teams',
  'zoom': 'Zoom',
  'meet': 'Google Meet',
  'webex': 'Webex',
  'goto': 'GoTo Meeting',
  'jitsi': 'Jitsi',
  'whereby': 'Whereby',
};

final _urlRe = RegExp(r'''https?://[^\s<>"'`]+''', caseSensitive: false);
final _trail = RegExp(r'''[.,;:!?)\]}>»“”'"]+$''');

String _trimEnd(String s) => s.replaceAll(_trail, '');

String _unwrap(String raw) {
  final u = Uri.tryParse(raw);
  if (u == null) return raw;
  final h = u.host.toLowerCase();
  try {
    if (h.endsWith('safelinks.protection.outlook.com')) return u.queryParameters['url'] ?? raw;
    if ((h == 'www.google.com' || h == 'google.com') && u.path == '/url') return u.queryParameters['q'] ?? raw;
  } catch (_) {}
  return raw;
}

bool _isHost(String h, String d) => h == d || h.endsWith('.$d');

MeetingLink? classifyMeeting(String raw) {
  final url = _trimEnd(_unwrap(_trimEnd(raw)));
  final u = Uri.tryParse(url);
  if (u == null || u.scheme != 'https') return null;
  final h = u.host.toLowerCase();
  final p = u.path;
  String? prov;
  if ((h == 'teams.microsoft.com' && RegExp(r'^/(l/meetup-join|meet)/').hasMatch(p)) || (h == 'teams.live.com' && p.startsWith('/meet/'))) {
    prov = 'teams';
  } else if ((_isHost(h, 'zoom.us') || _isHost(h, 'zoomgov.com')) && !h.startsWith('support.') && RegExp(r'^/(j|w|my|s)/[\w.-]+').hasMatch(p)) {
    prov = 'zoom';
  } else if (h == 'meet.google.com' && RegExp(r'^/[a-z]{3,4}-[a-z]{4}-[a-z]{3,4}$').hasMatch(p)) {
    prov = 'meet';
  } else if (_isHost(h, 'webex.com') && RegExp(r'(j\.php|/meet/|/join/)').hasMatch(p)) {
    prov = 'webex';
  } else if ((h == 'meet.goto.com' && RegExp(r'^/\d{6,}').hasMatch(p)) || (_isHost(h, 'gotomeeting.com') && RegExp(r'^/join/\d{6,}').hasMatch(p))) {
    prov = 'goto';
  } else if (h == 'meet.jit.si' && RegExp(r'^/[\w-]{3,}$').hasMatch(p)) {
    prov = 'jitsi';
  } else if (h == 'whereby.com' && RegExp(r'^/[\w-]{3,}$').hasMatch(p)) {
    prov = 'whereby';
  }
  return prov == null ? null : MeetingLink(prov, url);
}

/// Alle Besprechungen in den Texten (je Anbieter nur der erste Link)
List<MeetingLink> findMeetings(Iterable<String?> texts) {
  final out = <MeetingLink>[];
  for (final t in texts) {
    if (t == null || t.isEmpty) continue;
    for (final m in _urlRe.allMatches(t)) {
      final hit = classifyMeeting(m.group(0)!.replaceAll('&amp;', '&'));
      if (hit != null && !out.any((o) => o.provider == hit.provider)) out.add(hit);
    }
  }
  return out;
}
