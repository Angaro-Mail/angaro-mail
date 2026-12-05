import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import 'mime_utils.dart';
import 'models.dart';
import 'pgp.dart';
import 'l10n.dart';

/// Baut MIME-Nachrichten aus [OutgoingMessage] (inkl. Antwort/Weiterleitung).
class MessageComposer {
  MessageComposer._();

  static String get replyPrefix => CoreText.current.replyPrefix;
  static String get forwardPrefix => CoreText.current.forwardPrefix;

  /// Anfang von Zitat bzw. Weiterleitung – in allen unterstützten Sprachen.
  static const quoteMarkers = [
    '\n\nAm ', '\n\nOn ', '\n\n---------- Weitergeleitete Nachricht', '\n\n---------- Forwarded message',
  ];

  /// Vorbelegung für den Editor bei Antworten/Weiterleiten.
  static ({List<Address> to, List<Address> cc, String subject, String quote})
      prefill({
    required ComposeMode mode,
    required Account account,
    required MessageSummary original,
    required MessageContent content,
  }) {
    final own = account.email.toLowerCase();
    final subject = switch (mode) {
      ComposeMode.reply || ComposeMode.replyAll =>
        _prefixed(original.subject, replyPrefix, const ['re:', 'aw:', 'antw:']),
      ComposeMode.forward =>
        _prefixed(original.subject, forwardPrefix, const ['fwd:', 'fw:', 'wg:']),
      ComposeMode.newMessage => original.subject,
    };
    var to = <Address>[];
    var cc = <Address>[];
    if (mode == ComposeMode.reply || mode == ComposeMode.replyAll) {
      to = content.replyTo.isNotEmpty ? [...content.replyTo] : [original.from];
      // Antwort auf eigene gesendete Mail → an ursprüngliche Empfänger
      if (to.every((a) => a.email.toLowerCase() == own)) to = [...original.to];
      if (mode == ComposeMode.replyAll) {
        cc = {...original.to, ...original.cc}
            .where((a) => a.email.toLowerCase() != own && !to.contains(a))
            .toList();
      }
    }
    final quote = mode == ComposeMode.forward
        ? forwardHeader(original, content)
        : replyQuote(original, content);
    return (to: to, cc: cc, subject: subject, quote: quote);
  }

  static String _prefixed(String subject, String prefix, List<String> known) {
    final lower = subject.toLowerCase();
    if (known.any(lower.startsWith)) return subject;
    return '$prefix$subject';
  }

  static String _bodyText(MessageContent c) {
    final plain = c.plainText;
    if (plain != null && plain.trim().isNotEmpty) return plain.trim();
    return c.html == null ? '' : MimeUtils.htmlToText(c.html!);
  }

  static String formatDate(DateTime d) => CoreText.current.dateTime(d);

  static String replyQuote(MessageSummary o, MessageContent c) {
    final quoted = _bodyText(c).split('\n').map((l) => '> $l').join('\n');
    return '\n\n${CoreText.current.quoteHeader(formatDate(o.date), o.from.toString())}\n$quoted';
  }

  static String forwardHeader(MessageSummary o, MessageContent c) {
    final t = CoreText.current;
    final b = StringBuffer()
      ..writeln()
      ..writeln()
      ..writeln(t.forwardTitle)
      ..writeln('${t.from}: ${o.from}')
      ..writeln('${t.date}: ${formatDate(o.date)}')
      ..writeln('${t.subject}: ${o.subject}')
      ..writeln('${t.to}: ${o.to.join(', ')}');
    if (o.cc.isNotEmpty) b.writeln('${t.cc}: ${o.cc.join(', ')}');
    b
      ..writeln()
      ..write(_bodyText(c));
    return b.toString();
  }

