import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'style.dart';

/// „Was ist neu“ – einmal je neuer App-Version auf diesem Gerät: die ersten 3 Punkte der Release Notes
/// (kommen über angaro.io/api/whats-new, gleich wie im Webmailer).
class WhatsNewDialog {
  WhatsNewDialog._();

  static const _key = 'whatsnew.seen';
  static bool _asked = false;

  static Future<void> maybeShow(BuildContext context) async {
    if (_asked) return;
    _asked = true;
    final c = AppScope.read(context);
    final version = AngaroVersion.current;
    if (c.store.kvGet(_key) == version) return;
    Map<String, Object?> j;
    try {
      j = await c.cloud.api.whatsNew(Tr.lang);
    } catch (_) {
      _asked = false; // später noch einmal versuchen
      return;
    }
    final items = (j['items'] as List? ?? const []).whereType<Map>().toList();
    // Nur zeigen, wenn die Notizen zu dieser oder einer älteren Version gehören (Web kann schon weiter sein)
    if (items.isEmpty || j['version'] != version) {
      c.store.kvSet(_key, version);
      return;
    }
    if (!context.mounted) return;
    c.store.kvSet(_key, version);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final k = AngaroColors.of(ctx);
        const colors = [Color(0xFFB517E0), Color(0xFF2F6FEC), Color(0xFF16A34A)];
        IconData icon(String? n) => switch (n) {
              'attach' => Icons.attach_file_rounded,
              'folder' => Icons.folder_outlined,
              'calendar' => Icons.calendar_month_outlined,
              'shield' => Icons.shield_outlined,
              'shieldWarn' => Icons.gpp_maybe_outlined,
              _ => Icons.auto_awesome_outlined,
            };
        return AlertDialog(
          title: Column(children: [
            Text('Angaro $version', style: TextStyle(fontSize: 13, color: k.sub, fontWeight: FontWeight.w400)),
            const SizedBox(height: 2),
            Text(tr('Das ist dazugekommen'), textAlign: TextAlign.center),
          ]),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (!k.calm) ...[
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(color: colors[i % colors.length], borderRadius: BorderRadius.circular(10)),
                        child: Icon(icon(items[i]['icon'] as String?), size: 18, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${items[i]['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        if ('${items[i]['text'] ?? ''}'.isNotEmpty) Text('${items[i]['text']}', style: TextStyle(color: k.sub, fontSize: 13.5, height: 1.35)),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                launchUrl(Uri.parse('https://angaro.io/${Tr.lang}/support#neu'), mode: LaunchMode.externalApplication);
              },
              child: Text(tr('Alle Neuerungen')),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Los geht’s'))),
          ],
        );
      },
    );
  }
}
