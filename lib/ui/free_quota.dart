import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'format.dart';
import 'kit.dart';
import 'pro_screen.dart';
import 'style.dart';

/// Fenster „Free-Kontingente“ (Seitenleiste unter „Einstellungen“, nur Free) – wie Webmailer FreeQuota.tsx (29.12.)
Future<void> showFreeQuota(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _FreeQuotaDialog());

class _FreeQuotaDialog extends StatefulWidget {
  const _FreeQuotaDialog();

  @override
  State<_FreeQuotaDialog> createState() => _FreeQuotaDialogState();
}

class _FreeQuotaDialogState extends State<_FreeQuotaDialog> {
  Map<String, Object?>? _q;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).cloud.quota().then((q) {
      if (mounted) setState(() => _q = q);
    }).catchError((_) {
      if (mounted) setState(() => _q = const {});
    });
  }

  int _n(String group, String key, int fallback) {
    final g = _q?[group];
    return g is Map ? ((g[key] as num?)?.toInt() ?? fallback) : fallback;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final now = DateTime.now();
    final date = dayMonth(DateTime(now.year, now.month + 1, 1));
    final month = monthName(now.month);
    final warned = _n('safety', 'warned', 0), danger = _n('safety', 'danger', 0);
    final n = warned + danger;

    Widget row(IconData icon, Color color, String title, String sub, int used, int limit) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            IconTile(icon, size: 36, color: color),
            if (!k.calm) const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                Text(sub, style: TextStyle(color: k.sub, fontSize: 13)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: limit == 0 ? 0 : (used / limit).clamp(0, 1).toDouble(),
                    minHeight: 6,
                    backgroundColor: k.border,
                    color: used >= limit ? const Color(0xFFD18F06) : k.accent,
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Text('$used / $limit', style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
          ]),
        );

    return AlertDialog(
      actionsAlignment: MainAxisAlignment.center,
      title: Column(children: [
        Text(tr('Free-Kontingente'), textAlign: TextAlign.center, style: serif(20)),
        const SizedBox(height: 4),
        Text(tr('Setzt sich am {date} zurück', {'date': date}), textAlign: TextAlign.center, style: TextStyle(color: k.sub, fontSize: 13.5)),
      ]),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: _q == null
            ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            : Column(mainAxisSize: MainAxisSize.min, children: [
                if (n > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      IconTile(Icons.priority_high_rounded, size: 36, color: const Color(0xFFD18F06)),
                      if (!k.calm) const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(tr('Vorab-Check im {month}', {'month': month}), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                          Text(tr('{n} verdächtige Mails erkannt – davon {d} wahrscheinlich Betrug. Mit Pro siehst du, welche und warum.', {'n': '$n', 'd': '$danger'}),
                              style: TextStyle(color: k.sub, fontSize: 13)),
                        ]),
                      ),
                      const SizedBox(width: 12),
                      Text('$n', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22)),
                    ]),
                  ),
                row(Icons.auto_awesome_rounded, k.accent, tr('PEYK: Zusammenfassen & Antwortentwurf'),
                    tr('{n} pro Monat', {'n': '${_n('peyk', 'limit', 5)}'}), _n('peyk', 'used', 0), _n('peyk', 'limit', 5)),
                row(Icons.schedule_send_outlined, const Color(0xFF2F7FE0), tr('Später senden'),
                    tr('{n} pro Monat', {'n': '${_n('later', 'limit', 2)}'}), _n('later', 'used', 0), _n('later', 'limit', 2)),
                row(Icons.alternate_email_rounded, const Color(0xFF1D9E75), tr('Mail-Konten'),
                    tr('{n} in Free', {'n': '${_n('accounts', 'limit', Entitlements.freeAccountLimit)}'}),
                    c.allAccounts.length, _n('accounts', 'limit', Entitlements.freeAccountLimit)),
                const SizedBox(height: 10),
                Text(tr('Mit Pro ohne Grenzen – dazu Safety Check, Sender Guard, Leak Alert, Chapar und mehr'),
                    textAlign: TextAlign.center, style: TextStyle(color: k.sub, fontSize: 13)),
              ]),
      ),
      actions: [
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            ProScreen.open(context);
          },
          child: Text(tr('Angaro Pro ansehen')),
        ),
      ],
    );
  }
}
