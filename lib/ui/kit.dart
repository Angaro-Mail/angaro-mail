import 'package:material_ui/material_ui.dart';

import '../services/haptics.dart';
import '../l10n/tr.dart';
import 'style.dart';
import '../app.dart' show AppScope;
import '../services/frame_stats.dart' show listScrolling;
export '../services/frame_stats.dart' show listScrolling;

/// Bausteine im Stil des Webmailers (angaro.io/mail): Karten, Schaltflächen als Pillen,
/// goldene Überzeilen, Schalter-Zeilen, Fenster mit Navigationsspalte.
/// Vorlage für alle Apps ist die Webapp – hier liegt ihr Aussehen für Flutter.

bool _dark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

/// Karte wie `.card` auf angaro.io: Papier, feine Linie, große Rundung.
class AngaroCard extends StatelessWidget {
  const AngaroCard({super.key, required this.child, this.padding = const EdgeInsets.all(24)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: a.pane,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: a.border),
        boxShadow: _dark(context) || a.calm
            ? null
            : [BoxShadow(color: const Color(0xFF13233A).withValues(alpha: .05), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: child,
    );
  }
}

/// Goldene Überzeile in Großbuchstaben („ANGEMELDET ALS“, „DEIN PLAN“).
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: TextStyle(color: AngaroColors.of(context).accent, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2),
      );
}

/// Überschrift einer Karte (Manrope fett) bzw. groß in Fraunces.
class CardTitle extends StatelessWidget {
  const CardTitle(this.text, {super.key, this.big = false});

  final String text;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Text(text,
        style: big
            ? serif(30, color: a.text)
            : serif(19, color: a.text, weight: FontWeight.w700));
  }
}

enum PillKind { primary, gold, ghost, danger, alert }

/// Schaltfläche als Pille wie im Webmailer (Navy, Gold, hell umrandet, rot umrandet).
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = PillKind.ghost,
    this.busy = false,
    this.small = false,
    this.expand = false,
    this.start = false,
  });

  /// volle Breite, Inhalt mittig (untereinander gestapelte Schaltflächen)
  final bool expand;
  /// bei volle Breite: Symbol und Text linksbündig (PEYK-Schaltflächen am Handy)
  final bool start;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final PillKind kind;
  final bool busy;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    // in einer gestapelten PillGroup (Handy): volle Breite, linksbündig
    final stacked = context.dependOnInheritedWidgetOfExactType<_PillStack>() != null;
    final expand = this.expand || stacked;
    final start = this.start || stacked;
    final (bg, fg, border) = switch (kind) {
      PillKind.primary => (a.accent, a.onAccent, Colors.transparent),
      PillKind.gold => (a.accent, a.onAccent, Colors.transparent),
      PillKind.ghost => (a.pane, a.text, a.border),
      PillKind.danger => (a.pane, const Color(0xFFB4412B), const Color(0xFFF0C9BF)),
      PillKind.alert => (const Color(0xFFB4412B), Colors.white, Colors.transparent),
    };
    final h = small ? 36.0 : 44.0;
    // Ruhig: eckig, ohne Schatten und ohne Symbol neben dem Text
    final calm = a.calm;
    final OutlinedBorder shape = calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: border)) : StadiumBorder(side: BorderSide(color: border));
    // PEYK-Stern (auto_awesome) bleibt auch bei Ruhig
    final showIcon = icon != null && (!calm || icon == Icons.auto_awesome || icon == Icons.auto_awesome_rounded);
    final enabled = onPressed != null && !busy;
    return Opacity(
      opacity: enabled || busy ? 1 : .5,
      child: Material(
        color: bg,
        shape: shape,
        elevation: !calm && (kind == PillKind.primary || kind == PillKind.gold || kind == PillKind.alert) ? 2 : 0,
        shadowColor: bg.withValues(alpha: .35),
        child: InkWell(
          customBorder: shape,
          onTap: enabled ? onPressed : null,
          child: Container(
            height: h,
            padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20),
            child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: start ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              if (busy)
                SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
              else if (showIcon)
                Icon(icon, size: small ? 16 : 18, color: fg),
              if (busy || showIcon) const SizedBox(width: 8),
              Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: small ? 14 : 15)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Gruppe von Schaltflächen: breit nebeneinander (Wrap), am Handy (< 520 px) gleich breit
/// untereinander mit linksbündigem Text – wie Webmailer `.row.acts`/`.btns` in schmalen Ansichten.
/// Inhalt animiert auf- und zuklappen (PEYK, Safety Check im Leser; wie Webmailer lib/fold.ts)
class Fold extends StatefulWidget {
  const Fold({super.key, required this.open, required this.child});
  final bool open;
  final Widget child;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), value: widget.open ? 1 : 0);
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(Fold old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = widget.open ? 1 : 0;
    } else {
      widget.open ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) => _c.value == 0 && !widget.open
            ? const SizedBox(width: double.infinity)
            : ClipRect(child: Align(alignment: Alignment.topCenter, heightFactor: _a.value, child: child)),
        child: widget.child,
      );
}

/// Plus/Minus zum Auf- und Zuklappen (PEYK, Safety Check): dreht sich und der senkrechte Strich schrumpft (wie Webmailer .pm-tog)
class PlusMinus extends StatelessWidget {
  const PlusMinus({super.key, required this.open, this.color, this.size = 18});
  final bool open;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final col = color ?? IconTheme.of(context).color ?? Colors.grey;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Transform.rotate(
        angle: v * 3.14159265 / 2,
        child: CustomPaint(size: Size.square(size), painter: _PlusMinusPainter(v, col)),
      ),
    );
  }
}

