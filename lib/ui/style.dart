import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';

/// Farben und Schriften wie im Webmailer (web/components/webmail/webmail.css):
/// Navy-Seitenleiste, cremefarbene Flächen, Gold als Akzent, Fraunces für Überschriften.
@immutable
class AngaroColors extends ThemeExtension<AngaroColors> {
  const AngaroColors({
    required this.bg,
    required this.pane,
    required this.side,
    required this.sideInk,
    required this.sideMuted,
    required this.hover,
    required this.sel,
    required this.text,
    required this.sub,
    required this.border,
    required this.chip,
    required this.accent,
    this.sideTint = Colors.white,
    this.glow,
    this.flat = false,
    this.modern = false,
  });

  /// Oberfläche „Modern“ (Einstellungen → Design): ruhiger Grund, Zeilen statt Karten, Akzent nur für Aktionen
  final bool modern;

  /// Zweite Farbe des Seitenhintergrunds (Verlauf), in Design wählbar; null = wie die Primärfarbe
  final Color? glow;

  /// Hintergrund ohne Verlauf (einfarbig)
  final bool flat;

  /// Farbe des Verlaufs im Seitenhintergrund
  Color get backdrop => glow ?? accent;

  AngaroColors withBackdrop({Color? glow, bool flat = false}) => AngaroColors(
        bg: bg, pane: pane, side: side, sideInk: sideInk, sideMuted: sideMuted, hover: hover, sel: sel, text: text, sub: sub,
        border: border, chip: chip, accent: accent, sideTint: sideTint, glow: glow, flat: flat, modern: modern);

  /// „Modern“ hell: fast weißer Grund, weiße Flächen, feine Linien – die Farbwelt nur als Akzent
  static AngaroColors modernLight(Color accent, {Color side = const Color(0xFF1C0D33), bool sideLight = false}) => AngaroColors(
        bg: const Color(0xFFFBFAFC),
        pane: Colors.white,
        side: side,
        sideInk: sideLight ? _darkInk : const Color(0xFFEFE8F7),
        sideMuted: sideLight ? _darkMuted : const Color(0xFFB9AACB),
        sideTint: sideLight ? _darkInk : Colors.white,
        hover: _mix(accent, .05, const Color(0xFFF7F5FA)),
        sel: _mix(accent, .10, Colors.white),
        text: const Color(0xFF17121F),
        sub: const Color(0xFF6E6779),
        border: const Color(0xFFEEEBF2),
        chip: const Color(0xFFF2EFF6),
        accent: accent,
        flat: true,
        modern: true,
      );

  /// „Modern“ dunkel: fast schwarzes Violett (passend zur Farbwelt getönt)
  static AngaroColors modernDark(Color accent, {bool pureBlack = false, Color side = const Color(0xFF1C0D33), bool sideLight = false}) {
    final bg = pureBlack ? Colors.black : _mix(side, .30, const Color(0xFF09060F));
    final pane = pureBlack ? const Color(0xFF0A0A0A) : _mix(side, .45, const Color(0xFF110C19));
    return AngaroColors(
      bg: bg,
      pane: pane,
      side: pureBlack ? Colors.black : Color.lerp(side, Colors.black, .35)!,
      sideInk: sideLight ? _darkInk : const Color(0xFFEFE8F7),
      sideMuted: sideLight ? const Color(0xFF2B3647) : const Color(0xFFB9AACB),
      sideTint: sideLight ? _darkInk : Colors.white,
      hover: _mix(accent, .08, pane),
      sel: _mix(accent, .18, pane),
      text: const Color(0xFFF4F0F8),
      sub: const Color(0xFFA79FB4),
      border: _mix(Colors.white, .07, bg),
      chip: _mix(Colors.white, .06, bg),
      accent: Color.lerp(accent, Colors.white, .12)!,
      flat: true,
      modern: true,
    );
  }

  final Color bg, pane, side, sideInk, sideMuted, hover, sel, text, sub, border, chip, accent;

  /// Grundton für Hover/Auswahl/Linien in der linken Spalte: Weiß auf dunkler, Navy auf heller Spalte
  final Color sideTint;

  /// Helle linke Spalte (eigene Farben, z. B. Weiß): dunkle Schrift und dunkles Logo
  bool get sideLight => sideTint != Colors.white;

  /// Kräftige Fläche für Hauptschaltflächen (mit weißer Schrift): sonst die Spaltenfarbe, bei heller Spalte Navy
  Color get strong => sideLight ? const Color(0xFF13233A) : side;

  /// Schrift auf der Primärfarbe: weiß, bei sehr hellen Farben dunkel
  Color get onAccent => accent.computeLuminance() > .6 ? const Color(0xFF13233A) : Colors.white;

