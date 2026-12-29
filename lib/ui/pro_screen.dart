import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../services/purchases.dart';
import 'account_screen.dart';
import 'kit.dart';
import 'style.dart';
import '../l10n/tr.dart';

/// Prüft eine Pro-Funktion. Ohne Freischaltung erscheint das Angebot.
Future<bool> requirePro(BuildContext context, Extension e) async {
  final c = AppScope.read(context);
  if (c.has(e)) return true;
  await ProScreen.open(context, highlight: e);
  return c.has(e);
}

/// Angaro Free vs. Angaro Pro.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key, this.highlight});

  final Extension? highlight;

  static Future<void> open(BuildContext context, {Extension? highlight}) => Navigator.of(context).push(
      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => ProScreen(highlight: highlight)));

  @override
  State<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends State<ProScreen> with WidgetsBindingObserver {
  Future<List<ProPlan>>? _plans;
  String _selected = 'pro_yearly';
  bool _busy = false;
  bool _waitingForBrowser = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Zurück aus dem Browser (Stripe) → Status neu laden.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waitingForBrowser) {
      _waitingForBrowser = false;
      AppScope.read(context).syncCloud();
    }
  }

  void _load() {
    final c = AppScope.read(context);
    _plans = c.purchases.plans().catchError((Object _) => <ProPlan>[]);
  }

  Future<void> _buy(List<ProPlan> plans) async {
    final c = AppScope.read(context);
    if (!c.cloud.isSignedIn) {
      final ok = await AccountScreen.open(context, reason: tr('Melde dich an, damit Angaro Pro auf all deinen Geräten gilt.'));
      if (ok != true || !mounted) return;
    }
    final plan = plans.firstWhere((p) => p.id == _selected, orElse: () => plans.first);
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await c.purchases.buy(plan);
      if (r == PurchaseOutcome.openedBrowser) _waitingForBrowser = true;
      if (r == PurchaseOutcome.purchased) messenger.showSnackBar(SnackBar(content: Text(tr('Willkommen bei Angaro Pro!'))));
      if (r == PurchaseOutcome.failed) messenger.showSnackBar(SnackBar(content: Text(tr('Kauf fehlgeschlagen'))));
    } on CloudException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    if (!c.cloud.isSignedIn) {
      await AccountScreen.open(context);
      return;
    }
    setState(() => _busy = true);
    try {
      await c.purchases.restore();
      messenger.showSnackBar(SnackBar(content: Text(c.entitlements.pro ? tr('Angaro Pro ist aktiv') : tr('Keine Käufe gefunden'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pro = c.entitlements.pro;

    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(22)),
              child: Icon(Icons.auto_awesome_rounded, color: scheme.onPrimary, size: 36),
            ),
            const SizedBox(height: 16),
            Text(pro ? tr('Du hast Angaro Pro') : tr('Angaro Pro'), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              pro
                  ? tr('Alle Erweiterungen sind auf jedem Gerät mit deinem Angaro-Konto freigeschaltet.')
                  : tr('Alle Erweiterungen in einem Abo – gilt auf iPhone, Android, Mac und Windows.'),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            _ComparisonTable(highlight: widget.highlight),
            const SizedBox(height: 20),
            if (!pro && PurchaseService.noSales)
              _NoSales(busy: _busy, onRefresh: _restore)
            else if (!pro)
              FutureBuilder<List<ProPlan>>(
                future: _plans,
                builder: (context, snap) {
                  final plans = snap.data;
                  if (plans == null) return const Center(child: CircularProgressIndicator());
                  if (plans.isEmpty) {
                    return Text(tr('Das Abo ist gerade nicht verfügbar. Bitte später erneut versuchen.'));
                  }
                  final sel = plans.firstWhere((p) => p.id == _selected, orElse: () => plans.first);
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final p in plans)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PlanTile(
                          plan: p,
                          selected: _selected == p.id,
                          badge: p.id == 'pro_yearly' ? tr('Günstiger') : p.lifetime ? tr('einmalig') : null,
                          onTap: () => setState(() => _selected = p.id),
                        ),
                      ),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _busy ? null : () => _buy(plans),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      child: _busy
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(sel.trialDays > 0
                              ? tr('{n} Tage gratis testen', {'n': '${sel.trialDays}'})
                              : tr('Angaro Pro holen')),
                    ),
                    if (sel.lifetime) ...[
                      const SizedBox(height: 8),
                      Text(tr('Einmal zahlen, für immer alle Pro-Funktionen – auch alle, die noch kommen. Der KI-Assistent Peyk hat dabei ein monatliches Kontingent.'),
                          textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
                    ],
                    if (sel.trialDays > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        tr('{n} Tage gratis, danach {p}', {'n': '${sel.trialDays}', 'p': _PlanTile.perPeriod(sel)}),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ]);
                },
              )
            else ...[
              if (c.entitlements.proExpiresAt != null)
                Text(tr(c.entitlements.proTrial ? 'Kostenloser Test bis {v}' : c.entitlements.proRenews ? 'Verlängert sich am {v}' : 'Läuft bis {v}', {'v': _date(c.entitlements.proExpiresAt!)}),
                    style: TextStyle(color: scheme.onSurfaceVariant))
              else
                // Unbefristet: auf Lebenszeit gekauft (oder dauerhaft vergeben) – nichts zu verwalten
                Text(tr('Auf Lebenszeit – keine weiteren Zahlungen.'), style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              // Ohne Verkauf in der App auch kein Link zur Abo-Verwaltung im Web
              if (!PurchaseService.noSales && c.entitlements.proExpiresAt != null)
                OutlinedButton(onPressed: () => c.purchases.manage(), child: Text(tr('Abo verwalten'))),
            ],
            if (!PurchaseService.noSales) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: _busy ? null : _restore, child: Text(tr('Käufe wiederherstellen'))),
            const SizedBox(height: 8),
            Text(
              PurchaseService.usesStore
                  ? tr('Das Abo verlängert sich automatisch, wenn du es nicht mindestens 24 Stunden vor Ablauf kündigst. Kündigen jederzeit in den Einstellungen deines Stores.')
                  : tr('Bezahlung sicher über Stripe. Kündigen jederzeit unter „Abo verwalten“.'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            const _LegalLinks(),
            ],
          ]),
        ),
      ),
    ));
  }

  static String _date(DateTime d) => '${d.day}.${d.month}.${d.year}';
}

