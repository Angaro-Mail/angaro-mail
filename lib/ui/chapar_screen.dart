import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'kit.dart';
import 'format.dart';
import 'message_list.dart' show SwipeActions, SwipeAction;
import 'message_view.dart';
import 'pro_screen.dart';
import 'style.dart';

/// Chapar (Angaro Pro): Wegwerf-Empfangsadressen @chaparbox.com – wie im Webmailer.
/// Jede Adresse ist ein Unterordner; die Mails liegen verschlüsselt in der Angaro Cloud. Nur Empfang.

void _toast(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)
    ?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3)));

/// Neue Adresse anlegen (öffnet danach den Ordner)
Future<void> openNewChapar(BuildContext context) async {
  final c = AppScope.read(context);
  if (!c.isPro) {
    await ProScreen.open(context);
    return;
  }
  final list = c.chapar ?? await c.cloud.chaparList();
  if (!context.mounted) return;
  if (list.aliases.length >= list.max) {
    _toast(context, tr('Alle {max} Adressen vergeben – lösche eine, um Platz zu machen.', {'max': list.max}));
    return;
  }
  // breit (iPad, Mac, Windows, Linux) als Fenster wie „Neuer Termin“, am Handy als Blatt – Aufbau wie im Webmailer
  final wide = MediaQuery.sizeOf(context).width >= 900;
  final created = wide
      ? await showDialog<ChaparAlias>(
          context: context,
          builder: (_) => Dialog(
            insetPadding: const EdgeInsets.all(24),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _NewChapar(list: list, window: true)),
          ),
        )
      : await showModalBottomSheet<ChaparAlias>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _NewChapar(list: list),
        );
  if (created == null || !context.mounted) return;
  _toast(context, tr('Adresse kopiert'));
  await ChaparScreen.open(context, created.id);
}

class _NewChapar extends StatefulWidget {
  const _NewChapar({required this.list, this.window = false});

  final ChaparList list;

  /// Als Fenster: ✕ oben rechts, Schaltflächen unten fest
  final bool window;

  @override
  State<_NewChapar> createState() => _NewChaparState();
}

class _NewChaparState extends State<_NewChapar> {
  final _label = TextEditingController();
  String _address = '';
  Object _days = 30;
  bool _notify = false;
  bool _busy = false;
  String? _err;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _suggest();
    _label.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 350), _suggest);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _label.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    try {
      final a = await AppScope.read(context).cloud.chaparSuggest(_label.text.trim());
      if (mounted) setState(() => _address = a);
    } catch (_) {}
  }

  Future<void> _create() async {
    final label = _label.text.trim();
    if (label.isEmpty) return;
    setState(() { _busy = true; _err = null; });
    final c = AppScope.read(context);
    try {
      final (list, alias) = await c.cloud.chaparCreate(label: label, address: _address.isEmpty ? null : _address, expiresDays: _days, notify: _notify);
      c.setChapar(list);
      await Clipboard.setData(ClipboardData(text: alias.address));
      if (mounted) Navigator.pop(context, alias);
    } catch (e) {
      if (mounted) setState(() { _err = '$e'; _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final free = (widget.list.max - widget.list.aliases.length).clamp(0, widget.list.max);
    Widget chip(Object v, String label) {
      final on = _days == v;
      return ChoiceChip(label: Text(label), selected: on, onSelected: (_) => setState(() => _days = v));
    }

    final buttons = Row(children: [
      Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen')))),
      const SizedBox(width: 10),
      Expanded(
        child: FilledButton(
          onPressed: _busy || free == 0 ? null : _create,
          child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('Erstellen und kopieren'), textAlign: TextAlign.center),
        ),
      ),
    ]);
    final form = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Neue Chapar-Adresse'), textAlign: TextAlign.center, style: serif(22, color: k.text)),
      const SizedBox(height: 6),
      Text(tr('Für Gewinnspiele, Shops und Newsletter – deine echte Adresse bleibt verborgen.'),
          textAlign: TextAlign.center, style: TextStyle(color: k.sub, height: 1.4)),
      const SizedBox(height: 18),
      Text(tr('Wofür?'), style: TextStyle(fontWeight: FontWeight.w700, color: k.text, fontSize: 13)),
      const SizedBox(height: 6),
      TextField(
        controller: _label,
        autofocus: true,
        maxLength: 80,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: tr('z. B. Billa-Gewinnspiel'), counterText: ''),
      ),
      const SizedBox(height: 14),
      Text(tr('Deine neue Adresse'), style: TextStyle(fontWeight: FontWeight.w700, color: k.text, fontSize: 13)),
      const SizedBox(height: 6),
      Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(
          color: k.accent.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: k.accent.withValues(alpha: .6)),
        ),
        child: Row(children: [
          Expanded(child: Text(_address.isEmpty ? '…' : _address, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, color: k.text, fontFamily: 'monospace'))),
          TextButton.icon(onPressed: _suggest, icon: btnIcon(context, const Icon(Icons.refresh_rounded, size: 16)), label: Text(tr('Neu'))),
        ]),
      ),
      const SizedBox(height: 14),
      Text(tr('Erlischt'), style: TextStyle(fontWeight: FontWeight.w700, color: k.text, fontSize: 13)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        chip(7, tr('7 Tage')), chip(30, tr('30 Tage')), chip(90, tr('90 Tage')), chip('never', tr('nie')),
      ]),
      const SizedBox(height: 8),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: Text(tr('Mitteilungen bei neuen Mails')),
        value: _notify,
        onChanged: (v) => setState(() => _notify = v),
      ),
      Text(tr('Reine Empfangsadresse – antworten ist nicht möglich. Noch {n} von {max} Adressen frei.', {'n': free, 'max': widget.list.max}),
          textAlign: TextAlign.center, style: TextStyle(color: k.sub, fontSize: 12.5)),
      if (_err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_err!, style: const TextStyle(color: Color(0xFFB4412B)))),
    ]);

    if (widget.window) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Stack(children: [
            SingleChildScrollView(padding: const EdgeInsets.fromLTRB(26, 26, 26, 18), child: form),
            Positioned(top: 8, right: 8, child: IconButton(tooltip: tr('Abbrechen'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded))),
          ]),
        ),
        const Divider(height: 1),
        Padding(padding: const EdgeInsets.fromLTRB(26, 14, 26, 20), child: buttons),
      ]);
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(22, 0, 22, 22 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          form,
          const SizedBox(height: 18),
          buttons,
          const SizedBox(height: 6),
        ]),
      ),
    );
  }
}