  /// Linke Spalte je Farbwelt: tiefer Ton passend zur Akzentfarbe (wie PALETTE_SIDES im Webmailer)
  static const sides = <String, Color>{
    'angaro': Color(0xFF1C0D33), // tiefes Pflaumen-Lila zum Logo (Dezember 2026)
    'gold': Color(0xFF13233A), // klassisch: Navy mit Gold
    'wald': Color(0xFF10291F),
    'sonnenuntergang': Color(0xFF2E1B16),
    'traube': Color(0xFF1E1733),
    'kirsche': Color(0xFF2B1520),
    'graphit': Color(0xFF1D2228),
    // helle linke Spalte (dunkle Schrift)
    'wolke': Color(0xFFEEEBFB),
    'salbei': Color(0xFFE5F0EA),
    'sand': Color(0xFFF2EBDF),
    'rose': Color(0xFFF7E8EE),
  };

  /// Akzentfarben je Farbwelt (wie PALETTES im Webmailer)
  static const accents = <String, Color>{
    'angaro': Color(0xFFB517E0), // Magenta-Violett aus dem Logo („mail“)
    'gold': Color(0xFFB98535),
    'wald': Color(0xFF1D9E75),
    'sonnenuntergang': Color(0xFFE8693C),
    'traube': Color(0xFF7E57C2),
    'kirsche': Color(0xFFD4537E),
    'graphit': Color(0xFF5F6B7A),
    'wolke': Color(0xFF6247FF),
    'salbei': Color(0xFF1A8A66),
    'sand': Color(0xFFA8742A),
    'rose': Color(0xFFC7466F),
  };

  static const _darkInk = Color(0xFF13233A), _darkMuted = Color(0xFF4F5A6B);

  /// Mischung wie CSS color-mix: [p] Anteil von [a] in [b]
  static Color _mix(Color a, double p, Color b) => Color.lerp(b, a, p)!;

  /// tinted: Flächen in der Farbwelt getönt (jede Farbwelt außer Angaro-Navy) – wie im Webmailer
  static AngaroColors light(Color accent, {Color side = const Color(0xFF13233A), bool sideLight = false, bool tinted = false}) => tinted
      ? AngaroColors(
          bg: _mix(accent, .10, const Color(0xFFF6F4EF)),
          pane: _mix(accent, .03, const Color(0xFFFFFEFB)),
          side: side,
          sideInk: sideLight ? _darkInk : const Color(0xFFE9E2D4),
          sideMuted: sideLight ? _darkMuted : const Color(0xFF9FA8B8),
          sideTint: sideLight ? _darkInk : Colors.white,
          hover: _mix(accent, .11, const Color(0xFFF7F5F0)),
          sel: _mix(accent, .20, const Color(0xFFFFFEFB)),
          text: const Color(0xFF13233A),
          sub: const Color(0xFF5F6979),
          border: _mix(accent, .18, const Color(0xFFE7E3DB)),
          chip: _mix(accent, .06, const Color(0xFFFCFBF8)),
          accent: accent,
        )
      : AngaroColors(
        bg: const Color(0xFFF6F1E7),
        pane: const Color(0xFFFFFDF9),
        side: side,
        sideInk: sideLight ? _darkInk : const Color(0xFFE9E2D4),
        sideMuted: sideLight ? _darkMuted : const Color(0xFF9FA8B8),
        sideTint: sideLight ? _darkInk : Colors.white,
        hover: const Color(0xFFF3ECDF),
        sel: const Color(0xFFF6E9D2),
        text: const Color(0xFF13233A),
        sub: const Color(0xFF5F6979),
        border: const Color(0xFFE8DFCF),
        chip: const Color(0xFFFBF7EF),
        accent: accent,
      );

  static AngaroColors dark(Color accent, {bool pureBlack = false, Color side = const Color(0xFF13233A), bool sideLight = false, bool tinted = false}) => pureBlack
      ? AngaroColors(
          bg: Colors.black,
          pane: const Color(0xFF050505),
          side: Colors.black,
          sideInk: const Color(0xFFE9E2D4),
          sideMuted: const Color(0xFF9FA8B8),
          hover: const Color(0xFF121212),
          sel: const Color(0xFF1B1B1B),
          text: const Color(0xFFECE5D8),
          sub: const Color(0xFF9AA4B5),
          border: const Color(0xFF1D1D1D),
          chip: const Color(0xFF0C0C0C),
          accent: accent,
        )
      : tinted
          ? AngaroColors(
              bg: _mix(side, .40, const Color(0xFF0A0D12)),
              pane: _mix(side, .32, const Color(0xFF0F131A)),
              side: Color.lerp(side, Colors.black, .45)!,
              sideInk: sideLight ? _darkInk : const Color(0xFFE9E2D4),
              sideMuted: sideLight ? const Color(0xFF2B3647) : const Color(0xFF9FA8B8),
              sideTint: sideLight ? _darkInk : Colors.white,
              hover: _mix(accent, .12, _mix(side, .32, const Color(0xFF0F131A))),
              sel: _mix(accent, .22, _mix(side, .32, const Color(0xFF0F131A))),
              text: const Color(0xFFECE5D8),
              sub: const Color(0xFF9AA4B5),
              border: _mix(accent, .14, _mix(side, .40, const Color(0xFF1A1F29))),
              chip: _mix(side, .36, const Color(0xFF12161E)),
              accent: accent,
            )
      : AngaroColors(
          bg: const Color(0xFF0C1626),
          pane: const Color(0xFF111D30),
          // derselbe Ton wie hell, nur tiefer (Navy ergibt wie bisher #0A1220)
          side: Color.lerp(side, Colors.black, .45)!,
          sideInk: sideLight ? _darkInk : const Color(0xFFE9E2D4),
          sideMuted: sideLight ? const Color(0xFF2B3647) : const Color(0xFF9FA8B8),
          sideTint: sideLight ? _darkInk : Colors.white,
          hover: const Color(0xFF17263D),
          sel: const Color(0xFF233554),
          text: const Color(0xFFECE5D8),
          sub: const Color(0xFF9AA4B5),
          border: const Color(0xFF1E2D45),
          chip: const Color(0xFF16243A),
          accent: accent,
        );

