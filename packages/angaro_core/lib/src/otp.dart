/// Bestätigungscode in einer Mail erkennen (Leser-Karte „Bestätigungscode erkannt“, Web 1.0.767 / Build 416).
/// Gleich wie web/lib/otp.ts – gemeinsame Fälle web/test/otp-vectors.json.
class Otp {
  const Otp(this.code, this.shown);

  /// zum Kopieren (ohne Leerzeichen/Bindestrich)
  final String code;

  /// wie in der Mail geschrieben
  final String shown;
}

class OtpDetect {
  static final _key = RegExp(r'(code|codice|c[oó]digo|k[oó]d|kode|код|\bpin\b|\btan\b|\botp\b|passcode|\bpasskod)', caseSensitive: false, unicode: true);
  static final _notKey = RegExp(
      r'(gutschein|rabatt|promo|coupon|voucher|discount|sconto|descuento|desconto|kupon|korting|rabat|qr|bar|post|zip|source|html|country|area|landes|vorwahl|iban|bic|swift|sort|tracking|sendungs|status|error|fehler)[\s-]*$',
      caseSensitive: false);
  static final _cand = RegExp(r'(?<![\p{L}\p{N}€$£.,:/+#-])(\d{3}[ -]\d{3}|\d{4,8}|[A-Z0-9]{6,8})(?![\p{L}\p{N}€$£%]|[.,:/-]\p{N})', unicode: true);
  static final _money = RegExp(r'^\s*(€|eur\b|euro|usd|\$|chf|£|kr\b|zł|zl\b|₴|tl\b|kč)', caseSensitive: false);
  static const _before = 120;
  static const _after = 40;

  static String _strip(String html) => html
      .replaceAll(RegExp(r'<(style|script|head)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<br\s*/?>|</(p|div|tr|td|li|h\d)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r'&nbsp;|&#160;'), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'[ \t]+'), ' ');

  static Otp? detect({String? subject, String? text, String? html}) {
    var body = text != null && text.trim().isNotEmpty ? text : (html != null ? _strip(html) : '');
    if (body.length > 4000) body = body.substring(0, 4000);
    final all = '${subject ?? ''}\n$body';
    final keys = <int>[];
    for (final m in _key.allMatches(all)) {
      final i = m.start;
      if (_notKey.hasMatch(all.substring(i - 14 < 0 ? 0 : i - 14, i))) continue;
      keys..add(i)..add(m.end);
    }
    if (keys.isEmpty) return null;
    for (final m in _cand.allMatches(all)) {
      final shown = m.group(1)!;
      final i = m.start;
      final end = i + shown.length;
      final code = shown.replaceAll(RegExp(r'[ -]'), '');
      final digits = RegExp(r'^\d+$').hasMatch(code);
      if (!digits && !(RegExp(r'\d').hasMatch(code) && RegExp(r'[A-Z]').hasMatch(code))) continue;
      if (RegExp(r'^(19|20)\d\d$').hasMatch(code)) continue;
      if (_money.hasMatch(all.substring(end, end + 6 > all.length ? all.length : end + 6))) continue;
      if (RegExp(r'[€$£]\s*$').hasMatch(all.substring(i - 3 < 0 ? 0 : i - 3, i))) continue;
      var near = false;
      for (var k = 0; k < keys.length; k += 2) {
        final ks = keys[k], ke = keys[k + 1];
        if ((ke <= i && i - ke <= _before) || (ks >= end && ks - end <= _after)) {
          near = true;
          break;
        }
      }
      if (near) return Otp(code, shown);
    }
    return null;
  }
}