/// Ordner einer Chapar-Adresse
class ChaparScreen extends StatefulWidget {
  const ChaparScreen({super.key, required this.aliasId, this.onOpenMail});

  final String aliasId;

  /// In den Spalten der Startseite: Mail rechts im Lesebereich öffnen (liefert true, wenn sie gelöscht wurde)
  final Future<bool?> Function(ChaparMail m)? onOpenMail;

  static Future<void> open(BuildContext context, String aliasId) async {
    final c = AppScope.read(context);
    if (MediaQuery.sizeOf(context).width >= 1100) {
      c.openChapar(aliasId);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChaparScreen(aliasId: aliasId)));
  }

  @override
  State<ChaparScreen> createState() => _ChaparScreenState();
}

class _ChaparScreenState extends State<ChaparScreen> {
  List<ChaparMail>? _mails;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await AppScope.read(context).cloud.chaparMails(widget.aliasId);
      if (mounted) setState(() => _mails = m);
    } catch (e) {
      if (mounted) {
        setState(() => _mails = const []);
        _toast(context, '$e');
      }
    }
  }

  Future<void> _update({String? label, bool? active, bool? notify, Object? expiresDays}) async {
    final c = AppScope.read(context);
    try {
      c.setChapar(await c.cloud.chaparUpdate(widget.aliasId, label: label, active: active, notify: notify, expiresDays: expiresDays));
    } catch (e) {
      if (mounted) _toast(context, '$e');
    }
  }

  Future<void> _rename(ChaparAlias a) async {
    final input = TextEditingController(text: a.label);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Umbenennen')),
        content: TextField(controller: input, autofocus: true, maxLength: 80, decoration: InputDecoration(labelText: tr('Neuer Name:'))),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, input.text.trim()), child: Text(tr('Umbenennen'))),
        ])],
      ),
    );
    if (v != null && v.isNotEmpty && v != a.label) await _update(label: v);
  }

  Future<void> _extend() async {
    final v = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (v, l) in [(7, tr('7 Tage')), (30, tr('30 Tage')), (90, tr('90 Tage')), ('never', tr('nie'))])
            ListTile(title: Text(l), onTap: () => Navigator.pop(ctx, v)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (v != null) await _update(expiresDays: v);
  }

  /// Handy: wie im Posteingang durchwischen – hier nur zum Löschen (kein „Erledigt“)
  Widget _swipe(ChaparMail m, Widget card) {
    if (!(Platform.isIOS || Platform.isAndroid)) return card;
    return SwipeActions(
      key: ValueKey('chapar-${m.id}'),
      start: const [],
      end: [
        SwipeAction(Icons.delete_outline_rounded, tr('Löschen'), const Color(0xFFB4412B), () async {
          final c = AppScope.read(context);
          try {
            await c.cloud.chaparDeleteMails([m.id]);
            if (mounted) setState(() => _mails?.remove(m));
            unawaited(c.loadChapar());
          } catch (e) {
            if (mounted) _toast(context, '$e');
          }
        }, removes: true),
      ],
      child: card,
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        content: Text(tr('Adresse samt allen Mails löschen? Mails an diese Adresse kommen danach nicht mehr an.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB4412B)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Löschen')),
          ),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    final c = AppScope.read(context);
    final nav = Navigator.of(context);
    try {
      c.setChapar(await c.cloud.chaparDelete(widget.aliasId));
      nav.pop();
    } catch (e) {
      if (mounted) _toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final a = c.chapar?.aliases.where((x) => x.id == widget.aliasId).firstOrNull;
    final embedded = widget.onOpenMail != null;
    if (a == null) return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: embedded ? null : AppBar(), body: const Center(child: CircularProgressIndicator())));
    final state = switch (a.state) {
      ChaparState.off => tr('abgeschaltet'),
      ChaparState.expired => tr('abgelaufen'),
      ChaparState.paused => tr('ruht (ohne Pro)'),
      ChaparState.active => null,
    };
    const red = Color(0xFFB4412B);
    Widget action(String label, VoidCallback onTap, {bool danger = false, IconData? icon}) => PillButton(
          label: label,
          icon: icon,
          small: true,
          kind: danger ? PillKind.danger : PillKind.ghost,
          onPressed: onTap,
        );

    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
      body: SafeArea(bottom: false, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Kopf wie die Mail-Liste
      ColumnHead(
        title: a.label,
        subtitle: tr('{n} Mails', {'n': a.total}),
        leading: embedded ? null : ColumnHead.back(context),
        actions: [RoundIconButton(icon: Icons.refresh_rounded, tooltip: tr('Jetzt abrufen'), onPressed: () { _load(); c.loadChapar(); })],
      ),
      const SizedBox(height: 10),
      Expanded(child: RefreshIndicator(
        onRefresh: () async {
          await _load();
          await c.loadChapar();
        },
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
          // Adresse mit Kopieren
          Material(
            color: k.accent.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: a.address));
                if (context.mounted) _toast(context, tr('Adresse kopiert'));
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(children: [
                  Icon(Icons.alternate_email_rounded, size: 18, color: k.accent),
                  const SizedBox(width: 10),
                  Expanded(child: Text(a.address, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: k.text))),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(k.calm ? 6 : 999)),
                    child: Text(tr('Kopieren'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: k.text)),
                  ),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text.rich(TextSpan(children: [
              if (state != null) TextSpan(text: '$state · ', style: const TextStyle(color: red, fontWeight: FontWeight.w700)),
              TextSpan(text: a.expiresAt == null ? tr('Erlischt nie') : tr('Erlischt am {d}', {'d': longDate(a.expiresAt!)})),
              TextSpan(text: ' · ${tr('{n} Mails', {'n': a.total})}'),
            ]), style: TextStyle(color: k.sub, fontSize: 13)),
          ),
          const SizedBox(height: 10),
          // Verwalten: alle Schaltflächen in einer Box (wie PEYK in der Mail-Ansicht)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Color.alphaBlend(k.accent.withValues(alpha: .05), k.pane),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Color.alphaBlend(k.accent.withValues(alpha: .30), k.border)),
              boxShadow: softShadow(context, strength: .6),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.tune_rounded, size: 18, color: k.accent),
                const SizedBox(width: 8),
                Text(tr('Verwalten'), style: serif(17, color: k.text, weight: FontWeight.w700)),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
            if (a.state != ChaparState.off) action(tr('Verlängern'), _extend, icon: Icons.update_rounded),
            action(tr('Umbenennen'), () => _rename(a), icon: Icons.edit_outlined),
            action(a.notify ? tr('Mitteilungen an') : tr('Mitteilungen aus'), () => _update(notify: !a.notify),
                icon: a.notify ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
            if (a.state == ChaparState.off)
              action(tr('Wieder einschalten'), () => _update(active: true), icon: Icons.power_settings_new_rounded)
            else
              action(tr('Abschalten'), () => _update(active: false), danger: true, icon: Icons.power_settings_new_rounded),
            action(tr('Löschen'), _delete, danger: true, icon: Icons.delete_outline_rounded),
              ]),
            ]),
          ),
          const SizedBox(height: 14),
          if (_mails == null)
            const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
          else if (_mails!.isEmpty)
            Padding(
              padding: const EdgeInsets.all(30),
              child: Text(tr('Noch keine Mails. Gib die Adresse beim Gewinnspiel oder im Shop an.'), textAlign: TextAlign.center, style: TextStyle(color: k.sub)),
            )
          else
            for (final m in _mails!) ...[
              _swipe(m, UnreadGlow(
                active: !m.seen,
                color: k.accent,
                child: DecoratedBox(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: softShadow(context, strength: .8)),
                child: Material(
                color: k.pane,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: !m.seen ? BorderSide(color: k.accent.withValues(alpha: .55), width: 1.2) : BorderSide(color: k.border.withValues(alpha: .55)),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  hoverColor: k.hover,
                  onTap: () async {
                    final deleted = widget.onOpenMail != null
                        ? await widget.onOpenMail!(m)
                        : await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ChaparMailScreen(mail: m)));
                    if (!mounted) return;
                    setState(() {
                      m.seen = true;
                      if (deleted == true) _mails!.remove(m);
                    });
                    unawaited(c.loadChapar());
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                      SenderAvatar(m.sender, radius: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text(m.sender.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 15, color: k.text, fontWeight: m.seen ? FontWeight.w500 : FontWeight.w700))),
                            const SizedBox(width: 8),
                            Text(shortDate(m.receivedAt), style: TextStyle(fontSize: 12.5, color: k.sub)),
                          ]),
                          const SizedBox(height: 3),
                          // wie im Posteingang: Punkt, darunter nur der Betreff
                          Row(children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(color: m.seen ? k.sub.withValues(alpha: .5) : k.text, shape: BoxShape.circle),
                            ),
                            Expanded(child: Text(subjectOf(m.subject), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: m.seen ? k.sub : k.text, fontWeight: m.seen ? FontWeight.w400 : FontWeight.w600))),
                          ]),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
              ),
              )),
              const SizedBox(height: 8),
            ],
        ]),
      )),
      ])),
    ));
  }
}

