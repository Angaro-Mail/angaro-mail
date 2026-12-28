import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'ai.dart';
import 'format.dart';
import 'message_view.dart';
import 'kit.dart';
import 'pro_screen.dart';
import 'style.dart';

/// PEYK „Frag PEYK“: Frage in normaler Sprache → Suche auf dem Gerät → höchstens 8 Mails an die KI → Antwort mit Quellen.
class AskInboxSheet extends StatefulWidget {
  const AskInboxSheet({super.key});

  static Future<void> open(BuildContext context) async {
    if (!await requirePro(context, Extension.ai) || !context.mounted) return;
    if (!await AiConsent.ensure(context) || !context.mounted) return;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => const AskInboxSheet());
  }

  @override
  State<AskInboxSheet> createState() => _AskInboxSheetState();
}

class _AskInboxSheetState extends State<AskInboxSheet> {
  final _q = TextEditingController();
  bool _busy = false;
  String? _answer, _error;
  bool _none = false;
  List<MessageSummary> _sources = const [];

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final question = _q.text.trim();
    if (question.isEmpty || _busy) return;
    final c = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = _answer = null;
      _none = false;
      _sources = const [];
    });
    try {
      final plan = await c.cloud.askPlan(question);
      final found = <String, MessageSummary>{};
      for (final q in plan.queries) {
        for (final m in c.store.search(q, limit: 30)) {
          if (plan.since != null && m.date.isBefore(plan.since!)) continue;
          found['${m.accountId}|${m.ref.folderPath}|${m.ref.uid}'] = m;
        }
      }
      final top = found.values.toList()..sort((a, b) => b.date.compareTo(a.date));
      final pick = top.take(8).toList();
      if (pick.isEmpty) {
        if (mounted) setState(() => _none = true);
        return;
      }
      final mails = <Map<String, String>>[];
      for (final m in pick) {
        String text = '';
        try {
          final content = await c.service.content(m.ref);
          text = content.plainText ?? MimeUtils.htmlToText(content.html ?? '');
        } catch (_) {
          // nicht ladbar (offline): nur Betreff und Absender
        }
        mails.add({
          'ref': '${m.accountId}|${m.ref.folderPath}|${m.ref.uid}',
          'from': m.from.toString(),
          'subject': m.subject,
          'date': shortDate(m.date),
          'text': text.length > 2500 ? text.substring(0, 2500) : text,
        });
      }
      final r = await c.cloud.ask(question, Tr.lang, mails);
      if (!mounted) return;
      setState(() {
        _answer = r.answer;
        _sources = [for (final s in r.sources) if (found[s] != null) found[s]!];
      });
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final c = AppScope.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 14, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: Text.rich(TextSpan(children: [for (final (i, x) in tr('Frag PEYK').split('PEYK').indexed) ...[if (i > 0) const TextSpan(text: 'PEYK', style: TextStyle(fontFamily: 'Oxanium', fontWeight: FontWeight.w600, fontSize: 17, letterSpacing: 1.2)), TextSpan(text: x)]]), style: TextStyle(color: k.accent, fontSize: 18, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _q,
                autofocus: true,
                maxLength: 500,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _run(),
                decoration: InputDecoration(isDense: true, counterText: '', hintText: tr('z. B. Wann kommt mein Paket von Amazon?')),
              ),
            ),
            const SizedBox(width: 8),
            PillButton(label: tr('Fragen'), small: true, kind: PillKind.primary, busy: _busy, onPressed: _busy ? null : _run),
          ]),
          const SizedBox(height: 8),
          Text(tr('Gesucht wird in deinem Postfach. Nur die gefundenen Mails (höchstens 8, gekürzt) gehen an den KI-Dienst.'), style: TextStyle(fontSize: 12, color: k.sub)),
          if (_busy) ...[const SizedBox(height: 10), Text(tr('PEYK sucht in deinem Postfach …'), style: TextStyle(color: k.sub))],
          if (_error != null) ...[const SizedBox(height: 10), Text(_error!, style: const TextStyle(color: Color(0xFFB4412B)))],
          if (_none) ...[const SizedBox(height: 12), Text(tr('Dazu habe ich in deinem Postfach keine passenden Mails gefunden.'))],
          if (_answer != null) ...[
            const SizedBox(height: 12),
            SelectableText(_answer!, style: TextStyle(fontSize: 15, height: 1.5, color: k.text)),
            if (_sources.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(tr('Quellen').toUpperCase(), style: TextStyle(fontSize: 12, letterSpacing: .6, color: k.sub, fontWeight: FontWeight.w600)),
              for (final m in _sources)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(m.subject.isEmpty ? '—' : m.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${m.from.name ?? m.from.email} · ${shortDate(m.date)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    c.open(m.ref);
                    Navigator.of(context).pop();
                    Navigator.of(context).push(mailRoute(MessageScreen(messageRef: m.ref)));
                  },
                ),
            ],
          ],
        ]),
      ),
    );
  }
}