class _ComparisonTable extends StatelessWidget {
  const _ComparisonTable({this.highlight});

  final Extension? highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget row(String label, String? detail, bool free, {bool hl = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: hl ? scheme.primaryContainer : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (detail != null)
                  Text(detail, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ]),
            ),
            SizedBox(
              width: 52,
              child: Icon(free ? Icons.check_rounded : Icons.remove_rounded,
                  color: free ? scheme.primary : scheme.outline),
            ),
            SizedBox(width: 52, child: Icon(Icons.check_rounded, color: scheme.primary)),
          ]),
        );

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(20)),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(children: [
            const Expanded(child: SizedBox()),
            SizedBox(width: 52, child: Text(tr('Free'), textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant))),
            SizedBox(width: 52, child: Text(tr('Pro'), textAlign: TextAlign.center, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w800))),
          ]),
        ),
        row(tr('Automatisch sortiert, Später, Erledigt'), tr('Personen, Updates, Newsletter'), true),
        row(tr('Kontakte & Geburtstage'), tr('auf allen Geräten abgeglichen'), true),
        row(tr('Unbegrenzt viele Mail-Konten'), null, true),
        for (final e in Extension.values)
          row(e.label, e.description, false, hl: e == highlight),
        row(tr('Blockieren & Stumm'), tr('Blockierte Absender landen im Spam-Ordner, stummgeschaltete melden sich nicht. Gilt auf allen deinen Geräten.'), false),
        row(tr('Kurzlinks durchleuchten'), tr('Der Safety Check schaut hinter Kurzlinks und Freigabe-Links und warnt, wenn ein Programm oder Archiv (.exe, .zip …) dahintersteckt.'), false),
        row(tr('Quarantäne für verdächtige Mails'), tr('Die Mail kommt in den Ordner „Quarantäne“ – dort sind Links und Bilder gesperrt.'), false),
        row(tr('Anhang-Bibliothek'), tr('Alle Anhänge aller Postfächer an einem Ort – Free: letzte 30 Tage, Pro: letzte 12 Monate.'), true),
        row(tr('Ordner vorschlagen'), tr('Neue Mails dorthin, wo die alten des Absenders liegen – auf Wunsch gleich als Regel.'), true),
        row(tr('Monatsrückblick'), tr('Was Angaro im letzten Monat für dich getan hat.'), true),
        row('Sender Guard', tr('Mails von unbekannten Absendern warten, bis du sie durchlässt.'), false),
        row(tr('Chapar – Wegwerf-Adressen'), tr('Eigene Adressen @chaparbox.com für Gewinnspiele, Shops und Newsletter. Sie erscheinen als Ordner „Chapar“.'), false),
      ]),
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({required this.plan, required this.selected, required this.onTap, this.badge});

  final ProPlan plan;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  /// „69,99 € / Jahr“ bzw. „6,99 € / Monat“
  static String perPeriod(ProPlan p) =>
      p.lifetime ? (p.price ?? '–') : tr(p.yearly ? '{p} / Jahr' : '{p} / Monat', {'p': p.price ?? '–'});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: scheme.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(plan.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            if (badge != null)
              Container(
                margin: const EdgeInsets.only(right: 10),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(999)),
                child: Text(badge!, style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer)),
              ),
            Text(plan.price == null ? '–' : perPeriod(plan), style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

/// iPhone/iPad und Android: kein Verkauf in der App – nur Hinweis, Anmelden und Status aktualisieren.
class _NoSales extends StatelessWidget {
  const _NoSales({required this.busy, required this.onRefresh});

  final bool busy;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('Angaro Pro wird in dieser App nicht verkauft. Ist dein Angaro-Konto bereits Pro, ist hier automatisch alles freigeschaltet.'),
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.45),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        if (!c.cloud.isSignedIn)
          FilledButton(
            onPressed: () => AccountScreen.open(context),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(tr('Mit Angaro-Konto anmelden')),
          )
        else
          OutlinedButton(
            onPressed: busy ? null : onRefresh,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(tr('Status aktualisieren')),
          ),
      ]),
    );
  }
}

/// Pflicht im App Store: Nutzungsbedingungen und Datenschutz direkt auf der Kaufseite.
class _LegalLinks extends StatelessWidget {
  const _LegalLinks();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, decoration: TextDecoration.underline);
    Widget link(String label, String path) => TextButton(
          onPressed: () => launchUrl(Uri.parse('https://angaro.io/${Tr.lang}/$path'), mode: LaunchMode.externalApplication),
          child: Text(label, style: style),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // Zustimmung beim Kauf: Mit dem Tippen auf „Kaufen“ gelten die AGB
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text(tr('Mit dem Kauf akzeptierst du die Nutzungsbedingungen und nimmst die Datenschutzerklärung zur Kenntnis.'),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AngaroColors.of(context).sub)),
      ),
      Wrap(alignment: WrapAlignment.center, children: [
        link(tr('Nutzungsbedingungen'), 'terms'),
        link(tr('Datenschutz'), 'privacy'),
      ]),
    ]);
  }
}
