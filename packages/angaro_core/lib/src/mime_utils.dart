import 'dart:convert';

import 'package:enough_mail/enough_mail.dart';

import 'protect_stats.dart';
import 'models.dart';
import 'smart.dart';
import 'l10n.dart';
import 'pgp.dart';
import 'trust.dart';

/// Umwandlung zwischen enough_mail-Objekten und Angaro-Modellen.
class MimeUtils {
  MimeUtils._();

  static Address toAddress(MailAddress a) => Address(a.email, a.personalName);

  static List<Address> toAddresses(List<MailAddress>? list) =>
      list?.map(toAddress).toList() ?? const [];

  static MailAddress toMailAddress(Address a) => MailAddress(a.name, a.email);

  /// Erzeugt einen Listeneintrag aus einer per ENVELOPE/FLAGS geholten Nachricht.
  static MessageSummary summaryFromFetch(
    String accountId,
    String folderPath,
    MimeMessage m,
  ) {
    final env = m.envelope;
    final from = env?.from ?? m.from;
    final subject = env?.subject ?? m.decodeSubject();
    final date = env?.date ?? m.decodeDate() ?? _parseInternalDate(m.internalDate);
    final fromEmail = (from != null && from.isNotEmpty) ? from.first.email : '';
    final headers = <String, String>{};
    for (final name in smartHeaderFields) {
      final v = m.decodeHeaderValue(name.toLowerCase());
      if (v != null && v.trim().isNotEmpty) headers[name.toLowerCase()] = v.trim();
    }
    final cleanSubject = (subject == null || subject.trim().isEmpty) ? '' : subject.trim();
    return MessageSummary(
      accountId: accountId,
      folderPath: folderPath,
      uid: m.uid ?? 0,
      messageId: env?.messageId ?? m.getHeaderValue('message-id'),
      // Leerer Betreff wird in der App als "(kein Betreff)" angezeigt.
      subject: (subject == null || subject.trim().isEmpty) ? '' : subject.trim(),
      from: (from != null && from.isNotEmpty)
          ? toAddress(from.first)
          : Address(CoreText.current.unknownSender),
      to: toAddresses(env?.to ?? m.to),
      cc: toAddresses(env?.cc ?? m.cc),
      date: (date ?? DateTime.now()).toLocal(),
      isSeen: m.isSeen,
      isFlagged: m.isFlagged,
      isAnswered: m.isAnswered,
      hasAttachments: _bodyStructureHasAttachments(m),
      size: m.size ?? 0,
      signal: isReport(m)
          ? MailSignal.report
          : MailClassifier.signalOf(fromEmail: fromEmail, subject: cleanSubject, headers: headers),
      listUnsubscribe: headers['list-unsubscribe'],
      listUnsubscribePost: headers['list-unsubscribe-post'],
      inReplyTo: _firstId(env?.inReplyTo ?? m.getHeaderValue('in-reply-to')),
      references: parseMessageIds(headers['references']),
      readReceiptRequested: headers['disposition-notification-to'] != null,
      readReceiptHandled: m.isReadReceiptSent,
      authHead: MessageSummary.packAuthHead(
        headers['authentication-results'],
        headers['received-spf'],
        (env?.replyTo?.isNotEmpty ?? false) ? env!.replyTo!.first.email : m.getHeaderValue('reply-to'),
      ),
    );
  }

  static final _idPattern = RegExp(r'<[^<>\s]+>');

  /// Liest Message-IDs wie `<a@b> <c@d>` aus einem Header.
  static List<String> parseMessageIds(String? value) =>
      value == null ? const [] : _idPattern.allMatches(value).map((m) => m.group(0)!).toList();

  static String? _firstId(String? value) {
    final ids = parseMessageIds(value);
    return ids.isEmpty ? (value?.trim().isEmpty ?? true ? null : value!.trim()) : ids.first;
  }

  /// Zustell- oder Lesebericht (multipart/report) – nie "von einer Person".
  static bool isReport(MimeMessage m) {
    final fromStructure = m.body?.contentType?.mediaType.sub;
    if (fromStructure != null) return fromStructure == MediaSubtype.multipartReport;
    return m.getHeaderContentType()?.mediaType.sub == MediaSubtype.multipartReport;
  }