class _PlusMinusPainter extends CustomPainter {
  _PlusMinusPainter(this.v, this.color);
  final double v;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..color = color..strokeWidth = s.width * .11..strokeCap = StrokeCap.round;
    final c = s.center(Offset.zero);
    final h = s.width * .36;
    // waagrecht (wird durch die Drehung senkrecht) schrumpft, der andere bleibt als „–“
    canvas.drawLine(c.translate(-h * (1 - v), 0), c.translate(h * (1 - v), 0), p);
    canvas.drawLine(c.translate(0, -h), c.translate(0, h), p);
  }

  @override
  bool shouldRepaint(_PlusMinusPainter o) => o.v != v || o.color != color;
}

class PillGroup extends StatelessWidget {
  const PillGroup({super.key, required this.children, this.spacing = 10, this.runSpacing = 10, this.stackBelow = 520, this.stackSingle = false});

  final List<Widget> children;
  final double spacing;
  final double runSpacing;
  final double stackBelow;

  /// auch eine einzelne Schaltfläche schmal über die ganze Breite (Hinweis-Karten)
  final bool stackSingle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (children.isEmpty || (children.length < 2 && !stackSingle) || box.maxWidth >= stackBelow) {
          return Wrap(spacing: spacing, runSpacing: runSpacing, crossAxisAlignment: WrapCrossAlignment.center, children: children);
        }
        return _PillStack(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            for (final (i, w) in children.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: w),
          ]),
        );
      });
}

class _PillStack extends InheritedWidget {
  const _PillStack({required super.child});
  @override
  bool updateShouldNotify(_PillStack old) => false;
}

/// Kleine Plakette („Angaro Free“, „E-Mail bestätigt“, „dieses Gerät“).
class TagChip extends StatelessWidget {
  const TagChip(this.label, {super.key, this.icon, this.tone = TagTone.neutral});

  final String label;
  final IconData? icon;
  final TagTone tone;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final dark = _dark(context);
    final (bg, fg) = switch (tone) {
      TagTone.neutral => (dark ? a.chip : const Color(0xFFEEF0F3), dark ? a.sub : const Color(0xFF3C4656)),
      TagTone.ok => (dark ? const Color(0xFF173A2C) : const Color(0xFFE6F3EC), dark ? const Color(0xFF8FD3B0) : const Color(0xFF1F5C41)),
      // Pro-Pillen u. Ä.: in der Farbwelt (Angaro-Navy und Gold behalten das Gold)
      TagTone.gold => (Color.alphaBlend(a.accent.withValues(alpha: dark ? .28 : .16), a.pane), dark ? Color.lerp(a.accent, Colors.white, .45)! : Color.lerp(a.accent, Colors.black, .35)!),
      TagTone.warn => (dark ? const Color(0xFF3A2E12) : const Color(0xFFFDF1D8), dark ? const Color(0xFFF0C674) : const Color(0xFF8A5A0B)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(a.calm ? 6 : 999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null && !a.calm) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
        Text(label, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

enum TagTone { neutral, ok, gold, warn }

/// Pro-Pille: auffällig – Verlauf aus der Farbwelt ins Rosa, Stern, leichtes Leuchten (überall in der App gleich)
class ProPill extends StatelessWidget {
  const ProPill({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) {
    // Mit Pro nirgends ein Pro-Badge
    if (AppScope.maybeOf(context)?.entitlements.pro == true) return const SizedBox.shrink();
    final a = AngaroColors.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 7 : 9, vertical: small ? 2 : 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(a.calm ? 6 : 999),
        color: a.calm ? a.accent : null,
        gradient: a.calm ? null : LinearGradient(colors: [a.accent, Color.lerp(a.accent, const Color(0xFFFF4FA3), .65)!]),
        boxShadow: a.calm ? null : [BoxShadow(color: a.accent.withValues(alpha: .40), blurRadius: 10, offset: const Offset(0, 2))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.star_rounded, size: small ? 11 : 13, color: Colors.white),
        const SizedBox(width: 3),
        Text('PRO', style: TextStyle(color: Colors.white, fontSize: small ? 10 : 11, fontWeight: FontWeight.w800, letterSpacing: .8, height: 1.2)),
      ]),
    );
  }
}

/// Schalter mit fettem Titel und grauer Erklärung darunter (wie „Externe Bilder blockieren“).
class ToggleRow extends StatelessWidget {
  const ToggleRow({super.key, required this.title, this.subtitle, required this.value, required this.onChanged, this.locked = false});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onChanged == null
          ? null
          : () {
              Haptics.select();
              onChanged!(!value);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Transform.scale(
            scale: .85,
            alignment: Alignment.topLeft,
            child: Switch(
                value: value,
                onChanged: onChanged == null
                    ? null
                    : (v) {
                        Haptics.select();
                        onChanged!(v);
                      }),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (locked) ...[Icon(Icons.lock_outline, size: 15, color: a.sub), const SizedBox(width: 6)],
                  Flexible(child: Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: a.text))),
                ]),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.4)),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Zwischenüberschrift in einem Einstellungsbereich („Darstellung“, „Farbwelt“).
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 10),
        child: Text(text,
            style: TextStyle(
                fontFamily: labelFont,
                fontFamilyFallback: const [sansFont],
                fontWeight: labelFont == null ? FontWeight.w800 : FontWeight.w600,
                fontSize: labelFont == null ? 15 : 16,
                color: AngaroColors.of(context).text)),
      );
}

