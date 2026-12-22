import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/weekly_report.dart';
import 'format.dart';
import 'kit.dart';
import 'style.dart';

/// Wöchentlicher Schutz-Bericht als eigenes Fenster (öffnet beim Tippen auf die Mitteilung).
/// Zeigt die Zahlen aus der Mitteilung – ohne Payload die laufende Woche.
class WeeklyReportScreen extends StatelessWidget {
  const WeeklyReportScreen({super.key, required this.at, required this.stats});

  final DateTime at;
  final Map<String, int> stats;

  static Future<void> open(BuildContext context, {String? payload}) {
    final decoded = WeeklyReport.decode(payload);
    final at = decoded?.$1 ?? DateTime.now();
    final stats = decoded?.$2 ?? ProtectStats(AppScope.read(context).cloud.store).week(at);
    return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WeeklyReportScreen(at: at, stats: stats)));
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final from = DateTime(at.year, at.month, at.day - (at.weekday - 1));
    final to = DateTime(from.year, from.month, from.day + 6);
    final total = stats.values.fold<int>(0, (a, b) => a + b);
    final items = <(String, IconData, Color, String, String)>[
      ('pixels', Icons.visibility_off_outlined, k.accent, tr('Zählpixel blockiert'),
          tr('Unsichtbare Bilder, die verraten würden, wann du eine Mail öffnest.')),
      ('scripts', Icons.code_off_rounded, k.accent, tr('Skripte blockiert'),
          tr('Programmcode in Mails, den Angaro vor dem Anzeigen entfernt.')),
      ('links', Icons.link_off_rounded, k.accent, tr('Tracking-Links entschärft'),
          tr('Links, bei denen Angaro die Nachverfolgung entfernt hat.')),
      ('warned', Icons.error_outline_rounded, const Color(0xFFC77700), tr('Auffällige Mails markiert'),
          tr('Mails, bei denen der Safety Check zur Vorsicht rät.')),
      ('danger', Icons.gpp_bad_outlined, const Color(0xFFD03B3B), tr('Gefährliche Mails erkannt'),
          tr('Mails mit klaren Anzeichen für Phishing oder Betrug.')),
    ];
    return AngaroBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Kopf wie alle Seiten (runder Knopf links, Titel mittig); Schließen führt zurück zum Posteingang
        appBar: AppBar(
          title: Text(tr('Schutz-Bericht')),
          leading: CloseButton(onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst)),
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 28), children: [
                // Kopf: Schild, Titel, Woche, Summe
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(22),
                    // Kopf in der gewählten App-Farbe
                    color: k.calm ? k.calmHero : null,
                    gradient: k.calm ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [k.accent, Color.lerp(k.accent, const Color(0xFFB04DE0), .45)!]),
                  ),
                  child: Row(children: [
                    Container(
                      width: 54, height: 54,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .18), borderRadius: BorderRadius.circular(16)),
                      child: const Icon(Icons.shield_outlined, color: Colors.white, size: 30),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('Dein Schutz-Bericht'), style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 3),
                        Text('${dayMonth(from)} – ${dayMonth(to)}', style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 13.5)),
                      ]),
                    ),
                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('$total', style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, height: 1)),
                      const SizedBox(height: 2),
                      Text(tr('abgewehrt'), style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 12)),
                    ]),
                  ]),
                ),
                const SizedBox(height: 14),
                for (final (key, icon, color, label, hint) in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: k.pane, border: Border.all(color: k.border), borderRadius: BorderRadius.circular(16)),
                      child: Row(children: [
                        Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(color: k.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
                          child: Icon(icon, size: 21, color: k.accent),
                        ),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: k.text)),
                            const SizedBox(height: 2),
                            Text(hint, style: TextStyle(fontSize: 12.5, height: 1.35, color: k.sub)),
                          ]),
                        ),
                        const SizedBox(width: 10),
                        Text('${stats[key] ?? 0}',
                            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: (stats[key] ?? 0) > 0 ? color : k.sub.withValues(alpha: .5))),
                      ]),
                    ),
                  ),
                const SizedBox(height: 6),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.lock_outline_rounded, size: 14, color: k.sub),
                  const SizedBox(width: 6),
                  Flexible(child: Text(tr('Gezählt wird nur auf deinem Gerät – nichts davon verlässt es.'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: k.sub))),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
