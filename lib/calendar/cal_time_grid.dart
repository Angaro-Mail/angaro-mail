// Woche / Arbeitswoche / Tag als Zeitachse – wie im Webmailer (web/components/webmail/CalTimeGrid.tsx):
// Stunden links, Termine in der Höhe ihrer Uhrzeit, Überschneidungen wie Apple Kalender, rote Linie für „jetzt“ (ohne Uhrzeit-Text).
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ui/style.dart';
import 'calendar_data.dart';
import 'holidays.dart';

/// px je Stunde
const double calHour = 48;

/// Beginn innerhalb 30 Min. → nebeneinander, sonst eingerückt darüber
const int _near = 30 * 60000;

/// px je Ebene
const double _indent = 12;

class PlacedEvent {
  PlacedEvent(this.e, this.top, this.height, this.level, this.col, this.cols);
  final UiEvent e;
  final double top, height;
  final int level, col, cols;
}

/// Überschneidungen wie in Apple Kalender (= layoutDay im Webmailer): Termine mit (fast) gleichem Beginn teilen sich die Breite,
/// später beginnende liegen leicht eingerückt über den laufenden und behalten fast die ganze Breite
List<PlacedEvent> layoutDay(List<UiEvent> list, int dayStart) {
  final dayEnd = DateTime.fromMillisecondsSinceEpoch(dayStart).add(const Duration(days: 1)).millisecondsSinceEpoch;
  final items = [
    for (final e in list) (e: e, s: math.max(e.ev.start, dayStart), t: math.min(math.max(e.ev.end, e.ev.start + 15 * 60000), dayEnd)),
  ]..sort((a, b) => a.s != b.s ? a.s.compareTo(b.s) : b.t.compareTo(a.t));
  final groups = <({int start, int level, List<({({UiEvent e, int s, int t}) x, int col})> members, List<int> colEnds})>[];
  for (final x in items) {
    final running = groups.where((g) => g.members.any((m) => m.x.t > x.s)).toList();
    final g = running.where((r) => x.s - r.start < _near).firstOrNull;
    if (g != null) {
      var c = g.colEnds.indexWhere((end) => end <= x.s);
      if (c < 0) {
        c = g.colEnds.length;
        g.colEnds.add(0);
      }
      g.colEnds[c] = x.t;
      g.members.add((x: x, col: c));
    } else {
      final level = running.isEmpty ? 0 : running.map((r) => r.level).reduce(math.max) + 1;
      groups.add((start: x.s, level: level, members: [(x: x, col: 0)], colEnds: [x.t]));
    }
  }
  return [
    for (final g in groups)
      for (final m in g.members)
        PlacedEvent(
          m.x.e,
          (m.x.s - dayStart) / 3600000 * calHour,
          math.max(20, (m.x.t - m.x.s) / 3600000 * calHour - 2),
          g.level,
          m.col,
          g.colEnds.length,
        ),
  ];
}

class CalTimeGrid extends StatefulWidget {
  const CalTimeGrid({
    super.key,
    required this.days,
    required this.today,
    required this.selected,
    required this.byDay,
    required this.header,
    required this.chip,
    required this.drop,
    required this.onPickDay,
    required this.onNew,
    this.current = false,
    this.holidays = const {},
    this.allDayLabel = '',
  });

  /// Feiertage (Tag → Name) – als Pille in der Zeile „ganztägig“
  final Map<String, String> holidays;

  /// Beschriftung links in der Zeile „ganztägig“
  final String allDayLabel;

  final List<DateTime> days;
  final String today;
  final String selected;
  final Map<String, List<UiEvent>> byDay;
  final Widget Function(DateTime d, String k) header;

  /// [height] = Höhe in der Zeitachse (null in der Zeile „ganztägig“)
  final Widget Function(UiEvent e, String k, double? height) chip;
  final Widget Function(String k, Widget child) drop;
  final void Function(String k) onPickDay;
  final void Function(String k) onNew;

  /// laufende Woche (auch wenn „heute“ nicht angezeigt wird, z. B. Arbeitswoche am Wochenende) → Linie trotzdem zeigen
  final bool current;

  /// ganztägig oder 24 Stunden und länger → oben in die Zeile „ganztägig“
  static bool allDayRow(UiEvent e) => e.ev.allDay || e.ev.end - e.ev.start >= 86400000;

  @override
  State<CalTimeGrid> createState() => _CalTimeGridState();
}

