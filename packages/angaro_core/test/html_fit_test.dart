import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('feste Tabellenbreite wird zu „voll, höchstens N“', () {
    final out = fitHtmlForScreen('<table width="100%"><tr><td></td><td width="600"><p>Hallo</p></td><td></td></tr></table>');
    expect(out, contains('style="width:100%;max-width:600px"'));
    expect(out, isNot(contains('width="600"')));
    expect(out, contains('width="100%"'), reason: 'Prozent bleibt');
  });

  test('Inline-Breiten und Mindestbreiten', () {
    final out = fitHtmlForScreen('<div style="width: 640px; min-width:640px; color:red">x</div><span style="width:40px">y</span>');
    expect(out, contains('width:100%;max-width:640px'));
    expect(out, isNot(contains('min-width')));
    expect(out, contains('color:red'));
    expect(out, contains('width:40px'), reason: 'kleine Breiten bleiben');
  });

  test('Bilder werden nie breiter als ihr Platz', () {
    final out = fitHtmlForScreen('<img src="cid:a" width="600" height="200"><img src="cid:b" width="24" height="24">');
    expect(out, contains('width="600"'));
    expect(out, contains('max-width:100%;height:auto'));
    expect(out, contains('height="24"'));
  });

  test('nichts zu tun: Text bleibt unverändert', () {
    const s = '<p>Nur Text</p>';
    expect(fitHtmlForScreen(s), s);
  });

  test('leere Abstandsspalten werden schmal (Stripe-Mails)', () {
    final out = fitHtmlForScreen('<table width="100%"><tr><td width="64" style="min-width:64px">&nbsp;</td>'
        '<td><table width="100%"><tr><td style="width:64px">&nbsp;</td><td><p>Inhalt</p></td><td width="64"> </td></tr></table></td>'
        '<td width="64">&nbsp;</td></tr></table>');
    expect(out, isNot(contains('width="64"')));
    expect(out, isNot(contains('64px')));
    expect('<td'.allMatches(out).length, 2, reason: 'nur die Inhaltszellen bleiben');
    expect(out, contains('<p>Inhalt</p>'));
  });

  test('Zellen mit Inhalt behalten ihre Breite', () {
    final out = fitHtmlForScreen('<table><tr><td width="64"><img src="cid:logo" width="40"></td><td width="64">Text</td></tr></table>');
    expect(out, '<table><tr><td width="64"><img src="cid:logo" width="40"></td><td width="64">Text</td></tr></table>');
  });

  test('Breiten in <style>-Blöcken', () {
    final out = fitHtmlForScreen('<html><head><style>.Content{width:600px !important;min-width:600px}.Icon{width:24px}</style></head><body><p>x</p></body></html>');
    expect(out, contains('width:100%;max-width:600px !important'));
    expect(out, contains('min-width:0'));
    expect(out, contains('width:24px'));
  });

  test('Abstandsbilder (spacer.gif) machen keine Inhaltszelle', () {
    final out = fitHtmlForScreen('<table width="100%"><tr><td width="20"><img src="https://x/spacer.gif" width="20" height="1"></td>'
        '<td><p>Text</p></td><td width="20"><img src="https://x/spacer.gif" width="20" height="1"></td></tr></table>');
    expect('<td'.allMatches(out).length, 1);
  });

  test('Zellen mit echten Bildern bleiben', () {
    final out = fitHtmlForScreen('<table><tr><td><img src="cid:a" width="120" height="120"></td><td>Text</td></tr></table>');
    expect('<td'.allMatches(out).length, 2);
  });

  test('versteckter Vorschautext (Preheader) wird entfernt', () {
    String fit(String h) => fitHtmlForScreen('<html><body>$h<p>Inhalt</p></body></html>');
    for (final h in [
      '<div style="display:none;max-height:0">Beleg für Ihre Zahlung</div>',
      '<span style="display: none !important; mso-hide: all">Beleg für Ihre Zahlung</span>',
      '<div style="max-height:0px; overflow:hidden">Beleg für Ihre Zahlung</div>',
      '<div style="opacity:0;color:transparent">Beleg für Ihre Zahlung</div>',
      '<div style="font-size:1px;line-height:1px;color:#fff">Beleg für Ihre Zahlung</div>',
      '<div hidden>Beleg für Ihre Zahlung</div>',
    ]) {
      final out = fit(h);
      expect(out, isNot(contains('Beleg')), reason: h);
      expect(out, contains('Inhalt'));
    }
  });

  test('per <style>-Klasse versteckt – außer @media blendet sie wieder ein', () {
    final out = fitHtmlForScreen('<html><head><style>.preheader{display:none!important} .mobile{display:none} '
        '@media (max-width:600px){.mobile{display:block!important}}</style></head>'
        '<body><div class="preheader">Vorschau</div><div class="mobile">Handy</div><p>Inhalt</p></body></html>');
    expect(out, isNot(contains('Vorschau')));
    expect(out, contains('Handy'));
    expect(out, contains('Inhalt'));
  });

  test('font-size:0 allein (Abstände zwischen Spalten) bleibt sichtbar', () {
    final out = fitHtmlForScreen('<html><body><div style="font-size:0"><span style="font-size:16px">Text</span></div></body></html>');
    expect(out, contains('Text'));
  });
}