  /// Erzeugt die zu sendende MIME-Nachricht.
  ///
  /// [original] ist die vollständige Bezugsnachricht (Antwort/Weiterleitung);
  /// bei Weiterleitungen werden deren Anhänge übernommen.
  static MimeMessage build(
    Account account,
    OutgoingMessage msg, {
    MimeMessage? original,
    String? footer,
  }) {
    final from = MailAddress(account.displayName, account.email);
    final MessageBuilder builder;
    if (original != null &&
        (msg.mode == ComposeMode.reply || msg.mode == ComposeMode.replyAll)) {
      // Setzt In-Reply-To / References korrekt.
      builder = MessageBuilder.prepareReplyToMessage(original, from,
          replyAll: msg.mode == ComposeMode.replyAll);
    } else {
      builder = MessageBuilder();
    }
    builder
      ..from = [from]
      ..to = msg.to.map(MimeUtils.toMailAddress).toList()
      ..cc = msg.cc.isEmpty ? null : msg.cc.map(MimeUtils.toMailAddress).toList()
      ..bcc = msg.bcc.isEmpty ? null : msg.bcc.map(MimeUtils.toMailAddress).toList()
      ..subject = msg.subject;
    if (msg.requestReadReceipt) builder.requestReadReceipt(recipient: from);
    // Autocrypt (wie im Webmailer): eigener öffentlicher Schlüssel für verschlüsselte Antworten
    final ac = msg.autocrypt;
    if (ac != null && ac.isNotEmpty) {
      builder.setHeader('Autocrypt', Pgp.autocryptHeader(account.email, ac.replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '')));
    }
    // PGP/MIME (RFC 3156): Inhalt wurde schon verschlüsselt, hier nur verpackt
    final pgp = msg.pgpEncrypted;
    if (pgp != null) {
      builder.setContentType(MediaSubtype.multipartEncrypted.mediaType, parameters: {'protocol': '"application/pgp-encrypted"'});
      builder.addText('Version: 1\r\n',
          mediaType: MediaSubtype.applicationPgpEncrypted.mediaType, transferEncoding: TransferEncoding.sevenBit)
        .addHeader('Content-Description', 'PGP/MIME version identification');
      builder.addText(pgp.replaceAll(RegExp(r'\r?\n'), '\r\n'),
          mediaType: MediaType.fromText('application/octet-stream; name="encrypted.asc"'),
          transferEncoding: TransferEncoding.sevenBit,
          disposition: ContentDispositionHeader.from(ContentDisposition.inline, filename: 'encrypted.asc'))
        .addHeader('Content-Description', 'OpenPGP encrypted message');
      return builder.buildMimeMessage();
    }

    var body = msg.body;
    final sigHtml = msg.signatureHtml?.trim();
    final bodyHtml = msg.bodyHtml?.trim();
    if ((sigHtml != null && sigHtml.isNotEmpty) || (bodyHtml != null && bodyHtml.isNotEmpty)) {
      return _buildHtml(builder, msg, sigHtml, original: original, footer: footer);
    }
    final sig = account.signature;
    if (msg.autoSignature && sig != null && sig.trim().isNotEmpty && !body.contains(sig.trim())) {
      body = _insertSignature(body, sig.trim());
    }
    // Angaro Free: „Gesendet mit Angaro Mail“ nach der Signatur, vor dem Zitat
    if (footer != null && footer.trim().isNotEmpty && !body.contains(footer.trim())) {
      body = _insertBeforeQuote(body, footer.trim());
    }

    final forwarded = <({String name, MediaType type, Uint8List data})>[];
    if (original != null && msg.mode == ComposeMode.forward) {
      for (final info in original.findContentInfo()) {
        final part = MimeUtils.partOf(original, info.fetchId);
        final data = part?.decodeContentBinary();
        if (data == null) continue;
        forwarded.add((
          name: info.fileName ?? 'Anhang',
          type: info.mediaType ?? MediaType.guessFromFileName(info.fileName ?? ''),
          data: data,
        ));
      }
    }

