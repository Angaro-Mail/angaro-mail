import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../calendar/calendar_data.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import 'commitments_screen.dart';
import 'style.dart';

/// KI-Tagesbriefing (Angaro Pro, wie im Webmailer): das Wichtigste des Tages in wenigen Punkten.
/// An die KI gehen nur Absender, Betreffe, offene Zusagen und heutige Termine – keine Mail-Texte.
/// Oben in „Alle Posteingänge“; minimierbar, auf Wunsch jeden Morgen automatisch.
class BriefingCard extends StatefulWidget {
  const BriefingCard({super.key});

  @override
  State<BriefingCard> createState() => _BriefingCardState();
}

class _BriefingCardState extends State<BriefingCard> {
  static const _kText = 'brief.text';
  static const _kMini = 'brief.mini';
  static const _kAuto = 'brief.auto';
  String? _text;
  bool _mini = false;
  bool _auto = false;
  bool _busy = false;
  String? _err;

  static String get _day => DateTime.now().toIso8601String().substring(0, 10);

  @override
  void initState() {
    super.initState();
    final store = AppScope.read(context).store;
    final saved = store.kvGet(_kText);
    if (saved != null && saved.startsWith('$_day\n')) _text = saved.substring(11);
    _mini = store.kvGet(_kMini) == '1';
    _auto = store.kvGet(_kAuto) == '1';
    // Automatisch einmal am Morgen
    if (_auto && _text == null && DateTime.now().hour >= 5) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_make()));
  }

  Future<void> _make() async {
    if (_busy) return;
    final c = AppScope.read(context);
    final loc = MaterialLocalizations.of(context);
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day);
      final end = start.add(const Duration(days: 1));
      final ms = now.millisecondsSinceEpoch;
      final mails = [
        for (final m in c.store.unifiedInbox(limit: 300))
          if (!m.isSeen && m.date.isAfter(now.subtract(const Duration(days: 2)))) {'from': m.from.label, 'subject': m.subject, 'flagged': m.isFlagged},
      ].take(25).toList();
      final commits = [
        for (final (id, j) in c.store.docs('commitments'))
          if (Commitment(id, j) case final x when x.status == 'open' && (x.due == null ? x.mailDate > ms - 7 * 86400000 : x.due! < ms + 3 * 86400000))
            {
              'kind': x.kind, 'who': x.who.isNotEmpty ? x.who : x.whoEmail, 'text': x.text,
              'due': x.due == null ? null : loc.formatShortMonthDay(DateTime.fromMillisecondsSinceEpoch(x.due!)),
            },
      ].take(20).toList();
      List<UiEvent> events = const [];
      try {
        events = (await CalendarRepo(c).loadRange(start, end)).$1;
      } catch (_) {/* ohne Termine */}
      final evs = [
        for (final e in events)
          if (e.ev.status != 'CANCELLED')
            {
              'time': e.ev.allDay ? '' : loc.formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(e.ev.start)), alwaysUse24HourFormat: true),
              'title': e.ev.summary, 'location': e.ev.location.isEmpty ? null : e.ev.location,
            },
      ].take(15).toList();
      final out = await c.cloud.briefing(lang: Tr.lang, today: loc.formatFullDate(now), mails: mails, commitments: commits, events: evs);
      final text = out.trim().isEmpty ? tr('Heute ist nichts Dringendes – genieß den Tag.') : out.trim();
      c.store.kvSet(_kText, '$_day\n$text');
      if (mounted) setState(() => _text = text);
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle() {
    setState(() => _mini = !_mini);
    AppScope.read(context).store.kvSet(_kMini, _mini ? '1' : null);
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final title = tr('Dein Tagesbriefing');
    if (k.modern) return _modern(context, k, title);
    final head = Row(children: [
      Icon(Icons.wb_sunny_rounded, size: 18, color: k.accent),
      const SizedBox(width: 8),
      Expanded(
        child: Text(_mini ? title : '${DateTime.now().hour < 11 ? tr('Guten Morgen') : tr('Hallo')} – $title',
            style: TextStyle(color: k.text, fontWeight: FontWeight.w800, fontSize: 15)),
      ),
      IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: _mini ? tr('Aufklappen') : tr('Minimieren'),
        icon: Icon(_mini ? Icons.expand_more_rounded : Icons.expand_less_rounded, color: k.sub),
        onPressed: _toggle,
      ),
    ]);
    final lines = (_text ?? '').split('\n').map((l) => l.replaceFirst(RegExp(r'^[•\-*]\s*'), '').trim()).where((l) => l.isNotEmpty).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: k.pane,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: k.accent.withValues(alpha: .25)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 6, 6, _mini ? 6 : 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_mini) InkWell(onTap: _toggle, borderRadius: BorderRadius.circular(12), child: head) else head,
            if (!_mini) ..._body(k, lines),
          ]),
        ),
      ),
    );
  }

  List<Widget> _body(AngaroColors k, List<String> lines) => [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 4, 8, 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('•  ', style: TextStyle(color: k.accent, fontWeight: FontWeight.w800)),
                    Expanded(child: Text(l, style: TextStyle(color: k.text, height: 1.35))),
                  ]),
                ),
              if (_err != null) Padding(padding: const EdgeInsets.only(top: 6, right: 8), child: Text(_err!, style: const TextStyle(color: Color(0xFFD7261E)))),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                FilledButton.tonal(
                  onPressed: _busy ? null : () => unawaited(_make()),
                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, shape: const StadiumBorder()),
                  child: _busy
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 8),
                          Text(tr('PEYK denkt nach …')),
                        ])
                      : Text(_text == null ? tr('Briefing erstellen') : tr('Neu erstellen')),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    setState(() => _auto = !_auto);
                    AppScope.read(context).store.kvSet(_kAuto, _auto ? '1' : null);
                  },
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Checkbox(value: _auto, visualDensity: VisualDensity.compact, onChanged: (v) {
                      setState(() => _auto = v ?? false);
                      AppScope.read(context).store.kvSet(_kAuto, _auto ? '1' : null);
                    }),
                    Text(tr('Jeden Morgen automatisch'), style: TextStyle(color: k.sub, fontSize: 13)),
                  ]),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text(tr('Übermittelt werden nur Absender, Betreffe, offene Zusagen und Termine – keine Mail-Texte.'),
                    style: TextStyle(color: k.sub, fontSize: 11.5)),
              ),
      ];

  /// Oberfläche „Modern“: ruhige Karte mit feinem Verlaufsstreifen links; eingeklappt eine Zeile mit Vorschau
  Widget _modern(BuildContext context, AngaroColors k, String title) {
    final lines = (_text ?? '').split('\n').map((l) => l.replaceFirst(RegExp(r'^[•\-*]\s*'), '').trim()).where((l) => l.isNotEmpty).toList();
    final sub = lines.isNotEmpty ? lines.first : tr('Tippen, um dein Briefing zu erstellen');
    final head = Row(children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(color: Color.alphaBlend(k.accent.withValues(alpha: .12), k.pane), borderRadius: BorderRadius.circular(10)),
        child: Icon(Icons.auto_awesome_rounded, size: 18, color: k.accent),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: k.text, fontWeight: FontWeight.w700, fontSize: 14.5)),
          if (_mini) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.sub, fontSize: 12.5)),
        ]),
      ),
      Icon(_mini ? Icons.chevron_right_rounded : Icons.expand_less_rounded, color: k.sub),
    ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: DecoratedBox(
          decoration: BoxDecoration(color: k.pane, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(16)),
          child: Stack(children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(
                width: 3,
                decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [const Color(0xFF7C3AED), k.accent])),
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: EdgeInsets.fromLTRB(14, 10, 10, _mini ? 10 : 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  InkWell(onTap: _toggle, borderRadius: BorderRadius.circular(10), child: head),
                  if (!_mini) ..._body(k, lines),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