  /// Ist das eine Lesebestätigung (MDN)? Dann Original-Message-ID und Leser.
  static ({String messageId, String? reader})? parseReadReceipt(MimeMessage m) {
    final type = m.getHeaderContentType();
    if (type?.mediaType.sub != MediaSubtype.multipartReport) return null;
    final part = m.getPartWithMediaSubtype(MediaSubtype.messageDispositionNotification);
    final text = part?.decodeContentText() ?? part?.mimeData?.toString() ?? '';
    final id = RegExp(r'Original-Message-ID:\s*(<[^>]+>)', caseSensitive: false).firstMatch(text)?.group(1);
    if (id == null) return null;
    final reader = RegExp(r'Final-Recipient:\s*rfc822;\s*(\S+)', caseSensitive: false).firstMatch(text)?.group(1);
    return (messageId: id, reader: reader);
  }

  static bool _bodyStructureHasAttachments(MimeMessage m) {
    try {
      return m.body != null && m.hasAttachments();
    } catch (_) {
      return false;
    }
  }

  static DateTime? _parseInternalDate(String? value) {
    if (value == null) return null;
    try {
      return DateCodec.decodeDate(value);
    } catch (_) {
      return null;
    }
  }

  /// Lesbarer Text für Vorschau und Suche.
  static String plainTextOf(MimeMessage m) {
    final plain = m.decodeTextPlainPart();
    if (plain != null && plain.trim().isNotEmpty) return plain;
    final html = m.decodeTextHtmlPart();
    if (html != null) return htmlToText(html);
    return '';
  }

