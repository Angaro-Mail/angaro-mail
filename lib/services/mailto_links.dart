// mailto:-Links aus anderen Apps (Angaro als Standard-Mail-App) → neue Mail mit Empfänger, Betreff und Text.
//
// iPhone/iPad (AppDelegate → MailtoPlugin), Mac (AppDelegate → MailtoBridge) und Android (MainActivity) melden
// den Link über den Kanal „angaro/mailto“: beim Kaltstart per „initial“, danach als „open“.
// Android schickt zusätzlich Betreff/Text/Empfänger, die Apps als Extras mitgeben (ACTION_SENDTO).
import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Inhalt eines mailto:-Links
class MailtoRequest {
  const MailtoRequest({this.to = const [], this.cc = const [], this.bcc = const [], this.subject, this.body});

  final List<Address> to, cc, bcc;
  final String? subject, body;

  /// RFC 6068: mailto:a@x.at,b@y.at?cc=…&subject=…&body=… (Prozent-kodiert, auch unvollständig)
  static MailtoRequest? parse(String? raw, {String? subject, String? body, List<String> to = const []}) {
    if (raw == null || !raw.toLowerCase().startsWith('mailto:')) return null;
    final rest = raw.substring(7);
    final q = rest.indexOf('?');
    final path = q < 0 ? rest : rest.substring(0, q);
    final query = q < 0 ? '' : rest.substring(q + 1);
    String dec(String s) {
      try {
        return Uri.decodeComponent(s.replaceAll('+', '%2B'));
      } catch (_) {
        return s;
      }
    }

    List<Address> list(String s) => [
          for (final p in dec(s).split(RegExp(r'[,;]')))
            if (p.trim().contains('@')) Address(p.trim()),
        ];
    final fields = <String, String>{};
    for (final pair in query.split('&')) {
      if (pair.isEmpty) continue;
      final i = pair.indexOf('=');
      final k = (i < 0 ? pair : pair.substring(0, i)).toLowerCase();
      final v = i < 0 ? '' : pair.substring(i + 1);
      fields[k] = fields.containsKey(k) && (k == 'to' || k == 'cc' || k == 'bcc') ? '${fields[k]},$v' : v;
    }
    final b = fields['body'] == null ? null : dec(fields['body']!).replaceAll('\r\n', '\n');
    return MailtoRequest(
      to: [...list(path), ...list(fields['to'] ?? ''), for (final e in to) if (e.contains('@')) Address(e.trim())],
      cc: list(fields['cc'] ?? ''),
      bcc: list(fields['bcc'] ?? ''),
      subject: fields['subject'] != null ? dec(fields['subject']!) : (subject?.trim().isEmpty ?? true ? null : subject!.trim()),
      body: b ?? (body?.trim().isEmpty ?? true ? null : body),
    );
  }

  static MailtoRequest? fromChannel(Object? args) {
    if (args is String) return parse(args);
    if (args is Map) {
      return parse(args['url'] as String?,
          subject: args['subject'] as String?,
          body: args['body'] as String?,
          to: [for (final e in (args['to'] as List?) ?? const []) '$e']);
    }
    return null;
  }
}

class MailtoLinks {
  MailtoLinks._();

  static const _channel = MethodChannel('angaro/mailto');
  static final _stream = StreamController<MailtoRequest>.broadcast();
  static bool _attached = false;

  static bool get supported => !kIsWeb && (Platform.isIOS || Platform.isMacOS || Platform.isAndroid);

  static Stream<MailtoRequest> get stream {
    if (supported && !_attached) {
      _attached = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'open') {
          final r = MailtoRequest.fromChannel(call.arguments);
          if (r != null) _stream.add(r);
        }
        return null;
      });
    }
    return _stream.stream;
  }

  /// Link, mit dem die App gestartet wurde (einmalig)
  static Future<MailtoRequest?> initial() async {
    if (!supported) return null;
    try {
      return MailtoRequest.fromChannel(await _channel.invokeMethod<Object?>('initial'));
    } catch (_) {
      return null; // ältere Builds ohne Kanal
    }
  }
}
