import 'dart:async';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import 'kit.dart';
import 'leak_texts.dart';
import 'pro_screen.dart';
import 'style.dart';

/// Einstellungen → Leak Alert (Pro): überwachte Adressen, Funde in Datenlecks, Risikowert, „Jetzt prüfen“ –
/// dazu der Passwort-Check für alle. Gleiche Daten und Texte wie die Website (Konto → Leak Alert,
/// web/components/LeakAlertCard.tsx), über `/v1/leak`.
const _red = Color(0xFFD64545);

class LeakAlertPane extends StatefulWidget {
  const LeakAlertPane({super.key});

  @override
  State<LeakAlertPane> createState() => _LeakAlertPaneState();
}

class _LeakAlertPaneState extends State<LeakAlertPane> {
  Map<String, Object?>? _st;
  String? _err;
  String _busy = '';
  bool _showDone = false;
  Timer? _poll;
  final _pw = TextEditingController();
  int? _pwResult; // -1 = Fehler
  bool _pwBusy = false;

  CloudService get _cloud => AppScope.read(context).cloud;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _load();
      // übersetzte Beschreibungen entstehen im Hintergrund – einmal kurz danach nachladen
      _poll = Timer(const Duration(seconds: 8), _load);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _pw.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || !_cloud.isSignedIn) return;
    try {
      final s = await _cloud.leakState(Tr.lang);
      if (!mounted) return;
      setState(() => _st = s);
      // Während einer Prüfung alle 3 s nachsehen
      if (s['running'] == true) {
        _poll?.cancel();
        _poll = Timer(const Duration(seconds: 3), _load);
      }
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    }
  }

  List<String> get _mailEmails => {for (final a in AppScope.read(context).allAccounts) a.email.toLowerCase()}.toList()..sort();

  Future<void> _run(String key, Future<void> Function() f) async {
    setState(() {
      _busy = key;
      _err = null;
    });
    try {
      await f();
      await _load();
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _save(Map<String, Object?> p, String key) => _run(key, () => _cloud.leakSave(p));

  Map<String, Object?> get _prefs => (_st?['prefs'] as Map?)?.cast<String, Object?>() ?? const {};
  List<Map<String, Object?>> _list(String k) => [for (final x in (_st?[k] as List? ?? const [])) (x as Map).cast<String, Object?>()];

  String _date(int ms, {bool month = false}) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return month ? '${d.month.toString().padLeft(2, '0')}/${d.year}' : '${d.day}.${d.month}.${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    if (!c.cloud.isSignedIn) {
      return KitPane(children: [Text(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'), style: TextStyle(color: a.sub))]);
    }
    final st = _st;
    if (st == null) {
      return KitPane(children: [
        if (_err != null)
          Text(_err!, style: TextStyle(color: _red))
        else
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
      ]);
    }
    final on = _prefs['on'] == true;
    final pro = st['pro'] == true;
    final available = st['available'] == true;
    final findings = _list('findings');
    final open = findings.where((f) => f['doneAt'] == null).toList();
    final done = findings.where((f) => f['doneAt'] != null).toList();
    final risk = (st['risk'] as num?)?.toInt() ?? 0;
    final running = st['running'] == true;
    final checkedAt = (st['checkedAt'] as num?)?.toInt();
    final gap = (st['manualGapMs'] as num?)?.toInt() ?? 0;
    final canCheck = !running && _busy.isEmpty && (checkedAt == null || DateTime.now().millisecondsSinceEpoch - checkedAt >= gap);
    final level = risk >= 60
        ? LeakT.riskHigh
        : risk >= 30
            ? LeakT.riskMid
            : risk > 0
                ? LeakT.riskLow
                : LeakT.riskNone;
    final ring = risk >= 60
        ? const Color(0xFFFF5B65)
        : risk >= 30
            ? const Color(0xFFF2B01E)
            : const Color(0xFF2FD39A);
    final withPw = open.where((f) => (f['data'] as List? ?? const []).contains('password')).length;

    return KitPane(children: [
      // Einleitung, Einschalten bzw. Pro-Hinweis
      Text(LeakT.lead, style: TextStyle(color: a.sub, height: 1.4)),
      if (!available) ...[const SizedBox(height: 10), Text(LeakT.unavailable, style: TextStyle(color: _red))],
      if (_err != null) ...[const SizedBox(height: 10), Text(_err!, style: TextStyle(color: _red))],
      if (!pro && !on) ...[
        const SizedBox(height: 12),
        Text(LeakT.proOnly, style: TextStyle(color: a.text, height: 1.4)),
        const SizedBox(height: 10),
        PillGroup(stackSingle: true, children: [PillButton(label: tr('Angaro Pro ansehen'), kind: PillKind.primary, onPressed: () => ProScreen.open(context))]),
      ],
      if (pro && !on && available) ...[
        const SizedBox(height: 12),
        Text(LeakT.consent, style: TextStyle(color: a.sub, fontSize: 13, height: 1.4)),
        const SizedBox(height: 10),
        PillGroup(stackSingle: true, children: [
          PillButton(
              label: LeakT.turnOn,
              kind: PillKind.primary,
              busy: _busy == 'on',
              onPressed: _busy.isEmpty ? () => _save({'on': true, 'accounts': _mailEmails}, 'on') : null),
        ]),
      ],

      // Risiko + Jetzt prüfen
      if (on) ...[
        SectionLabel(level),
        Row(children: [
          SizedBox(
            width: 54,
            height: 54,
            child: Stack(alignment: Alignment.center, children: [
              CircularProgressIndicator(value: risk / 100, strokeWidth: 6, color: ring, backgroundColor: a.border),
              Text('$risk', style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([open.length == 1 ? LeakT.openOne : LeakT.openN(open.length), if (withPw > 0) LeakT.withPw(withPw)].join(' · '),
                  style: TextStyle(color: a.text, fontSize: 14)),
              const SizedBox(height: 2),
              Text(
                  running
                      ? LeakT.checking
                      : checkedAt != null
                          ? LeakT.checked(_date(checkedAt))
                          : LeakT.never,
                  style: TextStyle(color: a.sub, fontSize: 13)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        PillGroup(stackSingle: true, children: [
          PillButton(label: LeakT.checkNow, busy: _busy == 'check' || running, onPressed: canCheck ? () => _run('check', _cloud.leakCheck) : null),
        ]),
      ],

      // Funde
      if (on && running && checkedAt == null) ...[const SizedBox(height: 12), Text('${LeakT.checking} ${LeakT.noneYet}', style: TextStyle(color: a.sub))],
      if (on && checkedAt != null && open.isEmpty) ...[const SizedBox(height: 12), Text('✓ ${LeakT.none}', style: TextStyle(color: a.text))],
      for (final f in [...open, if (_showDone) ...done]) _finding(f),
      if (done.isNotEmpty) ...[
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: () => setState(() => _showDone = !_showDone), child: Text(_showDone ? LeakT.hideDone : LeakT.showDone(done.length))),
        ),
      ],

      // Was überwacht wird und wie gemeldet wird
      if (on) ...[
        SectionLabel(LeakT.watch),
        ToggleRow(title: LeakT.srcLogin, value: _prefs['login'] == true, onChanged: _busy.isEmpty ? (v) => _save({'login': v}, 'login') : null),
        ToggleRow(
            title: LeakT.srcAccounts,
            value: (_prefs['accounts'] as List? ?? const []).isNotEmpty,
            onChanged: _busy.isEmpty && _mailEmails.isNotEmpty ? (v) => _save({'accounts': v ? _mailEmails : <String>[]}, 'acc') : null),
        ToggleRow(title: LeakT.srcAngaro, value: _prefs['angaro'] == true, onChanged: _busy.isEmpty ? (v) => _save({'angaro': v}, 'angaro') : null),
        ToggleRow(title: LeakT.srcChapar, value: _prefs['chapar'] == true, onChanged: _busy.isEmpty ? (v) => _save({'chapar': v}, 'chapar') : null),
        SectionLabel(LeakT.notify),
        ToggleRow(title: LeakT.push, value: _prefs['push'] == true, onChanged: _busy.isEmpty ? (v) => _save({'push': v}, 'push') : null),
        ToggleRow(title: LeakT.mail, value: _prefs['mail'] == true, onChanged: _busy.isEmpty ? (v) => _save({'mail': v}, 'mail') : null),
        const SizedBox(height: 10),
        PillGroup(children: [
          PillButton(label: LeakT.turnOff, onPressed: _busy.isEmpty ? () => _save({'on': false}, 'off') : null),
          PillButton(
            label: LeakT.deleteAll,
            kind: PillKind.danger,
            onPressed: _busy.isEmpty
                ? () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        actionsAlignment: MainAxisAlignment.center,
                        title: Text(textAlign: TextAlign.center, LeakT.nav),
                        content: Text(LeakT.deleteAsk),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Löschen'))),
                        ],
                      ),
                    );
                    if (ok == true) await _run('delete', _cloud.leakDelete);
                  }
                : null,
          ),
        ]),
      ],

      // Passwort-Check (für alle)
      SectionLabel(LeakT.pwTitle),
      Text(LeakT.pwLead, style: TextStyle(color: a.sub, fontSize: 13, height: 1.4)),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _pw,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: LeakT.pwInput),
            onChanged: (_) => setState(() => _pwResult = null),
            onSubmitted: (_) => _checkPw(),
          ),
        ),
        const SizedBox(width: 10),
        PillButton(label: LeakT.pwCheck, kind: PillKind.primary, busy: _pwBusy, onPressed: _pw.text.isEmpty || _pwBusy ? null : _checkPw),
      ]),
      if (_pwResult != null) ...[
        const SizedBox(height: 8),
        Text(
          _pwResult! < 0
              ? LeakT.pwError
              : _pwResult! > 0
                  ? LeakT.pwBad(_pwResult!)
                  : LeakT.pwOk,
          style: TextStyle(color: _pwResult! == 0 ? const Color(0xFF1F9A66) : _red, fontSize: 13.5),
        ),
      ],
    ]);
  }

  Future<void> _checkPw() async {
    if (_pw.text.isEmpty) return;
    setState(() => _pwBusy = true);
    int r;
    try {
      r = await _cloud.pwnedCount(_pw.text);
    } catch (_) {
      r = -1;
    }
    if (mounted) {
      setState(() {
        _pwResult = r;
        _pwBusy = false;
      });
    }
  }

  Widget _finding(Map<String, Object?> f) {
    final a = AngaroColors.of(context);
    final isDone = f['doneAt'] != null;
    final urgent = f['urgent'] == true && !isDone;
    final breach = f['breach'] as String? ?? '?';
    final date = (f['date'] as num?)?.toInt();
    final foundAt = (f['foundAt'] as num?)?.toInt() ?? 0;
    final data = [for (final d in (f['data'] as List? ?? const [])) d as String];
    final kind = f['kind'] as String? ?? 'login';
    final pillColor = isDone
        ? const Color(0xFF1F9A66)
        : urgent
            ? _red
            : const Color(0xFFD08A00);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: a.pane,
        borderRadius: BorderRadius.circular(a.calm ? 10 : 16),
        border: Border.all(color: urgent ? _red.withValues(alpha: .5) : a.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(date != null ? '$breach – ${LeakT.breachOf(_date(date, month: true))}' : breach,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, color: isDone ? a.sub : a.text)),
              const SizedBox(height: 2),
              Text(LeakT.foundOn(_date(foundAt)), style: TextStyle(color: a.sub, fontSize: 12.5)),
            ]),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(color: pillColor.withValues(alpha: .14), borderRadius: BorderRadius.circular(a.calm ? 6 : 999)),
            child: Text(
                isDone
                    ? LeakT.done
                    : urgent
                        ? LeakT.urgent
                        : LeakT.older,
                style: TextStyle(color: pillColor, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
        if (data.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final d in data)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: d == 'password' ? _red.withValues(alpha: .12) : a.chip,
                  borderRadius: BorderRadius.circular(a.calm ? 6 : 999),
                ),
                child: Text(LeakT.data(d), style: TextStyle(fontSize: 12, color: d == 'password' ? _red : a.text)),
              ),
          ]),
        ],
        const SizedBox(height: 10),
        Text.rich(
            TextSpan(children: [
              TextSpan(text: '${LeakT.affected}: ', style: TextStyle(color: a.sub)),
              TextSpan(text: f['address'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
              TextSpan(text: ' · ${LeakT.kind(kind)}', style: TextStyle(color: a.sub)),
            ]),
            style: TextStyle(fontSize: 13, color: a.text)),
        if (data.contains('password')) ...[
          const SizedBox(height: 4),
          Text('${LeakT.passwords}: ${LeakT.pw(f['pw'] as String? ?? 'unknown')}', style: TextStyle(fontSize: 13, color: a.text)),
        ],
        if ((f['desc'] as String?)?.isNotEmpty ?? false) ...[
          const SizedBox(height: 8),
          Text(f['desc'] as String, style: TextStyle(fontSize: 12.5, color: a.sub, height: 1.4)),
        ],
        if (!isDone) ...[
          if (data.contains('password')) _act(LeakT.actPw(breach)),
          if ((f['domain'] as String?)?.isNotEmpty ?? false) _act(LeakT.actSafety(f['domain'] as String)),
          if (data.contains('phone')) _act(LeakT.actPhone),
          if (data.contains('address')) _act(LeakT.actAddr),
        ],
        const SizedBox(height: 12),
        PillGroup(stackSingle: true, children: [
          PillButton(
            label: isDone ? LeakT.reopen : LeakT.done,
            kind: isDone ? PillKind.ghost : PillKind.primary,
            busy: _busy == f['id'],
            onPressed: _busy.isEmpty ? () => _run(f['id'] as String, () => _cloud.leakDone(f['id'] as String, !isDone)) : null,
          ),
        ]),
      ]),
    );
  }

  Widget _act(String text) {
    final a = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.arrow_forward_rounded, size: 16, color: a.accent)),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: a.text, fontWeight: FontWeight.w500))),
      ]),
    );
  }
}