/// Segmentschalter wie „Wie das System | Hell | Dunkel“ – als Pillen, gewählt in der Primärfarbe.
class Segmented<T> extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.value, required this.onChanged, this.expand = false});

  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;

  /// volle Breite, Segmente gleich breit (z. B. Alle | Kontakte | Geburtstage)
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    Widget seg((T, String) item) {
      final on = item.$1 == value;
      final child = MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (item.$1 != value) Haptics.select();
          onChanged(item.$1);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 34,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? a.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(a.calm ? 6 : 999),
            boxShadow: on && !a.calm ? [BoxShadow(color: a.accent.withValues(alpha: .35), blurRadius: 8, offset: const Offset(0, 2))] : null,
          ),
          child: Text(item.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w700 : FontWeight.w600, color: on ? a.onAccent : a.text)),
        ),
      ));
      return expand ? Expanded(child: child) : child;
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(a.calm ? 8 : 999),
        color: a.pane,
        border: Border.all(color: a.border),
        boxShadow: softShadow(context),
      ),
      child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, children: [for (final item in items) seg(item)]),
    );
  }
}

/// Weicher Schatten für Karten und Pillen (im Dunkelmodus keiner)
List<BoxShadow>? softShadow(BuildContext context, {double strength = 1}) => _dark(context) || AngaroColors.of(context).calm
    ? null
    : [
        // weich und breit gestreut statt harter Kante unter der Karte
        BoxShadow(color: const Color(0xFF13233A).withValues(alpha: .07 * strength), blurRadius: 28, spreadRadius: -6, offset: const Offset(0, 10)),
        BoxShadow(color: const Color(0xFF13233A).withValues(alpha: .025 * strength), blurRadius: 6, offset: const Offset(0, 1)),
      ];

/// Hintergrund der Seiten: Grundfarbe mit sanftem Verlauf in der Primärfarbe (oben rechts kräftiger).
class AngaroBackdrop extends StatelessWidget {
  const AngaroBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final dark = _dark(context);
    if (a.flat) return ColoredBox(color: a.bg, child: child);
    final g = a.backdrop;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: a.bg,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          // zweifarbig: oben links die Akzentfarbe, unten rechts die gewählte Hintergrundfarbe
          colors: [
            Color.lerp(a.bg, a.accent, dark ? .12 : .10)!,
            a.bg,
            Color.lerp(a.bg, g, dark ? .26 : .30)!,
          ],
          stops: const [0, .42, 1],
        ),
      ),
      child: Stack(children: [
        // weicher Lichtfleck oben rechts in der gewählten Hintergrundfarbe
        Positioned(
          top: -140,
          right: -120,
          child: IgnorePointer(
            child: Container(
              width: 400,
              height: 400,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [g.withValues(alpha: dark ? .30 : .32), g.withValues(alpha: 0)]),
              ),
            ),
          ),
        ),
        Positioned.fill(child: child),
      ]),
    );
  }
}

/// Runde Schaltfläche mit Symbol (Zurück, Aktualisieren, Schließen): weißer Kreis mit weichem Schatten.
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({super.key, required this.icon, required this.onPressed, this.tooltip, this.size = 38});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final b = Material(
      color: a.pane,
      shape: CircleBorder(side: BorderSide(color: a.border.withValues(alpha: .7))),
      elevation: 0,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: softShadow(context)),
          alignment: Alignment.center,
          child: Icon(icon, size: size * .5, color: a.text),
        ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

/// Symbol in einem getönten Quadrat (Einstellungen, Abschnittsköpfe).
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 30, this.color});

  final IconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    // Ruhig: keine Symbol-Kacheln
    if (a.calm) return const SizedBox.shrink();
    final c = color ?? a.accent;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.withValues(alpha: _dark(context) ? .22 : .13), borderRadius: BorderRadius.circular(size * .3)),
      alignment: Alignment.center,
      child: Icon(icon, size: size * .56, color: _dark(context) ? Color.lerp(c, Colors.white, .35) : c),
    );
  }
}

/// Einzelne Karte in einer Liste (Mails, Kontakte, Einstellungen): Papier, große Rundung, weicher Schatten.
class ListCard extends StatelessWidget {
  const ListCard({super.key, required this.child, this.onTap, this.onLongPress, this.selected = false, this.padding, this.margin});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Padding(
      padding: margin ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(a.calm ? 10 : 16), boxShadow: softShadow(context, strength: .8)),
        child: Material(
          color: selected ? Color.lerp(a.pane, a.accent, .12) : a.pane,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(a.calm ? 10 : 16),
            side: BorderSide(color: selected ? a.accent.withValues(alpha: .55) : a.border.withValues(alpha: .6)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(padding: padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 11), child: child),
          ),
        ),
      ),
    );
  }
}

/// Zeile der Einstellungen: getöntes Symbol · Titel · Pfeil – als eigene Karte.
class SettingsTile extends StatelessWidget {
  const SettingsTile({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.trailing});

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return ListCard(
      onTap: onTap,
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(children: [
        IconTile(icon),
        if (!a.calm) const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: a.text)),
            if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12.5, color: a.sub)),
          ]),
        ),
        trailing ?? Icon(Icons.chevron_right_rounded, color: a.sub),
      ]),
    );
  }
}

/// Suchfeld als Pille mit weichem Schatten.
class SearchPill extends StatelessWidget {
  const SearchPill({super.key, required this.hint, this.controller, this.onTap, this.onChanged, this.trailing, this.autofocus = false});

