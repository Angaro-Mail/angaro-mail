// Kalender im Angaro-Stil: Monatskarte (Handy), Tageskopf und Termin-Karten.
// Rein darstellend – Daten und Aktionen kommen von CalendarView.
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../ui/format.dart';
import '../ui/style.dart';
import 'holidays.dart' show dayKey;

const holidayRed = Color(0xFFB3412E);

/// Monat als Karte: Zahlen mittig, heute als Verlaufskreis, gewählter Tag mit Ring, Termine als Farbpunkte.
class CalMonthCard extends StatelessWidget {
  const CalMonthCard({
    super.key,
    required this.month,
    required this.gridStart,
    required this.today,
    required this.selected,
    required this.dots,
    required this.holidays,
    required this.onTap,
    this.onDoubleTap,
    this.weekNumbers = false,
    this.isoWeek,
  });

  final DateTime month, gridStart;
  final String today, selected;

  /// Tag → Farben der Termine (höchstens drei werden gezeigt)
  final Map<String, List<Color>> dots;
  final Map<String, String> holidays;
  final ValueChanged<String> onTap;
  final ValueChanged<String>? onDoubleTap;
  final bool weekNumbers;
  final int Function(DateTime)? isoWeek;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    DateTime day(int i) => DateTime(gridStart.year, gridStart.month, gridStart.day + i);
    // nur so viele Wochen wie der Monat braucht (4–6)
    var weeks = 6;
    while (weeks > 4 && day((weeks - 1) * 7).month != month.month) {
      weeks--;
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
      decoration: BoxDecoration(color: a.pane, borderRadius: BorderRadius.circular(24), border: Border.all(color: a.border)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          if (weekNumbers) const SizedBox(width: 22),
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(weekdayShort(day(i).weekday - 1).toUpperCase(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11,
                      letterSpacing: .6,
                      fontWeight: FontWeight.w800,
                      color: day(i).weekday >= 6 ? a.accent.withValues(alpha: .75) : a.sub)),
            ),
        ]),
        const SizedBox(height: 6),
        for (var w = 0; w < weeks; w++)
          Row(children: [
            if (weekNumbers)
              SizedBox(
                width: 22,
                child: Text('${isoWeek?.call(day(w * 7)) ?? ''}', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: a.sub.withValues(alpha: .7))),
              ),
            for (var i = 0; i < 7; i++)
              Expanded(child: _cell(context, a, day(w * 7 + i))),
          ]),
      ]),
    );
  }

  Widget _cell(BuildContext context, AngaroColors a, DateTime d) {
    final k = dayKey(d);
    final out = d.month != month.month;
    final isToday = k == today;
    final isSel = k == selected && !isToday;
    final hol = holidays.containsKey(k);
    final colors = dots[k] ?? const <Color>[];
    final weekend = d.weekday >= 6;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => onTap(k),
      onDoubleTap: onDoubleTap == null ? null : () => onDoubleTap!(k),
      child: SizedBox(
        height: 48,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: isToday && !a.calm ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [a.strong, a.accent]) : null,
              color: isToday && a.calm ? a.accent : isSel ? a.accent.withValues(alpha: .12) : null,
              border: isSel ? Border.all(color: a.accent, width: 1.6) : null,
            ),
            child: Text('${d.day}',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: isToday || isSel ? FontWeight.w800 : FontWeight.w600,
                  color: isToday
                      ? Colors.white
                      : hol && !a.calm
                          ? holidayRed.withValues(alpha: out ? .45 : 1)
                          : out
                              ? a.sub.withValues(alpha: .45)
                              : weekend
                                  ? a.sub
                                  : a.text,
                )),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 6,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final c in colors.take(3))
                Container(
                  width: 5,
                  height: 5,
                  margin: const EdgeInsets.symmetric(horizontal: 1.2),
                  decoration: BoxDecoration(color: out ? c.withValues(alpha: .4) : c, shape: BoxShape.circle),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Kopf über den Terminen eines Tages: „Heute“/„Morgen“-Hinweis, Datum, Feiertag, Anzahl
class CalDayHeader extends StatelessWidget {
  const CalDayHeader({super.key, required this.title, this.badge, this.holiday, required this.count});

  final String title;

  /// „Heute“, „Morgen“ …
  final String? badge;
  final String? holiday;
  final int count;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (badge != null)
              Text(badge!.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: a.accent)),
            Text(title, style: serif(21, color: a.text)),
            if (holiday != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(holiday!, style: TextStyle(fontSize: 13, color: a.calm ? a.sub : holidayRed, fontWeight: a.calm ? FontWeight.w500 : FontWeight.w600)),
              ),
          ]),
        ),
        if (count > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: a.accent.withValues(alpha: .10), borderRadius: BorderRadius.circular(99)),
            child: Text(count == 1 ? tr('1 Termin') : tr('{n} Termine', {'n': count}),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: a.accent)),
          ),
      ]),
    );
  }
}