  static AngaroColors of(BuildContext context) => Theme.of(context).extension<AngaroColors>()!;

  /// Eigene Farbe für eine Spalte (Liste oder Lesen): Fläche, Schrift, Karten und Rahmen daraus – wie im Webmailer
  AngaroColors column(Color c, {required bool dark}) {
    final col = dark ? _mix(c, .26, const Color(0xFF0F131A)) : c;
    final ink = dark || col.computeLuminance() <= .18 ? const Color(0xFFECE5D8) : const Color(0xFF13233A);
    return AngaroColors(
      bg: bg, side: side, sideInk: sideInk, sideMuted: sideMuted, sideTint: sideTint, accent: accent,
      pane: col,
      text: ink,
      sub: _mix(ink, .68, col),
      chip: _mix(ink, .08, col),
      hover: _mix(ink, .12, col),
      sel: _mix(accent, .22, col),
      border: _mix(ink, .18, col),
      // Hintergrund-Verlauf (Design → Hintergrund) bleibt auch mit eigener Spaltenfarbe erhalten
      glow: glow,
      flat: flat,
      modern: modern,
    );
  }

  @override
  AngaroColors copyWith() => this;

  @override
  AngaroColors lerp(ThemeExtension<AngaroColors>? other, double t) {
    if (other is! AngaroColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AngaroColors(
      bg: l(bg, other.bg), pane: l(pane, other.pane), side: l(side, other.side), sideInk: l(sideInk, other.sideInk),
      sideMuted: l(sideMuted, other.sideMuted), hover: l(hover, other.hover), sel: l(sel, other.sel),
      text: l(text, other.text), sub: l(sub, other.sub), border: l(border, other.border), chip: l(chip, other.chip),
      accent: l(accent, other.accent), sideTint: t < .5 ? sideTint : other.sideTint,
      glow: Color.lerp(glow ?? accent, other.glow ?? other.accent, t), flat: t < .5 ? flat : other.flat, modern: t < .5 ? modern : other.modern,
    );
  }
}

/// Schriften: Manrope für Text, Fraunces für Überschriften (Ukrainisch: Manrope, Fraunces hat kein Kyrillisch).
const sansFont = 'Manrope';

/// Gewählte Überschrift-Schrift (Einstellungen → Design, Pro); setzt das Theme (app.dart) bei jedem Aufbau.
String headingFontId = 'fraunces';
const _headingFamilies = {
  'roboto': 'HeadingRoboto', 'opensans': 'HeadingOpenSans', 'notosans': 'HeadingNotoSans', 'ubuntu': 'HeadingUbuntu',
  'quicksand': 'HeadingQuicksand', 'titillium': 'HeadingTitilliumWeb', 'comfortaa': 'HeadingComfortaa',
};

/// Familie einer Überschrift-Schrift (für die Vorschau in den Einstellungen)
String headingFamilyOf(String id) => _headingFamilies[id] ?? 'Fraunces';

String get serifFont => _headingFamilies[headingFontId] ?? (Tr.lang == 'uk' ? 'Manrope' : 'Fraunces');

/// Abschnitts-Überschriften („Darstellung“, „Farbwelt“ …): bisher Manrope, mit eigener Schrift in dieser
String? get labelFont => _headingFamilies[headingFontId];

/// Große Überschrift wie „Alle Posteingänge“ im Webmailer.
TextStyle serif(double size, {Color? color, FontWeight weight = FontWeight.w600}) => TextStyle(
    fontFamily: serifFont,
    // Quicksand und Titillium haben kein Kyrillisch → fehlende Zeichen aus Manrope
    fontFamilyFallback: const [sansFont],
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: 1.15,
    letterSpacing: headingFontId == 'fraunces' ? -0.2 : 0);