  final String hint;
  final TextEditingController? controller;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;
  final Widget? trailing;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: a.pane,
        borderRadius: BorderRadius.circular(a.calm ? 8 : 999),
        border: Border.all(color: a.border.withValues(alpha: .7)),
        boxShadow: softShadow(context),
      ),
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: Row(children: [
        Icon(Icons.search_rounded, size: 20, color: a.text),
        const SizedBox(width: 10),
        Expanded(
          child: onTap != null
              ? MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Align(alignment: Alignment.centerLeft, child: Text(hint, style: TextStyle(color: a.sub, fontSize: 14.5))),
                ))
              : TextField(
                  controller: controller,
                  autofocus: autofocus,
                  onChanged: onChanged,
                  style: TextStyle(fontSize: 14.5, color: a.text),
                  // ohne eigenen Rahmen: die Pille ist das Feld (Theme-Rahmen ausdrücklich abschalten)
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: hint,
                    hintStyle: TextStyle(color: a.sub, fontSize: 14.5),
                  ),
                ),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Abschnitt als Karte mit getöntem Symbol und Titel (Einstellungsseiten wie „Schreiben“).
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.icon, required this.title, this.badge, this.trailing, required this.children});

  final IconData? icon;
  final String title;
  final Widget? badge;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: a.pane,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: a.border.withValues(alpha: .6)),
        boxShadow: softShadow(context),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (icon != null) ...[IconTile(icon!, size: 28), const SizedBox(width: 10)],
          Flexible(child: Text(title, style: serif(15.5, color: a.text, weight: FontWeight.w700))),
          if (badge != null) ...[const SizedBox(width: 8), badge!],
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
        const SizedBox(height: 8),
        ...children,
      ]),
    );
  }
}

/// Zähler als kleine getönte Pille (Ordner, Filter)
class CountPill extends StatelessWidget {
  const CountPill(this.count, {super.key, this.onSide = false});

  final int count;
  final bool onSide;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(color: a.accent.withValues(alpha: .16), borderRadius: BorderRadius.circular(999)),
      child: Text('$count',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: onSide ? Color.lerp(a.accent, a.sideInk, .35) : a.accent)),
    );
  }
}

/// Eintrag in einer Liste innerhalb einer Karte (Geräte, Konten, Vorlagen).
class KitRow extends StatelessWidget {
  const KitRow({super.key, this.leading, required this.title, this.subtitle, this.trailing, this.onTap, this.divider = true, this.subtitleLines = 2});

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool divider;
  final int subtitleLines;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: divider ? Border(bottom: BorderSide(color: a.border)) : null),
        child: Row(children: [
          if (leading != null) ...[leading!, const SizedBox(width: 14)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, color: a.text)),
              if (subtitle != null && subtitle!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(subtitle!, maxLines: subtitleLines, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.sub, fontSize: 13.5)),
                ),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ]),
      ),
    );
  }
}

/// Eintrag in der Navigationsspalte eines Fensters (Einstellungen).
class NavItem {
  const NavItem(this.id, this.label, this.icon, {this.group, this.color});

  final String id;
  final String label;
  final IconData icon;

  /// Farbe der Symbol-Kachel (wie TAB_COLORS im Webmailer); null = Akzentfarbe
  final Color? color;

  /// Überschrift der Gruppe (Einstellungen: Allgemein, Mail, Schutz, Mehr); aufeinanderfolgende Einträge
  /// mit gleicher Gruppe stehen zusammen in einem Block
  final String? group;
}

/// Einträge in Blöcke aufteilen (gleiche [NavItem.group] hintereinander)
List<(String?, List<NavItem>)> _navGroups(List<NavItem> items) {
  final out = <(String?, List<NavItem>)>[];
  for (final i in items) {
    if (out.isNotEmpty && out.last.$1 == i.group) {
      out.last.$2.add(i);
    } else {
      out.add((i.group, [i]));
    }
  }
  return out;
}

/// Farbige Symbol-Kachel eines Bereichs (weißes Symbol auf Farbe, wie `.wm-settings .it`)
class _NavTile extends StatelessWidget {
  const _NavTile(this.item, {this.size = 30});
  final NavItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    if (a.calm) return const SizedBox.shrink();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: item.color ?? a.accent, borderRadius: BorderRadius.circular(size * .31)),
      alignment: Alignment.center,
      child: Icon(item.icon, size: size * .58, color: Colors.white),
    );
  }
}

/// Fenster mit Navigationsspalte links und Inhalt rechts – wie „Einstellungen“ im Webmailer.
/// Breit: als schwebendes Fenster; schmal: Liste der Bereiche, Bereich als eigene Seite.
class NavWindow extends StatefulWidget {
  const NavWindow({
    super.key,
    required this.title,
    required this.items,
    required this.builder,
    this.initial,
    this.footer,
  });

  final String title;
  final List<NavItem> items;
  final Widget Function(BuildContext context, String id) builder;
  final String? initial;
  final Widget? footer;

  /// Öffnet das Fenster passend zur Bildschirmbreite.
  static Future<void> open(BuildContext context, NavWindow window) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    if (!wide) return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => window));
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0xFF0A1220).withValues(alpha: .45),
      builder: (_) => window,
    );
  }

  @override
  State<NavWindow> createState() => _NavWindowState();
}

class _NavWindowState extends State<NavWindow> {
  late String _current = widget.initial ?? widget.items.first.id;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 760;
    final current = widget.items.firstWhere((i) => i.id == _current, orElse: () => widget.items.first);