    final hasAttachments = msg.attachments.isNotEmpty || forwarded.isNotEmpty;
    if (!hasAttachments) {
      builder.text = body;
    } else {
      builder.setContentType(MediaSubtype.multipartMixed.mediaType);
      builder.addTextPlain(body);
      for (final a in msg.attachments) {
        final type = a.mimeType != null
            ? MediaType.fromText(a.mimeType!)
            : MediaType.guessFromFileName(a.fileName);
        builder.addBinary(Uint8List.fromList(a.bytes), type, filename: a.fileName);
      }
      for (final f in forwarded) {
        builder.addBinary(f.data, f.type, filename: f.name);
      }
    }
    return builder.buildMimeMessage();
  }

  /// Weitergeleitete Anhänge der Bezugsnachricht
  static List<({String name, MediaType type, Uint8List data})> _forwarded(OutgoingMessage msg, MimeMessage? original) {
    final out = <({String name, MediaType type, Uint8List data})>[];
    if (original == null || msg.mode != ComposeMode.forward) return out;
    for (final info in original.findContentInfo()) {
      final data = MimeUtils.partOf(original, info.fetchId)?.decodeContentBinary();
      if (data == null) continue;
      out.add((
        name: info.fileName ?? 'Anhang',
        type: info.mediaType ?? MediaType.guessFromFileName(info.fileName ?? ''),
        data: data,
      ));
    }
    return out;
  }

  /// Mail mit HTML-Teil – formatierter Text ([OutgoingMessage.bodyHtml]) und/oder gestaltete
  /// Signatur; gleicher Aufbau wie im Webmailer:
  /// Text, Signatur (Bilder als Inline-Anhänge), „Gesendet mit“, Zitat, Lesebestätigung.
  static MimeMessage _buildHtml(
    MessageBuilder builder,
    OutgoingMessage msg,
    String? signatureHtml, {
    MimeMessage? original,
    String? footer,
  }) {
    final body = msg.body;
    var at = body.length;
    for (final m in quoteMarkers) {
      final i = body.indexOf(m);
      if (i >= 0 && i < at) at = i;
    }
    final before = body.substring(0, at).trimRight();
    final after = body.substring(at).trimLeft();
    final hasSig = signatureHtml != null && signatureHtml.trim().isNotEmpty;
    final sig = SignatureHtml.prepare(hasSig ? signatureHtml : '');
    final foot = footer?.trim() ?? '';
    final rich = msg.bodyHtml?.trim();

    final plain = StringBuffer(before);
    if (hasSig) plain.write('\n\n-- \n${MimeUtils.htmlToText(sig.html).trim()}');
    if (foot.isNotEmpty) plain.write('\n\n$foot');
    if (after.isNotEmpty) plain.write('\n\n$after');

    const font = "font-family:-apple-system,'Segoe UI',Roboto,Arial,sans-serif;font-size:15px;line-height:1.5";
    const small = "font-family:-apple-system,'Segoe UI',Roboto,Arial,sans-serif;font-size:12px;color:#8a8f99";
    final html = StringBuffer('<div style="$font">${rich != null && rich.isNotEmpty ? SignatureHtml.clean(rich) : textToHtml(before)}</div>');
    // Ohne sichtbares „-- “ (steht nur in der Textfassung); Klasse wie bei anderen Programmen
    if (hasSig) html.write('<div class="angaro-signature" style="margin-top:16px">${sig.html}</div><div style="clear:both"></div>');
    if (foot.isNotEmpty) html.write('<div style="margin-top:18px;$small">${_esc(foot)}</div>');
    // zitierte/weitergeleitete Mail als eigene Karte
    if (after.isNotEmpty) html.write(quoteCardHtml(after));

    // HTML mit eingebetteten Bildern: multipart/related
    void addHtml(PartBuilder alt) {
      if (sig.images.isEmpty) {
        alt.addTextHtml(html.toString());
        return;
      }
      final related = alt.addPart(mediaSubtype: MediaSubtype.multipartRelated)..addTextHtml(html.toString());
      for (final im in sig.images) {
        related.addBinary(im.data, MediaType.fromText(im.type),
            filename: im.filename,
            disposition: ContentDispositionHeader.from(ContentDisposition.inline, filename: im.filename, size: im.data.length))
          .setHeader('Content-ID', '<${im.cid}>');
      }
    }

    final forwarded = _forwarded(msg, original);
    if (msg.attachments.isEmpty && forwarded.isEmpty) {
      builder.setContentType(MediaSubtype.multipartAlternative.mediaType);
      builder.addTextPlain(plain.toString());
      addHtml(builder);
    } else {
      builder.setContentType(MediaSubtype.multipartMixed.mediaType);
      final alt = builder.addPart(mediaSubtype: MediaSubtype.multipartAlternative)..addTextPlain(plain.toString());
      addHtml(alt);
      for (final a in msg.attachments) {
        final type = a.mimeType != null ? MediaType.fromText(a.mimeType!) : MediaType.guessFromFileName(a.fileName);
        builder.addBinary(Uint8List.fromList(a.bytes), type, filename: a.fileName);
      }
      for (final f in forwarded) {
        builder.addBinary(f.data, f.type, filename: f.name);
      }
    }
    return builder.buildMimeMessage();
  }

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  /// Text als HTML (Zeilenumbrüche bleiben erhalten)
  static String textToHtml(String text) => _esc(text).replaceAll('\r\n', '\n').replaceAll('\n', '<br>');

  /// Zitat-Tiefe einer Zeile („> > Text“ = 2)
  static int quoteDepth(String line) {
    final m = RegExp(r'^(?:[ \t]*>)+').firstMatch(line);
    return m == null ? 0 : '>'.allMatches(m[0]!).length;
  }

  static String _unquote(String line, int n) {
    var s = line;
    for (var k = 0; k < n; k++) {
      s = s.replaceFirst(RegExp(r'^[ \t]*> ?'), '');
    }
    return s;
  }

  static const _quoteStyle = 'margin:8px 0;padding:6px 0 6px 14px;border-left:3px solid #d6d1ea;color:#5b6170';

  /// Text mit Zitatzeilen („> …“) als verschachtelte blockquote-Ebenen (inline gestaltet) – wie textToHtml im Webmailer
  static String quotedTextToHtml(String text) {
    final out = StringBuffer();
    var depth = 0;
    var line = false;
    for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
      final d = quoteDepth(raw);
      if (d != depth) {
        while (depth < d) {
          out.write('<blockquote style="$_quoteStyle">');
          depth++;
        }
        while (depth > d) {
          out.write('</blockquote>');
          depth--;
        }
        line = false;
      }
      if (line) out.write('<br>');
      out.write(_esc(_unquote(raw, d)));
      line = true;
    }
    while (depth-- > 0) {
      out.write('</blockquote>');
    }
    return out.toString();
  }

  /// Karte für die zitierte bzw. weitergeleitete Mail: Kopfzeile („Am … schrieb …:“) klein, darunter der Text.
  /// `clear:both`, damit sie nie neben einer Signatur mit schwebendem Logo steht – wie quoteCardHtml im Webmailer.
  static String quoteCardHtml(String text) {
    final lines = text.replaceFirst(RegExp(r'^\s+'), '').replaceAll('\r\n', '\n').split('\n');
    final head = <String>[];
    while (lines.isNotEmpty && lines.first.trim().isNotEmpty && quoteDepth(lines.first) == 0 && head.length < 8) {
      head.add(lines.removeAt(0));
    }
    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
    final depths = [for (final l in lines) if (l.trim().isNotEmpty) quoteDepth(l)];
    final base = depths.isEmpty ? 0 : depths.reduce((a, b) => a < b ? a : b);
    final body = [for (final l in lines) base > 0 ? _unquote(l, base) : l].join('\n').trimRight();
    const card = 'clear:both;margin-top:24px;padding:14px 18px;border:1px solid #e6e3f1;border-radius:14px;background:#faf9fd;'
        "font-family:-apple-system,'Segoe UI',Roboto,Arial,sans-serif;font-size:14px;line-height:1.5;color:#3d4452";
    final out = StringBuffer('<div class="angaro-quote" style="$card">');
    if (head.isNotEmpty) {
      out.write('<div style="font-size:12px;color:#7a7f8c;margin-bottom:${body.isEmpty ? 0 : 10}px">${head.map(_esc).join('<br>')}</div>');
    }
    if (body.isNotEmpty) out.write('<div>${quotedTextToHtml(body)}</div>');
    out.write('</div>');
    return out.toString();
  }

  static String _insertBeforeQuote(String body, String text) {
    for (final marker in quoteMarkers) {
      final i = body.indexOf(marker);
      if (i >= 0) return '${body.substring(0, i).trimRight()}\n\n$text\n\n${body.substring(i)}';
    }
    return '${body.trimRight()}\n\n$text';
  }

  /// Signatur vor dem Zitat einfügen ("-- " ist der Standard-Trenner).
  static String _insertSignature(String body, String signature) {
    for (final marker in quoteMarkers) {
      final i = body.indexOf(marker);
      if (i >= 0) {
        return '${body.substring(0, i)}\n\n-- \n$signature${body.substring(i)}';
      }
    }
    return '$body\n\n-- \n$signature';
  }
}

