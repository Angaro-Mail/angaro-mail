// Eigene Farben (Design, Pro): frei gewählte Schaltflächen- und Spaltenfarbe – immer lesbar halten.
// Gleiche Regeln wie im Webmailer (web/lib/colors.ts), geprüft mit web/test/color-vectors.json.
import 'dart:math' as math;

final _hex = RegExp(r'^#?([0-9a-fA-F]{6})$');

List<double>? _parse(String v) {
  final m = _hex.firstMatch(v.trim());
  if (m == null) return null;
  final n = int.parse(m.group(1)!, radix: 16);
  return [((n >> 16) & 255).toDouble(), ((n >> 8) & 255).toDouble(), (n & 255).toDouble()];
}

String _toHex(List<double> c) =>
    '#${c.map((x) => x.clamp(0, 255).round().toRadixString(16).padLeft(2, '0')).join()}';

double _lum(List<double> c) {
  double f(double v) {
    final s = v / 255;
    return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]);
}

/// Kontrastverhältnis (WCAG) zweier Farben
double colorContrast(List<double> a, List<double> b) {
  final x = math.max(_lum(a), _lum(b)), y = math.min(_lum(a), _lum(b));
  return (x + 0.05) / (y + 0.05);
}

List<double> _darkenUntil(List<double> c, List<double> against, double min) {
  var cur = c;
  for (var i = 0; i < 40 && colorContrast(cur, against) < min; i++) {
    cur = [cur[0] * 0.94, cur[1] * 0.94, cur[2] * 0.94];
  }
  return [for (final v in cur) v.round().toDouble()];
}

const _white = [255.0, 255.0, 255.0];
const _sideInk = [233.0, 226.0, 212.0]; // #E9E2D4

/// Schaltflächenfarbe: weiße Schrift muss lesbar sein (Kontrast ≥ 3)
String readableAccent(String hex, {String fallback = '#b98535'}) {
  final c = _parse(hex);
  return c == null ? fallback : _toHex(_darkenUntil(c, _white, 3));
}

const _navy = [19.0, 35.0, 58.0]; // #13233A

List<double> _lightenUntil(List<double> c, List<double> against, double min) {
  var cur = c;
  for (var i = 0; i < 40 && colorContrast(cur, against) < min; i++) {
    cur = [for (final v in cur) v + (255 - v) * 0.06];
  }
  return [for (final v in cur) v.round().toDouble()];
}

/// Linke Spalte: Farbe wie gewählt (auch Weiß) – die Schrift passt sich an (siehe [sideIsLight]).
/// Nur Mitteltöne, auf denen weder helle noch dunkle Schrift gut lesbar ist, werden leicht angepasst.
String readableSide(String hex, {String fallback = '#13233a'}) {
  final c = _parse(hex);
  if (c == null) return fallback;
  return _toHex(sideIsLight(hex) ? _lightenUntil(c, _navy, 4.5) : _darkenUntil(c, _sideInk, 4.5));
}

/// Helle linke Spalte → dunkle Schrift und dunkles Logo (was besser lesbar ist: Navy oder die helle Schrift)
bool sideIsLight(String hex) {
  final c = _parse(hex);
  return c != null && colorContrast(c, _navy) > colorContrast(c, _sideInk);
}

/// "#rrggbb" → 0xFFRRGGBB
int hexToArgb(String hex) => 0xFF000000 | int.parse(hex.replaceFirst('#', ''), radix: 16);