    if (!wide) {
      // Handy: Bereichsliste (jede Zeile eine Karte mit getöntem Symbol), Bereich als eigene Seite
      return Scaffold(
        extendBodyBehindAppBar: false,
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(widget.title)),
        // Handy: Bereiche in Gruppen – je Gruppe ein Block mit feinen Trennlinien (wie iOS-Einstellungen)
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          for (final (group, items) in _navGroups(widget.items)) ...[
            if (group != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 14, 6, 7),
                child: Text(group.toUpperCase(),
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: .7, color: a.sub)),
              ),
            DecoratedBox(
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: softShadow(context, strength: .8)),
              child: Material(
                color: a.pane,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: a.border.withValues(alpha: .6))),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (n, item) in items.indexed) ...[
                    if (n > 0) Padding(padding: const EdgeInsets.only(left: 60), child: Divider(height: 1, thickness: 1, color: a.border.withValues(alpha: .7))),
                    InkWell(
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (ctx) => AngaroBackdrop(
                          child: Scaffold(
                            backgroundColor: Colors.transparent,
                            appBar: AppBar(title: Text(item.label)),
                            body: widget.builder(ctx, item.id),
                          ),
                        ),
                      )),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        child: Row(children: [
                          _NavTile(item),
                          if (!a.calm) const SizedBox(width: 12),
                          Expanded(child: Text(item.label, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5, color: a.text))),
                          Icon(Icons.chevron_right_rounded, color: a.sub),
                        ]),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ],
          if (widget.footer != null)
            Padding(padding: const EdgeInsets.all(12), child: DefaultTextStyle.merge(style: TextStyle(fontSize: 12.5, color: a.sub), child: widget.footer!)),
        ]),
      ).backdrop();
    }

    // Wie `.wm-settings nav` im Webmailer: 250 px in der Spaltenfarbe, Gruppen, farbige Symbol-Kacheln,
    // gewählter Bereich in der Akzentfarbe mit feinem Rand, Version unten abgesetzt
    final tint = a.sideTint;
    final hi = a.sideLight ? const Color(0xFF1A1426) : Colors.white;
    final nav = Container(
      width: 250,
      color: a.side,
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(left: 10, bottom: 6), child: Text(widget.title, style: serif(24, color: hi))),
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            for (final (group, items) in _navGroups(widget.items)) ...[
              if (group != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 5),
                  child: Text(group.toUpperCase(),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: .9, color: a.sideMuted)),
                ),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 1),
                  child: Material(
                    color: item.id == _current ? a.accent.withValues(alpha: .30) : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(a.calm ? 8 : 10),
                      side: item.id == _current ? BorderSide(color: a.accent.withValues(alpha: .55)) : BorderSide.none,
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(a.calm ? 8 : 10),
                      hoverColor: tint.withValues(alpha: .08),
                      onTap: () => setState(() => _current = item.id),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: a.calm ? 9 : 6),
                        child: Row(children: [
                          // Ruhig: ohne Symbol-Kacheln (wie im Webmailer)
                          if (!a.calm) ...[_NavTile(item, size: 26), const SizedBox(width: 11)],
                          Expanded(
                            child: Text(item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                                style: TextStyle(
                                    color: item.id == _current ? hi : a.sideInk,
                                    fontSize: 14,
                                    fontWeight: item.id == _current ? FontWeight.w700 : FontWeight.w500)),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
            ],
          ]),
        ),
        if (widget.footer != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: tint.withValues(alpha: .12)))),
            child: DefaultTextStyle.merge(style: TextStyle(color: a.sideMuted, fontSize: 12), child: widget.footer!),
          ),
      ]),
    );

    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: a.border))),
        child: Row(children: [
          Expanded(child: Text(current.label, style: serif(18, color: a.text, weight: FontWeight.w700))),
          CloseButtonRound(onTap: () => Navigator.of(context).pop()),
        ]),
      ),
      Expanded(child: KeyedSubtree(key: ValueKey(current.id), child: widget.builder(context, current.id))),
    ]);

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: a.pane,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1040, maxHeight: (size.height - 48).clamp(400, 860)),
        child: SizedBox(
            // wie das Einstellungsfenster im Webmailer: bis 1040 breit, hoch genug für alle Bereiche
            width: 1040,
            height: 860,
            child: Row(children: [
              nav,
              Expanded(
                child: DecoratedBox(
                  // wie `.wm-settings .body`: Seitenfarbe mit leichtem Schein in der Akzentfarbe oben rechts (Ruhig: ohne)
                  decoration: BoxDecoration(
                    color: a.bg,
                    gradient: a.calm
                        ? null
                        : RadialGradient(
                            center: const Alignment(1, -1),
                            radius: 1.1,
                            colors: [Color.alphaBlend(a.accent.withValues(alpha: .09), a.bg), a.bg],
                            stops: const [0, .7]),
                  ),
                  child: content,
                ),
              ),
            ])),
      ),
    );
  }
}

/// Schließen wie `.close-btn` im Webmailer: rund, hell umrandet; beim Darüberfahren
/// dunkel (Navy) mit weißem X, das sich um 90° dreht.
class CloseButtonRound extends StatefulWidget {
  const CloseButtonRound({super.key, required this.onTap, this.tooltip});

  final VoidCallback onTap;
  final String? tooltip;

  @override
  State<CloseButtonRound> createState() => _CloseButtonRoundState();
}

