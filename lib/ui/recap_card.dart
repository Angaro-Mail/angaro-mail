import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'format.dart';
import 'pro_screen.dart';
import 'style.dart';

/// Monatsrückblick (wie im Webmailer, components/RecapCard.tsx): Zahlen des Vormonats,
/// bei Free der Pro-Teil unscharf mit „Pro testen“ (In-App-Kauf über die Pro-Seite, nie ein Link nach außen).
class RecapCard extends StatelessWidget {
  const RecapCard({super.key, required this.r});

  final Map<String, Object?> r;

  static String rowLabel(String k) => switch (k) {
        'checked' => tr('Mails geprüft'),
        'danger' => tr('Gefahren erkannt'),
        'warned' => tr('Auffällige Mails'),
        'leaks' => tr('Neue Datenlecks'),
        'held' => tr('Von Sender Guard zurückgehalten'),
        'peyk' => tr('Hilfen von PEYK'),
        'chapar' => tr('Über Chapar-Adressen empfangen'),
        'pixels' => tr('Tracking-Pixel blockiert'),
        _ => tr('Tracking-Links entschärft'),
      };

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final pro = r['pro'] == true;
    int n(String key) => ((r[key] as num?) ?? 0).toInt();
    final month = '${r['month'] ?? ''}';
    final parts = month.split('-');
    final period = parts.length == 2 ? '${monthName(int.tryParse(parts[1]) ?? 1)} ${parts[0]}' : month;
    final kpis = pro ? ['checked', 'danger', 'leaks'] : ['checked', 'danger'];
    final rows = (pro ? ['warned', 'held', 'peyk', 'chapar', 'pixels', 'links'] : ['warned', 'pixels', 'links']).where((x) => n(x) > 0).toList();
    const ink = Color(0xFF1C1530), sub = Color(0xFF6B6480), line = Color(0xFFEEE6F5), tile = Color(0xFFF6F2FB);
    final radius = k.calm ? 10.0 : 22.0;
    final head = k.calm
        ? BoxDecoration(color: k.calmHero)
        : BoxDecoration(gradient: LinearGradient(colors: pro ? const [Color(0xFF1C0D33), Color(0xFFB517E0)] : const [Color(0xFF2A2440), Color(0xFF5A4F78)]));

    Widget kpi(String key, {bool locked = false}) {
      final v = n(key);
      final color = locked ? ink : key == 'danger' && v > 0 ? const Color(0xFFE0353F) : key == 'leaks' ? (v > 0 ? const Color(0xFFE0353F) : const Color(0xFF1AA86A)) : ink;
      final value = Text(locked ? '••' : groupDigits(v), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color, height: 1.1));
      return Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(k.calm ? 8 : 14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            locked ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4), child: value) : value,
            const SizedBox(height: 2),
            // immer Platz für zwei Zeilen, damit alle Kacheln gleich hoch sind
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(11.5) * 1.3 * 2,
              child: Text(locked ? 'Leak Alert' : rowLabel(key), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: sub, height: 1.3)),
            ),
          ]),
        ),
      );
    }

    Widget row(String label, String value) => Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: line))),
          child: Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5, color: sub))),
            Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ink)),
          ]),
        );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(radius),
          border: k.calm ? Border.all(color: k.border) : null,
          boxShadow: k.calm ? null : const [BoxShadow(color: Color(0x33000000), blurRadius: 40, offset: Offset(0, 18))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            decoration: head,
            padding: const EdgeInsets.fromLTRB(22, 18, 10, 18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('Dein Rückblick · {period}', {'period': period}).toUpperCase(),
                      style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
                  const SizedBox(height: 6),
                  Text(pro ? tr('Das hat Pro für dich getan') : tr('Das hat Angaro für dich getan'),
                      style: serif(20, color: Colors.white, weight: FontWeight.w700).copyWith(height: 1.25)),
                ]),
              ),
              IconButton(
                tooltip: tr('Schließen'),
                onPressed: c.dismissRecap,
                icon: const Icon(Icons.close, color: Colors.white, size: 20),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [for (final x in kpis) kpi(x), if (!pro) kpi('leaks', locked: true)]),
              const SizedBox(height: 12),
              for (final x in rows) row(rowLabel(x), groupDigits(n(x))),
              if (!pro)
                Stack(alignment: Alignment.center, children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                    child: Column(children: [
                      for (final x in ['held', 'peyk', 'leaks']) row(rowLabel(x), '•••'),
                    ]),
                  ),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(tr('Mit Pro dazu: Leak Alert, Sender Guard und PEYK'), textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF4A4360))),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () => ProScreen.open(context),
                      child: Text(tr('Angaro Pro ansehen')),
                    ),
                  ]),
                ]),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => c.setRecapOn(false),
                  style: TextButton.styleFrom(foregroundColor: sub, padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6)),
                  child: Text(tr('Rückblick ausschalten'),
                      style: const TextStyle(fontSize: 13, decoration: TextDecoration.underline)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
