import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:local_auth/local_auth.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import 'format.dart';
import 'message_view.dart';
import 'pin_dialog.dart';
import 'pro_screen.dart';
import 'kit.dart';
import 'style.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';

/// Tresor (Angaro Pro, wie im Webmailer): Mails Ende-zu-Ende verschlüsselt in der Angaro Cloud,
/// nicht mehr auf dem Mailserver. Öffnen mit Face ID / Touch ID (iPhone, iPad, Mac) oder PIN.
/// Breite Fenster: Tresor in der Mittelspalte, geöffnete Mail rechts (wie im Webmailer).
class VaultHost extends InheritedWidget {
  const VaultHost({super.key, required this.onOpen, required this.onLocked, required super.child});

  final void Function(String id, Map<String, Object?> item) onOpen;

  /// Tresor gesperrt → rechts nichts mehr zeigen
  final VoidCallback onLocked;

  static VaultHost? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<VaultHost>();

  @override
  bool updateShouldNotify(VaultHost old) => old.onOpen != onOpen || old.onLocked != onLocked;
}

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key, this.embedded = false});

  /// In der Mittelspalte der Startseite (ohne Zurück)
  final bool embedded;

  static Future<void> open(BuildContext context) async {
    final c = AppScope.read(context);
    if (!c.isPro) {
      await ProScreen.open(context);
      return;
    }
    if (!context.mounted) return;
    if (MediaQuery.sizeOf(context).width >= 1100) {
      c.setPage('vault');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VaultScreen()));
  }

  /// Mail in den Tresor (beim ersten Mal wird eine PIN festgelegt)
  static Future<void> moveTo(BuildContext context, MessageSummary m) async {
    final c = AppScope.read(context);
    if (!c.isPro) {
      await ProScreen.open(context);
      return;
    }
    if (c.vaultPin == null) {
      if (!context.mounted) return;
      final pin = await _askPin(context, create: true);
      if (pin == null) return;
      c.setVaultPin(pin);
    }
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await c.moveToVault(m);
      messenger?.showSnackBar(SnackBar(content: Text(tr('Im Tresor – vom Mailserver gelöscht')), behavior: SnackBarBehavior.floating));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('$e'), behavior: SnackBarBehavior.floating));
    }
  }

  /// PIN abfragen (create: festlegen mit Wiederholung). Liefert die PIN oder null.
  static Future<String?> _askPin(BuildContext context, {bool create = false, VaultPin? check}) => showPinDialog(
        context,
        title: tr('Tresor'),
        text: tr('Mails im Tresor liegen Ende-zu-Ende verschlüsselt in der Angaro Cloud und nicht mehr auf deinem Mailserver. Öffnen nur mit PIN (in den Apps auch mit Face ID).'),
        hint: create ? tr('PIN für den Tresor festlegen (4–8 Ziffern)') : tr('PIN eingeben'),
        button: tr('Öffnen'),
        create: create,
        check: check == null ? null : check.check,
      );

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> with WidgetsBindingObserver {
  bool _open = false;

  void _lock() {
    setState(() => _open = false);
    VaultHost.maybeOf(context)?.onLocked();
  }

  static bool get _biometrics => Platform.isIOS || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // App im Hintergrund → Tresor wieder zu
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) _lock();
  }

  Future<void> _unlock({bool pinOnly = false}) async {
    final c = AppScope.read(context);
    if (!pinOnly && _biometrics) {
      try {
        final auth = LocalAuthentication();
        if (await auth.isDeviceSupported()) {
          final ok = await auth.authenticate(localizedReason: tr('Tresor'));
          if (ok && mounted) setState(() => _open = true);
          if (ok) return;
        }
      } catch (_) {
        // kein Face ID / Touch ID → PIN
      }
    }
    if (!mounted) return;
    final pin = c.vaultPin;
    final entered = await VaultScreen._askPin(context, create: pin == null, check: pin);
    if (entered == null || !mounted) return;
    if (pin == null) c.setVaultPin(entered);
    setState(() => _open = true);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final items = c.vaultItems;
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
      body: SafeArea(bottom: false, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ColumnHead(
          title: tr('Tresor'),
          subtitle: _open ? tr('{n} Mails', {'n': items.length}) : null,
          leading: widget.embedded ? null : ColumnHead.back(context),
          actions: [if (_open) RoundIconButton(tooltip: tr('Sperren'), icon: Icons.lock_rounded, onPressed: _lock)],
        ),
        const SizedBox(height: 10),
        Expanded(child: !_open
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.lock_outline_rounded, size: 48, color: k.sub),
                  const SizedBox(height: 12),
                  Text(tr('Mails im Tresor liegen Ende-zu-Ende verschlüsselt in der Angaro Cloud und nicht mehr auf deinem Mailserver. Öffnen nur mit PIN (in den Apps auch mit Face ID).'),
                      textAlign: TextAlign.center, style: TextStyle(color: k.sub, height: 1.4)),
                  const SizedBox(height: 18),
                  if (_biometrics) FilledButton.icon(onPressed: _unlock, icon: btnIcon(context, const Icon(Icons.face_rounded)), label: Text(tr('Mit Face ID öffnen'))),
                  TextButton(onPressed: () => _unlock(pinOnly: true), child: Text(tr('PIN eingeben'))),
                ]),
              ),
            )
          : items.isEmpty
              ? Center(child: Text(tr('Der Tresor ist leer.'), style: TextStyle(color: k.sub)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 24),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (context, i) {
                    final (id, d) = items[i];
                    final from = (d['from'] as Map?)?.cast<String, Object?>() ?? const {};
                    final addr = Address(from['address'] as String? ?? '', (from['name'] as String?)?.isEmpty ?? true ? null : from['name'] as String?);
                    final date = DateTime.fromMillisecondsSinceEpoch(((d['date'] as num?) ?? 0).toInt());
                    // Gleiche Kachel wie im Posteingang (Avatar, Name + Datum, Punkt + Betreff)
                    return Material(
                      color: k.pane,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        hoverColor: k.hover,
                        onTap: () {
                          final host = VaultHost.maybeOf(context);
                          if (host != null) return host.onOpen(id, d);
                          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VaultMail(id: id, item: d)));
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            SenderAvatar(addr, radius: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Expanded(
                                    child: Text(addr.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 15, color: k.text, fontWeight: FontWeight.w500)),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(shortDate(date), style: TextStyle(fontSize: 12.5, color: k.sub)),
                                ]),
                                const SizedBox(height: 3),
                                Row(children: [
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Icon(Icons.lock_outline_rounded, size: 13, color: k.accent),
                                  ),
                                  Expanded(
                                    child: Text(subjectOf(d['subject'] as String? ?? ''),
                                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: k.sub)),
                                  ),
                                ]),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ])),
    ));
  }
}

