// Offene Zusagen – wie im Webmailer: Liste nach Fristen gruppiert (Überfällig, Heute, Diese Woche …),
// Filter nach Art, Detail mit Frist, Erinnerung, Beleg aus der Mail, „In Kalender“, „Falsch erkannt“.
// Daten: Sammlung „commitments“ (verschlüsselt abgeglichen, gleiche Einträge wie im Webmailer).
import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../calendar/calendar_data.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import '../state/app_controller.dart';
import 'format.dart';
import 'kit.dart';
import 'message_list.dart';
import 'message_view.dart';
import 'style.dart';

const _kindColor = {'mine': Color(0xFFB98535), 'request': Color(0xFF2A6FB0), 'theirs': Color(0xFF2F7D5B), 'invoice': Color(0xFF8A5A9E)};
const _kinds = ['mine', 'request', 'theirs', 'invoice'];
const _buckets = ['overdue', 'today', 'week', 'later', 'nodate', 'done'];

String _kindLabel(String k) => switch (k) {
      'mine' => tr('Meine Zusage'),
      'request' => tr('Bitte an mich'),
      'theirs' => tr('Zusage an mich'),
      _ => tr('Rechnung'),
    };
String _filterLabel(String k) => switch (k) {
      'mine' => tr('Ich habe zugesagt'),
      'request' => tr('Bitten an mich'),
      'theirs' => tr('Zusagen an mich'),
      'invoice' => tr('Rechnungen'),
      _ => tr('Alle'),
    };
String _bucketLabel(String b) => switch (b) {
      'overdue' => tr('Überfällig'),
      'today' => tr('Heute'),
      'week' => tr('Diese Woche'),
      'later' => tr('Später'),
      'nodate' => tr('Ohne Frist'),
      _ => tr('Erledigt'),
    };

class Commitment {
  Commitment(this.id, this.data);

  final String id;
  final Map<String, Object?> data;

  String get kind => data['kind'] as String? ?? 'mine';
  String get status => data['status'] as String? ?? 'open';
  String get text => data['text'] as String? ?? '';
  String get subject => data['subject'] as String? ?? '';
  String get who => data['who'] as String? ?? '';
  String get whoEmail => data['whoEmail'] as String? ?? '';
  String? get amount => data['amount'] as String?;
  String? get dueText => data['dueText'] as String?;
  int? get due => (data['due'] as num?)?.toInt();
  int get mailDate => (data['mailDate'] as num?)?.toInt() ?? 0;
  int? get remindAt => (data['remindAt'] as num?)?.toInt();
  String? get eventId => data['eventId'] as String?;

  String bucket([DateTime? now]) {
    if (status != 'open') return 'done';
    final d = due;
    if (d == null) return 'nodate';
    final n = now ?? DateTime.now();
    final startToday = DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
    final endToday = startToday + 86400000 - 1;
    if (d < startToday) return 'overdue';
    if (d <= endToday) return 'today';
    if (d <= endToday + 6 * 86400000) return 'week';
    return 'later';
  }
}

String _dateText(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return d.hour != 23 ? '${dayWithYear(d)}, ${clockTime(d)}' : dayWithYear(d);
}

/// Die Mail zur Zusage gibt es nicht mehr (gelöscht oder verschoben): Der Ordner ist bis über
/// diese UID hinaus abgeglichen, die Mail fehlt aber im Speicher.
bool commitmentMailGone(AppController ctrl, Commitment c) {
  final acc = ctrl.accounts.where((x) => x.email.toLowerCase() == (c.data['account'] as String? ?? '').toLowerCase()).firstOrNull;
  final path = c.data['folder'] as String?;
  final uid = (c.data['uid'] as num?)?.toInt();
  if (acc == null || path == null || uid == null || uid <= 0) return false;
  final f = ctrl.store.folder(acc.id, path);
  if (f == null || f.lastSync == null || f.lowestUid <= 0 || uid < f.lowestUid || uid > f.highestUid) return false;
  return ctrl.store.message(MessageRef(acc.id, path, uid)) == null;
}

