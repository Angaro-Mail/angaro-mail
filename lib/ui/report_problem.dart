import 'dart:convert';

// ignore: unused_import
import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../services/diagnostics.dart';
import '../services/errors.dart';
import 'kit.dart';
import 'style.dart';

/// „Problem melden“: Beschreibung plus (freiwillig) Diagnosedaten an das Angaro-Team.
/// Vor dem Senden ist genau einsehbar, was übertragen wird.
class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({super.key, this.previewDiagnostics, this.previewSignedIn, this.window = false});

  /// Als Fenster (iPad, Mac, Windows, Linux) statt eigener Seite
  final bool window;

  /// Nur für Vorschau-Bilder: feste Diagnosedaten und Anmeldestatus (ohne App-Zustand)
  final Map<String, Object?>? previewDiagnostics;
  final bool? previewSignedIn;

  /// Breit (≥900 px) als Fenster wie „Neuer Termin“, am Handy als eigene Seite
  static Future<void> open(BuildContext context) {
    if (MediaQuery.sizeOf(context).width >= 900) {
      return showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const ReportProblemScreen(window: true),
      );
    }
    return Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportProblemScreen()));
  }

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  final _message = TextEditingController();
  final _email = TextEditingController();
  bool _withDiag = true;
  bool _busy = false;
  Map<String, Object?>? _diag;

  @override
  void initState() {
    super.initState();
    _diag = widget.previewDiagnostics;
    if (_diag != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final d = await Diagnostics.collect(AppScope.read(context));
      if (mounted) setState(() => _diag = d);
    });
  }

  @override
  void dispose() {
    _message.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _showData() async {
    final text = const JsonEncoder.withIndent('  ').convert(_diag ?? const {});
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Diese Daten werden gesendet')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35)),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Schließen')))],
      ),
    );
  }

  Future<void> _send() async {
    final msg = _message.text.trim();
    if (msg.length < 3) return;
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      final diag = _withDiag ? (_diag ?? await Diagnostics.collect(c)) : null;
      final ticket = await c.cloud.reportProblem(
        message: msg,
        email: c.cloud.isSignedIn ? null : _email.text,
        lang: Tr.lang,
        diagnostics: diag,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          actionsAlignment: MainAxisAlignment.center,
          title: Text(textAlign: TextAlign.center, tr('Danke für deine Meldung!')),
          content: Text(ticket != null
              ? tr('Wir haben Ticket #{n} angelegt. Unsere Antwort bekommst du per Mail und im Supportportal.', {'n': '$ticket'})
              : _email.text.trim().isNotEmpty
                  ? tr('Wir sehen uns das an und melden uns per Mail.')
                  : tr('Wir sehen uns das an.')),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
        ),
      );
      nav.maybePop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = widget.previewSignedIn ?? AppScope.of(context).cloud.isSignedIn;
    final k = AngaroColors.of(context);
    final canSend = !_busy && _message.text.trim().length >= 3;
    final form = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(tr('Etwas funktioniert nicht? Beschreib kurz, was passiert ist – mit den Diagnosedaten können wir den Fehler schneller finden und beheben.'),
          style: TextStyle(color: k.sub, height: 1.4)),
      const SizedBox(height: 14),
      TextField(
        controller: _message,
        minLines: 4,
        maxLines: 10,
        maxLength: 5000,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: tr('Was ist passiert? Was hast du davor gemacht?')),
      ),
      if (!signedIn) ...[
        const SizedBox(height: 6),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: InputDecoration(hintText: tr('Deine E-Mail-Adresse für die Antwort (freiwillig)'), hintMaxLines: 2),
        ),
      ],
      const SizedBox(height: 10),
      ToggleRow(
        title: tr('Diagnosedaten mitsenden'),
        subtitle: tr('App-Version, Gerät, Server-Einstellungen der Konten, Sync- und Push-Status und die letzten Fehlermeldungen.'),
        value: _withDiag,
        onChanged: _busy ? null : (v) => setState(() => _withDiag = v),
      ),
      if (_withDiag)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _diag == null ? null : _showData,
            icon: btnIcon(context, const Icon(Icons.visibility_outlined, size: 18)),
            label: Text(tr('Gesendete Daten ansehen')),
          ),
        ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: k.accent.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.lock_outline_rounded, size: 18, color: k.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('Es werden keine Mails, keine Betreffzeilen, keine Kontakte und keine Passwörter übertragen. E-Mail-Adressen werden unkenntlich gemacht. Der Bericht wird nach 90 Tagen gelöscht.'),
              style: TextStyle(fontSize: 13, color: k.text, height: 1.4),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: canSend ? _send : null,
        icon: btnIcon(context,
            _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded, size: 18)),
        label: Text(tr('Senden')),
      ),
    ]);
    if (widget.window) {
      final h = MediaQuery.sizeOf(context).height;
      return Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 600, maxHeight: h * .88),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(56, 20, 12, 4),
              child: Row(children: [
                Expanded(child: Text(tr('Problem melden'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: tr('Schließen'),
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ]),
            ),
            Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), child: form)),
          ]),
        ),
      );
    }
    return AngaroBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(tr('Problem melden'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              AngaroCard(padding: const EdgeInsets.all(20), child: form),
            ]),
          ),
        ),
      ),
    );
  }
}