class _CloseButtonRoundState extends State<CloseButtonRound> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Tooltip(
      message: widget.tooltip ?? MaterialLocalizations.of(context).closeButtonTooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _hover ? a.strong : a.pane,
              border: Border.all(color: _hover ? a.strong : a.border),
            ),
            child: AnimatedRotation(
              turns: _hover ? .25 : 0,
              duration: const Duration(milliseconds: 200),
              // helle Schaltflächenfarbe (z. B. Weiß): dunkles X, sonst wäre es unsichtbar
              child: Icon(Icons.close_rounded, size: 18,
                  color: _hover ? (a.strong.computeLuminance() > .6 ? a.text : Colors.white) : a.text),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inhaltsbereich eines Fensters/Bereichs mit Abstand wie im Webmailer.
class KitPane extends StatelessWidget {
  const KitPane({super.key, required this.children});

  final List<Widget> children;

  /// Neugestaltung: jeder Abschnitt (ab einer [SectionLabel]) wird eine eigene Karte mit weichem Schatten
  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final groups = <(String?, List<Widget>)>[];
    for (final w in children) {
      if (w is SectionLabel) {
        groups.add((w.text, []));
      } else {
        if (groups.isEmpty) groups.add((null, []));
        groups.last.$2.add(w);
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        for (final (title, ws) in groups)
          if (title == null && ws.every((w) => w is SizedBox))
            ...ws
          else
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: EdgeInsets.fromLTRB(16, title == null ? 14 : 12, 16, 14),
              decoration: BoxDecoration(
                color: a.pane,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: a.border.withValues(alpha: .6)),
                boxShadow: softShadow(context),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(title,
                        style: TextStyle(
                            fontFamily: labelFont,
                            fontFamilyFallback: const [sansFont],
                            fontWeight: labelFont == null ? FontWeight.w800 : FontWeight.w600,
                            fontSize: labelFont == null ? 15 : 16,
                            color: a.text)),
                  ),
                ...ws,
              ]),
            ),
      ],
    );
  }
}


/// Fenster im Angaro-Stil (statt AlertDialog): Papier, große Rundung, Symbol im Kreis, Überschrift in der
/// Überschrift-Schrift, Schaltflächen als Pillen (rechts die Hauptaktion; schmal untereinander).
class AngaroDialog extends StatelessWidget {
  const AngaroDialog({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    required this.actions,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final tint = danger ? const Color(0xFFB4412B) : a.accent;
    return Dialog(
      backgroundColor: a.pane,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: a.border)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: Color.alphaBlend(tint.withValues(alpha: .14), a.pane), shape: BoxShape.circle),
              child: Icon(icon, color: tint, size: 26),
            ),
            const SizedBox(height: 16),
            Text(title, style: serif(26, color: a.text)),
            const SizedBox(height: 12),
            DefaultTextStyle.merge(style: TextStyle(color: a.sub, fontSize: 15, height: 1.45), child: child),
            const SizedBox(height: 22),
            // Telefon: untereinander, Hauptaktion oben, volle Breite; breit: nebeneinander, mittig
            LayoutBuilder(
              builder: (context, c) => c.maxWidth < 380
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final (i, w) in actions.reversed.indexed) ...[if (i > 0) const SizedBox(height: 10), w],
                    ])
                  : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (final (i, w) in actions.indexed) ...[if (i > 0) const SizedBox(width: 10), w],
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Auswahl als Karte mit Schalter (z. B. „Daten von diesem Gerät entfernen“); rot umrandet, wenn [danger] und an.
class OptionCard extends StatelessWidget {
  const OptionCard({super.key, required this.title, this.subtitle, required this.value, required this.onChanged, this.danger = false, this.child});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool danger;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final on = value && danger;
    const red = Color(0xFFB4412B);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        color: on ? Color.alphaBlend(red.withValues(alpha: .06), a.pane) : a.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: on ? const Color(0xFFF0C9BF) : a.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: on ? red : a.text, height: 1.3)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(subtitle!, style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.4)),
                    ],
                  ]),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: value,
                  onChanged: onChanged,
                  activeTrackColor: danger ? red : null,
                ),
              ]),
              if (child != null) ...[const SizedBox(height: 10), child!],
            ]),
          ),
        ),
      ),
    );
  }
}


/// Eintrag für [AngaroSelect]: `short` steht im geschlossenen Feld (z. B. „MV“ statt „Mecklenburg-Vorpommern“).
class SelectItem<T> {
  const SelectItem(this.value, this.label, {this.short, this.leading, this.enabled = true, this.fontFamily, this.group, this.sub, this.hint});

  final T value;
  final String label;
  final String? short;
  final Widget? leading;
  final bool enabled;

  /// Eigene Schrift für den Eintrag (z. B. Vorschau der Schriftarten)
  final String? fontFamily;

  /// Überschrift der Gruppe (z. B. Konto bei Kalendern) – erscheint in der Liste, sobald sie wechselt
  final String? group;

  /// Grauer Zusatz im geschlossenen Feld (z. B. „· name@icloud.com“)
  final String? sub;

  /// Kleiner grauer Hinweis rechts in der Liste (z. B. „ausgeblendet“); Eintrag erscheint dann gedämpft
  final String? hint;
}

/// Auswahlfeld im Angaro-Stil – geöffnet wie der Mail-Filter: runde Ecken, Schatten, Häkchen beim gewählten
/// Eintrag, lange Listen scrollen. Ersetzt die Material-Dropdowns in der ganzen App.
class AngaroSelect<T> extends StatelessWidget {
  const AngaroSelect({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.label,
    this.dense = false,
    this.hintText,
    this.checkTrailing = false,
  });

  /// Häkchen rechts statt links (Listen mit Farbpunkt, z. B. Kalender)
  final bool checkTrailing;

  final T? value;
  final List<SelectItem<T>> items;

