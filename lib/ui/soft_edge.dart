import 'package:material_ui/material_ui.dart';

/// Scroll-Verhalten der ganzen App: Scrollt Inhalt nach oben unter die (feste) Kopfzeile,
/// erscheint an der Oberkante der Liste eine feine, weiche Schattenlinie – die Kopfzeile wirkt
/// dadurch wie eine deckende Fläche, unter der die Liste verschwindet. Ganz oben: kein Schatten.
class AngaroScrollBehavior extends MaterialScrollBehavior {
  const AngaroScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    final inner = super.buildOverscrollIndicator(context, child, details);
    if (axisDirectionToAxis(details.direction) != Axis.vertical) return inner;
    if (details.direction == AxisDirection.up) return inner; // umgekehrte Listen (Chat) auslassen
    return ScrollTopShadow(child: inner);
  }
}

/// Schattenlinie oben an einer senkrechten Liste, sobald gescrollt wurde (kostet ganz oben nichts)
class ScrollTopShadow extends StatefulWidget {
  const ScrollTopShadow({super.key, required this.child});
  final Widget child;

  @override
  State<ScrollTopShadow> createState() => _ScrollTopShadowState();
}

class _ScrollTopShadowState extends State<ScrollTopShadow> {
  bool _on = false;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final on = n.metrics.pixels - n.metrics.minScrollExtent > 1;
    if (on != _on) setState(() => _on = on);
    return false;
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: TopShadowLine.height,
          child: IgnorePointer(
            child: AnimatedOpacity(opacity: _on ? 1 : 0, duration: const Duration(milliseconds: 160), child: const TopShadowLine()),
          ),
        ),
      ]);
}

/// Der Schatten selbst: unter der Kopfzeile, nach unten auslaufend (auch über der Mail im eingebetteten Browser)
class TopShadowLine extends StatelessWidget {
  const TopShadowLine({super.key});

  static const height = 12.0;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final c = dark ? const Color(0xFF000000) : const Color(0xFF28147A);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [c.withValues(alpha: dark ? .45 : .16), c.withValues(alpha: dark ? .12 : .04), c.withValues(alpha: 0)],
          stops: const [0, .35, 1],
        ),
      ),
    );
  }
}
