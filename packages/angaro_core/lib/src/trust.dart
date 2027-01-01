// Safety Check (Angaro Pro, früher „Identitätscheck“): Absenderprüfung (SPF/DKIM/DMARC),
// Name ↔ Domain, verdächtige Links und Umleitungen, gefährliche Anhänge, Antwortadresse und Herkunft.
// Gleiche Regeln wie im Webmailer (web/lib/mail/trust.ts), geprüft mit denselben Fällen
// (web/test/trust-vectors.json). Ampel: ok = grün, warn = gelb (auffällig), danger = rot (Gefahr).

import 'self_auth.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'lure_db.g.dart';
import 'gavah.g.dart';
import 'package:pointycastle/export.dart' show SHA256Digest;

enum TrustVerdict { ok, warn, danger, unknown }

enum LinkWhy { mismatch, ip, punycode, userinfo, redirect, lookalike, blocked, qr, file }

/// Bankverbindung weicht von früheren Mails ab
class IbanChange {
  const IbanChange(this.before, this.now);
  final String before;
  final String now;
}

class SuspiciousLink {
  const SuspiciousLink(this.text, this.host, this.why, {this.via});
  final String text;
  final String host;
  final LinkWhy why;

  /// Gefunden hinter diesem Kurzlink/Freigabe-Link (automatische Prüfung über angaro.io)
  final String? via;
}

/// Eingebaute Warn-Formulierung (13 Sprachen) – wie LureHit in trust.ts
class LureHit {
  const LureHit(this.word, this.cat, this.where);
  final String word;

  /// credential, account, payment, delivery, bec, giftcard, crypto, authority, document, prize
  final String cat;

  /// 'subject' oder 'body'
  final String where;
}

/// GAVAH – Verzeichnis geprüfter Absender: genannte Organisation, ob die Absender-Domain nachweislich zu ihr gehört (listed),
/// woran die Behauptung erkannt wurde ('name', 'footer', 'subject', 'domain'), Name der Organisation in der fremden Domain (inDomain)
typedef GavahHit = ({String id, String org, bool listed, String via, String checked, bool inDomain});

class TrustInfo {
  const TrustInfo({
    this.spf,
    this.dkim,
    this.dmarc,
    this.replyToOther,
    this.links = const [],
    this.listId,
    this.deliveredTo,
    this.nameMismatch,
    this.riskyFiles = const [],
    this.flag,
    this.lookalike,
    this.impostor,
    this.ibanChanged,
    this.lure = false,
    this.lureHit,
    this.freemailOrg,
    this.freemail,
    this.fakeReply = false,
    this.spam = false,
    this.brandClaim,
    this.brandLink,
    this.callback,
    this.hasLinks = false,
    this.hidden,
    this.throwaway,
    this.prize,
    this.genericGreet,
    this.mailboxLure,
    this.mailboxForeign = false,
    this.rcptBait = false,
    this.rcptLabel = false,
    this.subjectBrand,
    this.gavah,
    this.subjectAccent,
    this.rcptBody = false,
    this.rcptAddrBody = false,
    this.bodyMailbox = false,
    this.subjectIl,
    this.foreignLinks = false,
    this.doubleExt,
    this.domainAge,
    this.history,
    this.lockedZip,
    this.htmlForm,
    this.page,
    this.lureWord,
    this.reported,
    this.brand,
    this.arc,
    this.ai,
    this.custom = const [],
    this.selfAuth = false,
  });

  /// spf/dkim/dmarc hat Angaro selbst geprüft (der Mailserver lieferte kein Ergebnis) – SelfAuth
  final bool selfAuth;

  /// ARC (Weiterleitungen, Mailinglisten): eine gültige Kette erklärt eine gebrochene Signatur
  final String? arc;

  /// Marke bestätigt: BIMI-Logo mit gültigem Zertifikat (VMC/CMC) – Name der Organisation
  final String? brand;

  /// Offene Meldungen: von dir selbst ('me') oder von mindestens 3 Nutzern ('many') – bis das Angaro-Team entscheidet
  final String? reported;

  /// Betreff enthält ein Warnwort aus der Liste des Angaro-Teams (Admin → Safety Check)
  final String? lureWord;

  /// Eingebaute Warn-Formulierung im Betreff oder Text – zählt nur zusammen mit anderen Befunden
  final LureHit? lureHit;

  /// Gratis-Adresse (gmail.com …), der Text nennt aber eine Firmenadresse als Kontakt (angebliche Kanzlei, Behörde, Firma)
  final ({String free, String org})? freemailOrg;

  /// Absender nutzt eine Gratis-Adresse (gmail.com …) – „echt signiert“ sagt dann nichts darüber, wer dahinter steckt
  final String? freemail;

  /// Betreff „Re:/AW:“, aber keine Antwort auf eine frühere Mail (In-Reply-To/References fehlen)
  final bool fakeReply;

  /// Der Mailanbieter hat die Mail als Spam markiert (X-Spam …) oder sie liegt im Spam-Ordner
  final bool spam;

  /// Mail behauptet, von dieser Marke zu sein (Fußzeile, Logo, Absender), kommt aber nicht von deren Domain
  final String? brandClaim;

  /// …und verlinkt eine fremde Seite (weder Marke noch Absender)
  final String? brandLink;

  /// Rückruf-Betrug: Telefonnummer + Betrag + „Abo verlängert/abgebucht“ + fremde Marke oder Gratis-Adresse
  final ({String phone, String? brand})? callback;

  /// Versteckte Zeichen: 'bidi' (Richtungsumkehr), 'zw' (unsichtbar in Wörtern), 'mixed' (gemischte Schriften im Namen)
  final String? hidden;

  /// Absender wirkt wie eine Wegwerf-Adresse: 'bulk', 'host', 'zone', 'random' (wie trust.ts)
  final String? throwaway;

  /// Gewinn-, Casino- oder Krypto-Köder im Betreff (Freispiele, Jackpot, „Sie haben gewonnen“, Airdrop) – wie trust.ts
  final String? prize;

  /// Allgemeine Anrede am Textanfang („Sehr geehrte Kundin, sehr geehrter Kunde“, „Dear Customer“) – wie genericGreet in trust.ts
  final String? genericGreet;
  /// Betreff droht mit Postfach/Passwort („Password Expiry Notice“) – nur von fremden Absendern; „~…“ = weichere Form (nur gelb)
  final String? mailboxLure;
  /// …und der Empfänger gehört sicher zu einer anderen Domain als der Absender
  final bool mailboxForeign;
  /// Betreff nennt die Adresse oder Domain des Empfängers („… for jose@monkey.org“)
  final bool rcptBait;
  /// Betreff nennt den Firmennamen aus der Empfänger-Domain – nur zusammen mit Druck
  final bool rcptLabel;
  /// Marke im Betreff/Anzeigenamen, die nicht zum Absender gehört
  final String? subjectBrand;
  /// GAVAH – Verzeichnis geprüfter Absender (wie gavah in trust.ts)
  final GavahHit? gavah;
  /// Warnwort im Betreff mit Akzent-Buchstaben getarnt – Betreff ohne Akzente
  final String? subjectAccent;
  /// Domain des Empfängers gleich am Textanfang („Dear monkey.org user“) – fremder Absender, keine Liste
  final bool rcptBody;
  /// Volle Empfänger-Adresse am Textanfang – nur mit starken Ködern
  final bool rcptAddrBody;
  /// …und der Textanfang droht mit Postfach/Passwort
  final bool bodyMailbox;

  /// Betreff tarnt Buchstaben (kleines l statt großem I: „lmportant“) – korrigierter Betreff
  final String? subjectIl;

  /// Alle Links führen zu Domains, die weder dem Absender noch dessen Marke gehören
  final bool foreignLinks;

  /// Die Mail enthält Links (http/https) – egal wohin
  final bool hasLinks;

  /// Anhang mit doppelter Endung („Rechnung.pdf.exe“)
  final String? doubleExt;

  /// Absender-Domain erst vor kurzem registriert (Angaro Cloud, RDAP)
  final ({String domain, int days})? domainAge;

  /// Bisherige Mails von dieser Adresse (count 0 = erste Mail); null = unbekannt
  final ({int count, int? first})? history;

  /// Verschlüsseltes Archiv als Anhang, Passwort steht im Text
  final String? lockedZip;

  /// HTML-Anhang mit Anmeldeformular oder Weiterleitung
  final String? htmlForm;

  /// Zielseite eines Links fragt nach Passwort oder Kartendaten (geprüft über angaro.io)
  final ({String host, String asks, String? brand})? page;

  /// Einschätzung der KI-Prüfung (Safety Check mit Peyk): 'ok', 'suspicious', 'phishing' – darf nur verschärfen
  final ({String verdict, String reason})? ai;

  /// Eigene Regeln des Admins, die zutreffen
  final List<({String id, String name, String level})> custom;

  static const _lureRank = ['credential', 'account', 'bec', 'giftcard', 'crypto', 'advance', 'payment', 'authority', 'delivery', 'document', 'prize'];
  static final _wordCh = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Logo mit Markennamen als alt-Text – kleine Symbole (≤ 48 px, z. B. Social-Media-Leiste in der Fußzeile) zählen nicht
  /// Bild steckt in einem Link auf die eigene Seite der Marke (Social-Media-Symbol: Instagram-Bild → instagram.com)
  static bool _linkedToOwnSite(String h, int at, List<String> official) {
    final before = h.substring(at > 1500 ? at - 1500 : 0, at);
    final open = before.lastIndexOf('<a ');
    if (open < 0 || before.indexOf('</a>', open) >= 0) return false;
    final href = RegExp(r'''\bhref\s*=\s*["']?(https?://[^"'\s>]+)''').firstMatch(before.substring(open))?.group(1);
    if (href == null) return false;
    final host = Uri.tryParse(href)?.host.toLowerCase();
    return host != null && host.isNotEmpty && _isOfficial(host, official);
  }

  static const _socialBrands = {'instagram', 'facebook', 'whatsapp', 'meta', 'linkedin'};