  /// null = gesperrt
  final ValueChanged<T>? onChanged;
  final String? label;
  final bool dense;
  final String? hintText;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final current = items.where((x) => x.value == value).firstOrNull;
    final enabled = onChanged != null;
    return LayoutBuilder(builder: (context, c) {
      final width = c.maxWidth.isFinite ? c.maxWidth : 220.0;
      return PopupMenuButton<T>(
        tooltip: '',
        enabled: enabled,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        color: a.pane,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: .35),
        constraints: BoxConstraints(minWidth: width < 200 ? 200 : width, maxWidth: width < 300 ? 300 : width, maxHeight: 380),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: a.border)),
        menuPadding: const EdgeInsets.all(6),
        onSelected: (v) => onChanged?.call(v),
        itemBuilder: (_) => [
          for (final (i, it) in items.indexed) ...[
            if (it.group != null && (i == 0 || items[i - 1].group != it.group))
              PopupMenuItem<T>(
                enabled: false,
                height: 30,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
                child: Text(it.group!.toUpperCase(),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .8, color: a.sub)),
              ),
            PopupMenuItem<T>(
              value: it.value,
              enabled: it.enabled,
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(children: [
                if (!checkTrailing) SizedBox(width: 24, child: it.value == value ? Icon(Icons.check_rounded, size: 18, color: a.accent) : null),
                if (it.leading != null) ...[it.leading!, SizedBox(width: checkTrailing ? 10 : 8)],
                Expanded(
                  child: Text(it.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontFamily: it.fontFamily,
                          fontFamilyFallback: it.fontFamily == null ? null : const [sansFont],
                          color: it.enabled && it.hint == null ? a.text : a.sub,
                          fontWeight: it.value == value ? FontWeight.w700 : FontWeight.w500)),
                ),
                if (it.hint != null) Padding(padding: const EdgeInsets.only(left: 8), child: Text(it.hint!, style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: a.sub))),
                if (checkTrailing && it.value == value) Icon(Icons.check_rounded, size: 18, color: a.accent),
              ]),
            ),
          ],
        ],
        child: InputDecorator(
          isEmpty: current == null && hintText == null,
          decoration: InputDecoration(
            labelText: label,
            isDense: dense,
            enabled: enabled,
            suffixIcon: Icon(Icons.expand_more_rounded, color: enabled ? a.accent : a.sub),
          ),
          child: Row(children: [
            if (current?.leading != null) ...[current!.leading!, const SizedBox(width: 8)],
            Flexible(
              flex: current?.sub == null ? 1 : 0,
              fit: current?.sub == null ? FlexFit.tight : FlexFit.loose,
              child: Text(current == null ? (hintText ?? '') : (current.short ?? current.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15,
                      fontFamily: current?.fontFamily,
                      fontFamilyFallback: current?.fontFamily == null ? null : const [sansFont],
                      color: current == null ? a.sub : (enabled ? a.text : a.sub))),
            ),
            if (current?.sub != null) ...[
              const SizedBox(width: 6),
              Expanded(child: Text(current!.sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: a.sub))),
            ],
          ]),
        ),
      );
    });
  }
}


/// Schwebende Schaltfläche (Schreiben, Neuer Kontakt …): beim Scrollen nach unten wird sie animiert schmal
/// (nur das Symbol), beim Zurückscrollen wieder breit mit Text.
class ShrinkFab extends StatelessWidget {
  const ShrinkFab({super.key, required this.icon, required this.label, required this.onPressed, this.small = false});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    const dur = Duration(milliseconds: 420);
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: small ? label : '',
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(a.calm ? 10 : 999), boxShadow: a.calm ? null : [
            BoxShadow(color: a.accent.withValues(alpha: .38), blurRadius: 26, spreadRadius: -6, offset: const Offset(0, 12)),
          ]),
          child: Material(
          color: a.accent,
          shape: a.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)) : const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            // sanft schrumpfen: Text blendet aus und schiebt sich zusammen
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: small ? 0 : 1),
              duration: dur,
              curve: Curves.easeInOutCubic,
              builder: (context, t, _) => SizedBox(
                height: 56,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 17 + 3 * t),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, color: a.onAccent, size: 22),
                    ClipRect(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: t,
                        child: Opacity(
                          opacity: t,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(label, maxLines: 1, softWrap: false, style: TextStyle(color: a.onAccent, fontWeight: FontWeight.w700, fontSize: 15)),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

/// Zustand für [ShrinkFab]: ganz oben breit („Schreiben“), sobald gescrollt wird nur noch der Stift.
class FabScrollState extends ValueNotifier<bool> {
  FabScrollState() : super(false);

  bool onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) value = n.metrics.pixels > 8;
    return false;
  }
}


extension BackdropX on Widget {
  /// Seite auf den Verlaufshintergrund setzen (Scaffold mit transparentem Hintergrund)
  Widget backdrop() => AngaroBackdrop(child: this);
}

/// Ungelesene Mail: farbiger Rand. Nur gerade angekommene Mails ([fresh]) pulsieren dreimal (9 s), danach ruhig –
/// wie im Webmailer. Vorher atmete jede ungelesene Zeile endlos (Rechenlast auch im Leerlauf).
class UnreadGlow extends StatefulWidget {
  const UnreadGlow({super.key, required this.active, required this.color, required this.child, this.fresh = false});
  final bool active;
  final Color color;
  final Widget child;
  final bool fresh;


  @override
  State<UnreadGlow> createState() => _UnreadGlowState();
}

class _UnreadGlowState extends State<UnreadGlow> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));
  // Pulsieren: 3 Runden (je hin und zurück), danach ruhiger Rand
  int _rounds = 0;
  bool _pulsing = false;

  @override
  void initState() {
    super.initState();
    _pulsing = widget.fresh;
    _c.addStatusListener((st) {
      if (!_pulsing) return;
      if (st == AnimationStatus.completed) {
        _c.reverse();
      } else if (st == AnimationStatus.dismissed) {
        if (++_rounds >= 3) {
          _pulsing = false;
          _c.animateTo(.6, duration: const Duration(milliseconds: 600));
        } else {
          _c.forward();
        }
      }
    });
    listScrolling.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(UnreadGlow old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _sync();
  }

  void _sync() {
    final reduce = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (!widget.active || reduce) {
      _c.stop();
      _c.value = .6; // ohne Bewegung: nur der farbige Rand
      return;
    }
    if (!_pulsing) {
      if (!_c.isAnimating) _c.value = .6; // ruhiger Rand
      return;
    }
    if (listScrolling.value) {
      _c.stop(); // beim Scrollen anhalten, danach weiter
    } else if (!_c.isAnimating) {
      _c.status == AnimationStatus.reverse ? _c.reverse() : _c.forward();
    }
  }

  @override
  void dispose() {
    listScrolling.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    // Nur der Rand atmet – auf eigener Ebene: Die Karte darunter (mit weichem Schatten) wird einmal
    // gezeichnet und nicht 60-mal pro Sekunde neu. Vorher ruckelte das Scrollen mit vielen ungelesenen Mails.
    return Stack(children: [
      RepaintBoundary(child: widget.child),
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: _GlowBorder(_c, widget.color))),
        ),
      ),
    ]);
  }
}