/// Gestaltete Signatur aus dem Webmailer für den Versand vorbereiten: Skripte und
/// Ereignis-Attribute entfernen, eingebettete Bilder (data:) als Inline-Anhänge (cid:).
class SignatureHtml {
  SignatureHtml._(this.html, this.images);

  final String html;
  final List<({String cid, String type, String filename, Uint8List data})> images;

  static final _drop = RegExp(r'<(script|style|iframe|object|embed|form|link|meta)\b[^>]*>(?:[\s\S]*?</\1\s*>)?', caseSensitive: false);
  static final _events = RegExp(r"""\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)""", caseSensitive: false);
  static final _jsLinks = RegExp(r"""(href|src)\s*=\s*(["'])\s*(?:javascript|vbscript):[^"']*\2""", caseSensitive: false);
  static final _dataImg = RegExp(r"""src\s*=\s*(["'])data:(image/(?:png|jpe?g|gif|webp));base64,([A-Za-z0-9+/=\s]+)\1""", caseSensitive: false);

  /// Bereinigt (ohne Skripte, Ereignisse, javascript:-Links), Bilder bleiben eingebettet – für Vorschauen.
  static String clean(String raw) {
    final html = raw.length > 2000000 ? raw.substring(0, 2000000) : raw;
    return html.replaceAll(_drop, '').replaceAll(_events, '').replaceAllMapped(_jsLinks, (m) => '${m[1]}="#"');
  }

  static SignatureHtml prepare(String raw) {
    var html = clean(raw);
    final images = <({String cid, String type, String filename, Uint8List data})>[];
    final stamp = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    html = html.replaceAllMapped(_dataImg, (m) {
      final Uint8List data;
      try {
        data = base64Decode(m[3]!.replaceAll(RegExp(r'\s'), ''));
      } catch (_) {
        return m[0]!;
      }
      final type = m[2]!.toLowerCase();
      final n = images.length + 1;
      final cid = 'sig$n.$stamp@angaro';
      final ext = type.split('/').last.replaceAll('jpeg', 'jpg');
      images.add((cid: cid, type: type, filename: 'signatur-$n.$ext', data: data));
      return 'src="cid:$cid"';
    });
    return SignatureHtml._(html, images);
  }
}