  /// Steht die Stelle im oberen Drittel des sichtbaren Textes (Kopf der Mail)?
  static bool _nearTop(String h, int at) {
    int len(String x) => x
        .replaceAll(RegExp(r'<style[\s\S]*?</style>|<head[\s\S]*?</head>'), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'&nbsp;|\s+'), ' ')
        .trim()
        .length;
    final total = len(h);
    return total == 0 || len(h.substring(0, at)) <= total / 3;
  }

  static bool _logoAlt(String h, String n, [List<String> official = const [], bool topOnly = false]) {
    final alt = RegExp('\\balt=["\']?\\s*$n\\s*(?:logo)?\\s*["\'>]');
    for (final m in RegExp(r'<img\b[^>]*>').allMatches(h)) {
      final tag = m.group(0)!;
      if (!alt.hasMatch(tag)) continue;
      if (_linkedToOwnSite(h, m.start, official)) continue;
      if (topOnly && !_nearTop(h, m.start)) continue;
      // Adressen (src/srcset) ausblenden – „…instagram.png?height=50“ in der Bild-URL ist keine Anzeigegröße
      final attrs = tag.replaceAll(RegExp(r'''\b(?:src|srcset|data-src)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)'''), ' ');
      var size = 0;
      for (final x in RegExp(r'''(?:\b(?:width|height)\s*=\s*["']?|(?:^|[;\s"'])(?:max-)?(?:width|height)\s*:\s*)(\d+)(?![\d.]*%)''').allMatches(attrs)) { // max-width:100% ist keine Größe
        final v = int.parse(x.group(1)!);
        if (v > size) size = v;
      }
      if (size > 0 && size <= 48) continue;
      return true;
    }
    return false;
  }

  /// Am Wortanfang; [whole]: auch am Wortende (ganze Wörter), sonst Endungen erlaubt (Wortstämme) – wie trust.ts
  static bool _atWord(String s, String f, {bool whole = true}) {
    var i = s.indexOf(f);
    while (i > 0) {
      if (!_wordCh.hasMatch(s[i - 1]) && (!whole || i + f.length >= s.length || !_wordCh.hasMatch(s[i + f.length]))) return true;
      i = s.indexOf(f, i + 1);
    }
    return false;
  }

  static (String, String)? _lurePhrase(String s) {
    (String, String)? best;
    var rank = 99;
    for (final l in lureDb) {
      for (final (cat, f, w) in l.phrases) {
        final r = _lureRank.indexOf(cat);
        if (r < rank && !_lureOff.contains(f) && _atWord(s, f)) {
          best = (w, cat);
          rank = r;
        }
      }
    }
    return best;
  }

  static (String, String)? _lurePair(String s) {
    (String, String)? best;
    var rank = 99;
    for (final l in lureDb) {
      (String, String)? trig;
      for (final t in l.triggers) {
        if (!_lureOff.contains(t.$1) && _atWord(s, t.$1)) {
          trig = t;
          break;
        }
      }
      if (trig == null) continue;
      for (final (cat, f, w) in l.objects) {
        final r = _lureRank.indexOf(cat);
        // Lieferung nur als ganzes Wort („Paket“, nicht „Node.js-Pakete“ in Software-Mails)
        if (r < rank && !_lureOff.contains(f) && !trig.$1.contains(f) && _atWord(s, f, whole: cat == 'delivery')) {
          best = ('${trig.$2} … $w', cat);
          rank = r;
        }
      }
    }
    return best;
  }

  /// Eingebaute Warn-Formulierungen (tools/lure-db.json): erst der Betreff, dann der eigene Text ohne Zitate.
  /// Feste Formulierungen zählen allein, Auslöser + Gegenstand nur im selben Satz (gleich wie trust.ts).
  static LureHit? lureHitIn(String? subject, String? text) {
    if (subject != null && subject.isNotEmpty) {
      final s = ' ${foldWord(subject)}';
      final h = _lurePhrase(s) ?? _lurePair(s);
      if (h != null) return LureHit(h.$1, h.$2, 'subject');
    }
    if (text != null && text.isNotEmpty) {
      var own = ownText(text);
      if (own.length > 20000) own = own.substring(0, 20000);
      final h = _lurePhrase(' ${foldWord(own)}');
      if (h != null) return LureHit(h.$1, h.$2, 'body');
      (String, String)? best;
      for (final sentence in own.split(RegExp(r'[.!?;\n]+')).take(400)) {
        if (sentence.trim().length < 6) continue;
        final p = _lurePair(' ${foldWord(sentence)}');
        if (p != null && (best == null || _lureRank.indexOf(p.$2) < _lureRank.indexOf(best.$2))) best = p;
      }
      if (best != null) return LureHit(best.$1, best.$2, 'body');
    }
    return null;
  }

  /// Grobe Textfassung einer HTML-Mail (wie htmlToText in sanitize-text.ts)
  static String htmlText(String html) => html
      .replaceAll(RegExp(r'<(style|script|head)[^>]*>[\s\S]*?</\1>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|tr|h[1-6]|li|blockquote|table)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m[1]!)));

  /// Für Warnwörter: klein, ohne Akzente, ß → ss, Leerraum zusammengefasst (gleich in trust.ts)
  static String foldWord(String s) {
    var t = s.toLowerCase();
    const map = {'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss', 'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'å': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u', 'ç': 'c', 'ñ': 'n', 'ý': 'y',
      'č': 'c', 'ď': 'd', 'ě': 'e', 'ň': 'n', 'ř': 'r', 'š': 's', 'ť': 't', 'ů': 'u', 'ž': 'z', 'ą': 'a', 'ć': 'c', 'ę': 'e', 'ń': 'n', 'ś': 's',
      'ź': 'z', 'ż': 'z', 'ğ': 'g', 'ş': 's', 'й': 'и', 'ї': 'і'};
    final b = StringBuffer();
    for (final ch in t.split('')) {
      b.write(map[ch] ?? ch);
    }
    return b.toString().replaceAll(RegExp(r'[\u0300-\u036f]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Erstes Warnwort (Admin-Liste), mit dem ein Wort im Betreff beginnt – oder null
  static String? lureWordIn(String? subject, List<String>? words) {
    if (subject == null || words == null || words.isEmpty) return null;
    final s = ' ${foldWord(subject)}';
    final letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
    for (final w in words) {
      final f = foldWord(w);
      if (f.length < 3) continue;
      var i = s.indexOf(f);
      while (i > 0) {
        if (!letter.hasMatch(s[i - 1])) return w;
        i = s.indexOf(f, i + 1);
      }
    }
    return null;
  }

  /// Betreff setzt unter Druck (Sperre, Ablauf, Zahlung, Passwort, „dringend“)
  final bool lure;

  // Betreffe, die unter Druck setzen – in allen 13 App-Sprachen (gleiche Liste in web/lib/mail/trust.ts)
  static final _lureSubject = RegExp(r'suspend|expir|verify|verification|confirm your|confirm now|locked|unusual (sign|activity|login|log-in)|action required|urgent|payment (failed|declined|unsuccessful|issue|problem)|unpaid|overdue|final (notice|warning|reminder)|security alert|password|deactivat|restricted|will be (deleted|closed|disabled|removed|terminated)|gesperrt|sperrung|abgelaufen|l(ä|ae)uft ab|verifizier|best(ä|ae)tigen sie|bitte best(ä|ae)tig|ungew(ö|oe)hnlich|dringend|zahlung (fehlgeschlagen|abgelehnt|nicht)|unbezahlt|mahnung|letzte (warnung|erinnerung)|passwort|kennwort|deaktivier|eingeschr(ä|ae)nkt|handlungsbedarf|aktion erforderlich|(aktualisierung|zustimmung|best(ä|ae)tigung) erforderlich|sicherheitswarnung|wird gel(ö|oe)scht|suspendu|v(é|e)rifi|confirmez|bloqu(é|e)|inhabituel|paiement (a )?(é|e)chou|paiement refus|impay|mot de passe|d(é|e)sactiv|action requise|dernier avis|suspendid|suspensi(ó|o)n|caducad|vencid|expirad|verific|confirme (su|sua|seu|votre|vos)|bloquead|inusual|incomum|pago (fallido|rechazado)|pagamento (recusado|falhou|non riuscito|rifiutato|fallito)|contrase(ñ|n)a|senha|desactiv|desativ|acci(ó|o)n requerida|a(çã|ca)o necess(á|a)ria|(ú|u)ltimo aviso|urgente|sospes|scadut|conferma (il|la|i|le|ora|subito)|bloccat|insolit|disattiv|azione richiesta|ultimo avviso|geblokkeerd|opgeschort|verlopen|bevestig uw|bevestig je|ongebruikelijk|betaling mislukt|wachtwoord|gedeactiveerd|actie vereist|laatste herinnering|onbetaald|zawieszon|wygas|weryfik|potwierd(ź|z)|zablokow|nietypow|(^|[^a-z])pilne|p(ł|l)atno(ść|sc) (odrzucon|nieudan)|has(ł|l)o|dezaktyw|wymagane dzia(ł|l)anie|pozastaven|vypr(š|s)|ov(ě|e)(ř|r)|potvr(ď|d)te|zablokov|neobvykl|nal(é|e)hav|platba (selhala|zam(í|i)tnuta)|heslo|deaktiv|vy(ž|z)adov(á|a)na akce|udl(ø|o)b|bekr(æ|ae)ft|verificer|blokeret|us(æ|ae)dvanlig|(^|[^a-z])haster|betaling mislykkedes|adgangskode|handling p(å|a)kr(æ|ae)vet|avst(ä|a)ngd|sp(ä|a)rrad|l(ö|o)per ut|g(å|a)r ut|verifiera|bekr(ä|a)fta|blockerad|ovanlig|br(å|a)dskande|betalning misslyckades|l(ö|o)senord|(å|a)tg(ä|a)rd kr(ä|a)vs|ask(ı|i)ya|s(ü|u)resi dol|do(ğ|g)rula|onaylay|engellen|ola(ğ|g)and(ı|i)(ş|s)(ı|i)|(^|[^a-z])acil([^a-z]|$)|(ö|o)deme ba(ş|s)ar(ı|i)s(ı|i)z|(ş|s)ifre|devre d(ı|i)(ş|s)(ı|i)|i(ş|s)lem gerekli|призупин|заблоков|закінчу|підтверд|незвичн|терміново|пароль|деактив|оплат\S* не|reaktion erforderlich|registrierung aufrecht|daten (aktualisieren|best(ä|ae)tigen|verifizieren)|unternehmensdaten|innerhalb von \d+ (arbeits)?tag|update your (account|details|information)|keep your (account|registration)');

  /// Setzt der Betreff unter Druck (Konto gesperrt, Domain abgelaufen, Zahlung fehlgeschlagen …)?
  static bool lureSubject(String? subject) => subject != null && _lureSubject.hasMatch(subject.toLowerCase());

  /// Absender-Domain ahmt eine bekannte Marke nach – echte Domain der Marke
  final String? lookalike;

  /// Anzeigename gehört zu einem Kontakt, die Adresse aber nicht (CEO-Fraud) – Name des Kontakts
  final String? impostor;

  /// Bankverbindung (IBAN) weicht von früheren Mails dieses Absenders ab
  final IbanChange? ibanChanged;

  /// Anzeigename nennt eine Marke, die nicht zur Absender-Domain passt
  final String? nameMismatch;

  /// Anhänge, die Programme oder Webseiten sind (.exe, .html …)
  final List<String> riskyFiles;

  /// Bewertung des Angaro-Teams: 'green', 'yellow', 'red' oder null
  final String? flag;

  TrustInfo withFlag(String? f) => withExtras(flag: f);

  /// Ergebnisse, die erst die Ansicht kennt (Bewertung des Teams, Kontakte, frühere IBANs, Sperrliste)
  TrustInfo withExtras({Object? flag = _keep, Object? impostor = _keep, Object? ibanChanged = _keep, List<SuspiciousLink> blocked = const [], Object? lureWord = _keep, Object? reported = _keep, Object? brand = _keep, List<SuspiciousLink> qr = const [], bool spamFolder = false, Object? domainAge = _keep, Object? history = _keep, Object? lockedZip = _keep, Object? htmlForm = _keep, Object? page = _keep, Object? ai = _keep, SelfAuthResult? selfAuth}) {
    // Eigene Prüfung nur, wenn der Server nichts geliefert hat
    final own = selfAuth != null && selfAuth.any && spf == null && dkim == null && dmarc == null;
    return TrustInfo(
        spf: spf,
        dkim: own ? selfAuth.dkim : dkim,
        dmarc: own ? selfAuth.dmarc : dmarc,
        selfAuth: own || this.selfAuth,
        replyToOther: replyToOther,
        links: [
          ...(blocked.isEmpty ? links : [...blocked, ...links.where((l) => !blocked.any((b) => b.host == l.host))]),
          ...qr.where((q) => !links.any((l) => l.host == q.host) && !blocked.any((b) => b.host == q.host)),
        ].take(12).toList(),
        listId: listId,
        deliveredTo: deliveredTo,
        nameMismatch: nameMismatch,
        riskyFiles: riskyFiles,
        flag: identical(flag, _keep) ? this.flag : flag as String?,
        lookalike: lookalike,
        impostor: identical(impostor, _keep) ? this.impostor : impostor as String?,
        ibanChanged: identical(ibanChanged, _keep) ? this.ibanChanged : ibanChanged as IbanChange?,
        lure: lure,
        lureHit: lureHit,
        freemailOrg: freemailOrg,
        freemail: freemail,
        fakeReply: fakeReply,
        spam: spam || spamFolder,
        brandClaim: brandClaim,
        brandLink: brandLink,
        callback: callback,
        hasLinks: hasLinks,
        hidden: hidden,
        throwaway: throwaway,
        prize: prize,
        genericGreet: genericGreet,
        mailboxLure: mailboxLure,
        mailboxForeign: mailboxForeign,
        rcptBait: rcptBait,
        rcptLabel: rcptLabel,
        subjectBrand: subjectBrand,
        gavah: gavah,
        subjectAccent: subjectAccent,
        rcptBody: rcptBody,
        rcptAddrBody: rcptAddrBody,
        bodyMailbox: bodyMailbox,
        subjectIl: subjectIl,
        foreignLinks: foreignLinks,
        doubleExt: doubleExt,
        domainAge: identical(domainAge, _keep) ? this.domainAge : domainAge as ({String domain, int days})?,
        history: identical(history, _keep) ? this.history : history as ({int count, int? first})?,
        lockedZip: identical(lockedZip, _keep) ? this.lockedZip : lockedZip as String?,
        htmlForm: identical(htmlForm, _keep) ? this.htmlForm : htmlForm as String?,
        page: identical(page, _keep) ? this.page : page as ({String host, String asks, String? brand})?,
        lureWord: identical(lureWord, _keep) ? this.lureWord : lureWord as String?,
        reported: identical(reported, _keep) ? this.reported : reported as String?,
        brand: identical(brand, _keep) ? this.brand : brand as String?,
        arc: arc,
        ai: identical(ai, _keep) ? this.ai : ai as ({String verdict, String reason})?,
        custom: custom,
      );
  }

  static const _keep = Object();

  /// 'pass', 'fail', 'softfail', 'neutral', 'none', 'other' oder null (nicht geprüft)
  final String? spf;
  final String? dkim;
  final String? dmarc;
  final String? replyToOther;
  final List<SuspiciousLink> links;
  final String? listId;
  final String? deliveredTo;

  bool get _authOk => dmarc == 'pass' || (dkim == 'pass' && spf == 'pass');

  /// Ampel – gleiche Stufen wie im Webmailer (web/lib/mail/trust.ts → verdict):
  /// A harte Befunde und B kritische Kombinationen sind immer rot; Grün vom Angaro-Team dämpft nur
  /// schwache Hinweise (nie A/B, nie eine neue IBAN); Grün heißt „nichts Auffälliges gefunden“.
  TrustVerdict get verdict => verdictRule.verdict;

  // ---------------------------------------------------------------- Regeln aus dem Admin (Angaro Cloud → rules)

  static Set<String> _offRules = {};
  static Set<String> _lureOff = {};
  static Set<String> _brandOff = {};
  static List<MapEntry<String, List<String>>> _brandAdd = [];
  static Set<String> _redirectOff = {};
  static List<String> _redirectAdd = [];
  static List<CustomRule> _custom = [];
  static const _fixedRules = {'F1', 'F2', 'F3', 'F4'};

  static Iterable<MapEntry<String, List<String>>> _brandEntries() => [..._brands.entries.where((e) => !_brandOff.contains(e.key)), ..._brandAdd];

  /// Regeln aus /v1/safety/flags → rules übernehmen (abgeschaltete Regeln, Listen, eigene Regeln) – wie setSafetyOverlay in trust.ts
  /// Zuletzt übernommene Regeln (für die Auswertung in einem eigenen Isolate)
  static Map<String, Object?>? overlay;

  static void setOverlay(Map<String, Object?>? o) {
    overlay = o;
    List<String> strs(Object? v) => [for (final x in (v as List?) ?? const []) if (x is String) x];
    _offRules = strs(o?['off']).toSet();
    _lureOff = strs(o?['lureOff']).toSet();
    _brandOff = strs(o?['brandOff']).toSet();
    _brandAdd = [
      for (final b in ((o?['brands'] as List?) ?? const []).whereType<Map>())
        if (b['name'] is String && b['domains'] is List && (b['domains'] as List).isNotEmpty)
          MapEntry((b['name'] as String).toLowerCase(), [for (final d in b['domains'] as List) '$d'.toLowerCase()]),
    ];
    _redirectOff = strs(o?['redirectOff']).toSet();
    _redirectAdd = strs(o?['redirects']);
    _custom = [for (final r in ((o?['custom'] as List?) ?? const []).whereType<Map>()) CustomRule.fromJson(r.cast<String, Object?>())].whereType<CustomRule>().toList();
  }

  static List<CustomRule> get customRules => _custom;

  /// Eigene Regeln des Admins prüfen – Vergleich klein, ohne Akzente (gleich wie customHitsOf in trust.ts)
  static List<({String id, String name, String level})> customHitsOf(List<CustomRule> rules,
      {String? subject, String? fromName, String? from, List<String> hosts = const [], String? text}) {
    final f = _fold;
    final fields = <String, List<String>>{
      'subject': [f(subject ?? '')],
      'fromName': [f(fromName ?? '')],
      'fromDomain': [f(from != null && from.contains('@') ? from.split('@')[1] : '')],
      'linkHost': [for (final h in hosts) f(h)],
      'text': [() { final t = f(text ?? ''); return t.length > 50000 ? t.substring(0, 50000) : t; }()],
    };
    bool test(CustomCond c) {
      final v = f(c.value);
      if (v.isEmpty) return false;
      return (fields[c.field] ?? const []).any((x) => switch (c.op) { 'equals' => x == v, 'startsWith' => x.startsWith(v), 'endsWith' => x.endsWith(v), _ => x.contains(v) });
    }
    return [for (final r in rules) if (r.conds.every(test)) (id: r.id, name: r.name, level: r.level)];
  }

  /// Ampel mit der Regel, die entschieden hat (IDs wie in trust.ts und server/src/safety-rules.ts)
  ({TrustVerdict verdict, String rule}) get verdictRule {
    bool has(LinkWhy w) => links.any((l) => l.why == w);
    final hardLinks = has(LinkWhy.userinfo) || has(LinkWhy.blocked);
    // IP-Adresse oder Punycode (Umlaut-Domains!) allein ist nur auffällig
    final oddLinks = has(LinkWhy.ip) || has(LinkWhy.punycode);
    final fakeLinks = has(LinkWhy.lookalike);
    final redirects = has(LinkWhy.redirect);
    final qr = has(LinkWhy.qr);
    final mismatchLinks = has(LinkWhy.mismatch);
    final files = has(LinkWhy.file);
    final brokenAuth = dmarc == 'fail' || (spf == 'fail' && dkim != 'pass');
    // Mailinglisten und Weiterleitungen brechen Signaturen – dann gelb statt rot
    final relayed = listId != null || arc == 'pass';
    final hit = lureHit;
    final pressure = lure || lureWord != null || hit?.where == 'subject';
    final brandish = nameMismatch != null || impostor != null || brandClaim != null;
    final loginLure = hit != null && (hit.cat == 'credential' || hit.cat == 'account');
    final moneyLure = hit != null && const ['bec', 'giftcard', 'crypto', 'payment'].contains(hit.cat);
    final advance = hit?.cat == 'advance';
    final young = domainAge != null && domainAge!.days < 30;
    final replyFree = replyToOther != null && _freemail.contains(replyToOther) && freemail == null && listId == null;
    final aiV = ai?.verdict;
    // GAVAH: Organisation genannt, Domain gehört nicht nachweislich dazu + heikle Aufforderung + weiterer Hinweis (wie trust.ts)
    final gv = gavah;
    final gvForeign = gv != null && !gv.listed;
    final gvSensitive = pressure || mailboxLure != null || ibanChanged != null || (hit != null && const ['credential', 'account', 'payment', 'bec'].contains(hit.cat));
    final gvMore = (gv?.inDomain ?? false) || !_authOk || foreignLinks || young || replyToOther != null || throwaway != null || freemail != null || mismatchLinks || redirects || genericGreet != null;
    // Allgemeine Anrede + Köder (Postfach/Konto/Zugangsdaten oder Druck im Betreff)
    final greetLure = genericGreet != null && (loginLure || pressure);
    final gvUnsigned = gv != null && gv.listed && !_authOk && (spf != null || dkim != null || dmarc != null) && !brokenAuth;
    final customDanger = custom.where((c) => c.level == 'danger').firstOrNull;
    final customWarn = custom.where((c) => c.level == 'warn').firstOrNull;
    final rules = <(String, bool, TrustVerdict)>[
      // Bewertung des Angaro-Teams
      ('F1', flag == 'red', TrustVerdict.danger),
      ('F2', flag == 'green' && (ibanChanged != null || hardLinks || fakeLinks), TrustVerdict.warn),
      ('F3', flag == 'green', TrustVerdict.ok),
      // A – harte Befunde
      ('A1', hidden == 'bidi', TrustVerdict.danger),
      ('A2', doubleExt != null, TrustVerdict.danger),
      ('A3', htmlForm != null, TrustVerdict.danger),
      ('A4', lockedZip != null, TrustVerdict.danger),
      ('A5', page != null, TrustVerdict.danger),
      ('A6', hardLinks, TrustVerdict.danger),
      ('A7', brokenAuth && !relayed, TrustVerdict.danger),
      ('A8', lookalike != null, TrustVerdict.danger),
      ('A9', fakeLinks, TrustVerdict.danger),
      // B – kritische Kombinationen
      ('B1', brandish && pressure, TrustVerdict.danger),
      ('B2', callback != null, TrustVerdict.danger),
      ('B3', young && (links.isNotEmpty || hasLinks || hit != null || brandish || replyToOther != null || freemailOrg != null || spam), TrustVerdict.danger),
      ('B4', (hidden != null || subjectIl != null || subjectAccent != null) && (hit != null || brandish || throwaway != null), TrustVerdict.danger),
      ('B5', brandClaim != null && (spam || hit != null || fakeReply || !_authOk || brandLink != null || links.isNotEmpty), TrustVerdict.danger),
      ('B6', advance && (fakeReply || spam || replyToOther != null || !_authOk || freemailOrg != null), TrustVerdict.danger),
      ('B7', impostor != null && (!_authOk || replyToOther != null || ibanChanged != null), TrustVerdict.danger),
      ('B8', ibanChanged != null && (nameMismatch != null || replyToOther != null || !_authOk), TrustVerdict.danger),
      ('B9', oddLinks && (brandish || pressure || !_authOk || qr || redirects), TrustVerdict.danger),
      ('B10', hit != null && brandish && (loginLure || moneyLure), TrustVerdict.danger),
      ('B11', loginLure && !_authOk && (mismatchLinks || redirects || qr), TrustVerdict.danger),
      ('B12', moneyLure && hit.cat != 'payment' && !_authOk && replyToOther != null, TrustVerdict.danger),
      ('B13', freemailOrg != null && (redirects || qr || mismatchLinks || hit != null || pressure || files), TrustVerdict.danger),
      ('B14', files && (!_authOk || brandish || pressure || hit != null), TrustVerdict.danger),
      ('B15', nameMismatch != null && (redirects || qr || !_authOk), TrustVerdict.danger),
      // Wegwerf-Absender plus Köder, Markenanspruch oder verschleierter Link (Phishing-Korpus 2026)
      ('B16', throwaway != null && throwaway != 'host' && (hit != null || pressure || brandish || redirects || qr || files), TrustVerdict.danger),
      // Absender auf einem Hosting-Dienst: rot nur mit Markenanspruch oder Tarnlink
      ('B17', throwaway == 'host' && (brandish || redirects || qr || files), TrustVerdict.danger),
      // Gewinn-/Casino-Köder von Wegwerf-, Gratis- oder ungeprüftem Absender (phishing_pot 2026)
      ('B18', prize != null && (throwaway != null || freemail != null || !_authOk || young || fakeReply || replyToOther != null || (foreignLinks && listId == null)), TrustVerdict.danger),
      // Absender auf einem Hosting-Dienst (…firebaseapp.com) + Gewinn-, Wallet- oder Punkte-Köder
      ('B19', throwaway == 'host' && prize != null, TrustVerdict.danger),
      // Antworten gehen an eine Gratis-Adresse, obwohl der Absender keine ist + Köder
      ('B20', replyFree && (hit != null || prize != null || fakeReply || pressure), TrustVerdict.danger),
      // Postfach-/Passwort-Köder von einer fremden Domain – echte Hinweise kommen vom eigenen Mailanbieter
      ('B21', mailboxLure != null && (!mailboxLure!.startsWith('~') ? mailboxForeign || rcptBait : rcptBait && mailboxForeign), TrustVerdict.danger),
      // Betreff nennt die Adresse des Empfängers + Druck oder Köder
      ('B22', (rcptBait || rcptLabel) && (pressure || hit != null || prize != null || mailboxLure != null), TrustVerdict.danger),
      // Fremde Marke im Betreff + Köder + weiterer Hinweis
      // Empfänger-Domain gleich am Textanfang + Köder (gehackte Firmenkonten)
      ('B24', rcptBody && (pressure || hit != null || bodyMailbox || mailboxLure != null || subjectBrand != null || prize != null), TrustVerdict.danger),
      ('B25', rcptAddrBody && (bodyMailbox || mailboxLure != null || subjectBrand != null || prize != null || rcptBait || rcptLabel), TrustVerdict.danger),
      ('B23', subjectBrand != null && (pressure || hit != null || prize != null || mailboxLure != null) && (!_authOk || foreignLinks || replyToOther != null || throwaway != null || freemail != null || young || mismatchLinks), TrustVerdict.danger),
      // Allgemeine Anrede + Köder + nicht echt signiert + weiterer Hinweis (wie trust.ts)
      ('B26', greetLure && !_authOk && !relayed && (foreignLinks || mismatchLinks || redirects || replyToOther != null || throwaway != null || freemail != null || young || brandish || subjectBrand != null || gvForeign), TrustVerdict.danger),
      // GAVAH: gibt sich als Organisation aus dem Verzeichnis aus, Domain gehört nicht dazu + heikle Aufforderung + weiterer Hinweis
      ('G1', gvForeign && gvSensitive && gvMore, TrustVerdict.danger),
      // Eigene Regeln des Admins
      ('X:${customDanger?.id ?? ''}', customDanger != null, TrustVerdict.danger),
      // KI-Prüfung (nur wenn eingeschaltet): darf nur verschärfen
      // Ohne Links, QR-Codes und riskante Anhänge (Chef-Betrug, Vorschuss, Gutscheinkarten …): KI höchstens gelb (wie trust.ts)
      ('K1', aiV == 'phishing' && (links.isNotEmpty || hasLinks || riskyFiles.isNotEmpty || lockedZip != null || htmlForm != null || page != null), TrustVerdict.danger),
      ('F4', flag == 'yellow', TrustVerdict.warn),
      // C – auffällig
      ('C1', brokenAuth, TrustVerdict.warn),
      ('C2', oddLinks, TrustVerdict.warn),
      // GAVAH: Anzeigename oder Fußzeile nennt eine Organisation aus dem Verzeichnis, die Domain gehört nicht dazu
      ('G2', gvForeign && (gv.via == 'name' || gv.via == 'footer'), TrustVerdict.warn),
      // GAVAH: Domain gehört zur Organisation, die Mail ist aber nicht gültig signiert
      ('G3', gvUnsigned, TrustVerdict.warn),
      ('C3', brandish, TrustVerdict.warn),
      ('C4', ibanChanged != null, TrustVerdict.warn),
      ('C5', redirects, TrustVerdict.warn),
      ('C6', qr, TrustVerdict.warn),
      ('C7', files, TrustVerdict.warn),
      ('C8', riskyFiles.isNotEmpty, TrustVerdict.warn),
      // Fremde Antwortadresse allein ist bei echt signierten Mails üblich – nur ohne Signatur gelb
      ('C9', replyToOther != null && !_authOk, TrustVerdict.warn),
      ('C10', reported != null, TrustVerdict.warn),
      ('C11', freemailOrg != null, TrustVerdict.warn),
      ('C12', advance, TrustVerdict.warn),
      ('C13', spam, TrustVerdict.warn),
      ('C14', young, TrustVerdict.warn),
      ('C15', hidden != null || subjectIl != null || subjectAccent != null, TrustVerdict.warn),
      ('C16', fakeReply && (hit != null || brokenAuth), TrustVerdict.warn),
      // Warnwort: gelb – auch echt signiert; nur bestätigte Marke (BIMI) ohne anderen Befund dämpft es
      ('C17', lureWord != null && !(_authOk && brand != null), TrustVerdict.warn),
      // Eingebaute Formulierung: ohne echte Signatur gelb, sonst nur ein Hinweis in den Details
      ('C18', hit != null && !_authOk, TrustVerdict.warn),
      // Erste Mail von dieser Adresse + Köder im Betreff: Betrüger signieren eigene Domains korrekt
      ('C19', hit != null && hit.where == 'subject' && history?.count == 0 && brand == null && const ['document', 'credential', 'account', 'payment', 'delivery'].contains(hit.cat), TrustVerdict.warn),
      ('C20', !_authOk && mismatchLinks, TrustVerdict.warn),
      ('C21', throwaway != null && !(throwaway == 'host' && dkim == 'pass'), TrustVerdict.warn),
      // Gewinn-/Casino-Köder im Betreff: gelb, außer bekannter Absender oder bestätigte Marke
      ('C24', prize != null && brand == null && !((history?.count ?? 0) > 0), TrustVerdict.warn),
      ('C26', replyFree, TrustVerdict.warn),
      ('C27', mailboxLure != null, TrustVerdict.warn),
      ('C28', rcptBait, TrustVerdict.warn),
      ('C29', subjectBrand != null && (pressure || hit != null || prize != null || mailboxLure != null), TrustVerdict.warn),
      // Druck im Betreff + alle Links führen zu fremden Seiten (keine Mailingliste)
      // nur, wenn die Links woandershin führen oder die Mail nicht echt signiert ist („details from angaro.io“ in einer echten Mail ist harmlos)
      ('C31', rcptBody && hasLinks && (foreignLinks || !_authOk), TrustVerdict.warn),
      // Erstkontakt + Köder im Text + nur fremde Links (gehackte, echt signierte Firmenkonten)
      ('C32', history?.count == 0 && hit != null && foreignLinks && listId == null, TrustVerdict.warn),
      // Allgemeine Anrede + Köder + fremde Links, fremde Identität oder ohne Signatur (keine Mailingliste)
      ('C33', greetLure && listId == null && (foreignLinks || !_authOk || brandish || subjectBrand != null || gvForeign), TrustVerdict.warn),
      ('C30', (lure || hit?.where == 'subject') && foreignLinks && listId == null, TrustVerdict.warn),
      ('K2', aiV == 'suspicious' || aiV == 'phishing', TrustVerdict.warn),
      ('X:${customWarn?.id ?? ''}', customWarn != null, TrustVerdict.warn),
    ];
    for (final (id, cond, v) in rules) {
      if (cond && (_fixedRules.contains(id) || !_offRules.contains(id))) return (verdict: v, rule: id);
    }
    return _authOk ? (verdict: TrustVerdict.ok, rule: 'O1') : (verdict: TrustVerdict.unknown, rule: 'O2');
  }

  // ---------------------------------------------------------------- KI-Prüfung (Safety Check mit Peyk)

  /// Lohnt sich die KI? Nur bei unsicheren Mails – bekannte Kontakte, Team-Bewertung und schon Rotes nie (wie trust.ts)
  bool needsAiCheck({required bool known}) {
    final v = verdict;
    if (v == TrustVerdict.danger || flag == 'green' || flag == 'red' || known) return false;
    if ((history?.count ?? 0) > 3 && _authOk && lureHit == null && lureWord == null && links.isEmpty) return false;
    if (listId != null && lureHit == null && lureWord == null && links.isEmpty) return false;
    return history?.count == 0 || lureHit != null || lureWord != null || links.isNotEmpty || nameMismatch != null || brandClaim != null || freemailOrg != null ||
        hidden != null || !_authOk || replyToOther != null || impostor != null || ibanChanged != null || v == TrustVerdict.warn;
  }

  /// GAVAH-Zeile im Safety Check: 'ok', 'unsigned', 'foreign' oder null – wie gavahRow in trust.ts
  String? get gavahRow {
    final g = gavah;
    if (g == null) return null;
    if (g.listed) return _authOk ? 'ok' : (spf != null || dkim != null || dmarc != null) ? 'unsigned' : null;
    return g.via == 'name' || g.via == 'footer' || verdictRule.rule == 'G1' ? 'foreign' : null;
  }

  /// Zeigt die GAVAH-Zeile dieselbe Organisation wie „Name passt nicht zur Adresse“? Dann nur die GAVAH-Zeile.
  bool get gavahCoversName => gavahRow == 'foreign' && gavah != null && gavahSame(gavah!.id, nameMismatch);

  /// Kurze Befunde der Regeln für die KI (deutsch, ohne Mailinhalt) – wie aiFindings in trust.ts
  List<String> get aiFindings {
    final out = <String>[];
    if (!_authOk) out.add(dmarc == 'fail' || spf == 'fail' ? 'Absenderprüfung fehlgeschlagen' : 'keine gültige Signatur');
    if (history?.count == 0) out.add('erste Mail von dieser Adresse');
    if (nameMismatch != null) out.add('Name nennt $nameMismatch, Domain passt nicht');
    if (hidden == 'il') {
      out.add('Name tarnt Buchstaben (I statt l)');
    } else if (hidden != null) {
      out.add('versteckte/gemischte Zeichen');
    }
    if (brandClaim != null) out.add('behauptet, $brandClaim zu sein');
    if (gavah != null) out.add(gavah!.listed ? 'Domain gehört laut Verzeichnis zu ${gavah!.org}' : 'nennt ${gavah!.org}, Domain gehört nicht dazu');
    if (freemailOrg != null) out.add('Gratis-Adresse ${freemailOrg!.free} gibt sich als ${freemailOrg!.org} aus');
    if (replyToOther != null) out.add('Antworten gehen an $replyToOther');
    if (impostor != null) out.add('Name eines Kontakts ($impostor) von fremder Adresse');
    if (ibanChanged != null) out.add('neue Bankverbindung');
    if (lureWord != null) {
      out.add('Warnwort im Betreff: $lureWord');
    } else if (lureHit != null) {
      out.add('Formulierung (${lureHit!.cat}) im ${lureHit!.where == 'subject' ? 'Betreff' : 'Text'}: ${lureHit!.word}');
    }
    for (final l in links.take(5)) {
      out.add('Link ${l.why.name}: ${l.host}${l.via != null ? ' (über ${l.via})' : ''}');
    }
    if (domainAge != null && domainAge!.days < 90) out.add('Domain ${domainAge!.days} Tage alt');
    if (spam) out.add('Spam-Kennzeichen');
    return out.take(12).toList();
  }

  /// SHA-256 (hex) von [aiMailKey] – Schlüssel für den gemeinsamen Zwischenspeicher der KI-Prüfung
  static String aiMailHash(String from, String subject, List<String> hosts, String text) =>
      SHA256Digest().process(Uint8List.fromList(utf8.encode(aiMailKey(from, subject, hosts, text)))).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Gleiche Massenmail → gleicher Wert (Domain, Betreff ohne Zahlen, Linkziele, Textanfang) – wie aiMailKey in trust.ts
  static String aiMailKey(String from, String subject, List<String> hosts, String text) {
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\d+'), '#').replaceAll(RegExp(r'\s+'), ' ').trim();
    final t = norm(text);
    final h = hosts.toSet().toList()..sort();
    return [from.contains('@') ? from.split('@')[1].toLowerCase() : '', norm(subject), h.join(','), t.length > 400 ? t.substring(0, 400) : t].join('|');
  }

  /// Annehmender Server aus einer Received-Zeile; interne Namen zählen nicht
  static String? _byHost(String received) {
    final h = RegExp(r'\bby\s+\[?([a-z0-9.-]+\.[a-z]{2,})', caseSensitive: false).firstMatch(received)?[1]?.toLowerCase();
    return h != null && !RegExp(r'(^|\.)(localhost|localdomain|local|internal|lan)$').hasMatch(h) ? h : null;
  }

  /// Gleicher Betreiber: gleiche Hauptdomain oder gleicher Name davor (hostinger.com ↔ hostinger.io)
  static bool _sameOrg(String a, String b) {
    final x = baseDomain(a), y = baseDomain(b);
    return x == y || x.split('.').first == y.split('.').first || (_orgFamily[x] != null && _orgFamily[x] == _orgFamily[y]);
  }

  /// Große Anbieter reichen Mails intern über mehrere eigene Domains weiter (Outlook.com: outlook.com → office365.com)
  static const _orgFamily = {
    'outlook.com': 'microsoft', 'office365.com': 'microsoft', 'microsoft.com': 'microsoft', 'hotmail.com': 'microsoft', 'live.com': 'microsoft', 'msn.com': 'microsoft',
    'google.com': 'google', 'gmail.com': 'google', 'googlemail.com': 'google',
    'yahoo.com': 'yahoo', 'yahoodns.net': 'yahoo', 'aol.com': 'yahoo',
  };

  /// Prüfergebnisse nur vom eigenen Mailserver (gleich in trust.ts → trustedAuthHeaders):
  /// Authentication-Results kann auch der Absender hineinschreiben. Gewertet wird die oberste Zeile vor
  /// der ersten fremden Received-Zeile, deren Kennung (authserv-id) zum annehmenden Server passt.
  static ({String? ar, String? spf}) trustedAuthHeaders(List<(String, String)> lines) {
    final recv = <(int, String)>[];
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].$1.toLowerCase() != 'received') continue;
      final b = _byHost(lines[i].$2);
      if (b != null) recv.add((i, b));
    }
    String? first(String k) {
      for (final l in lines) {
        if (l.$1.toLowerCase() == k) return l.$2;
      }
      return null;
    }

    if (recv.isEmpty) return (ar: first('authentication-results'), spf: first('received-spf'));
    final top = recv.first.$2;
    final foreign = recv.firstWhere((r) => !_sameOrg(r.$2, top), orElse: () => (lines.length, '')).$1;
    final own = [for (final r in recv) if (r.$1 < foreign) r.$2];
    String? ar;
    String? arc;
    String? spf;
    String? idOf(String v) => RegExp(r'^\s*([^;\s]+)\s*;').firstMatch(v)?[1]?.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    for (var i = 0; i < foreign; i++) {
      final k = lines[i].$1.toLowerCase();
      final v = lines[i].$2;
      if (k == 'authentication-results' && ar == null) {
        final id = idOf(v);
        if (id == null || id.contains('=') || own.any((o) => _sameOrg(id, o))) ar = v;
      } else if (k == 'arc-authentication-results' && arc == null) {
        // Manche Server (Hostinger) schreiben das Ergebnis nur als ARC-Kopfzeile: „i=1; mx.host; dkim=pass …“.
        // Gilt nur mit Kennung des eigenen Servers – die Stellung allein reicht hier nicht.
        final rest = v.replaceFirst(RegExp(r'^\s*i\s*=\s*\d+\s*;', caseSensitive: false), '');
        final id = idOf(rest);
        if (id != null && !id.contains('=') && own.any((o) => _sameOrg(id, o))) arc = rest;
      } else if (k == 'received-spf' && spf == null) {
        spf = v;
      }
    }
    return (ar: ar ?? arc, spf: spf);
  }

  // Häufig nachgeahmte Marken – gleiche Liste wie im Webmailer (web/lib/mail/trust.ts)
  static const _brands = <String, List<String>>{
    'hetzner': ['hetzner'], 'paypal': ['paypal'], 'amazon': ['amazon'], 'apple': ['apple', 'icloud'], 'icloud': ['apple', 'icloud'],
    'microsoft': ['microsoft', 'outlook', 'live', 'office'], 'outlook': ['microsoft', 'outlook', 'live'], 'office365': ['microsoft', 'office'],
    'google': ['google', 'gmail', 'youtube'], 'gmail': ['google', 'gmail'], 'netflix': ['netflix'], 'spotify': ['spotify'],
    'dhl': ['dhl'], 'dpd': ['dpd'], 'ups': ['ups'], 'fedex': ['fedex'], 'gls': ['gls'],
    'österreichische post': ['post'], 'deutsche post': ['deutschepost', 'post', 'dhl'],
    'sparkasse': ['sparkasse', 's-'], 'raiffeisen': ['raiffeisen', 'rbinternational', 'rcb'], 'bank austria': ['bankaustria', 'unicredit'],
    'erste bank': ['erstebank', 'sparkasse', 'erste', 's-servicecenter'], 'volksbank': ['volksbank'], 'bawag': ['bawag', 'easybank'],
    'hypo': ['hypo'], 'oberbank': ['oberbank'], 'bank99': ['bank99'],
    // Banken in Europa (Liste mit Name und Domain) – wie trust.ts
    'aachener bank': ['aachener-bank'], 'akbank': ['akbank'], 'akf bank': ['akf.de'], 'allgauer volksbank': ['allgaeuer-volksbank'],
    'aps bank': ['apsbank'], 'bulgarian-american credit bank': ['bacb.bg'], 'allianz bank bulgaria': ['allianz'], 'bank 1 saar': ['bank1saar'],
    'bank of scotland': ['bankofscotland'], 'banca comerciala romana': ['bcr.ro'], 'bulgarian development bank': ['bdbank'],
    'bernhauser bank': ['bernhauser-bank'], 'bank fur kirche und caritas': ['bkc-paderborn'], 'bnf bank': ['bnf.bank'],
    'bordesholmer sparkasse': ['bospa'], 'bank of valletta': ['bov.com'], 'bremische volksbank': ['bremischevb'], 'central cooperative bank': ['ccbank'],
    'ceska sporitelna': ['csas.cz'], 'd commerce bank': ['dbank.bg'], 'dettinger bank': ['dettinger-bank'],
    'deutsche oppenheim family office': ['deutsche-oppenheim'], 'dsk bank': ['dskbank'], 'evangelische bank': ['eb.de'],
    'erzgebirgssparkasse': ['erzgebirgssparkasse'], 'fcm bank': ['fcmbank'], 'first investment bank': ['fibank'], 'fimbank': ['fimbank'],
    'bankhaus max flessa': ['flessabank'], 'frankenberger bank': ['frankenberger-bank'], 'frankfurter volksbank': ['frankfurter-volksbank'],
    'furst fugger privatbank': ['fuggerbank'], 'garanti bbva': ['garantibbva'], 'gefa bank': ['gefa.de'],
    'genossenschaftsbank weil im schonbuch': ['genoba-weil'], 'gladbacher bank': ['gladbacher-bank'], 'hagnauer volksbank': ['hagnauer-volksbank'],
    'hannoversche volksbank': ['hannoversche-volksbank'], 'harzer volksbank': ['harzer-volksbank'], 'hsbc': ['hsbc'],
    'international asset bank': ['iabank'], 'investbank': ['ibank.bg'], 'iig bank malta': ['iigbank-malta'], 'izola bank': ['izolabank'],
    'lidion bank': ['lidionbank'], 'lombard bank malta': ['lombardmalta'], 'medirect bank malta': ['medirect'], 'multitude bank': ['multitudebank'],
    'municipal bank bulgaria': ['municipalbank'], 'nexent bank malta': ['nexentbank'], 'nova ljubljanska banka': ['nlb'],
    'novum bank': ['novumbankgroup'], 'otp banka srbija': ['otpbanka'], 'procredit bank bulgaria': ['procreditbank'],
    'bankhaus rautenschlein': ['rautenschleinbank'], 'slovenska sporitelna': ['slsp.sk'], 'tbi bank': ['tbibank'], 'texim bank': ['teximbank'],
    'the access bank malta': ['theaccessbank'], 'united bulgarian bank': ['ubb.bg'], 'unicredit bulbank': ['unicredit'],
    'unicredit bank serbia': ['unicredit'], 'unicredit banka slovenija': ['unicredit'], 'vseobecna uverova banka': ['vub.sk'],
    'n26': ['n26'], 'revolut': ['revolut'], 'commerzbank': ['commerzbank'], 'deutsche bank': ['deutsche-bank', 'db'], 'postbank': ['postbank'],
    'visa': ['visa'], 'mastercard': ['mastercard'], 'american express': ['americanexpress', 'amex', 'aexp'], 'klarna': ['klarna'],
    'ebay': ['ebay'], 'zalando': ['zalando'], 'booking': ['booking'], 'airbnb': ['airbnb'], 'temu': ['temu'], 'shein': ['shein'],
    'facebook': ['facebook', 'facebookmail', 'meta', 'instagram', 'whatsapp'], 'instagram': ['facebook', 'facebookmail', 'meta', 'instagram', 'whatsapp'], 'whatsapp': ['facebook', 'facebookmail', 'meta', 'instagram', 'whatsapp'],
    'linkedin': ['linkedin'], 'dropbox': ['dropbox'], 'docusign': ['docusign'], 'adobe': ['adobe'], 'wetransfer': ['wetransfer'],
    'telekom': ['telekom', 't-online', 'magenta'], 'magenta': ['magenta', 't-mobile', 'telekom'], 'vodafone': ['vodafone'], 'a1': ['a1'],
    'ionos': ['ionos', '1und1', '1and1'], 'strato': ['strato'], 'hostinger': ['hostinger'], 'world4you': ['world4you'],
    'coinbase': ['coinbase'], 'binance': ['binance'], 'steam': ['steampowered', 'steam'], 'finanzonline': ['bmf.gv', 'finanzonline'],
    'finanzamt': ['bmf.gv', 'finanzamt', 'elster'], 'elster': ['elster'], 'polizei': ['polizei'], 'ögk': ['gesundheitskasse', 'oegk'],
    'stripe': ['stripe'], 'angaro': ['angaro'],
    // KI-Dienste (beliebt für „Zahlung fehlgeschlagen“-Phishing)
    // Belege kommen echt über Stripe (Anzeigename = Firma)
    'openai': ['openai', 'chatgpt', 'stripe'], 'chatgpt': ['openai', 'chatgpt', 'stripe'], 'anthropic': ['anthropic', 'claude', 'stripe'], 'claude': ['anthropic', 'claude', 'stripe'],
    // Kammern, Register und Behörden (beliebte Vorwände: „Daten aktualisieren“, „Registrierung aufrechterhalten“)
    'wko': ['wko'], 'wirtschaftskammer': ['wko'], 'firmenbuch': ['justiz.gv', 'wko'], 'ihk': ['ihk'], 'handelsregister': ['handelsregister', 'justiz'],
    'unternehmensserviceportal': ['usp.gv'], 'oesterreich.gv.at': ['oesterreich.gv', 'gv.at'], 'sozialversicherung': ['sozialversicherung', 'svs', 'gesundheitskasse'],
    'bundesministerium': ['gv.at', 'bund.de'], 'zollamt': ['bmf.gv', 'zoll.de'], 'deutsche rentenversicherung': ['deutsche-rentenversicherung', 'drv'],
  };

  static String _fold(String s) {
    const from = 'àáâãäåèéêëìíîïòóôõöùúûüýÿñç';
    const to = 'aaaaaaeeeeiiiiooooouuuuyync';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(ch == 'ß' ? 'ss' : (i >= 0 ? to[i] : ch));
    }
    return b.toString();
  }

  /// Nennt der Anzeigename eine Marke, die nicht zur Absender-Domain passt? Liefert die Marke.
  static String? nameMismatchOf(String? fromName, String? from) {
    final name = _fold(fromName ?? '').replaceAll(RegExp('["\'«»„“”]'), ' ').trim();
    final domain = _fold(from != null && from.contains('@') ? from.split('@')[1] : '');
    if (name.isEmpty || domain.isEmpty) return null;
    final shown = RegExp(r'([a-z0-9._%+-]+@([a-z0-9.-]+\.[a-z]{2,}))').firstMatch(name);
    if (shown != null && baseDomain(shown[2]!) != baseDomain(domain)) return shown[1];
    final plain = domain.replaceAll(RegExp(r'[^a-z0-9.]'), '');
    // Passt eine der genannten Marken zur Domain, ist alles gut (wie trust.ts)
    String? miss;
    for (final e in _brandEntries()) {
      // Wie im Webmailer: Marke vor dem Vergleich ebenfalls ohne Akzente (ögk → ogk)
      final brand = _fold(e.key);
      if (!RegExp('(^|[^a-z0-9])${RegExp.escape(brand)}(\$|[^a-z0-9])').hasMatch(name)) continue;
      if (e.value.any((p) => domain.contains(p) || plain.contains(p.replaceAll(RegExp(r'[^a-z0-9.]'), '')))) return null;
      miss ??= e.key.replaceAllMapped(RegExp(r'(^|\s)\S'), (m) => m[0]!.toUpperCase());
    }
    return miss;
  }

  static const _redirectors = [
    'ampproject.org', 'doubleclick.net', 'tr.ee', 'bit.ly', 'tinyurl.com', 't.co', 'goo.gl', 'is.gd', 'cutt.ly',
    'rebrand.ly', 'ow.ly', 'buff.ly', 'rb.gy', 'shorturl.at', 'linktr.ee', 'tiny.cc', 'v.gd', 'qrco.de', 'shorturl.com', 'urlz.fr',
    'share.google', 'g.co', '1drv.ms', 'we.tl', 't.ly', 's.id', 'cutt.us', 'shorturl.asia',
    'translate.goog', 'firebaseapp.com', 'web.app', 'pages.dev', 'glitch.me', 'weebly.com', 'wixsite.com', 'blogspot.com', 'sites.google.com', 'forms.gle', 'ipfs.io', 'search.app',
    // kostenlose Speicher-/Hosting-Dienste, über die Phishing-Seiten ausgeliefert werden (Phishing-Korpus 2026)
    'storage.googleapis.com', 'firebasestorage.googleapis.com', 'firebasestorage.app', 'blob.core.windows.net', 'r2.dev', 'workers.dev',
    'dweb.link', '000webhostapp.com', 'surge.sh', 'square.site', 'godaddysites.com',
  ];

  /// Kurzlink-/Weiterleitungsdienst? (Ziel beim Antippen auflösen)
  static bool isRedirectorHost(String host) => _isRedirector(host.toLowerCase());

  // Google-eigene App-Kurzlinks (photos.app.goo.gl, maps.app.goo.gl) führen nur zu Google selbst
  static bool _isRedirector(String host) => !RegExp(r'(^|\.)app\.goo\.gl$').hasMatch(host) && [..._redirectors.where((r) => !_redirectOff.contains(r)), ..._redirectAdd].any((r) => host == r || host.endsWith('.$r'));
  /// Weiterleitung über google.com selbst (google.com/share.google?q=…, /url?q=…, /amp/s/…) – wie trust.ts
  static final _googleRedirect = RegExp(r'^\s*https?://(?:www\.)?google\.[a-z.]{2,6}/(?:share\.google|url\?|amp/|search\?[^#]*\bbtnI=)', caseSensitive: false);
  static final _nested = RegExp(r'[?&](?:adurl|url|u|redirect|redirect_uri|target|dest|destination|goto|link|q)=(?:https?%3a|https?:|%2f%2f|//)', caseSensitive: false);

  /// Links über Weiterleitungen/Kurzlinks (eigentliches Ziel verschleiert)
  static final _riskyDownload = RegExp(
      r'\.(exe|scr|pif|bat|cmd|vbs|vbe|js|jse|wsf|wsh|ps1|msi|msp|jar|hta|cpl|lnk|reg|iso|img|vhd|vhdx|apk|app|dmg|pkg|zip|rar|7z|cab|ace|gz|tgz|xz|docm|xlsm|pptm)$',
      caseSensitive: false);

  /// Link lädt direkt ein Programm oder Archiv herunter? Dateiname – wie trust.ts
  static String? downloadName(String href) {
    final m = RegExp(r'^\s*https?://[^/?#]+(/[^?#]*)', caseSensitive: false).firstMatch(href);
    if (m == null) return null;
    var path = m[1]!;
    try {
      path = Uri.decodeComponent(path);
    } catch (_) {/* ungültige Kodierung: wie geschrieben */}
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    final name = parts.isEmpty ? '' : parts.last;
    return _riskyDownload.hasMatch(name) ? (name.length > 80 ? name.substring(0, 80) : name) : null;
  }

  static const _cloudFiles = [
    'dropbox.com', 'dropboxusercontent.com', 'drive.google.com', 'drive.usercontent.google.com', 'onedrive.live.com', 'wetransfer.com',
    'mediafire.com', 'sendspace.com', 'gofile.io', 'transfer.sh', 'filetransfer.io', 'swisstransfer.com', 'smash.gg', 'box.com', 'pcloud.link', 'mega.nz',
  ];
  static bool isCloudFilesHost(String host) => _cloudFiles.any((r) => host == r || host.endsWith('.$r'));

  /// Links, deren Ziel automatisch geprüft wird (Kurzlinks, Dateiablagen) – höchstens 3 je Mail, wie trust.ts
  static List<String> checkableLinks(String? html) {
    if (html == null || html.isEmpty) return const [];
    final out = <String>[];
    for (final m in RegExp(r'''<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1''', caseSensitive: false).allMatches(html)) {
      final href = _decode(m[2]!).trim();
      final host = linkHost(href);
      if (host == null || out.contains(href) || !(_isRedirector(host) || isCloudFilesHost(host))) continue;
      out.add(href);
      if (out.length >= 3) break;
    }
    return out;
  }

  /// Ergebnis der Prüfung über angaro.io → Befunde (Download hinter dem Link, gefährliches Ziel)
  static List<SuspiciousLink> resolvedLinks(List<({String href, String target, bool resolved, String? file})> results,
      {bool Function(String host)? blocked}) {
    final out = <SuspiciousLink>[];
    for (final r in results) {
      final via = linkHost(r.href) ?? r.href;
      final host = linkHost(r.target) ?? r.target;
      if (r.file != null) {
        out.add(SuspiciousLink(r.file!, host, LinkWhy.file, via: via));
        continue;
      }
      if (!r.resolved) continue;
      final why = linkRisk(r.target, null, blocked: blocked);
      if (why != null && why != LinkWhy.mismatch) out.add(SuspiciousLink('', host, why, via: via));
    }
    return out;
  }

  static List<SuspiciousLink> fileLinks(String? html) {
    if (html == null || html.isEmpty) return const [];
    final out = <SuspiciousLink>[];
    for (final m in RegExp(r'''<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1''', caseSensitive: false).allMatches(html)) {
      final href = _decode(m[2]!);
      final name = downloadName(href);
      if (name == null || out.any((l) => l.text == name)) continue;
      final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
      if (hm == null) continue;
      final auth = hm[1]!;
      final host = auth.substring(auth.lastIndexOf('@') + 1).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
      out.add(SuspiciousLink(name, host, LinkWhy.file));
      if (out.length >= 5) break;
    }
    return out;
  }

  static List<SuspiciousLink> redirectLinks(String? html, String? from) {
    if (html == null || html.isEmpty) return const [];
    final own = baseDomain(from != null && from.contains('@') ? from.split('@')[1] : '');
    final out = <SuspiciousLink>[];
    final seen = <String>{};
    final re = RegExp(r'''<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1[^>]*>([\s\S]*?)</a>''', caseSensitive: false);
    for (final m in re.allMatches(html)) {
      final href = _decode(m[2]!);
      final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
      if (hm == null) continue;
      final auth = hm[1]!;
      final at = auth.lastIndexOf('@');
      final host = (at >= 0 ? auth.substring(at + 1) : auth).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
      if (own.isNotEmpty && baseDomain(host) == own) continue;
      final head = host + (href.length > 120 ? href.substring(0, 120) : href);
      if (!_isRedirector(host) &&
          !_googleRedirect.hasMatch(href) &&
          !(_nested.hasMatch(href) && RegExp(r'doubleclick|ampproject|redirect|click\.|clk\.|track', caseSensitive: false).hasMatch(head))) {
        continue;
      }
      if (!seen.add(host)) continue;
      final text = _decode(m[3]!.replaceAll(RegExp(r'<[^>]+>'), '')).replaceAll(RegExp(r'\s+'), ' ').trim();
      // Google-Übersetzung als Tarnkappe: das eigentliche Ziel steht im Hostnamen
      final real = translateGoogTarget(host);
      out.add(SuspiciousLink(text.length > 120 ? text.substring(0, 120) : text, real ?? host, LinkWhy.redirect, via: real == null ? null : 'translate.goog'));
      if (out.length >= 5) break;
    }
    return out;
  }

  static final _risky = RegExp(
      r'\.(exe|scr|com|pif|bat|cmd|vbs|vbe|js|jse|wsf|wsh|ps1|msi|msp|jar|hta|cpl|lnk|reg|iso|img|vhd|html?|xhtml|shtml|svg|app|dmg|pkg|apk|docm|xlsm|pptm)$',
      caseSensitive: false);

  /// Programme, Skripte, Webseiten und Verknüpfungen als Anhang
  /// Tracking-Link-Schutz: Parameter, mit denen Klicks verfolgt werden (wie trust.ts)
  static const _trackParams = {'fbclid', 'gclid', 'gclsrc', 'dclid', 'gbraid', 'wbraid', 'msclkid', 'yclid', 'twclid', 'ttclid', 'li_fat_id', 'igshid', 'igsh',
    'mc_cid', 'mc_eid', '_hsenc', '_hsmi', '__hssc', '__hstc', '__hsfp', 'hsctatracking', 'mkt_tok', 'trk', 'trkcampaign', 'sc_cid', 'ncid', 'ml_subscriber',
    'ml_subscriber_hash', 'oly_anon_id', 'oly_enc_id', 'rb_clickid', 's_cid', 'vero_conv', 'vero_id', 'wickedid', 'ss_campaign_id', 'ss_source', 'ck_subscriber_id',
    '_kx', 'epik', 'pk_campaign', 'pk_kwd', 'pk_source', 'pk_medium', 'mtm_campaign', 'mtm_source', 'mtm_medium', 'mtm_cid', 'spm', 'scm', 'ref_src', 'cmpid', 'elqtrackid', 'elqtrack', 'elq', 'bsft_eid', 'bsft_clkid', 'mbid', 'cmp'};

  /// Link ohne Tracking-Parameter; offene Weiterleitungen von Google/Facebook werden aufgelöst (wie trust.ts)
  static String cleanTrackingLink(String href) {
    var u = Uri.tryParse(href);
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) return href;
    var changed = false;
    for (var i = 0; i < 2; i++) {
      final h = u!.host.toLowerCase();
      final key = RegExp(r'^(?:www\.)?google\.[a-z.]+$').hasMatch(h)
          ? 'q'
          : RegExp(r'^l\.(?:facebook|instagram|messenger)\.com$|^lm\.facebook\.com$').hasMatch(h)
              ? 'u'
              : null;
      if (key == null || !(u.path == '/url' || u.path == '/l.php' || u.path == '/')) break;
      final t = u.queryParameters[key];
      final next = t != null && RegExp(r'^https?://', caseSensitive: false).hasMatch(t) ? Uri.tryParse(t) : null;
      if (next == null) break;
      u = next;
      changed = true;
    }
    final params = u!.queryParametersAll;
    final keep = <String, List<String>>{};
    params.forEach((k, v) {
      final low = k.toLowerCase();
      if (low.startsWith('utm_') || low.startsWith('_ga') || _trackParams.contains(low)) {
        changed = true;
      } else {
        keep[k] = v;
      }
    });
    if (!changed) return href;
    final out = (keep.isEmpty ? u.replace(query: '') : u.replace(queryParameters: keep)).toString();
    return keep.isEmpty ? out.replaceFirst(RegExp(r'\?(?=#|$)'), '') : out;
  }

  /// Links mit Tracking-Kennungen in der Mail (werden beim Öffnen entschärft) – für die Schutz-Statistik
  static int trackingLinkCount(String? html) {
    if (html == null || html.isEmpty) return 0;
    var n = 0;
    for (final m in RegExp(r'''<a\b[^>]*\bhref\s*=\s*["']?(https?://[^"'\s>]+)''', caseSensitive: false).allMatches(html)) {
      final href = m.group(1)!.replaceAll('&amp;', '&');
      if (cleanTrackingLink(href) != href) n++;
    }
    return n;
  }

  /// ZIP mit Passwortschutz? (Bit 0 der Kennung im ersten Dateikopf) – wie trust.ts
  static bool zipEncrypted(List<int> b) {
    for (var i = 0; i + 10 < b.length && i < 4000000; i++) {
      if (b[i] != 0x50 || b[i + 1] != 0x4b) continue;
      if (b[i + 2] == 0x03 && b[i + 3] == 0x04) return (b[i + 6] & 1) == 1;
      if (b[i + 2] == 0x01 && b[i + 3] == 0x02) return (b[i + 8] & 1) == 1;
    }
    return false;
  }

  /// Steht ein Passwort im Text? („Passwort: 1234“) – wie trust.ts
  static bool passwordInText(String? text) => RegExp(
          r'(?:passwort|kennwort|password|passcode|pw|mot de passe|contrase(?:ñ|n)a|senha|wachtwoord|has(?:ł|l)o|(?:ş|s)ifre|пароль|heslo|l(?:ö|o)senord|adgangskode|codice)\s*(?:lautet|is|est|ist|:|：|=|-)\s*\S{3,}',
          caseSensitive: false)
      .hasMatch(_unquoted(text ?? ''));

  /// HTML-Anhang: Anmeldeformular, Formular an fremde Seite oder Weiterleitung per Skript/Meta – wie trust.ts
  static bool htmlAttachmentRisk(String html) {
    final h = html.length > 2000000 ? html.substring(0, 2000000) : html;
    bool m(String re) => RegExp(re, caseSensitive: false).hasMatch(h);
    return m(r'''<input[^>]+type\s*=\s*["']?password''') ||
        m(r'''<form[^>]+action\s*=\s*["']?https?:''') ||
        m(r'(?:window|document|top|self)\.location(?:\.href)?\s*=|location\.(?:replace|assign)\s*\(') ||
        m(r'''<meta[^>]+http-equiv=["']?refresh[^>]+url=\s*["']?https?:''') ||
        m(r'\batob\s*\([\s\S]{0,200}document\.write|document\.write\s*\(\s*(?:unescape|atob|decodeURIComponent)\s*\(');
  }

  /// „Rechnung.pdf.exe“ – die echte Endung versteckt sich hinter einer harmlosen (wie trust.ts)
  static final _doubleExt = RegExp(r'\.(pdf|docx?|xlsx?|pptx?|jpe?g|png|gif|txt|rtf|csv|zip|rar|mp3|mp4|mov|html?)\s*\.(exe|scr|com|pif|bat|cmd|vbs|vbe|js|jse|wsf|wsh|ps1|msi|jar|hta|cpl|lnk|iso|img|vhd)$', caseSensitive: false);
  static String? doubleExtOf(Iterable<String?> names) {
    for (final n in names) {
      if (n != null && _doubleExt.hasMatch(n.trim())) return n;
    }
    return null;
  }

  /// Versteckte Zeichen in Betreff, Name, Dateinamen und Text (wie trust.ts)
  static String? hiddenCharsOf(String? subject, String? fromName, Iterable<String?> names, String? text) {
    final head = [subject ?? '', fromName ?? '', for (final n in names) n ?? ''];
    if (head.any((s) => RegExp('[\u202D\u202E]').hasMatch(s))) return 'bidi';
    final zw = RegExp('[a-zà-ÿ][\u200B\u200C\u200D\u2060\uFEFF\u00AD]+[a-zà-ÿ]', caseSensitive: false);
    if (head.any(zw.hasMatch)) return 'zw';
    final body = _unquoted(text ?? '');
    if (RegExp('[a-zà-ÿ][\u200B\u200C\u200D\u2060\uFEFF]+[a-zà-ÿ]', caseSensitive: false).allMatches(body).length >= 3) return 'zw';
    // doppelte weiche Trennzeichen mitten im Wort – normale Silbentrennung setzt nur eines
    if (RegExp('[a-zà-ÿ]\u00AD{2,}[a-zà-ÿ]', caseSensitive: false).allMatches(body).length >= 3) return 'zw';
    if ((fromName ?? '').split(RegExp(r'\s+')).any((w) => RegExp('[a-z]', caseSensitive: false).hasMatch(w) && RegExp('[\u0370-\u03FF\u0400-\u04FF]').hasMatch(w))) return 'mixed';
    if (ilFix(fromName) != null) return 'il';
    return null;
  }

  /// Tarnt der Anzeigename „l“ als großes „I“ (WorId) oder „I“ als kleines „l“ (lnternet)? In vielen Schriften
  /// sehen beide gleich aus. Liefert den Namen so, wie er aussehen soll – sonst null. Gleiche Regeln wie trust.ts.
  static String? ilFix(String? name) {
    if (name == null || name.isEmpty) return null;
    var out = name;
    // großes I mitten im kleingeschriebenen Wort (nicht McIntosh/MacIntyre)
    out = out.replaceAllMapped(RegExp(r'(?<!M|Ma)([a-z])I(?=[a-z0-9])'), (m) => '${m[1]}l');
    // kleines l am Wortanfang vor einem Mitlaut, der so nicht auf l folgen kann (lnternet, lBM)
    out = out.replaceAllMapped(RegExp('(^|[\\s("\'„“])l(?=[bcdfghjkmnpqrstvwxzBCDFGHJKLMNPQRSTVWXZ])'), (m) => '${m[1]}I');
    return out == name ? null : out;
  }

  /// Echte Adresse hinter einem Übersetzungs-Proxy (1234-shop-com.translate.goog → 1234.shop.com)
  static String? translateGoogTarget(String host) {
    if (!host.endsWith('.translate.goog')) return null;
    final label = host.substring(0, host.length - '.translate.goog'.length);
    if (label.isEmpty || label.contains('.')) return null;
    return label.replaceAll('--', '\u0000').replaceAll('-', '.').replaceAll('\u0000', '-');
  }

  static const _callbackBrands = <(String, List<String>)>[
    ('norton', ['norton.com', 'nortonlifelock.com', 'gen.com']), ('mcafee', ['mcafee.com']), ('geek squad', ['bestbuy.com', 'geeksquad.com']),
    ('best buy', ['bestbuy.com']), ('avast', ['avast.com']), ('kaspersky', ['kaspersky.com']), ('quickbooks', ['intuit.com']), ('intuit', ['intuit.com']),
    ('windows defender', ['microsoft.com']), ('microsoft', ['microsoft.com']), ('paypal', ['paypal.com', 'paypal.de', 'paypal.at']),
    ('amazon', ['amazon.com', 'amazon.de', 'amazon.at']), ('apple', ['apple.com']), ('ebay', ['ebay.com', 'ebay.de', 'ebay.at']),
    ('coinbase', ['coinbase.com']), ('binance', ['binance.com']), ('docusign', ['docusign.com', 'docusign.net']), ('netflix', ['netflix.com']),
  ];
  static final _cbPhone = RegExp(r'(?:\+|00)\d{1,3}[\s./-]?\(?\d{1,4}\)?(?:[\s./-]?\d{2,4}){2,4}|\b1?[\s.-]?\(?8\d\d\)?[\s.-]?\d{3}[\s.-]?\d{4}\b|\(\d{3}\)\s?\d{3}[\s.-]\d{4}');
  static final _cbAmount = RegExp(r'(?:[$€£]\s?\d{2,4}(?:[.,]\d{2})?|\b\d{2,4}(?:[.,]\d{2})?\s?(?:€|eur|euro|usd|us\$|\$|dollars?|£|gbp|chf)\b)', caseSensitive: false);
  static final _cbCall = RegExp(r'\b(?:call|calling|anrufen|rufen sie|ruf uns|ruf an|telefonisch|kontaktieren sie uns unter|contact us at|helpline|hotline|support line|toll[- ]free|appelez|llame|chiami|bel ons|zadzwo|zavolejte|ring oss|ring til|arayın|зателефонуйте)', caseSensitive: false);
  static final _cbRenew = RegExp(r'\b(?:renew|renewal|auto[- ]?renew|subscription|charged|debited|deducted|refund|cancel|order (?:id|number|#)|invoice|verl(?:ä|ae)nger|abonnement|\babo\b|abgebucht|belastet|r(?:ü|ue)ckerstattung|k(?:ü|ue)ndig|stornier|bestellnummer|renouvel|abonnement|rinnov|abbonamento|renovaci|suscripci|renova|assinatura|verlengd|odnowi|subskrypc|obnoven|förnyad|fornyet|yenilen|продовж)', caseSensitive: false);

  /// Rückruf-Betrug ohne Link – nur mit fremder Marke oder von einer Gratis-Adresse (wie trust.ts)
  static ({String phone, String? brand})? callbackOf(String? from, String? text) {
    final body = _unquoted(text ?? '').replaceAll(RegExp(r'\s+'), ' ');
    if (body.isEmpty) return null;
    final phone = _cbPhone.firstMatch(body)?.group(0);
    if (phone == null || phone.replaceAll(RegExp(r'\D'), '').length < 9 || !_cbAmount.hasMatch(body) || !_cbCall.hasMatch(body) || !_cbRenew.hasMatch(body)) return null;
    final host = (from != null && from.contains('@') ? from.split('@')[1] : '').trim().toLowerCase();
    final low = _fold(body);
    String? brand;
    for (final (b, own) in _callbackBrands) {
      if (RegExp('(^|[^a-z])$b([^a-z]|\$)').hasMatch(low) && !own.any((d) => host == d || host.endsWith('.$d'))) {
        brand = b;
        break;
      }
    }
    if (brand == null && !_freemail.contains(host)) return null;
    return (phone: phone.trim(), brand: brand?.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' '));
  }

  static List<String> riskyFilesOf(Iterable<String?> names) =>
      names.whereType<String>().where((n) => _risky.hasMatch(n.trim())).take(10).toList();

  static const _results = {'pass', 'fail', 'softfail', 'neutral', 'none'};
  static String? _norm(String? v) => v == null ? null : (_results.contains(v) ? v : 'other');

  /// Grobe Hauptdomain (shop.example.co.at → example.co.at)
  static String baseDomain(String host) {
    final h = host.toLowerCase().replaceAll(RegExp(r'\.$'), '');
    final parts = h.split('.');
    final keep = RegExp(r'\.(co|or|gv|ac|com|net|org|gov|edu|ne)\.[a-z]{2}$').hasMatch(h) ? 3 : 2;
    return parts.sublist(parts.length > keep ? parts.length - keep : 0).join('.');
  }

  static String _decode(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m[1]!)));

  static List<SuspiciousLink> suspiciousLinks(String? html) {
    if (html == null || html.isEmpty) return const [];
    final out = <SuspiciousLink>[];
    final seen = <String>{};
    final re = RegExp(r'''<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1[^>]*>([\s\S]*?)</a>''', caseSensitive: false);
    final domainText = RegExp(r'^(?:https?://)?(?:www\.)?([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?:[/:?#]\S*)?$', caseSensitive: false);
    for (final m in re.allMatches(html)) {
      final href = _decode(m[2]!);
      final text = _decode(m[3]!.replaceAll(RegExp(r'<[^>]+>'), '')).replaceAll(RegExp(r'\s+'), ' ').trim();
      final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
      if (hm == null) continue;
      final auth = hm[1]!;
      final at = auth.lastIndexOf('@');
      final host = (at >= 0 ? auth.substring(at + 1) : auth).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
      LinkWhy? why;
      if (at >= 0) {
        why = LinkWhy.userinfo;
      } else if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host) || host.startsWith('[')) {
        why = LinkWhy.ip;
      } else if (host.split('.').any((l) => l.startsWith('xn--'))) {
        why = LinkWhy.punycode;
      } else {
        final t = domainText.firstMatch(text);
        if (t != null && RegExp(r'\.[a-z]{2,}$', caseSensitive: false).hasMatch(t[1]!) && baseDomain(t[1]!) != baseDomain(host)) {
          why = LinkWhy.mismatch;
        }
      }
      if (why == null) continue;
      final key = '${why.name}|$host|$text';
      if (!seen.add(key)) continue;
      out.add(SuspiciousLink(text.length > 120 ? text.substring(0, 120) : text, host, why));
      if (out.length >= 10) break;
    }
    return out;
  }

  /// Ersteinschätzung für die Mail-Liste – nur Absender, Anzeigename, Betreff und die Kopfzeilen der
  /// Absender-Prüfung (ohne Inhalt, Links und Anhänge). Die volle Prüfung läuft beim Öffnen.
  static TrustInfo quick({
    required String? from,
    String? fromName,
    String? subject,
    String? authResults,
    String? receivedSpf,
    String? replyTo,
    String? inReplyTo,
    List<String> references = const [],
  }) {
    final h = <String, String?>{
      'authentication-results': authResults,
      'received-spf': receivedSpf,
      'in-reply-to': inReplyTo,
      'references': references.join(' '),
    };
    return analyze(
      header: (n) => h[n],
      html: null,
      from: from,
      replyTo: [if (replyTo != null && replyTo.contains('@')) replyTo.toLowerCase()],
      fromName: fromName,
      subject: subject,
      text: '',
    );
  }

  static TrustInfo analyze({
    required String? Function(String name) header,
    required String? html,
    required String? from,
    required List<String> replyTo,
    String? fromName,
    String? subject,
    List<String?> attachments = const [],
    List<String> extraRisky = const [],
    /// Alle Kopfzeilen in Original-Reihenfolge – dann zählen nur Prüfergebnisse des eigenen Servers
    List<(String, String)>? headerLines,
    /// Reiner Text der Mail (sonst aus dem HTML) – für Warn-Formulierungen im Text
    String? text,
  }) {
    final own = headerLines == null ? null : trustedAuthHeaders(headerLines);
    final h = ((own != null ? own.ar : header('authentication-results')) ?? '').toLowerCase();
    String? pick(String k) => _norm(RegExp('\\b$k\\s*=\\s*([a-z]+)').firstMatch(h)?[1]);
    var spf = pick('spf');
    final received = own != null ? own.spf : header('received-spf');
    if (spf == null && received != null) spf = _norm(RegExp(r'^\s*([a-z]+)', caseSensitive: false).firstMatch(received)?[1]?.toLowerCase());
    final dkims = RegExp(r'\bdkim\s*=\s*([a-z]+)').allMatches(h).map((m) => _norm(m[1])).toList();
    final dkim = dkims.contains('pass') ? 'pass' : (dkims.isEmpty ? null : dkims.first);
    final fromDomain = from != null && from.contains('@') ? from.split('@')[1].toLowerCase() : '';
    String? other;
    for (final r in replyTo) {
      final d = r.contains('@') ? r.split('@')[1].toLowerCase() : '';
      if (d.isNotEmpty && fromDomain.isNotEmpty && baseDomain(d) != baseDomain(fromDomain)) {
        other = d;
        break;
      }
    }
    String? angle(String? v) {
      if (v == null) return null;
      final m = RegExp(r'<([^>]+)>').firstMatch(v);
      return (m?[1] ?? v).trim();
    }
    final list = angle(header('list-id'));
    final delivered = angle(header('delivered-to') ?? header('x-original-to'))?.toLowerCase();
    final plain = (text != null && text.isNotEmpty) ? text : (html != null ? htmlText(html) : null);
    final claim = brandClaimOf(from, subject, html, plain);
    final rcpt = delivered ?? RegExp(r'[^\s<>"]+@[^\s<>",]+').firstMatch(header('to') ?? '')?.group(0)?.toLowerCase();
    final rdom = rcpt != null && rcpt.contains('@') ? rcpt.split('@')[1] : '';
    final officialFrom = _official.values.any((l) => _isOfficial(fromDomain, l));
    final rForeign = rdom.isNotEmpty && fromDomain.isNotEmpty && baseDomain(rdom) != baseDomain(fromDomain);
    final mLure = officialFrom || (rdom.isNotEmpty && !rForeign) ? null : mailboxLureOf(subject);
    final head0 = (plain ?? '').replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final head = head0.length > 500 ? head0.substring(0, 500) : head0;
    final head300 = head.length > 300 ? head.substring(0, 300) : head;
    final rBody = !officialFrom && rForeign && list == null && rcpt != null && !_freemail.contains(rdom) &&
        RegExp('(?:^|[^a-z0-9.@-])${RegExp.escape(rdom)}(?![a-z0-9-])').hasMatch(head);
    final rAddrBody = !officialFrom && rForeign && list == null && rcpt != null && head300.contains(rcpt);
    final bMailbox = (rBody || rAddrBody) && mailboxLureOf(head300) != null;
    // GAVAH: gehört die Absender-Domain nachweislich zur genannten Organisation, sind Namens-/Markenwarnungen für sie hinfällig
    final gv = gavahOf(fromName, subject, from, claim?.brand);
    final listed = gv != null && gv.listed;
    var nm = nameMismatchOf(fromName, from);
    var sb = subjectBrandOf(subject, fromName, from);
    var bc = claim?.brand;
    var bl = claim?.link;
    if (listed) {
      if (gavahSame(gv.id, nm)) nm = null;
      if (gavahSame(gv.id, bc)) {
        bc = null;
        bl = null;
      }
      if (gavahSame(gv.id, sb)) sb = null;
    }
    return TrustInfo(
      spf: spf,
      dkim: dkim,
      dmarc: pick('dmarc'),
      arc: pick('arc'),
      replyToOther: other,
      links: _dedupe([...suspiciousLinks(html), ...lookalikeLinks(html), ...redirectLinks(html, from), ...fileLinks(html)]).take(12).toList(),
      nameMismatch: nm,
      lure: lureSubject(subject) || subjectAccentOf(subject) != null,
      lureHit: lureHitIn(subject, plain),
      freemailOrg: freemailOrgOf(from, subject, plain, delivered),
      brandClaim: bc,
      brandLink: bl,
      freemail: _freemail.contains(fromDomain) ? fromDomain : null,
      fakeReply: RegExp(r'^\s*(?:re|aw|antw|sv|vs|odp|ynt|rv|r)\s*:', caseSensitive: false).hasMatch(subject ?? '') && (header('in-reply-to') ?? '').trim().isEmpty && (header('references') ?? '').trim().isEmpty,
      spam: RegExp(r'^\s*(yes|true)\b', caseSensitive: false).hasMatch(header('x-spam') ?? '') || RegExp(r'^\s*yes\b', caseSensitive: false).hasMatch(header('x-spam-flag') ?? '') || RegExp(r'^\s*yes\b', caseSensitive: false).hasMatch(header('x-spam-status') ?? ''),
      lookalike: lookalikeOf(fromDomain),
      riskyFiles: [...riskyFilesOf(attachments), ...extraRisky].take(10).toList(),
      doubleExt: doubleExtOf(attachments),
      hasLinks: RegExp(r'''<a\b[^>]*\bhref\s*=\s*["']?https?:''', caseSensitive: false).hasMatch(html ?? '') || RegExp(r'https?://\S', caseSensitive: false).hasMatch(text ?? ''),
      hidden: (() {
        final h = hiddenCharsOf(subject, fromName, attachments, plain);
        return h == 'il' && ilOwnName(fromName, fromDomain) ? null : h;
      })(),
      throwaway: throwawayOf(from, dkim == 'pass'),
      prize: prizeOf(subject),
      genericGreet: genericGreetOf(plain),
      mailboxLure: mLure,
      rcptBody: rBody,
      rcptAddrBody: rAddrBody,
      bodyMailbox: bMailbox,
      mailboxForeign: mLure != null && rForeign,
      rcptBait: !officialFrom && rcptBaitOf(subject, rcpt, fromDomain),
      rcptLabel: !officialFrom && rcptLabelOf(subject, rcpt, fromDomain),
      subjectBrand: sb,
      gavah: gv,
      subjectIl: subjectIlOf(subject),
      subjectAccent: subjectAccentOf(subject),
      foreignLinks: foreignLinksOf(html, from),
      custom: _custom.isEmpty ? const [] : customHitsOf(_custom, subject: subject, fromName: fromName, from: from, hosts: [for (final t in linkTargets(html)) t.host], text: plain),
      callback: callbackOf(from, plain),
      listId: list == null ? null : (list.length > 200 ? list.substring(0, 200) : list),
      deliveredTo: delivered,
    );
  }

  /// Pro Host nur der schwerste Grund (nachgeahmt vor Umleitung)
  static List<SuspiciousLink> _dedupe(List<SuspiciousLink> links) {
    final out = <SuspiciousLink>[];
    for (final l in links) {
      final dup = out.any((o) => o.host == l.host && o.why != LinkWhy.mismatch && l.why != LinkWhy.mismatch);
      if (!dup) out.add(l);
    }
    return out;
  }

  // ------------------------------------------------------------ Nachgeahmte Domains (Lookalikes)
  // Gleiche Listen wie im Webmailer (web/lib/mail/trust.ts)

  static const _official = <String, List<String>>{
    'paypal': ['paypal.com', 'paypal.de', 'paypal.at', 'paypal.me', 'paypal-communication.com', 'paypalobjects.com'],
    'amazon': ['amazon.com', 'amazon.de', 'amazon.at', 'amazon.co.uk', 'amazon.fr', 'amazon.it', 'amazon.es', 'amazon.nl', 'amazon.pl', 'amazon.se', 'amazonses.com', 'amazonaws.com', 'amazon.jobs'],
    'apple': ['apple.com', 'icloud.com', 'me.com', 'mac.com', 'apple.news', 'appleid.com', 'apple.co'],
    'icloud': ['icloud.com', 'apple.com'],
    'microsoft': ['microsoft.com', 'outlook.com', 'live.com', 'office.com', 'office365.com', 'microsoftonline.com', 'hotmail.com', 'sharepoint.com', 'onmicrosoft.com', 'azure.com', 'bing.com', 'skype.com', 'xbox.com'],
    'outlook': ['outlook.com', 'microsoft.com', 'live.com', 'hotmail.com', 'office.com'],
    'google': ['google.com', 'google.de', 'google.at', 'gmail.com', 'googlemail.com', 'youtube.com', 'goo.gl', 'gstatic.com', 'googleusercontent.com', 'withgoogle.com', 'g.co', 'forms.gle'],
    'gmail': ['gmail.com', 'google.com', 'googlemail.com'],
    'netflix': ['netflix.com', 'netflix.net'],
    'spotify': ['spotify.com'],
    'hetzner': ['hetzner.com', 'hetzner.de', 'hetzner.cloud', 'your-server.de', 'hetzner.company'],
    'dhl': ['dhl.com', 'dhl.de', 'dhl.at', 'deutschepost.de'],
    'fedex': ['fedex.com'],
    'sparkasse': ['sparkasse.at', 'sparkasse.de', 's-it.at'],
    'raiffeisen': ['raiffeisen.at', 'raiffeisen.ch', 'rbinternational.com', 'raiffeisen.de'],
    'volksbank': ['volksbank.at', 'volksbank.de'],
    'bawag': ['bawag.at', 'bawagpsk.com', 'easybank.at'],
    'revolut': ['revolut.com', 'revolut.me'],
    'commerzbank': ['commerzbank.de', 'commerzbank.com'],
    'postbank': ['postbank.de'],
    'mastercard': ['mastercard.com', 'mastercard.de', 'mastercard.at'],
    'klarna': ['klarna.com', 'klarna.de', 'klarna.at'],
    'ebay': ['ebay.com', 'ebay.de', 'ebay.at', 'ebay.co.uk', 'ebay-kleinanzeigen.de'],
    'zalando': ['zalando.at', 'zalando.de', 'zalando.com', 'zalando-lounge.at', 'zalando-lounge.de'],
    'booking': ['booking.com'],
    'airbnb': ['airbnb.com', 'airbnb.at', 'airbnb.de', 'airbnbmail.com'],
    // Meta-Familie: Instagram, Facebook und WhatsApp senden auch über die Domains der anderen (Titel „Facebook“ in Instagram-Mails)
    'facebook': ['facebook.com', 'facebookmail.com', 'fb.com', 'meta.com', 'instagram.com', 'whatsapp.com', 'whatsapp.net', 'threads.net', 'messenger.com'],
    'instagram': ['facebook.com', 'facebookmail.com', 'fb.com', 'meta.com', 'instagram.com', 'whatsapp.com', 'whatsapp.net', 'threads.net', 'messenger.com'],
    'whatsapp': ['facebook.com', 'facebookmail.com', 'fb.com', 'meta.com', 'instagram.com', 'whatsapp.com', 'whatsapp.net', 'threads.net', 'messenger.com'],
    'linkedin': ['linkedin.com', 'licdn.com'],
    'dropbox': ['dropbox.com', 'dropboxmail.com'],
    'docusign': ['docusign.com', 'docusign.net'],
    'adobe': ['adobe.com', 'adobesign.com', 'adobe.io'],
    'wetransfer': ['wetransfer.com', 'we.tl'],
    'telekom': ['telekom.de', 'telekom.com', 't-online.de', 'magenta.at'],
    'vodafone': ['vodafone.com', 'vodafone.de'],
    'ionos': ['ionos.com', 'ionos.de', 'ionos.at', '1und1.de'],
    'strato': ['strato.de', 'strato.com'],
    'hostinger': ['hostinger.com', 'hostinger.de', 'hostinger.at'],
    'coinbase': ['coinbase.com'],
    'binance': ['binance.com'],
    'angaro': ['angaro.io'],
    'stripe': ['stripe.com', 'stripe.network'],
    'openai': ['openai.com', 'chatgpt.com', 'stripe.com'],
    'anthropic': ['anthropic.com', 'claude.ai', 'claude.com', 'stripe.com'],
  };
  static const _distinct = {
    'paypal', 'amazon', 'microsoft', 'netflix', 'spotify', 'hetzner', 'raiffeisen', 'commerzbank', 'postbank', 'mastercard', 'klarna', 'zalando',
    'airbnb', 'facebook', 'instagram', 'whatsapp', 'linkedin', 'dropbox', 'docusign', 'wetransfer', 'vodafone', 'hostinger', 'coinbase', 'google',
  };
  static const _lure = {
    'support', 'secure', 'security', 'sicherheit', 'verify', 'verification', 'verifizierung', 'login', 'signin', 'account', 'accounts', 'konto',
    'service', 'services', 'kundenservice', 'update', 'billing', 'payment', 'payments', 'zahlung', 'rechnung', 'invoice', 'help', 'hilfe', 'center', 'team',
    'alert', 'alerts', 'notice', 'auth', 'id', 'wallet', 'refund', 'kunden', 'customer', 'confirm', 'bestaetigung', 'unlock', 'recovery', 'mail', 'online-banking', 'banking',
  };

  static String _skeleton(String s) => _fold(s)
      .replaceAll('rn', 'm')
      .replaceAll('vv', 'w')
      .replaceAll('0', 'o')
      .replaceAll(RegExp(r'[1i|!]'), 'l')
      .replaceAll('3', 'e')
      .replaceAll('4', 'a')
      .replaceAll('5', 's')
      .replaceAll('7', 't')
      .replaceAll('8', 'b')
      .replaceAll(RegExp(r'[^a-z]'), '');

  static int _editDistance(String a, String b) {
    if ((a.length - b.length).abs() > 1) return 2;
    final prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      var diag = prev[0];
      prev[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final tmp = prev[j];
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var best = prev[j] + 1;
        if (prev[j - 1] + 1 < best) best = prev[j - 1] + 1;
        if (diag + cost < best) best = diag + cost;
        prev[j] = best;
        diag = tmp;
      }
    }
    return prev[b.length];
  }

  // Markennamen, die auch als gewöhnliches Wort in Hostnamen vorkommen
  static const _sublabelOk = {'apple', 'post', 'office', 'live', 'booking', 'mastercard'};

  /// „LinkedIn“ von linkedin.com: das große I gehört zum echten Namen – keine Tarnung (wie trust.ts)
  static bool ilOwnName(String? name, String fromDomain) {
    final label = baseDomain(fromDomain).split('.').first;
    return label.length >= 4 && _fold(name ?? '').replaceAll(RegExp('[^a-z0-9]'), '').contains(label);
  }

  static const _throwawayZones = ['web.id', 'biz.id', 'my.id', 'eu.com', 'us.com', 'uk.com', 'com.de', 'jp.net', 'biz.ua', 'sa.com', 'za.com', 'ru.com', 'gb.net', 'br.com', 'cn.com'];
  static const _hostSenders = ['firebaseapp.com', 'web.app', 'appspot.com', 'herokuapp.com', 'azurewebsites.net', 'netlify.app', 'vercel.app', 'pages.dev', 'workers.dev', 'glitch.me', 'onrender.com', 'github.io', 'blogspot.com', 'wixsite.com', 'weebly.com', '000webhostapp.com', 'r2.dev'];
  static final _rarePairs = 'bq bx cx dx fq fx gq gx hq hx jj jq jx kq kx lx mq mx pq px qb qc qd qe qf qg qh qi qj qk ql qm qn qo qp qq qr qs qt qw qx qy qz sx tq tx vq vw vx wj wq wv wx xb xd xg xj xm xn xq xr xs xw xz yq zq zx'.split(' ').toSet();
  static int _rareCount(String l) {
    var n = 0;
    for (var i = 1; i < l.length; i++) {
      if (_rarePairs.contains(l.substring(i - 1, i + 1))) n++;
    }
    return n;
  }
  static double _vowels(String l) => RegExp('[aeiou]').allMatches(l).length / l.length;
  static bool _randomLabel(String l) => RegExp(r'^[a-z]{8,}$').hasMatch(l) && ((l.length >= 9 && _vowels(l) <= 0.2 && _rareCount(l) >= 1) || _rareCount(l) >= 2);

  /// Wirkt der Absender wie eine Wegwerf-Adresse? Grund oder null – gleiche Regeln wie trust.ts
  /// Gewinn-, Casino- und Krypto-Köder im Betreff (13 Sprachen) – gleich wie PRIZE_RX in trust.ts
  // Allgemeine Anreden (13 Sprachen) – gleiche Liste wie GREETS in trust.ts
  static const _greets = [
    'Sehr geehrte Kundin', 'Sehr geehrter Kunde', 'Sehr geehrte Kundinnen und Kunden', 'Sehr geehrte Nutzerin', 'Sehr geehrter Nutzer',
    'Sehr geehrte Benutzerin', 'Sehr geehrter Benutzer', 'Sehr geehrte Kontoinhaberin', 'Sehr geehrter Kontoinhaber', 'Sehr geehrtes Mitglied',
    'Liebe Kundin', 'Lieber Kunde', 'Liebe Kundinnen und Kunden', 'Liebe Nutzerin', 'Lieber Nutzer', 'Liebes Mitglied', 'Geschätzte Kundin', 'Geschätzter Kunde',
    'Dear Customer', 'Dear Valued Customer', 'Dear Esteemed Customer', 'Dear Client', 'Dear Valued Client', 'Dear User', 'Dear Member', 'Dear Valued Member',
    'Dear Account Holder', 'Dear Accountholder', 'Dear Cardholder', 'Dear Subscriber', 'Dear Sir/Madam', 'Dear Sir or Madam', 'Hello Customer',
    'Gentile cliente', 'Caro cliente', 'Cara cliente', 'Gentile utente', 'Caro utente', 'Gentile titolare', 'Gentile correntista', 'Egregio cliente',
    'Cher client', 'Chère cliente', 'Cher utilisateur', 'Chère utilisatrice', 'Cher membre', 'Cher abonné', 'Chère abonnée',
    'Estimado cliente', 'Estimada cliente', 'Querido cliente', 'Estimado usuario', 'Estimada usuaria', 'Estimado miembro',
    'Prezado cliente', 'Prezada cliente', 'Prezado usuário', 'Caro utilizador',
    'Beste klant', 'Geachte klant', 'Beste klanten', 'Geachte klanten', 'Beste gebruiker', 'Geachte gebruiker', 'Beste lid',
    'Drogi Kliencie', 'Szanowny Kliencie', 'Szanowna Klientko', 'Szanowni Klienci', 'Drogi Użytkowniku', 'Szanowny Użytkowniku',
    'Sayın müşteri', 'Sayın müşterimiz', 'Değerli müşterimiz', 'Değerli müşteri', 'Sayın kullanıcı',
    'Шановний клієнте', 'Шановна клієнтко', 'Шановні клієнти', 'Шановний користувачу', 'Дорогий клієнте',
    'Vážený zákazníku', 'Vážená zákaznice', 'Vážený kliente', 'Vážená klientko', 'Vážený uživateli', 'Milý zákazníku',
    'Kära kund', 'Bäste kund', 'Kära kunder', 'Kära användare', 'Kära medlem',
    'Kære kunde', 'Kære kunder', 'Kære bruger', 'Kære medlem',
  ];
  static final _greetsFolded = [for (final w in _greets) (foldWord(w), w)];

  /// Allgemeine Anrede in den ersten 300 Zeichen des eigenen Texts (ohne Zitate) – wie genericGreetOf in trust.ts
  static String? genericGreetOf(String? text) {
    if (text == null || text.isEmpty) return null;
    final own = ownText(text);
    var f = foldWord(own.length > 400 ? own.substring(0, 400) : own);
    if (f.length > 300) f = f.substring(0, 300);
    final head = ' $f';
    for (final g in _greetsFolded) {
      if (_atWord(head, g.$1)) return g.$2;
    }
    return null;
  }

  static final _prizeRx = RegExp([
    r'free\s*spins?', r'no\s*deposit', r'jackpots?', r'casino', r'welcome\s*bonus', r'bonus\s*code',
    r'\d{2,4}\s*%\s*(?:match\s*)?bonus', r'(?:lucky|lottery|grand)\s*winner', r"you(?:'ve|\s*have)?\s*(?:just\s*)?won", r'lottery', r'sweepstakes?',
    r'claim\s*(?:your\s*)?(?:free\s*)?(?:reward|prize|bonus|tokens?|airdrop|winnings|cash)', r'airdrop', r'rewards?\s*(?:are|is)\s*(?:ready|waiting|pending)',
    r'freispiele?', r'gewinnbenachrichtigung', r'(?:sie\s*haben|du\s*hast)\s*gewonnen', r'lotteriegewinn', r'einzahlungsbonus',
    r'tours?\s*gratuits?', r'vous\s*avez\s*gagn', r'gagnant\s*de\s*la', r'loterie',
    r'giros?\s*gr[aá]tis', r'(?:has|ha)\s*ganado', r'ganador\s*de', r'loter[ií]a',
    r'giri\s*gratis', r'hai\s*vinto', r'vincitore', r'lotteria',
    r'rodadas?\s*gr[aá]tis', r'voc[eê]\s*ganhou', r'ganhador',
    r'gratis\s*spins?', r'(?:je|u)\s*(?:hebt|heeft)\s*gewonnen', r'loterij', r'postcode\s*loterij',
    r'darmowe\s*spiny', r'wygra(?:łeś|łaś|les|las)', r'zwyci[eę]zc',
    r'bedava\s*(?:d[oö]n[uü][sş]|spin)', r'kazand[ıi]n[ıi]z', r'piyango',
    r'безкоштовн\S*\s*оберт', r'ви\s*виграли', r'лотере',
    r'roto[čc]en[ií]\s*zdarma', r'vyhr[aá]l', r'v[yý]herce',
    r'gratissnurr', r'du\s*har\s*vunnit', r'du\s*har\s*vundet', r'lotteri',
    // Krypto-Wallets, ablaufende Punkte und Geschenkkarten (Köder echt signierter Massen-Phishing-Mails)
    r'(?:crypto|digital|your|protect\s*your)\s*wallet', r'wallet\s*(?:account|verification|update|suspen)', r'(?:digital\s*)?tokens?\s*(?:update|activation|migration|upgrade)', r'claim\s*(?:your\s*)?\$[a-z0-9]{2,8}', r'(?:seed|recovery)\s*phrase', r'(?:points?|rewards?|punkte|pr[aä]mien|e-?vouchers?|miles|meilen)\b[^.!?\n]{0,40}(?:expir|verfall|verlop|verloop|laufen\s*ab|l[aä]uft\s*ab|scadon|scadenz)', r'(?:cadeaukaart|cadeaubon|gift\s*card|geschenkkarte|gutscheinkarte)\b[^.!?\n]{0,30}(?:t\.?\s*w\.?\s*v|worth|im\s*wert|von\s*\d|€|\$|£)', r'claim\s*(?:je|your|ihre?n?)\s*\S+\s*(?:cadeaukaart|gift\s*card|voucher|gutschein)',
  ].join('|'), caseSensitive: false, unicode: true);

  static String? prizeOf(String? subject) {
    final m = _prizeRx.firstMatch(subject ?? '');
    if (m == null) return null;
    final w = m.group(0)!.trim();
    return w.length > 60 ? w.substring(0, 60) : w;
  }

  static String? throwawayOf(String? from, [bool dkimPass = false]) {
    final parts = (from ?? '').trim().toLowerCase().split('@');
    if (parts.length < 2 || parts[1].isEmpty) return null;
    final local = parts[0], host = parts[1];
    final bulk = RegExp(r'^([a-z]{3,12})(?:[.-]\d{1,4})?[.-]\d{4,}$').firstMatch(local);
    if (bulk != null && (RegExp(r'^noo+reply').hasMatch(bulk[1]!) || _vowels(bulk[1]!) < 0.34)) return 'bulk';
    if (_hostSenders.any((d) => host == d || host.endsWith('.$d'))) return 'host';
    if (_throwawayZones.any((d) => host == d || host.endsWith('.$d'))) return 'zone';
    final labels = host.split('.')..removeLast();
    if (!dkimPass && labels.any(_randomLabel)) return 'random';
    return null;
  }

  static const _esp = ['list-manage.com', 'sendgrid.net', 'mailchimp.com', 'mcsv.net', 'rs6.net', 'hubspotlinks.com', 'hs-sites.com', 'mailgun.org', 'sparkpostmail.com',
    'exacttarget.com', 'mktossl.com', 'sendinblue.com', 'brevo.com', 'cleverreach.com', 'rapidmail.de', 'klaviyo.com', 'mailjet.com', 'awstrack.me', 'createsend1.com', 'cmail19.com', 'cmail20.com'];

  /// Führen alle Links woandershin als zum Absender (bzw. zu dessen Marke)?
  static bool foreignLinksOf(String? html, String? from) {
    final host = from != null && from.contains('@') ? from.split('@')[1].toLowerCase() : '';
    if (host.isEmpty) return false;
    final base = baseDomain(host);
    final brands = _official.values.where((l) => _isOfficial(host, l)).toList();
    final targets = linkTargets(html).where((t) => !_esp.any((d) => t.host == d || t.host.endsWith('.$d'))).toList();
    if (targets.isEmpty) return false;
    final label = base.split('.').first;
    bool related(String h) {
      final l = baseDomain(h).split('.').first;
      return label.length >= 3 && l.length >= 3 && (l.contains(label) || label.contains(l));
    }
    return targets.every((t) => baseDomain(t.host) != base && !related(t.host) && !brands.any((l) => _isOfficial(t.host, l)));
  }

  /// „lmportant“, „lnformation“: kleines l am Wortanfang statt großem I – korrigierter Betreff oder null
  static final _mailboxA = RegExp([
    r'pass\s*words?', r'pa[\W_]{1,4}w(?:o)?rd', r'passwort', r'kennwort', r'credentials?', r'zugangsdaten', r'mail\s*box', r'postfach', r'webmail',
    r'e-?mail\s*(?:account|konto|server|sever)', r'quota', r'incoming\s*(?:e-?mails?|messages?)', r'pending\s*(?:incoming|e-?mails?|messages?)',
    r'(?:e-?mails?|messages?)\s*(?:on\s*hold|held|failed|awaiting|waiting|pending|quarantined)', r'quarant[aä]i?ne?', r'mot\s*de\s*passe', r'bo[iî]te\s*(?:mail|aux\s*lettres|de\s*r[eé]ception)',
    r'contrase[nñ]a', r'buz[oó]n', r'casella\s*(?:di\s*posta|email)', r'senha', r'caixa\s*de\s*correio', r'wachtwoord', r'postvak', r'mailbox',
    r'has[lł]o', r'skrzynk', r'[şs]ifre', r'posta\s*kutu', r'парол', r'поштов\S*\s*скриньк', r'schr[aá]nk', r'l[oö]senord', r'brevl[aå]d', r'adgangskode', r'postkasse',
  ].join('|'), caseSensitive: false, unicode: true);
  static final _mailboxB = RegExp([
    r'expir', r'ablauf', r'abgelaufen', r'l[aä]uft\s*(?:heute\s*)?ab', r'exceed', r'[uü]berschritten', r'\bfull\b', r'\bvoll\b', r'fail', r'fehlgeschlagen',
    r'pending', r'ausstehend', r'on\s*hold', r'suspen', r'deactivat', r'deaktivier', r'gesperrt', r'renew', r'erneuer', r'warning', r'warnung',
    r'retain', r'keep\s*(?:the\s*)?same', r'synchroni', r'awaiting', r'blocked', r'rejected', r'required', r'erforderlich', r'verif', r'upgrade',
    r'expire', r'exp[iy]r', r'caduc', r'scad', r'vence', r'verloop', r'verlopen', r'wygas', r's[uü]resi\s*dol', r'закінч', r'vypr[sš]', r'g[aå]r\s*ut', r'udl[oø]b',
  ].join('|'), caseSensitive: false, unicode: true);
  static final _mailboxTech = RegExp([
    r'e-?mail\s*(?:quota|expiry|server|client|access|account)', r'mail\s*(?:box|client|server)', r'mailbox', r'postfach', r'webmail', r'imap', r'pop3',
    r'incoming\s*(?:e-?mail\s*)?(?:messages?|e-?mails?)', r'undelivered\s*(?:e-?)?(?:mails?|messages?)', r'pending\s*(?:incoming|undelivered|e-?mails?|messages?)', r'quota',
  ].join('|'), caseSensitive: false, unicode: true);
  static final _mailboxSoft = RegExp(r'reach|error|issue|problem|restor|invalid|restrict|detect|attention|alert|refresh|configur|wiederherstell|fehler|problem', caseSensitive: false);

  /// Postfach-/Passwort-Köder im Betreff (wie mailboxLureOf in trust.ts); „~…“ = nur mit weicheren Wörtern
  static String? mailboxLureOf(String? subject) {
    final s = subject ?? '';
    String cut(String w) => w.trim().length > 40 ? w.trim().substring(0, 40) : w.trim();
    final t = _mailboxTech.firstMatch(s);
    if (t != null && _mailboxB.hasMatch(s)) return cut(t.group(0)!);
    if (t != null && _mailboxSoft.hasMatch(s)) return '~${cut(t.group(0)!)}';
    final a = _mailboxA.firstMatch(s);
    if (a == null || !_mailboxB.hasMatch(s)) return null;
    return cut(a.group(0)!);
  }

  /// Nennt der Betreff die Adresse oder Domain des Empfängers (bei fremdem Absender)?
  /// DMARC-/TLS-Berichte nennen die eigene Domain immer im Betreff („Report Domain: … Submitter: …“) – kein Köder (= reportSubject in trust.ts)
  static bool reportSubject(String? subject) =>
      RegExp(r'\breport[ -]domain:\s*\S+.*\bsubmitter:', caseSensitive: false).hasMatch(subject ?? '') ||
      RegExp(r'\b(?:dmarc|tls-?rpt)\b.*\breport\b', caseSensitive: false).hasMatch(subject ?? '');

  static bool rcptBaitOf(String? subject, String? rcpt, String fromDomain) {
    if (reportSubject(subject)) return false;
    final s = (subject ?? '').toLowerCase();
    final r = (rcpt ?? '').toLowerCase().trim();
    final dom = r.contains('@') ? r.split('@')[1] : '';
    if (s.isEmpty || dom.isEmpty || fromDomain.isEmpty || baseDomain(dom) == baseDomain(fromDomain)) return false;
    if (s.contains(r)) return true;
    if (_freemail.contains(dom)) return false;
    return RegExp('(?:^|[^a-z0-9.@-])${RegExp.escape(dom)}(?![a-z0-9-])').hasMatch(s);
  }

  static const _labelSkip = {'mail', 'email', 'info', 'post', 'office', 'home', 'online', 'service', 'support', 'team', 'shop', 'web', 'news', 'kunde', 'example'};

  /// Firmenname aus der Domain des Empfängers als eigenes Wort im Betreff
  static bool rcptLabelOf(String? subject, String? rcpt, String fromDomain) {
    if (reportSubject(subject)) return false;
    final r = (rcpt ?? '').toLowerCase();
    final dom = r.contains('@') ? r.split('@')[1] : '';
    if (dom.isEmpty || fromDomain.isEmpty || _freemail.contains(dom) || baseDomain(dom) == baseDomain(fromDomain)) return false;
    final label = baseDomain(dom).split('.').first;
    if (label.length < 4 || _labelSkip.contains(label) || fromDomain.contains(label)) return false;
    return RegExp('(?:^|[^a-z0-9])${RegExp.escape(label)}(?![a-z0-9])').hasMatch((subject ?? '').toLowerCase().replaceAll('_', ' '));
  }

  static const _subjectBrands = <(String, List<String>)>[
    ('wells fargo', ['wellsfargo.com']), ('fifth third', ['53.com']), ('metamask', ['metamask.io', 'consensys.io', 'consensys.net']), ('sharepoint', ['microsoft.com', 'sharepoint.com', 'office.com']),
    ('onedrive', ['microsoft.com', 'live.com', 'office.com']), ('office 365', ['microsoft.com', 'office.com']), ('microsoft 365', ['microsoft.com', 'office.com']), ('fedex', ['fedex.com']), ('usps', ['usps.com', 'usps.gov']),
    ('icann', ['icann.org']), ('siriusxm', ['siriusxm.com']), ('bank of america', ['bankofamerica.com', 'bofa.com']), ('american express', ['americanexpress.com', 'aexp.com']), ('geek squad', ['bestbuy.com', 'geeksquad.com']),
    ('norton', ['norton.com', 'nortonlifelock.com', 'gen.digital']), ('mcafee', ['mcafee.com']), ('swisspass', ['swisspass.ch', 'sbb.ch']), ('trust wallet', ['trustwallet.com']), ('ledger', ['ledger.com']),
  ];

  /// Marke im Anzeigenamen oder im Betreff als Absender/Konto, die nicht zum Absender passt (wie subjectBrandOf in trust.ts)
  /// GAVAH: behauptete Organisation (Anzeigename, Fußzeile/Logo, Betreff, Teil der Domain) gegen ihre geprüften Domains – wie gavahOf in trust.ts
  static GavahHit? gavahOf(String? fromName, String? subject, String? from, [String? footer]) {
    var host = _fold(from != null && from.contains('@') ? from.split('@')[1] : '');
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host.isEmpty || !host.contains('.')) return null;
    String clean(String? v) => _fold(v ?? '').replaceAll(RegExp('["\'«»„“”]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final name0 = clean(fromName);
    final subj = _fold(subject ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final foot = _fold(footer ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final parts = host.split('.');
    final labels = parts.sublist(0, parts.length - 1);
    bool word(String n, String s) => RegExp('(?:^|[^a-z0-9])${RegExp.escape(n)}(?![a-z0-9])').hasMatch(s);
    bool subjClaims(String n) {
      final b = '${RegExp.escape(n)}(?![a-z0-9])';
      return RegExp('^(?:[^a-z0-9]{0,3}(?:wichtig|hinweis|important|notice|alert|reminder|action required|urgent|final)?[^a-z0-9]{0,4})?$b').hasMatch(subj) ||
          RegExp('(?:from|von|de|da|van|your|ihr|ihre|dein|deine|votre|tu|su)\\s+$b').hasMatch(subj);
    }
    bool inDom(GavahOrg o) => o.tokens.any((t) => labels.any((l) => l.contains(t)));
    String? via(GavahOrg o) {
      if (name0.isNotEmpty && o.names.any((n) => word(n, name0))) return 'name';
      if (foot.isNotEmpty && o.names.any((n) => word(n, foot) || foot == n)) return 'footer';
      if (subj.isNotEmpty && o.names.any(subjClaims)) return 'subject';
      if (inDom(o)) return 'domain';
      return null;
    }
    for (final o in gavahOrgs) {
      if (_isOfficial(host, o.domains)) return (id: o.id, org: o.name, listed: true, via: via(o) ?? 'domain', checked: o.checked, inDomain: false);
    }
    for (final o in gavahOrgs) {
      final v = via(o);
      if (v != null) return (id: o.id, org: o.name, listed: false, via: v, checked: o.checked, inDomain: inDom(o));
    }
    return null;
  }

  /// Nennt [brand] (Marke aus anderen Prüfungen) dieselbe Organisation wie der GAVAH-Treffer?
  static bool gavahSame(String id, String? brand) {
    final o = gavahOrgs.where((x) => x.id == id).firstOrNull;
    final f = _fold(brand ?? '').trim();
    return o != null && f.isNotEmpty && (o.id == f || o.names.contains(f) || o.tokens.contains(f) || o.names.any((n) => f.contains(n)));
  }

  static String? subjectBrandOf(String? subject, String? fromName, String? from) {
    final host = from != null && from.contains('@') ? from.split('@')[1].toLowerCase() : '';
    if (host.isEmpty) return null;
    final subj = _fold(subject ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final name0 = _fold(fromName ?? '').replaceAll(RegExp(r'\s+'), ' ');
    bool claims(String n) {
      final b = '${RegExp.escape(n)}(?![a-z0-9])';
      return RegExp('(?:^|[^a-z0-9])$b').hasMatch(name0) ||
          RegExp('^(?:[^a-z0-9]{0,3}(?:important|notice|alert|reminder|action required|urgent|final)?[^a-z0-9]{0,4})?$b').hasMatch(subj) ||
          RegExp('(?:from|von|de|da|van|your|ihr|ihre|dein|deine|votre|tu|su)\\s+$b').hasMatch(subj) ||
          RegExp('(?:^|[^a-z0-9])$b\\s*(?:bank\\s*)?(?:support|account|konto|security|team|help|alert|notice|service|customer|wallet|membership|subscription|id)\\b').hasMatch(subj);
    }
    for (final (name, keys) in _claimNames) {
      if (_isOfficial(host, [for (final k in keys) ...?_official[k]])) continue;
      if (claims(name)) return name;
    }
    for (final (name, own) in _subjectBrands) {
      if (own.any((d) => host == d || host.endsWith('.$d'))) continue;
      if (claims(name)) return name;
    }
    return null;
  }

  /// „Açtion Required“: ein Buchstabe mit Akzent tarnt ein Warnwort – erst ohne Akzente wird es zum Köder
  static String? subjectAccentOf(String? subject) {
    if (subject == null || !RegExp(r'[\u00c0-\u024f]').hasMatch(subject)) return null;
    final plain = _fold(subject);
    return _lureSubject.hasMatch(plain) && !_lureSubject.hasMatch(subject.toLowerCase()) ? plain : null;
  }

  static String? subjectIlOf(String? subject) {
    if (subject == null || subject.isEmpty) return null;
    final out = subject.replaceAllMapped(RegExp('(^|[\\s("\'„“:!\\-])l(?=[bcdfghjkmnpqrstvwxz][a-z])'), (m) => '${m[1]}I');
    return out == subject ? null : out;
  }

  static bool _isOfficial(String host, List<String> list) => list.any((d) => host == d || host.endsWith('.$d'));

  /// Ahmt [host] die Domain einer bekannten Marke nach? Liefert die echte Domain (z. B. „paypal.com“).
  static String? lookalikeOf(String? host) {
    final h = _fold(host ?? '').replaceAll(RegExp(r'\.$'), '');
    if (h.isEmpty || !h.contains('.')) return null;
    for (final list in _official.values) {
      if (_isOfficial(h, list)) return null;
    }
    final base = baseDomain(h);
    final label = base.split('.').first;
    final sk = _skeleton(label);
    final tokens = label.split(RegExp(r'[-_]')).where((t) => t.isNotEmpty).toList();
    for (final e in _official.entries) {
      final brand = e.key, list = e.value;
      if (list.any((d) => h.startsWith('$d.') || h.contains('.$d.'))) return list.first;
      // xy.amazon.fremde-domain.com – Marke als eigener Teil vor einer fremden Domain (Phishing-Korpus 2026)
      if (brand.length >= 4 && !_sublabelOk.contains(brand)) {
        final parts = h.split('.');
        if (parts.length > 2 && parts.sublist(0, parts.length - 2).contains(brand)) return list.first;
      }
      final bs = _skeleton(brand);
      if (brand.length >= 4 && sk == bs && label != brand) return list.first;
      // paypa1-login: ein Teil sieht aus wie die Marke
      if (brand.length >= 4 && tokens.length > 1 && tokens.any((t) => t != brand && _skeleton(t) == bs)) return list.first;
      if (_distinct.contains(brand) && brand.length >= 6 && sk.length >= 5 && _editDistance(sk, bs) == 1) return list.first;
      bool branded(String t) => t == brand || (brand.length >= 4 && t.startsWith(brand) && _lure.contains(t.substring(brand.length)));
      if (tokens.length > 1 && tokens.any(branded) && tokens.any((t) => !branded(t) && _lure.contains(t))) return list.first;
      if (tokens.length > 1 && tokens.any((t) => t != brand && branded(t))) return list.first;
      if (tokens.length == 1 && label.length > brand.length && brand.length >= 5) {
        final rest = label.startsWith(brand)
            ? label.substring(brand.length)
            : label.endsWith(brand)
                ? label.substring(0, label.length - brand.length)
                : null;
        if (rest != null && _lure.contains(rest)) return list.first;
      }
    }
    return null;
  }

  static final _anchor = RegExp('<a\\b[^>]*?\\bhref\\s*=\\s*(["\'])(.*?)\\1[^>]*>([\\s\\S]*?)</a>', caseSensitive: false);

  /// Alle Linkziele einer Mail (Host, Text, Adresse; ohne Doppelte)
  /// Alle http(s)-Links einer Mail (ohne Doppelte, höchstens 60) – für Google Web Risk (wie trust.ts)
  static List<String> linkHrefs(String? html) {
    if (html == null || html.isEmpty) return const [];
    final out = <String>{};
    for (final m in RegExp(r'''<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1''', caseSensitive: false).allMatches(html)) {
      final href = _decode(m[2]!).trim();
      if (RegExp(r'^https?://', caseSensitive: false).hasMatch(href)) out.add(href);
      if (out.length >= 60) break;
    }
    return out.toList();
  }

  static List<({String host, String text, String href})> linkTargets(String? html) {
    if (html == null || html.isEmpty) return const [];
    final out = <({String host, String text, String href})>[];
    final seen = <String>{};
    for (final m in _anchor.allMatches(html)) {
      final href = _decode(m[2]!);
      final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
      if (hm == null) continue;
      final auth = hm[1]!;
      final at = auth.lastIndexOf('@');
      final host = (at >= 0 ? auth.substring(at + 1) : auth).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
      if (!seen.add(host)) continue;
      final text = _decode(m[3]!.replaceAll(RegExp(r'<[^>]+>'), '')).replaceAll(RegExp(r'\s+'), ' ').trim();
      out.add((host: host, text: text.length > 120 ? text.substring(0, 120) : text, href: href));
      if (out.length >= 200) break;
    }
    return out;
  }

  static List<SuspiciousLink> lookalikeLinks(String? html) {
    final out = <SuspiciousLink>[];
    for (final t in linkTargets(html)) {
      if (lookalikeOf(t.host) != null) out.add(SuspiciousLink(t.text, t.host, LinkWhy.lookalike));
      if (out.length >= 5) break;
    }
    return out;
  }

  /// Host und übergeordnete Domains bis zur Hauptdomain
  static List<String> hostCandidates(String host) {
    final h = host.toLowerCase().replaceAll(RegExp(r'\.$'), '');
    final base = baseDomain(h);
    final out = [h];
    var cur = h;
    while (cur != base && cur.contains('.')) {
      cur = cur.substring(cur.indexOf('.') + 1);
      out.add(cur);
    }
    return out;
  }

  /// Links auf Domains einer Sperrliste ([blocked] prüft einen Host)
  static List<SuspiciousLink> blockedLinks(String? html, bool Function(String host) blocked) {
    final out = <SuspiciousLink>[];
    for (final t in linkTargets(html)) {
      if (hostCandidates(t.host).any(blocked)) out.add(SuspiciousLink(t.text, t.host, LinkWhy.blocked));
      if (out.length >= 5) break;
    }
    return out;
  }

  // ------------------------------------------------------------ Kontakt-Imitation (CEO-Fraud)

  static String _nameKey(String s) =>
      _fold(s).replaceAll(RegExp('["\'«»„“”,()]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static const _freemail = {
    'gmail.com', 'googlemail.com', 'outlook.com', 'hotmail.com', 'live.com', 'icloud.com', 'me.com', 'yahoo.com', 'gmx.at', 'gmx.de', 'gmx.net',
    'web.de', 'aon.at', 'a1.net', 'chello.at', 'proton.me', 'protonmail.com', 't-online.de', 'freenet.de', 'mail.com',
    'outlook.de', 'hotmail.de', 'hotmail.co.uk', 'live.de', 'msn.com', 'yahoo.de', 'ymail.com', 'aol.com', 'gmx.ch', 'bluewin.ch',
    'libero.it', 'orange.fr', 'wanadoo.fr', 'wp.pl', 'o2.pl', 'onet.pl', 'interia.pl', 'seznam.cz', 'yandex.com', 'yandex.ru', 'mail.ru',
    'zoho.com', 'tutanota.com', 'tuta.io', 'gmx.com',
  };

  static final _quoteCut = RegExp(
      r'^(?:On .{4,200} wrote:|Am .{4,200} schrieb .{0,200}:|-{2,}\s*(?:Original|Ursprüngliche|Forwarded|Weitergeleitete)|(?:From|Von|De|Da|Van|Od):\s.+@)',
      caseSensitive: false,
      multiLine: true);

  /// Namen, unter denen Marken in Fußzeilen/Logos auftreten → Schlüssel in _official (Meta = Facebook/Instagram/WhatsApp) – wie trust.ts
  static const _claimNames = <(String, List<String>)>[
    ('paypal', ['paypal']), ('amazon', ['amazon']), ('apple', ['apple']), ('microsoft', ['microsoft']), ('google', ['google']),
    ('netflix', ['netflix']), ('spotify', ['spotify']), ('dhl', ['dhl']), ('instagram', ['instagram']), ('facebook', ['facebook']),
    ('whatsapp', ['whatsapp']), ('meta', ['facebook', 'instagram', 'whatsapp']), ('linkedin', ['linkedin']), ('dropbox', ['dropbox']),
    ('docusign', ['docusign']), ('wetransfer', ['wetransfer']), ('ebay', ['ebay']), ('booking.com', ['booking']), ('klarna', ['klarna']),
    ('hetzner', ['hetzner']), ('hostinger', ['hostinger']), ('stripe', ['stripe']), ('coinbase', ['coinbase']), ('binance', ['binance']),
    ('openai', ['openai']), ('chatgpt', ['openai']), ('anthropic', ['anthropic']),
  ];

  /// Behauptet die Mail, von einer Marke zu stammen (© Marke, „Marke Inc.“, „Sicherheitssystem von Marke“, Logo, Titel,
  /// „noreply-marke@…“), kommt aber nicht von deren Domain? Bloße Erwähnung, Weiterleitungen und Zitate zählen nicht – wie trust.ts
  static final _tmWord = RegExp(r'trademark|marke|registered|eingetragen|marque|marchio|marca|merk|znak towarowy|ochrann');
  static final _sentence = RegExp(r'[^.!?]*[.!?]?');

  static ({String brand, String? link})? brandClaimOf(String? from, String? subject, String? html, String? text) {
    final parts = (from ?? '').trim().toLowerCase().split('@');
    if (parts.length < 2 || parts[1].isEmpty) return null;
    final local = parts[0], host = parts[1];
    if (RegExp(r'^\s*(?:wg|fw|fwd|tr|rv|i|vb|vs|enc)\s*:', caseSensitive: false).hasMatch(subject ?? '')) return null;
    // Sätze mit Markenhinweis entfernen – satzweise statt per Regex über den ganzen Text (der brauchte bei langen
    // Texten ohne Satzzeichen quadratisch lange: ein Beleg mit 50 KB HTML hing 48 s und die Mail ließ sich nicht öffnen)
    String noTm(String s) {
      if (!_tmWord.hasMatch(s)) return s;
      final out = StringBuffer();
      for (final m in _sentence.allMatches(s)) {
        final seg = m[0]!;
        if (seg.isNotEmpty) out.write(_tmWord.hasMatch(seg) ? ' ' : seg);
      }
      return out.toString();
    }
    final body = noTm(_fold(_unquoted(text ?? '')).replaceAll(RegExp(r'\s+'), ' '));
    final src = html ?? '';
    final h = _fold(src.length > 60000 ? src.substring(0, 60000) : src);
    final hText = noTm(h.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' '));
    for (final (name, keys) in _claimNames) {
      final official = [for (final k in keys) ...?_official[k]];
      if (_isOfficial(host, official)) continue;
      final n = RegExp.escape(name);
      final b = '(?:^|[^a-z0-9])$n(?![a-z0-9])';
      final claims = [
        RegExp('(?:©|\\(c\\)|&copy;|copyright)\\s*(?:\\d{4}\\s*[-–]?\\s*(?:\\d{4})?\\s*)?$n(?![a-z0-9])'),
        RegExp('$b(?: platforms)?,? (?:inc|llc|ltd|limited|gmbh|corp|corporation|s\\.a\\.r\\.l|ireland)\\b'),
        // „Team“ allein nur mit „von/of …“ – sonst trifft „Dein SSI Team / Facebook“ (Social-Link in der Grußzeile)
        RegExp('(?:(?:sicherheitssystem|sicherheitsteam|security team|security system|support team|kundenservice|systeme de securite) (?:(?:von|of|de|di|van|du|do|da) )?|(?:team|equipo|equipe|squadra) (?:von|of|de|di|van|du|do|da) )$n(?![a-z0-9])'),
        RegExp('$b[ -](?:team|support|security|sicherheitsteam|kundenservice)\\b'),
      ];
      // Social-Media-Marken: Ihr Logo zählt nur oben als Kopf-Logo – weiter unten ist es fast immer die Social-Leiste der Fußzeile
      final hit = claims.any((r) => r.hasMatch(body) || r.hasMatch(hText)) ||
          RegExp('<title>\\s*$n\\s*</title>').hasMatch(h) ||
          _logoAlt(h, n, official, _socialBrands.contains(name)) ||
          RegExp('^(?:no-?reply|support|security|service|team|info|help|account|notification)s?[-._]?$n\$|^$n[-._]?(?:no-?reply|support|security|service|team|help|notification)s?\$').hasMatch(local);
      if (!hit) continue;
      String? link;
      for (final m in RegExp(r'''<a\b[^>]*\bhref\s*=\s*["']?(https?://[^"'\s>]+)''', caseSensitive: false).allMatches(src)) {
        final lh = Uri.tryParse(m.group(1)!)?.host.toLowerCase() ?? '';
        if (lh.isEmpty || _isOfficial(lh, official) || baseDomain(lh) == baseDomain(host)) continue;
        link = lh;
        break;
      }
      final brand = name == 'meta' ? 'Meta' : name == 'booking.com' ? 'Booking.com' : name[0].toUpperCase() + name.substring(1);
      return (brand: brand, link: link);
    }
    return null;
  }

  /// Text ohne zitierte Antworten – wie trust.ts
  static String _unquoted(String text) {
    final t = text.length > 20000 ? text.substring(0, 20000) : text;
    final cut = _quoteCut.firstMatch(t);
    return (cut != null ? t.substring(0, cut.start) : t).split('\n').where((l) => !l.trimLeft().startsWith('>')).join('\n');
  }

  /// Absender schreibt von einer Gratis-Adresse, nennt im Text aber eine Firmen-/Kanzleiadresse als Kontakt.
  /// Antworten (Re:/AW: …) und die Domain des Empfängers zählen nicht – wie trust.ts
  static ({String free, String org})? freemailOrgOf(String? from, String? subject, String? text, String? deliveredTo) {
    final free = (from != null && from.contains('@') ? from.split('@')[1] : '').trim().toLowerCase();
    if (free.isEmpty || !_freemail.contains(free) || text == null || text.isEmpty) return null;
    if (RegExp(r'^\s*(?:re|aw|antw|wg|fw|fwd|sv|vs|odp|ynt|rv|tr|r)\s*:', caseSensitive: false).hasMatch(subject ?? '')) return null;
    final skip = {baseDomain(free), baseDomain(deliveredTo != null && deliveredTo.contains('@') ? deliveredTo.split('@')[1].toLowerCase() : '')};
    for (final m in RegExp(r'[\w.+-]+@((?:[a-z0-9-]+\.)+[a-z]{2,})', caseSensitive: false).allMatches(_unquoted(text))) {
      final d = m[1]!.toLowerCase();
      if (_freemail.contains(d) || skip.contains(baseDomain(d))) continue;
      return (free: free, org: baseDomain(d));
    }
    return null;
  }

  /// Anzeigename = Name eines Kontakts, Adresse gehört aber nicht dazu? Liefert den Kontaktnamen.
  static String? impostorOf(String? fromName, String? from, List<({String name, List<String> emails})> contacts) {
    final n = _nameKey(fromName ?? '');
    final addr = (from ?? '').trim().toLowerCase();
    if (n.isEmpty || n.split(' ').length < 2 || !addr.contains('@')) return null;
    final dom = baseDomain(addr.split('@')[1]);
    String? hit;
    for (final c in contacts) {
      if (_nameKey(c.name) != n) continue;
      final emails = [for (final e in c.emails) if (e.trim().isNotEmpty) e.trim().toLowerCase()];
      if (emails.isEmpty) continue;
      if (emails.contains(addr)) return null;
      if (emails.any((e) => baseDomain(e.contains('@') ? e.split('@')[1] : '') == dom && !_freemail.contains(dom))) return null;
      hit = c.name;
    }
    return hit;
  }

  // ------------------------------------------------------------ Bankverbindung (Rechnungsbetrug)

  static bool _ibanValid(String iban) {
    if (!RegExp(r'^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$').hasMatch(iban)) return false;
    final moved = iban.substring(4) + iban.substring(0, 4);
    var rest = 0;
    for (final ch in moved.split('')) {
      final c = ch.codeUnitAt(0);
      final v = c >= 65 && c <= 90 ? '${c - 55}' : ch;
      for (final d in v.split('')) {
        rest = (rest * 10 + int.parse(d)) % 97;
      }
    }
    return rest == 1;
  }

  /// Gültige IBANs im Text (ohne Leerzeichen, Großbuchstaben)
  /// Nur der eigene Text: zitierte Zeilen (>) und alles ab „Am … schrieb“ / „On … wrote“ / Original-Nachricht weg (gleich in trust.ts)
  static String ownText(String text) {
    final cut = RegExp(
        r"^(?:-{2,}\s*(?:original message|ursprüngliche nachricht|message d'origine|messaggio originale|mensaje original|mensagem original|oorspronkelijk bericht|wiadomość oryginalna|původní zpráva|ursprungligt meddelande|oprindelig meddelelse|orijinal ileti|вихідне повідомлення)|(?:am|on|le|il|el|em|op|w dniu|dne|den|в)\s.{4,120}(?:schrieb|wrote|a écrit|ha scritto|escribió|escreveu|schreef|napisał|napsal|skrev|yazdı|написав)\s*.{0,60}:\s*$|(?:von|from|de|da|van|od|från|fra|kimden|від):\s.+\n(?:.*\n){0,3}?(?:gesendet|sent|envoyé|inviato|enviado|verzonden|wysłano|odesláno|skickat|sendt|gönderildi|надіслано|datum|date|data):)",
        caseSensitive: false,
        multiLine: true);
    final m = cut.firstMatch(text);
    final head = m == null ? text : text.substring(0, m.start);
    return head.split('\n').where((l) => !RegExp(r'^\s*>').hasMatch(l)).join('\n');
  }

  static List<String> ibansIn(String? text) {
    final out = <String>[];
    final re = RegExp(r'\b[A-Z]{2}\d{2}(?:[ \u00a0]?[A-Z0-9]{4}){2,7}(?:[ \u00a0]?[A-Z0-9]{1,3})?\b');
    // IBANs aus zitierten älteren Mails sind keine neue Zahlungsanweisung (Audit)
    for (final m in re.allMatches(ownText(text ?? '').toUpperCase())) {
      final iban = m[0]!.replaceAll(RegExp(r'[ \u00a0]'), '');
      for (var len = iban.length; len >= 15; len--) {
        final cand = iban.substring(0, len);
        if (_ibanValid(cand)) {
          if (!out.contains(cand)) out.add(cand);
          break;
        }
      }
      if (out.length >= 5) break;
    }
    return out;
  }

  /// Neue IBAN, obwohl von diesem Absender schon andere bekannt sind?
  static IbanChange? ibanChange(List<String> found, List<String> known) {
    if (known.isEmpty) return null;
    for (final i in found) {
      if (!known.contains(i)) return IbanChange(known.last, i);
    }
    return null;
  }

  static String formatIban(String iban) => iban.replaceAllMapped(RegExp(r'(.{4})(?=.)'), (m) => '${m[1]} ');

  // ------------------------------------------------------------ Anhänge genauer ansehen

  /// Dateinamen im ZIP-Inhaltsverzeichnis (und ob verschlüsselt)
  static ({List<String> names, bool encrypted})? zipEntries(Uint8List b) {
    if (b.length < 22 || b[0] != 0x50 || b[1] != 0x4b) return null;
    final bd = ByteData.sublistView(b);
    var eocd = -1;
    final stop = b.length - 22 - 65535 < 0 ? 0 : b.length - 22 - 65535;
    for (var i = b.length - 22; i >= stop; i--) {
      if (bd.getUint32(i, Endian.little) == 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) return null;
    final count = bd.getUint16(eocd + 10, Endian.little);
    var p = bd.getUint32(eocd + 16, Endian.little);
    final names = <String>[];
    var encrypted = false;
    for (var n = 0; n < count && n < 2000 && p + 46 <= b.length; n++) {
      if (bd.getUint32(p, Endian.little) != 0x02014b50) break;
      if (bd.getUint16(p + 8, Endian.little) & 1 == 1) encrypted = true;
      final nl = bd.getUint16(p + 28, Endian.little), xl = bd.getUint16(p + 30, Endian.little), cl = bd.getUint16(p + 32, Endian.little);
      if (p + 46 + nl > b.length) break;
      names.add(utf8.decode(b.sublist(p + 46, p + 46 + nl), allowMalformed: true));
      p += 46 + nl + xl + cl;
    }
    return (names: names, encrypted: encrypted);
  }

  static String _latin1(Uint8List b, int max) => latin1.decode(b.length > max ? b.sublist(0, max) : b);

  /// Gefahr im Inneren eines Anhangs: Programm im ZIP, verschlüsseltes ZIP, Office mit Makros, PDF mit Skript.
  static String? inspectAttachment(String name, Uint8List? bytes) {
    if (bytes == null || bytes.length < 8) return null;
    final zip = zipEntries(bytes);
    if (zip != null) {
      if (zip.names.any((n) => n.toLowerCase().endsWith('vbaproject.bin'))) return '$name (Makros)';
      if (RegExp(r'\.(docx|xlsx|pptx|odt|ods|odp|jar|apk)$', caseSensitive: false).hasMatch(name)) return null;
      for (final n in zip.names) {
        if (_risky.hasMatch(n.trim()) && !n.endsWith('/')) return '$name › ${n.split('/').last}';
      }
      return zip.encrypted ? '$name (verschlüsselt)' : null;
    }
    final head = _latin1(bytes, 8);
    if (head.startsWith('%PDF')) {
      return RegExp(r'/(JavaScript|JS|Launch)\b').hasMatch(_latin1(bytes, 8000000)) ? '$name (JavaScript)' : null;
    }
    if (bytes[0] == 0xd0 && bytes[1] == 0xcf && bytes[2] == 0x11 && bytes[3] == 0xe0) {
      final text = _latin1(bytes, 8000000);
      if (text.contains('_VBA_PROJECT') ||
          text.contains('_\u0000V\u0000B\u0000A\u0000_\u0000P\u0000R\u0000O\u0000J\u0000E\u0000C\u0000T')) {
        return '$name (Makros)';
      }
    }
    return null;
  }

  // ------------------------------------------------------------ Beim Antippen eines Links

  /// Warum ein Link verdächtig ist (vor dem Öffnen nachfragen) – oder null. [text] = sichtbarer Linktext.
  static LinkWhy? linkRisk(String href, String? text, {bool Function(String host)? blocked}) {
    final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
    if (hm == null) return null;
    final auth = hm[1]!;
    final at = auth.lastIndexOf('@');
    final host = (at >= 0 ? auth.substring(at + 1) : auth).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
    if (blocked != null && hostCandidates(host).any(blocked)) return LinkWhy.blocked;
    if (at >= 0) return LinkWhy.userinfo;
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host) || host.startsWith('[')) return LinkWhy.ip;
    if (host.split('.').any((l) => l.startsWith('xn--'))) return LinkWhy.punycode;
    if (lookalikeOf(host) != null) return LinkWhy.lookalike;
    if (downloadName(href) != null) return LinkWhy.file;
    final t = RegExp(r'^(?:https?://)?(?:www\.)?([a-z0-9-]+(?:\.[a-z0-9-]+)+)(?:[/:?#]\S*)?$', caseSensitive: false).firstMatch((text ?? '').trim());
    if (t != null && RegExp(r'\.[a-z]{2,}$', caseSensitive: false).hasMatch(t[1]!) && baseDomain(t[1]!) != baseDomain(host)) return LinkWhy.mismatch;
    return null;
  }

  /// Links in PDF-Anhängen: nur gefährliche Ziele (wie pdfLinks in trust.ts)
  static List<SuspiciousLink> pdfLinks(List<String> uris, {bool Function(String host)? blocked}) {
    final out = <SuspiciousLink>[];
    for (final u in uris) {
      final host = linkHost(u);
      if (host == null || host.isEmpty || out.any((l) => l.host == host)) continue;
      final why = linkRisk(u, null, blocked: blocked) ?? (_isRedirector(host) ? LinkWhy.redirect : null);
      if (why != null && why != LinkWhy.mismatch) out.add(SuspiciousLink('PDF', host, why));
      if (out.length >= 5) break;
    }
    return out;
  }

  /// QR-Codes in Bildern („Quishing“) wie Links prüfen – gleiche Regeln wie im Webmailer (qrLinks in trust.ts)
  static List<SuspiciousLink> qrLinks(List<String> contents, String? from, {bool Function(String host)? blocked}) {
    final own = from != null && from.contains('@') ? baseDomain(from.split('@')[1].toLowerCase()) : '';
    final out = <SuspiciousLink>[];
    final seen = <String>{};
    for (final raw in contents) {
      var c = raw.trim();
      if (RegExp(r'^www\.', caseSensitive: false).hasMatch(c)) c = 'https://$c';
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(c)) continue;
      final host = linkHost(c);
      if (host == null || host.isEmpty || !seen.add(host)) continue;
      final why = linkRisk(c, null, blocked: blocked) ?? (_isRedirector(host) ? LinkWhy.redirect : own.isNotEmpty && baseDomain(host) == own ? null : LinkWhy.qr);
      if (why != null) out.add(SuspiciousLink('QR', host, why));
      if (out.length >= 5) break;
    }
    return out;
  }

  static String? linkHost(String href) {
    final hm = RegExp(r'^\s*https?://([^/?#]+)', caseSensitive: false).firstMatch(href);
    if (hm == null) return null;
    final auth = hm[1]!;
    final at = auth.lastIndexOf('@');
    return (at >= 0 ? auth.substring(at + 1) : auth).replaceAll(RegExp(r':\d+$'), '').toLowerCase();
  }

  // ------------------------------------------------------------ Datenleck beim Senden

  static bool _luhn(String digits) {
    var sum = 0;
    for (var i = 0; i < digits.length; i++) {
      var d = int.parse(digits[digits.length - 1 - i]);
      if (i.isOdd) {
        d *= 2;
        if (d > 9) d -= 9;
      }
      sum += d;
    }
    return sum % 10 == 0;
  }

  /// Sensible Daten im Text einer ausgehenden Mail: 'card' (Kartennummer), 'password' (Passwort, PIN, TAN)
  static List<String> sensitiveData(String? text) {
    final t = text ?? '';
    final out = <String>[];
    for (final m in RegExp(r'(?<![\d])(?:\d[ -]?){12,18}\d(?![\d])').allMatches(t)) {
      final d = m[0]!.replaceAll(RegExp(r'[ -]'), '');
      if (d.length >= 13 && d.length <= 19 && RegExp(r'^[2-6]').hasMatch(d) && _luhn(d)) {
        out.add('card');
        break;
      }
    }
    if (RegExp(r'\b(passwort|password|kennwort|passwd|pwd|pin|tan|zugangscode|login-daten|zugangsdaten)\b\s*(?:ist|lautet|is)?\s*[:=]\s*\S{4,}', caseSensitive: false)
        .hasMatch(t)) {
      out.add('password');
    }
    return out;
  }
}


/// Eigene Regel aus dem Admin: alle Bedingungen müssen zutreffen → 'warn' oder 'danger'
class CustomRule {
  const CustomRule(this.id, this.name, this.level, this.conds);
  final String id;
  final String name;
  final String level;
  final List<CustomCond> conds;

  static CustomRule? fromJson(Map<String, Object?> j) {
    final conds = [
      for (final c in ((j['conds'] as List?) ?? const []).whereType<Map>())
        if (c['field'] is String && c['op'] is String && c['value'] is String) CustomCond(c['field'] as String, c['op'] as String, c['value'] as String),
    ];
    final id = j['id'], name = j['name'], level = j['level'];
    if (id is! String || name is! String || (level != 'warn' && level != 'danger') || conds.isEmpty) return null;
    return CustomRule(id, name, level as String, conds);
  }
}

class CustomCond {
  const CustomCond(this.field, this.op, this.value);
  final String field;
  final String op;
  final String value;
}