/// Eigene Seite (Handy/Tablet)
class CommitmentsScreen extends StatelessWidget {
  const CommitmentsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CommitmentsScreen()));

  @override
  Widget build(BuildContext context) => AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
        body: const SafeArea(bottom: false, child: CommitmentsView(standalone: true)),
      ));
}

class CommitmentsView extends StatefulWidget {
  const CommitmentsView({super.key, this.standalone = false, this.onMenu, this.listWidth = 400});

  final bool standalone;
  final VoidCallback? onMenu;
  final double listWidth;

  @override
  State<CommitmentsView> createState() => _CommitmentsViewState();
}

class _CommitmentsViewState extends State<CommitmentsView> {
  String _filter = 'all';
  bool _showDone = false;
  String? _selected;
  bool _syncing = false;

  List<Commitment> _all(BuildContext context) =>
      [for (final (id, j) in AppScope.of(context).store.docs('commitments')) Commitment(id, j)];

  void _update(Commitment c, Map<String, Object?> patch) {
    final ctrl = AppScope.read(context);
    ctrl.store.putDoc('commitments', c.id, {...c.data, ...patch});
    ctrl.dataChanged();
  }

  Future<void> _refresh() async {
    setState(() => _syncing = true);
    try {
      await AppScope.read(context).syncCloud();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Zusagen zu gelöschten Mails ausblenden (einmal je Eintrag; abgeglichen mit dem Webmailer)
  final _pruned = <String>{};
  DateTime? _prunedAt;
  void _pruneGone(List<Commitment> all) {
    // höchstens alle 30 s prüfen – sonst zwei Datenbankabfragen je Zusage bei jedem Neuaufbau
    final now = DateTime.now();
    if (_prunedAt != null && now.difference(_prunedAt!) < const Duration(seconds: 30)) return;
    _prunedAt = now;
    final ctrl = AppScope.read(context);
    final gone = [for (final c in all) if (c.status == 'open' && !_pruned.contains(c.id) && commitmentMailGone(ctrl, c)) c];
    if (gone.isEmpty) return;
    _pruned.addAll(gone.map((c) => c.id));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final c in gone) {
        ctrl.store.putDoc('commitments', c.id, {...c.data, 'status': 'dismissed', 'doneAt': DateTime.now().millisecondsSinceEpoch});
      }
      ctrl.dataChanged();
    });
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= 900;