class VaultMail extends StatefulWidget {
  const VaultMail({super.key, required this.id, required this.item, this.onDone});

  /// Im Lesebereich der Startseite: nach Zurückholen/Löschen schließen statt Seite zurück
  final VoidCallback? onDone;

  final String id;
  final Map<String, Object?> item;

  @override
  State<VaultMail> createState() => _VaultMailViewState();
}

class _VaultMailViewState extends State<VaultMail> {
  late final Future<Map<String, Object?>> _detail = AppScope.read(context).renderVault(widget.item);

  Future<void> _restore() async {
    final c = AppScope.read(context);
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await c.restoreVault(widget.id, widget.item);
      if (widget.onDone != null) {
        widget.onDone!();
      } else {
        nav.pop();
      }
      messenger?.showSnackBar(SnackBar(content: Text(tr('Zurück im Posteingang')), behavior: SnackBarBehavior.floating));
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('$e'), behavior: SnackBarBehavior.floating));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        content: Text(tr('Diese Mail endgültig löschen? Das lässt sich nicht rückgängig machen.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB4412B)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Endgültig löschen'))),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    AppScope.read(context).deleteVault(widget.id);
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final d = widget.item;
    final from = (d['from'] as Map?)?.cast<String, Object?>() ?? const {};
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(automaticallyImplyLeading: widget.onDone == null, actions: [
        IconButton(tooltip: tr('Zurück in den Posteingang'), icon: const Icon(Icons.move_to_inbox_outlined), onPressed: _restore),
        IconButton(tooltip: tr('Endgültig löschen'), icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
      ]),
      body: FutureBuilder<Map<String, Object?>>(
        future: _detail,
        builder: (context, snap) {
          final r = snap.data;
          // Gleicher Kopf und gleicher Mail-Körper wie im Posteingang
          List<Address> addrs(Object? v) => [
                for (final x in (v is List ? v : const []))
                  if (x is Map && x['address'] is String)
                    Address(x['address'] as String, (x['name'] as String?)?.isEmpty ?? true ? null : x['name'] as String?),
              ];
          final summary = MessageSummary(
            accountId: 'vault',
            folderPath: 'vault',
            uid: 0,
            subject: subjectOf(d['subject'] as String? ?? ''),
            from: Address(from['address'] as String? ?? '', (from['name'] as String?)?.isEmpty ?? true ? null : from['name'] as String?),
            to: addrs(r?['to'] ?? d['to']),
            cc: addrs(r?['cc'] ?? d['cc']),
            date: DateTime.fromMillisecondsSinceEpoch(((d['date'] as num?) ?? 0).toInt()),
          );
          final narrow = MediaQuery.sizeOf(context).width < 600;
          return ListView(padding: EdgeInsets.fromLTRB(narrow ? 14 : 28, 8, narrow ? 14 : 28, 32), children: [
            SelectableText(summary.subject, style: serif(narrow ? 24 : 28, color: k.text)),
            const SizedBox(height: 14),
            MailHeader(summary: summary, narrow: narrow, accountEmail: d['acc'] as String?),
            const SizedBox(height: 18),
            if (snap.hasError) Text('${snap.error}', style: const TextStyle(color: Color(0xFFB4412B)))
            else if (r == null) const Center(child: CircularProgressIndicator())
            else MailBody(content: MessageContent(
                summary: summary,
                plainText: r['text'] as String?,
                html: r['html'] as String?,
                attachments: const [],
                replyTo: const [],
              )),
          ]);
        },
      ),
    ));
  }
}