/// Rand der ungelesenen Karte: fester, zarter Rand plus ein kräftiger, der ein- und ausblendet.
/// Zeichnet direkt aus der Animation (ohne Widgets neu aufzubauen).
class _GlowBorder extends CustomPainter {
  _GlowBorder(this.anim, this.color) : super(repaint: anim);
  final Animation<double> anim;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeInOutSine.transform(anim.value);
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16));
    canvas.drawRRect(r.deflate(.6), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = color.withValues(alpha: .45));
    canvas.drawRRect(r.deflate(1.1), Paint()..style = PaintingStyle.stroke..strokeWidth = 2.2..color = color.withValues(alpha: t));
  }

  @override
  bool shouldRepaint(_GlowBorder old) => old.color != color || old.anim != anim;
}


/// Kopf einer Spalte (Vorbild: Mail-Liste) – gilt für alle mittleren Spalten (Mail, Tresor, Zusagen, Kontakte,
/// Chapar, Anhänge): Titel links in Überschriftgröße 25, darunter optional eine Zeile in Grau, rechts runde Schaltflächen.
class ColumnHead extends StatelessWidget {
  const ColumnHead({super.key, required this.title, this.subtitle, this.leading, this.actions = const [], this.busy = false});

  final String title;
  final String? subtitle;
  /// z. B. Zurück (Handy) oder Menü
  final Widget? leading;
  /// runde Schaltflächen ([RoundIconButton])
  final List<Widget> actions;
  /// Ladeanzeige als letzte Schaltfläche
  final bool busy;

  /// Zurück-Schaltfläche, wenn die Spalte als eigene Seite geöffnet ist
  static Widget? back(BuildContext context) =>
      Navigator.of(context).canPop() ? IconButton(onPressed: () => Navigator.of(context).maybePop(), tooltip: tr('Zurück'), icon: Icon(Icons.arrow_back_rounded, color: AngaroColors.of(context).text)) : null;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
      child: Row(children: [
        if (leading != null) leading!,
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: serif(25, color: k.text, weight: FontWeight.w700)),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.sub)),
          ]),
        ),
        for (final a in actions) ...[const SizedBox(width: 6), a],
        if (busy) ...[
          const SizedBox(width: 6),
          Container(
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: k.pane, shape: BoxShape.circle, boxShadow: softShadow(context)),
            child: const CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      ]),
    );
  }
}

/// Mittlere Spalte: Hintergrund mit Verlauf wie die Mail-Liste
class ColumnPane extends StatelessWidget {
  const ColumnPane({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => AngaroBackdrop(child: Material(type: MaterialType.transparency, child: child));
}

/// Rechte Spalte: helle Fläche wie der Lesebereich
class ReaderPane extends StatelessWidget {
  const ReaderPane({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ColoredBox(color: AngaroColors.of(context).pane, child: Material(type: MaterialType.transparency, child: child));
}

/// Trennlinie zwischen den Spalten (wie in der Mail-Ansicht)
class ColumnLine extends StatelessWidget {
  const ColumnLine({super.key});
  @override
  Widget build(BuildContext context) => SizedBox(width: 7, child: Center(child: Container(width: 1, color: AngaroColors.of(context).border)));
}

/// Kopfzeile wie auf allen Seiten (Vorbild Kontakte): „Zurück“ links, Titel mittig in Überschriftgröße,
/// Schaltflächen rechts, ohne eigenen Hintergrund – nutzt das AppBar-Design der App.
class PageHead extends StatelessWidget implements PreferredSizeWidget {
  const PageHead({super.key, required this.title, this.onBack, this.leading, this.actions = const []});

  final String title;
  final VoidCallback? onBack;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
        primary: false,
        automaticallyImplyLeading: false,
        leading: leading ?? (onBack != null ? Center(child: RoundIconButton(icon: Icons.chevron_left_rounded, tooltip: tr('Zurück'), onPressed: onBack)) : null),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [...actions, const SizedBox(width: 6)],
      );
}

/// Kurze Meldung ganz unten (über der Schaltfläche unten rechts) – anders als ein SnackBar weicht sie ihr nicht nach oben aus.
void showBottomNote(BuildContext context, String text, {Duration duration = const Duration(seconds: 3)}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  var removed = false;
  void remove() {
    if (removed) return;
    removed = true;
    entry.remove();
  }

  entry = OverlayEntry(builder: (ctx) {
    final pad = MediaQuery.of(ctx).padding.bottom;
    return Positioned(
      left: 16,
      right: 16,
      bottom: pad + 16,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 200),
        builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, (1 - v) * 12), child: child)),
        child: Material(
          color: const Color(0xFF1C0D33),
          elevation: 6,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: remove,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 15)),
            ),
          ),
        ),
      ),
    );
  });
  overlay.insert(entry);
  Future<void>.delayed(duration, remove);
}