  static String previewOf(MimeMessage m, {int maxLength = 180}) {
    final text = plainTextOf(m)
        // PGP im Text: verschlüsselten Block nicht als Zeichensalat zeigen
        .replaceAll(RegExp(r'-----BEGIN PGP MESSAGE-----[\s\S]*?(-----END PGP MESSAGE-----|$)'), '🔒')
        // zitierte Zeilen und Signaturtrenner überspringen
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('>'))
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.length <= maxLength ? text : '${cutText(text, maxLength)}…';
  }

  /// Benannte HTML-Zeichen (Latin-1 und Typografie), gleich wie `ENTITIES` im Web.
  static const _entities = <String, int>{'AElig': 198, 'Aacute': 193, 'Acirc': 194, 'Agrave': 192, 'Aring': 197, 'Atilde': 195, 'Auml': 196, 'Ccedil': 199, 'Dagger': 8225, 'ETH': 208, 'Eacute': 201, 'Ecirc': 202, 'Egrave': 200, 'Euml': 203, 'Iacute': 205, 'Icirc': 206, 'Igrave': 204, 'Iuml': 207, 'Ntilde': 209, 'OElig': 338, 'Oacute': 211, 'Ocirc': 212, 'Ograve': 210, 'Oslash': 216, 'Otilde': 213, 'Ouml': 214, 'Scaron': 352, 'THORN': 222, 'Uacute': 218, 'Ucirc': 219, 'Ugrave': 217, 'Uuml': 220, 'Yacute': 221, 'Yuml': 376, 'aacute': 225, 'acirc': 226, 'acute': 180, 'aelig': 230, 'agrave': 224, 'amp': 38, 'aring': 229, 'atilde': 227, 'auml': 228, 'bdquo': 8222, 'brvbar': 166, 'bull': 8226, 'ccedil': 231, 'cedil': 184, 'cent': 162, 'circ': 710, 'copy': 169, 'curren': 164, 'dagger': 8224, 'darr': 8595, 'deg': 176, 'divide': 247, 'eacute': 233, 'ecirc': 234, 'egrave': 232, 'emsp': 8195, 'ensp': 8194, 'eth': 240, 'euml': 235, 'euro': 8364, 'frac12': 189, 'frac14': 188, 'frac34': 190, 'gt': 62, 'harr': 8596, 'hearts': 9829, 'hellip': 8230, 'iacute': 237, 'icirc': 238, 'iexcl': 161, 'igrave': 236, 'iquest': 191, 'iuml': 239, 'laquo': 171, 'larr': 8592, 'ldquo': 8220, 'lrm': 8206, 'lsaquo': 8249, 'lsquo': 8216, 'lt': 60, 'macr': 175, 'mdash': 8212, 'micro': 181, 'middot': 183, 'minus': 8722, 'nbsp': 160, 'ndash': 8211, 'not': 172, 'ntilde': 241, 'oacute': 243, 'ocirc': 244, 'oelig': 339, 'ograve': 242, 'ordf': 170, 'ordm': 186, 'oslash': 248, 'otilde': 245, 'ouml': 246, 'para': 182, 'permil': 8240, 'plusmn': 177, 'pound': 163, 'quot': 34, 'raquo': 187, 'rarr': 8594, 'rdquo': 8221, 'reg': 174, 'rlm': 8207, 'rsaquo': 8250, 'rsquo': 8217, 'sbquo': 8218, 'scaron': 353, 'sect': 167, 'shy': 173, 'sup1': 185, 'sup2': 178, 'sup3': 179, 'szlig': 223, 'thinsp': 8201, 'thorn': 254, 'tilde': 732, 'times': 215, 'trade': 8482, 'uacute': 250, 'uarr': 8593, 'ucirc': 251, 'ugrave': 249, 'uml': 168, 'uuml': 252, 'yacute': 253, 'yen': 165, 'yuml': 255, 'zwj': 8205, 'zwnj': 8204};

  /// Sehr einfache HTML→Text-Umwandlung (für Vorschau/Suche/Zitate).
  static String htmlToText(String html) {
    var t = html
        .replaceAll(RegExp(r'<(script|style|head)[^>]*>[\s\S]*?</\1>',
            caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|tr|li|h[1-6])>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    // Zeichen-Ausdrücke in einem Durchgang (wie htmlToText im Web): &uuml; &thinsp; &#x2713; …
    t = t.replaceAllMapped(
        RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z][a-zA-Z0-9]*);'), (m) {
      final code = m.group(1)!;
      int? cp;
      if (code.startsWith('#x') || code.startsWith('#X')) {
        cp = int.tryParse(code.substring(2), radix: 16);
      } else if (code.startsWith('#')) {
        cp = int.tryParse(code.substring(1));
      } else {
        cp = _entities[code] ?? _entities[code.toLowerCase()];
      }
      if (cp == null || cp < 0 || cp > 0x10ffff) return m.group(0)!;
      if (cp == 160 || cp == 8194 || cp == 8195 || cp == 8201) return ' ';
      if (cp >= 8204 && cp <= 8207) return '';
      return String.fromCharCode(cp);
    });
    return t.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static final _remoteImage = RegExp(
      r'''<img[^>]+src\s*=\s*["']?\s*https?://''',
      caseSensitive: false);
  static final _remoteCss =
      RegExp(r'''url\(\s*["']?\s*https?://''', caseSensitive: false);

  static bool hasRemoteContent(String html) =>
      _remoteImage.hasMatch(html) || _remoteCss.hasMatch(html);

  /// Entfernt Skripte, Event-Handler und – optional – externe Bilder
  /// (Tracking-Pixel). Die eigentliche Darstellung macht die UI.
  static String sanitizeHtml(String html, {required bool allowRemote}) {
    var out = html
        .replaceAll(
            RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<(iframe|object|embed|form)[\s\S]*?(</\1>|/>)',
            caseSensitive: false), '')
        .replaceAll(RegExp(r'''\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)''',
            caseSensitive: false), '')
        .replaceAll(RegExp(r'javascript:', caseSensitive: false), '');
    if (!allowRemote) {
      out = out
          .replaceAllMapped(
              RegExp(r'''(<img[^>]+)src\s*=\s*(["']?)\s*https?://[^"'\s>]*\2''',
                  caseSensitive: false),
              (m) => '${m.group(1)}data-blocked="1"')
          .replaceAll(_remoteCss, 'url(about:blank#')
          // <td background="https://…"> lädt ebenfalls von außen
          .replaceAll(RegExp(r'''\sbackground\s*=\s*(["']?)\s*https?://[^"'\s>]*\1''', caseSensitive: false), '');
    }
    return out;
  }

  static List<MailAttachment> attachmentsOf(MimeMessage m) {
    final result = <MailAttachment>[];
    for (final info in m.findContentInfo(disposition: ContentDisposition.attachment)) {
      result.add(MailAttachment(
        fetchId: info.fetchId,
        fileName: info.fileName ?? 'Anhang',
        mimeType: info.mediaType?.text ?? 'application/octet-stream',
        size: info.size,
        contentId: info.cid,
      ));
    }
    for (final info in m.findContentInfo(disposition: ContentDisposition.inline)) {
      final type = info.mediaType;
      if (type == null || type.top == MediaToptype.text) continue;
      if (type.top == MediaToptype.multipart) continue;
      result.add(MailAttachment(
        fetchId: info.fetchId,
        fileName: info.fileName ?? 'Bild',
        mimeType: type.text,
        size: info.size,
        contentId: info.cid,
        isInline: true,
      ));
    }
    return result;
  }

  /// Ersetzt `cid:`-Verweise durch data:-URLs, damit eingebettete Bilder
  /// ohne Netzwerk angezeigt werden.
  static String inlineCidImages(String html, MimeMessage m) {
    return html.replaceAllMapped(
        RegExp(r'''cid:([^"'\s>)]+)''', caseSensitive: false), (match) {
      final cid = match.group(1)!;
      final part = m.getPartWithContentId(cid) ??
          m.getPartWithContentId('<$cid>');
      final data = part?.decodeContentBinary();
      if (part == null || data == null) return match.group(0)!;
      final type = part.mediaType.text;
      return 'data:$type;base64,${_base64(data)}';
    });
  }

  static String _base64(List<int> data) =>
      MailCodec.base64.encodeData(data, wrap: false);

  static MessageContent contentOf(MessageSummary summary, MimeMessage m,
      {bool allowRemote = false}) {
    var html = m.decodeTextHtmlPart();
    final trust = TrustInfo.analyze(
      header: m.getHeaderValue,
      headerLines: [for (final h in m.headers ?? const <Header>[]) (h.name, (h.value ?? '').replaceAll(RegExp(r'\r?\n[ \t]+'), ' '))],
      html: html,
      text: m.decodeTextPlainPart(),
      from: m.from?.firstOrNull?.email,
      fromName: m.from?.firstOrNull?.personalName,
      subject: m.decodeSubject(),
      replyTo: [for (final a in m.replyTo ?? const <MailAddress>[]) a.email],
      attachments: [for (final a in attachmentsOf(m)) a.fileName],
      extraRisky: _inspectAttachments(m),
    );
    var hasRemote = false;
    final (trackers, scripts) = ProtectStats.count(html);
    if (html != null) {
      hasRemote = hasRemoteContent(html);
      html = inlineCidImages(sanitizeHtml(html, allowRemote: allowRemote), m);
    }
    return MessageContent(
      summary: summary,
      plainText: m.decodeTextPlainPart(),
      html: html,
      attachments: attachmentsOf(m),
      replyTo: toAddresses(m.decodeSender()),
      hasRemoteImages: hasRemote,
      trust: trust,
      trackers: allowRemote ? 0 : trackers,
      scripts: scripts,
      pgp: pgpOf(m),
    );
  }

  /// Teil einer Mail – leere Kennung = die Mail selbst (Mail, die nur aus einem Anhang besteht, z. B. DMARC-Bericht als ZIP).
  /// enough_mail wirft bei getPart('') eine Ausnahme.
  static MimePart? partOf(MimeMessage m, String? fetchId) => (fetchId == null || fetchId.isEmpty) ? m : m.getPart(fetchId);

  /// Safety Check: Inneres von ZIP, Office und PDF ansehen (Programm im Archiv, Makros, Skript)
  static List<String> _inspectAttachments(MimeMessage m) {
    final out = <String>[];
    for (final info in m.findContentInfo(disposition: ContentDisposition.attachment)) {
      final name = info.fileName ?? '';
      if (!RegExp(r'\.(zip|docx?|xlsx?|pptx?|pdf)$', caseSensitive: false).hasMatch(name)) continue;
      if ((info.size ?? 0) > 25000000) continue;
      final data = MimeUtils.partOf(m, info.fetchId)?.decodeContentBinary();
      final hit = TrustInfo.inspectAttachment(name, data);
      if (hit != null) out.add(hit);
    }
    return out;
  }

  /// PGP: verschlüsselten Inhalt (PGP/MIME oder im Text), mitgeschickte öffentliche Schlüssel
  /// und die Autocrypt-Kopfzeile finden – entschlüsselt wird erst in der Ansicht.
  static PgpParts pgpOf(MimeMessage m) {
    const begin = '-----BEGIN PGP MESSAGE-----';
    String? encrypted;
    final keys = <String>[];
    for (final info in m.findContentInfo()) {
      final type = info.mediaType?.text.toLowerCase() ?? '';
      final name = (info.fileName ?? '').toLowerCase();
      final size = info.size ?? 0;
      final pgpLike = type == 'application/octet-stream' || type == 'application/pgp-encrypted' ||
          type == 'application/pgp-keys' || RegExp(r'\.(asc|pgp|gpg)$').hasMatch(name);
      if (!pgpLike || size > 30000000) continue;
      final data = MimeUtils.partOf(m, info.fetchId)?.decodeContentBinary();
      if (data == null) continue;
      final text = utf8.decode(data, allowMalformed: true);
      if (encrypted == null && text.contains(begin)) {
        encrypted = text;
      } else if (data.length < 200000 && text.contains('-----BEGIN PGP PUBLIC KEY BLOCK-----')) {
        keys.add(text);
      }
    }
    // PGP/MIME: der verschlüsselte Teil steht oft ohne Disposition im multipart/encrypted
    if (encrypted == null && m.mediaType.sub == MediaSubtype.multipartEncrypted) {
      for (final p in m.parts ?? const <MimePart>[]) {
        final t = p.decodeContentText();
        if (t != null && t.contains(begin)) {
          encrypted = t;
          break;
        }
      }
    }
    if (encrypted == null) {
      final plain = m.decodeTextPlainPart();
      final hit = plain == null ? null : RegExp(r'-----BEGIN PGP MESSAGE-----[\s\S]*?-----END PGP MESSAGE-----').firstMatch(plain);
      encrypted = hit?.group(0);
    }
    final ac = m.getHeaderValue('autocrypt');
    return PgpParts(
      encrypted: encrypted,
      keys: keys,
      autocrypt: ac != null && ac.length < 20000 ? ac.replaceAll(RegExp(r'\s+'), ' ') : null,
    );
  }

  /// Inhalt einer entschlüsselten PGP-Mail für die Ansicht (Text/HTML und Anhänge im Speicher)
  static MessageContent decryptedContent(MessageContent outer, String mime, PgpSig sig) {
    final m = MimeMessage.parseFromText(mime);
    var html = m.decodeTextHtmlPart();
    if (html != null) html = inlineCidImages(sanitizeHtml(html, allowRemote: false), m);
    final atts = <MailAttachment>[];
    for (final info in m.findContentInfo(disposition: ContentDisposition.attachment)) {
      final data = MimeUtils.partOf(m, info.fetchId)?.decodeContentBinary();
      if (data == null) continue;
      atts.add(MailAttachment(
        fetchId: 'pgp:${info.fetchId}',
        fileName: info.fileName ?? 'Anhang',
        mimeType: info.mediaType?.text ?? 'application/octet-stream',
        size: data.length,
        bytes: data,
      ));
    }
    return MessageContent(
      summary: outer.summary,
      plainText: m.decodeTextPlainPart(),
      html: html,
      attachments: atts,
      replyTo: outer.replyTo,
      trust: outer.trust,
      pgp: outer.pgp,
      pgpSig: sig,
    );
  }
}

/// Kürzt [text] auf höchstens [max] UTF-16-Einheiten, ohne ein Emoji (Ersatzpaar) zu zerteilen.
String cutText(String text, int max) {
  if (text.length <= max) return text;
  var end = max;
  if (end > 0) {
    final c = text.codeUnitAt(end - 1);
    if (c >= 0xD800 && c <= 0xDBFF) end--;
  }
  return text.substring(0, end);
}

/// Entfernt einzelne (kaputte) Ersatzzeichen – Flutter kann solche Texte nicht darstellen.
String wellFormed(String text) {
  final u = text.codeUnits;
  StringBuffer? out;
  for (var i = 0; i < u.length; i++) {
    final c = u[i];
    final hi = c >= 0xD800 && c <= 0xDBFF;
    final lo = c >= 0xDC00 && c <= 0xDFFF;
    final ok = hi ? (i + 1 < u.length && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) : !lo;
    if (!ok) {
      out ??= StringBuffer(String.fromCharCodes(u.sublist(0, i)));
      continue;
    }
    if (out != null) {
      out.writeCharCode(c);
      if (hi) out.writeCharCode(u[++i]);
    } else if (hi) {
      i++;
    }
  }
  return out?.toString() ?? text;
}