  void _open(String id) {
    setState(() => _selected = id);
    if (!_wide) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (ctx) => AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Builder(builder: (ctx) {
              final c = _all(ctx).where((x) => x.id == id).firstOrNull;
              return c == null ? const SizedBox.shrink() : _Detail(c: c, onUpdate: (p) => _update(c, p), onBack: () => Navigator.of(ctx).maybePop());
            }),
          ),
        )),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final all = _all(context);
    _pruneGone(all);
    final open = all.where((c) => c.status == 'open').toList();
    final counts = {'all': open.length, for (final k in _kinds) k: open.where((c) => c.kind == k).length};
    final visible = all.where((c) => c.status != 'dismissed' && (_filter == 'all' || c.kind == _filter) && (_showDone || c.status == 'open')).toList()
      ..sort((x, y) {
        final dx = x.due ?? 1 << 62, dy = y.due ?? 1 << 62;
        return dx != dy ? dx.compareTo(dy) : y.mailDate.compareTo(x.mailDate);
      });
    final groups = [
      for (final b in _buckets)
        if (visible.any((c) => c.bucket() == b)) (b, visible.where((c) => c.bucket() == b).toList()),
    ];

    final list = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // als eigene Seite: Kopf wie bei Kontakte (Zurück links, Titel mittig, Aktualisieren rechts)
      if (widget.standalone)
        PageHead(title: tr('Offene Zusagen'), onBack: () => Navigator.of(context).maybePop(), actions: [
          _syncing
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(tooltip: tr('Mails durchsuchen'), icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
        ]),
      Container(
        padding: EdgeInsets.fromLTRB(16, widget.standalone ? 2 : 14, 10, 12),
        decoration: widget.standalone ? null : BoxDecoration(border: Border(bottom: BorderSide(color: a.border))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (!widget.standalone)
          Row(children: [
            if (widget.onMenu != null)
              IconButton(icon: Icon(Icons.menu_rounded, color: a.text), onPressed: widget.onMenu),
            Expanded(child: Text(tr('Offene Zusagen'), style: serif(26, color: a.text))),
            _syncing
                ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                : IconButton(tooltip: tr('Mails durchsuchen'), icon: Icon(Icons.refresh_rounded, color: a.sub), onPressed: _refresh),
          ]),
          const SizedBox(height: 10),
          // Auswahl als Aufklappmenü – wie „Alle“ in der Mail-Liste
          PillDropdown<String>(
            labels: {for (final k in ['all', ..._kinds]) k: _filterLabel(k)},
            current: _filter,
            count: (k) => counts[k] ?? 0,
            onSelected: (k) => setState(() => _filter = k),
          ),
        ]),
      ),
      Expanded(
        child: visible.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(28),
                child: Column(children: [
                  Image.asset('assets/brand/angaro-bote.webp', width: 200),
                  const SizedBox(height: 12),
                  Text(tr('Noch nichts gefunden. Angaro durchsucht Posteingang und Gesendet der letzten 6 Wochen.'),
                      textAlign: TextAlign.center, style: TextStyle(color: a.sub)),
                ]),
              )
            : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                for (final (b, items) in groups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: _bucketLabel(b).toUpperCase()),
                      TextSpan(text: '  ${items.length}', style: TextStyle(color: a.sub)),
                    ]), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .7, color: b == 'overdue' ? const Color(0xFFB3412E) : a.text)),
                  ),
                  for (final c in items) _Row(c: c, on: c.id == _selected, late: b == 'overdue', onTap: () => _open(c.id),
                      onCheck: () => _update(c, c.status == 'done' ? {'status': 'open', 'doneAt': null} : {'status': 'done', 'doneAt': DateTime.now().millisecondsSinceEpoch})),
                ],
                if (all.any((c) => c.status == 'done'))
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: PillButton(
                        label: _showDone ? tr('Erledigte ausblenden') : tr('Erledigte anzeigen'),
                        small: true,
                        onPressed: () => setState(() => _showDone = !_showDone),
                      ),
                    ),
                  ),
              ]),
      ),
    ]);

    // als eigene Seite liefert die Seite den Hintergrund – ein zweiter darunter ergäbe eine Kante unter der Statusleiste
    if (!_wide) return widget.standalone ? list : AngaroBackdrop(child: list);
    final cur = all.where((c) => c.id == _selected).firstOrNull;
    return ColoredBox(
      color: a.pane,
      child: Row(children: [
        SizedBox(width: widget.listWidth, child: list),
        VerticalDivider(width: 1, color: a.border),
        Expanded(
          child: cur == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Image.asset('assets/brand/angaro-bote.webp', width: 220),
                      const SizedBox(height: 12),
                      Text(tr('Wähle einen Eintrag aus.'), style: TextStyle(color: a.text, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: 360,
                        child: Text(tr('Zusagen, Bitten, Fristen und Rechnungen aus deinen Mails – erkannt direkt in deinem Browser, ohne KI-Server. Gespeichert wird nur verschlüsselt.'),
                            textAlign: TextAlign.center, style: TextStyle(color: a.sub, fontSize: 13)),
                      ),
                    ]),
                  ),
                )
              : _Detail(key: ValueKey(cur.id), c: cur, onUpdate: (p) => _update(cur, p), onBack: () => setState(() => _selected = null)),
        ),
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.c, required this.on, required this.late, required this.onTap, required this.onCheck});

  final Commitment c;
  final bool on;
  final bool late;
  final VoidCallback onTap;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final color = _kindColor[c.kind] ?? a.accent;
    final done = c.status == 'done';
    return Material(
      color: on ? a.sel : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 3), bottom: BorderSide(color: a.border.withValues(alpha: .6)))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            GestureDetector(
              onTap: onCheck,
              child: Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 1, right: 10),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? color : Colors.transparent,
                  border: Border.all(color: done ? color : a.sub, width: 1.5),
                ),
                child: done ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
              ),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: _kindLabel(c.kind), style: TextStyle(color: color, fontWeight: FontWeight.w800)),
                      TextSpan(text: ' · ${c.who.isEmpty ? c.subject : c.who}'),
                    ]), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: a.text)),
                  ),
                  if (c.due != null)
                    Text(_dateText(c.due!), style: TextStyle(fontSize: 12, color: late ? const Color(0xFFB3412E) : a.sub, fontWeight: late ? FontWeight.w700 : FontWeight.w400)),
                ]),
                const SizedBox(height: 3),
                Text.rich(TextSpan(children: [
                  if (c.kind == 'invoice' && c.amount != null) TextSpan(text: '${c.amount} · ', style: const TextStyle(fontWeight: FontWeight.w800)),
                  TextSpan(text: c.text),
                ]), maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: done ? a.sub : a.text, decoration: done ? TextDecoration.lineThrough : null)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({super.key, required this.c, required this.onUpdate, required this.onBack});

  final Commitment c;
  final void Function(Map<String, Object?>) onUpdate;
  final VoidCallback onBack;

  Future<void> _setDue(BuildContext context) async {
    final cur = c.due == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(c.due!);
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d != null) onUpdate({'due': DateTime(d.year, d.month, d.day, 23, 59).millisecondsSinceEpoch, 'dueText': null});
  }

  Future<void> _setReminder(BuildContext context) async {
    var base = DateTime.now().add(const Duration(hours: 1));
    if (c.due != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(c.due!);
      final prev = DateTime(d.year, d.month, d.day - 1, 9);
      if (prev.isAfter(DateTime.now())) base = prev;
    }
    final d = await showDatePicker(context: context, initialDate: base, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime(2100));
    if (d == null || !context.mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
    if (t == null) return;
    onUpdate({'remindAt': DateTime(d.year, d.month, d.day, t.hour, t.minute).millisecondsSinceEpoch});
  }

  void _toCalendar(BuildContext context) {
    final due = c.due;
    if (due == null) return;
    final ctrl = AppScope.read(context);
    final d = DateTime.fromMillisecondsSinceEpoch(due);
    final allDay = d.hour == 23;
    final next = DateTime(d.year, d.month, d.day + 1);
    final uid = newEventUid();
    final title = '${tr('Frist')}: ${c.kind == 'invoice' ? '${c.subject}${c.amount != null ? ' (${c.amount})' : ''}' : (c.subject.isEmpty ? c.text : c.subject)}';
    final ev = CalEvent(
      uid: uid,
      summary: title.length > 200 ? title.substring(0, 200) : title,
      description: '${c.text}\n\n${c.who}',
      allDay: allDay,
      startDate: allDay ? dayKeyOf(d) : null,
      endDate: allDay ? dayKeyOf(next) : null,
      start: allDay ? DateTime(d.year, d.month, d.day).millisecondsSinceEpoch : due - 30 * 60000,
      end: allDay ? next.millisecondsSinceEpoch : due,
      status: 'CONFIRMED',
    );
    CalendarRepo(ctrl).save(angaroCal, ev, null);
    onUpdate({'eventId': uid});
  }

  void _openMail(BuildContext context) {
    final ctrl = AppScope.read(context);
    final acc = ctrl.accounts.where((x) => x.email.toLowerCase() == (c.data['account'] as String? ?? '').toLowerCase()).firstOrNull;
    final folder = c.data['folder'] as String?;
    final uid = (c.data['uid'] as num?)?.toInt();
    if (acc == null || folder == null || uid == null) return;
    final ref = MessageRef(acc.id, folder, uid);
    if (ctrl.store.message(ref) == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText('E502'))));
      if (commitmentMailGone(ctrl, c)) {
        onUpdate({'status': 'dismissed', 'doneAt': DateTime.now().millisecondsSinceEpoch});
        if (!(MediaQuery.sizeOf(context).width >= 900)) Navigator.of(context).maybePop();
      }
      return;
    }
    ctrl.open(ref);
    Navigator.of(context).push(mailRoute(MessageScreen(messageRef: ref)));
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final ctrl = AppScope.of(context);
    final color = _kindColor[c.kind] ?? a.accent;
    final remindPro = ctrl.has(Extension.reminders);
    final hl = c.dueText;
    final lower = c.text.toLowerCase();
    final i = hl == null ? -1 : lower.indexOf(hl.toLowerCase());
    final evidence = i < 0
        ? TextSpan(text: c.text)
        : TextSpan(children: [
            TextSpan(text: c.text.substring(0, i)),
            TextSpan(text: c.text.substring(i, i + hl!.length), style: TextStyle(backgroundColor: color.withValues(alpha: .22), fontWeight: FontWeight.w700)),
            TextSpan(text: c.text.substring(i + hl.length)),
          ]);
    Widget box(IconData icon, List<Widget> children) => Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: a.border)),
          child: Row(children: [Icon(icon, size: 18, color: a.sub), const SizedBox(width: 10), ...children]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Kopf wie bei Kontakte: Zurück links, Titel mittig, Erledigt rechts
      PageHead(title: tr('Zusagen'), onBack: onBack, actions: [
        c.status == 'open'
            ? PillButton(label: tr('Erledigt'), icon: Icons.check_rounded, small: true, kind: PillKind.primary,
                onPressed: () => onUpdate({'status': 'done', 'doneAt': DateTime.now().millisecondsSinceEpoch}))
            : PillButton(label: tr('Wieder öffnen'), small: true, onPressed: () => onUpdate({'status': 'open', 'doneAt': null})),
      ]),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(28, 22, 28, 32), children: [
          Align(alignment: Alignment.centerLeft, child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
            child: Text(_kindLabel(c.kind), style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12.5)),
          )),
          const SizedBox(height: 10),
          SelectableText(c.subject.isEmpty ? c.text : c.subject, style: serif(26, color: a.text)),
          const SizedBox(height: 6),
          Text('${c.kind == 'mine' ? tr('an {who}', {'who': c.who.isEmpty ? c.whoEmail : c.who}) : tr('von {who}', {'who': c.who.isEmpty ? c.whoEmail : c.who})} · ${dayMonth(DateTime.fromMillisecondsSinceEpoch(c.mailDate))}',
              style: TextStyle(color: a.sub)),
          box(Icons.calendar_today_outlined, [
            Expanded(child: Text(c.due != null ? tr('bis {date}', {'date': _dateText(c.due!)}) : tr('ohne Frist'),
                style: TextStyle(fontWeight: FontWeight.w700, color: a.text))),
            TextButton(onPressed: () => _setDue(context), child: Text(tr('Frist ändern'))),
          ]),
          if (remindPro && c.status == 'open')
            box(Icons.notifications_none_rounded, [
              Expanded(child: Text(c.remindAt != null ? tr('Erinnerung: {date}', {'date': _dateText(c.remindAt!)}) : tr('Erinnern'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: a.text))),
              if (c.remindAt != null)
                TextButton(onPressed: () => onUpdate({'remindAt': null}), child: Text(tr('Erinnerung entfernen')))
              else
                TextButton(onPressed: () => _setReminder(context), child: Text('${tr('Erinnern')} …')),
            ]),
          if (c.amount != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text.rich(TextSpan(children: [
            TextSpan(text: '${tr('Betrag')}: '),
            TextSpan(text: c.amount, style: const TextStyle(fontWeight: FontWeight.w800)),
          ]), style: TextStyle(color: a.text))),
          const SizedBox(height: 18),
          Text(tr('Aus der Mail').toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: .7, color: a.sub)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 3)), color: a.chip),
            child: SelectableText.rich(evidence, style: TextStyle(color: a.text, height: 1.5, fontStyle: FontStyle.italic)),
          ),
          const SizedBox(height: 18),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PillButton(label: tr('Mail öffnen'), icon: Icons.mail_outline_rounded, small: true, onPressed: () => _openMail(context)),
            if (c.due != null)
              c.eventId != null
                  ? TagChip(tr('Im Kalender'), icon: Icons.check_rounded, tone: TagTone.ok)
                  : PillButton(label: tr('In Kalender'), icon: Icons.calendar_today_outlined, small: true, onPressed: () => _toCalendar(context)),
            PillButton(label: tr('Falsch erkannt'), small: true, kind: PillKind.danger, onPressed: () {
              onUpdate({'status': 'dismissed'});
              onBack();
            }),
          ]),
        ]),
      ),
    ]);
  }
}

String dayKeyOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