class _CalTimeGridState extends State<CalTimeGrid> {
  static const double _gutter = 64;
  final _scroll = ScrollController();
  Timer? _tick;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    // jede Minute neu zeichnen (rote Linie wandert mit)
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    // beim Öffnen zur aktuellen Uhrzeit (bzw. 7:00)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final h = widget.days.any((d) => dayKey(d) == widget.today) ? math.max(0, _now.hour - 2) : 7;
      _scroll.jumpTo(math.min(math.max(0, h * calHour - 12), _scroll.position.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final days = widget.days;
    final keys = [for (final d in days) dayKey(d)];
    final allDay = [for (final k in keys) (widget.byDay[k] ?? const <UiEvent>[]).where(CalTimeGrid.allDayRow).toList()];
    final hols = [for (final k in keys) widget.holidays[k]];
    final hasAllDay = allDay.any((l) => l.isNotEmpty) || hols.any((h) => h != null);
    final showsNow = widget.current || keys.contains(widget.today);
    final nowTop = (_now.hour + _now.minute / 60) * calHour;
    final line = a.border.withValues(alpha: .7);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Kopf mit den Tagen
      Row(children: [
        const SizedBox(width: _gutter),
        for (var i = 0; i < days.length; i++)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => widget.onPickDay(keys[i]),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: widget.header(days[i], keys[i])),
            ),
          ),
      ]),
      if (hasAllDay)
        Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: line), bottom: BorderSide(color: line))),
          padding: const EdgeInsets.only(top: 3, bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: _gutter,
              child: Padding(
                padding: const EdgeInsets.only(top: 5, left: 4, right: 10),
                // lange Wörter (z. B. „hele dagen“) verkleinern statt abschneiden
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(widget.allDayLabel, maxLines: 1, style: TextStyle(fontSize: 10, color: a.sub, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: widget.drop(
                  keys[i],
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (hols[i] != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: a.calm ? Colors.transparent : const Color(0xFFB3412E).withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(a.calm ? 4 : 6),
                          ),
                          child: Text(hols[i]!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: a.calm ? a.sub : const Color(0xFFB3412E))),
                        ),
                      for (final e in allDay[i]) widget.chip(e, keys[i], null),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      Expanded(
        child: SingleChildScrollView(
          controller: _scroll,
          child: SizedBox(
            height: 24 * calHour,
            child: Stack(clipBehavior: Clip.none, children: [
              // Stundenlinien
              Positioned.fill(child: CustomPaint(painter: _HourLines(line, _gutter))),
              // Stunden links
              for (var h = 1; h < 24; h++)
                Positioned(
                  left: 0,
                  width: _gutter - 6,
                  top: h * calHour - 7,
                  child: Text('$h:00', textAlign: TextAlign.right, style: TextStyle(fontSize: 10.5, color: a.sub, fontWeight: FontWeight.w600)),
                ),
              Positioned.fill(
                left: _gutter,
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < days.length; i++) Expanded(child: _column(context, days[i], keys[i], a, line)),
                ]),
              ),
              if (showsNow)
                Positioned(
                  left: _gutter - 4,
                  right: 0,
                  top: nowTop - 4,
                  child: IgnorePointer(
                    child: Row(children: [
                      Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFE5484D), shape: BoxShape.circle)),
                      Expanded(child: Container(height: 2, color: const Color(0xFFE5484D))),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _column(BuildContext context, DateTime d, String k, AngaroColors a, Color line) {
    final timed = (widget.byDay[k] ?? const <UiEvent>[]).where((e) => !CalTimeGrid.allDayRow(e)).toList();
    final dayStart = DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
    final placed = layoutDay(timed, dayStart);
    return widget.drop(
      k,
      MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onPickDay(k),
        onDoubleTap: () => widget.onNew(k),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: k == widget.selected ? a.accent.withValues(alpha: .05) : null,
            border: Border(left: BorderSide(color: line)),
          ),
          child: LayoutBuilder(builder: (ctx, c) {
            final w = c.maxWidth;
            return Stack(clipBehavior: Clip.hardEdge, children: [
              for (final p in placed)
                () {
                  final indent = math.min(p.level * _indent, w * .45);
                  final cw = (w - indent) / p.cols;
                  return Positioned(
                    top: p.top,
                    height: p.height,
                    left: indent + cw * p.col + 1,
                    width: math.max(8, cw - 3),
                    child: DecoratedBox(
                      // eingerückte Termine mit Rand in Fensterfarbe, damit sie sich von den darunterliegenden abheben
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        border: p.level > 0 ? Border.all(color: a.pane) : null,
                      ),
                      child: widget.chip(p.e, k, p.height),
                    ),
                  );
                }(),
            ]);
          }),
        ),
      )),
    );
  }
}

class _HourLines extends CustomPainter {
  _HourLines(this.color, this.gutter);
  final Color color;
  final double gutter;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var h = 1; h < 24; h++) {
      final y = h * calHour + .5;
      canvas.drawLine(Offset(gutter, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_HourLines old) => old.color != color;
}