/// Eine Mail aus Chapar – gleicher Kopf und Mail-Körper wie im Posteingang, ohne Antworten
class ChaparMailScreen extends StatefulWidget {
  const ChaparMailScreen({super.key, required this.mail, this.onDeleted});

  final ChaparMail mail;

  /// Im Lesebereich der Startseite: nach dem Löschen schließen statt Seite zurück
  final VoidCallback? onDeleted;

  @override
  State<ChaparMailScreen> createState() => _ChaparMailScreenState();
}

class _ChaparMailScreenState extends State<ChaparMailScreen> {
  late Future<MessageContent> _content = _load();
  List<int>? _raw;
  // externe Bilder wie bei normalen Mails erst auf Wunsch
  bool _allowRemote = false;

  Future<MessageContent> _load() async {
    final cloud = AppScope.read(context).cloud;
    final raw = _raw ??= await cloud.chaparRaw(widget.mail.id);
    if (!widget.mail.seen) unawaited(cloud.chaparSeen([widget.mail.id]).catchError((_) {}));
    return chaparContent(widget.mail, raw, allowRemote: _allowRemote);
  }

  Future<void> _delete() async {
    final nav = Navigator.of(context);
    try {
      await AppScope.read(context).cloud.chaparDeleteMails([widget.mail.id]);
      if (widget.onDeleted != null) {
        widget.onDeleted!();
      } else {
        nav.pop(true);
      }
    } catch (e) {
      if (mounted) _toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final summary = widget.mail.summary;
    final page = Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(automaticallyImplyLeading: widget.onDeleted == null, actions: [
        IconButton(tooltip: tr('Löschen'), icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
      ]),
      body: FutureBuilder<MessageContent>(
        future: _content,
        builder: (context, snap) => ListView(padding: EdgeInsets.fromLTRB(narrow ? 14 : 28, 8, narrow ? 14 : 28, 32), children: [
          MailHeader(summary: summary, narrow: narrow, subject: subjectOf(summary.subject)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF2F7D5B).withValues(alpha: .10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF2F7D5B).withValues(alpha: .25)),
            ),
            child: Row(children: [
              const Icon(Icons.shield_outlined, size: 16, color: Color(0xFF2F7D5B)),
              const SizedBox(width: 8),
              Expanded(child: Text(_allowRemote ? tr('Über Chapar empfangen – deine echte Adresse bleibt verborgen.') : tr('Über Chapar empfangen – Bilder und Zählpixel blockiert, deine echte Adresse bleibt verborgen.'),
                  style: TextStyle(fontSize: 13, color: k.text))),
            ]),
          ),
          const SizedBox(height: 14),
          if (snap.hasError)
            Text('${snap.error}', style: const TextStyle(color: Color(0xFFB4412B)))
          else if (!snap.hasData)
            const Center(child: CircularProgressIndicator())
          else ...[
            if (snap.data!.hasRemoteImages && !_allowRemote) RemoteBanner(onAllow: () => setState(() {
              _allowRemote = true;
              _content = _load(); // neu aufbereiten, diesmal mit Bildern
            })),
            MailBody(content: snap.data!, allowRemote: _allowRemote),
          ],
        ]),
      ),
    );
    return widget.onDeleted != null ? page : AngaroBackdrop(child: page);
  }
}
