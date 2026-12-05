// Tippfehler-Warnung (Angaro Pro): „anna@gmail.con“ → „anna@gmail.com“.
// Gleiche Regeln wie im Webmailer (web/lib/mail/typos.ts), geprüft mit web/test/typo-vectors.json.

const knownMailDomains = [
  'gmail.com', 'googlemail.com', 'outlook.com', 'outlook.de', 'outlook.at', 'hotmail.com', 'hotmail.de', 'live.com', 'live.de', 'live.at', 'msn.com',
  'icloud.com', 'me.com', 'mac.com', 'yahoo.com', 'yahoo.de', 'aol.com', 'gmx.at', 'gmx.de', 'gmx.net', 'gmx.ch', 'web.de', 'freenet.de',
  't-online.de', 'posteo.de', 'mailbox.org', 'proton.me', 'protonmail.com', 'a1.net', 'aon.at', 'chello.at', 'kabsi.at', 'drei.at',
  'bluewin.ch', 'libero.it', 'orange.fr', 'free.fr', 'wanadoo.fr', 'arcor.de', 'online.de', 'tutanota.com',
];

const _tldFix = {
  'con': 'com', 'cmo': 'com', 'ocm': 'com', 'vom': 'com', 'xom': 'com', 'comm': 'com', 'cpm': 'com', 'coom': 'com', 'clm': 'com', 'cim': 'com', 'om': 'com',
  'nte': 'net', 'nett': 'net', 'ner': 'net', 'met': 'net',
  'dee': 'de', 'ed': 'de', 'ate': 'at', 'ta': 'at', 'rog': 'org', 'ogr': 'org',
};

/// Tippdistanz: einfügen, löschen, ersetzen und vertauschte Nachbarn je 1
int typoDistance(String a, String b) {
  if (a == b) return 0;
  final m = a.length, n = b.length;
  if ((m - n).abs() > 2) return 3;
  final d = List.generate(m + 1, (i) => List.generate(n + 1, (j) => i == 0 ? j : (j == 0 ? i : 0)));
  for (var i = 1; i <= m; i++) {
    for (var j = 1; j <= n; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = [d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost].reduce((x, y) => x < y ? x : y);
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] && d[i - 2][j - 2] + 1 < v) v = d[i - 2][j - 2] + 1;
      d[i][j] = v;
    }
  }
  return d[m][n];
}

/// Vorschlag für eine vermutlich vertippte Adresse oder null; [known] = Adressen aus den Kontakten.
String? suggestAddress(String email, [List<String> known = const []]) {
  final e = email.trim().toLowerCase();
  final at = e.lastIndexOf('@');
  if (at <= 0) return null;
  final local = e.substring(0, at);
  final original = e.substring(at + 1);
  var domain = original;
  if (domain.isEmpty) return null;
  final knownSet = {for (final k in known) k.toLowerCase()};
  if (knownSet.contains(e)) return null;
  for (final k in knownSet) {
    if ((k.length - e.length).abs() <= 2 && typoDistance(k, e) == 1) return k;
  }
  if (knownMailDomains.contains(domain)) return null;
  final parts = domain.split('.');
  final tld = parts.last;
  if (parts.length > 1 && _tldFix.containsKey(tld)) {
    final fixed = [...parts.sublist(0, parts.length - 1), _tldFix[tld]!].join('.');
    domain = fixed;
    if (knownMailDomains.contains(fixed)) return '$local@$fixed';
  }
  if (parts.length == 1) {
    for (final d in knownMailDomains) {
      if (d.split('.').first == domain) return '$local@$d';
    }
  }
  String? best;
  var bestD = 3;
  for (final d in knownMailDomains) {
    final dist = typoDistance(domain, d);
    final limit = d.length >= 8 ? 2 : 1;
    if (dist > 0 && dist <= limit && dist < bestD) {
      best = d;
      bestD = dist;
    }
  }
  if (best != null) return '$local@$best';
  return domain != original ? '$local@$domain' : null;
}
