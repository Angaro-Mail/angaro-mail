import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';

/// Einmalige Zustimmung: Für den KI-Assistenten verlässt der Mailtext das Gerät.
class AiConsent {
  static const _key = 'ai.consent.v1';

  static Future<bool> ensure(BuildContext context) async {
    final store = AppScope.read(context).store;
    if (store.kvGet(_key) == 'yes') return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: const Icon(Icons.auto_awesome_rounded),
        title: Text(textAlign: TextAlign.center, tr('KI-Assistent verwenden?')),
        content: Text(
          tr('Für Zusammenfassungen und Antwortvorschläge wird der Text der jeweiligen Mail verschlüsselt an Angaro Cloud und von dort an den KI-Dienst übertragen. Er wird nur für diese Anfrage verwendet und nicht gespeichert oder zum Training genutzt.\n\nAlle anderen Funktionen von Angaro arbeiten weiterhin nur auf deinem Gerät.'),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Nicht jetzt'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Einverstanden'))),
        ])],
      ),
    );
    if (ok == true) store.kvSet(_key, 'yes');
    return ok == true;
  }
}

/// Schaltfläche + Ergebnis "Zusammenfassen" im Lesebereich.
class AiSummary extends StatefulWidget {
  const AiSummary({super.key, required this.content});

  final MessageContent content;

  @override
  State<AiSummary> createState() => _AiSummaryState();
}

class _AiSummaryState extends State<AiSummary> {
  String? _summary;
  String? _error;
  bool _busy = false;

  Future<void> _run() async {
    final c = AppScope.read(context);
    // Zusammenfassen gehört zum Free-Kontingent (5 im Monat, zählt die Cloud – 29.12.)
    if (!await AiConsent.ensure(context) || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await c.cloud.summarize(widget.content, lang: Tr.lang);
      if (mounted) setState(() => _summary = s);
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.freeQuota ? tr('Dein Free-Kontingent für diesen Monat ist aufgebraucht – mit Angaro Pro unbegrenzt.') : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_summary == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ActionChip(
            avatar: _busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(_error ?? tr('Zusammenfassen')),
            onPressed: _busy ? null : _run,
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(18)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.auto_awesome_rounded, color: scheme.onPrimaryContainer, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: SelectableText(_summary!, style: TextStyle(color: scheme.onPrimaryContainer, height: 1.4)),
        ),
      ]),
    );
  }
}