/// Ein Termin als Karte: Uhrzeit links, getönte Fläche in der Kalenderfarbe, Ort und Kalender darunter.
class CalEventCard extends StatelessWidget {
  const CalEventCard({
    super.key,
    required this.title,
    required this.color,
    required this.onTap,
    this.from,
    this.to,
    this.allDay = false,
    this.location = '',
    this.calendar = '',
    this.running = false,
    this.declined = false,
    this.open = false,
  });

  final String title;
  final Color color;
  final VoidCallback onTap;
  final String? from, to;
  final bool allDay;
  final String location, calendar;

  /// Läuft gerade
  final bool running;
  final bool declined;

  /// Antwort offen (Einladung)
  final bool open;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 50,
          child: Padding(
            padding: const EdgeInsets.only(top: 11),
            child: allDay
                // ganztägig: nur ein Symbol (Text bricht in der schmalen Spalte um)
                ? Tooltip(
                    message: tr('ganztägig'),
                    child: Semantics(
                      label: tr('ganztägig'),
                      child: Icon(Icons.wb_sunny_outlined, size: 19, color: a.sub),
                    ),
                  )
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(from ?? '', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: a.text)),
                    if (to != null) Text(to!, style: TextStyle(fontSize: 12, color: a.sub)),
                  ]),
          ),
        ),
        Expanded(
          child: Material(
            color: Color.alphaBlend(color.withValues(alpha: dark ? .22 : .11), a.pane),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(width: 5, margin: const EdgeInsets.fromLTRB(6, 8, 0, 8), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99))),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(11, 10, 12, 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text(title.isEmpty ? tr('(ohne Titel)') : title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: a.text,
                                  decoration: declined ? TextDecoration.lineThrough : null,
                                  fontStyle: open ? FontStyle.italic : null,
                                )),
                          ),
                          if (running)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99)),
                              child: Text(tr('Jetzt'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                            ),
                        ]),
                        if (location.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Row(children: [
                              Icon(Icons.place_outlined, size: 14, color: a.sub),
                              const SizedBox(width: 3),
                              Expanded(child: Text(location, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: a.sub))),
                            ]),
                          ),
                        if (calendar.isNotEmpty || open)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Row(children: [
                              Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                              const SizedBox(width: 5),
                              Flexible(child: Text(calendar, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: a.sub, fontWeight: FontWeight.w600))),
                              if (open) ...[
                                const SizedBox(width: 8),
                                Text(tr('Antwort offen'), style: const TextStyle(fontSize: 12, color: Color(0xFFB4632C), fontWeight: FontWeight.w700)),
                              ],
                            ]),
                          ),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Leerer Tag: freundlicher Hinweis statt nur „Keine Termine“
class CalEmptyDay extends StatelessWidget {
  const CalEmptyDay({super.key, required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: a.border),
        color: a.pane.withValues(alpha: .6),
      ),
      child: Column(children: [
        Icon(Icons.wb_sunny_outlined, size: 28, color: a.accent.withValues(alpha: .7)),
        const SizedBox(height: 6),
        Text(tr('Keine Termine – der Tag ist frei.'), textAlign: TextAlign.center, style: TextStyle(color: a.sub, fontSize: 14)),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: onAdd, icon: btnIcon(context, const Icon(Icons.add_rounded, size: 18)), label: Text(tr('Neuer Termin'))),
      ]),
    );
  }
}
