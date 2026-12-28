// Weitere Bereiche der Einstellungen – gleich wie im Webmailer:
// Schreiben, Lesebestätigung, Automatische Antworten, Regeln, Kalender.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../services/purchases.dart';
import 'ai.dart';
import 'format.dart';
import 'dialog_actions.dart';
import 'kit.dart';
import 'message_view.dart';
import 'pro_screen.dart';
import 'style.dart';
import '../l10n/tr.dart';

/// Kleingedruckter Hinweis (wie `.hint`)
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: AngaroColors.of(context).sub, fontSize: 13, height: 1.45));
}

/// Hinweis-/Fehlerkasten (wie `.alert.info` / `.alert.err`)
class _Alert extends StatelessWidget {
  const _Alert(this.text, {this.error = false, this.action});

  final String text;
  final bool error;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (bg, fg) = error
        ? (dark ? const Color(0xFF3A1A15) : const Color(0xFFFBEAE6), dark ? const Color(0xFFF2B8AC) : const Color(0xFF8A2F1F))
        : (dark ? const Color(0xFF2B2414) : const Color(0xFFF6E9D2), dark ? const Color(0xFFECD29C) : const Color(0xFF6B4A14));
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: Text(text, style: TextStyle(color: fg, fontSize: 14, height: 1.4))),
        if (action != null) ...[const SizedBox(width: 10), action!],
      ]),
    );
  }
}

class _ProNote extends StatelessWidget {
  const _ProNote();

  @override
  Widget build(BuildContext context) => _Alert(
        tr('Mit Angaro Pro'),
        action: PillButton(label: tr(PurchaseService.proLabelKey), kind: PillKind.gold, small: true, onPressed: () => ProScreen.open(context)),
      );
}

/// „Gespeichert“ mit Häkchen
class _Saved extends StatelessWidget {
  const _Saved(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.check_rounded, size: 16, color: Color(0xFF1D7F5F)),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: const TextStyle(color: Color(0xFF1D7F5F), fontWeight: FontWeight.w600))),
      ]);
}

/// Feld mit Beschriftung darüber (wie `.field label`)
class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AngaroColors.of(context).text)),
          const SizedBox(height: 6),
          child,
        ]),
      );
}

/// Auswahl eines Mail-Kontos (bei mehreren Konten)
class _AccountPicker extends StatelessWidget {
  const _AccountPicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final list = c.accounts.where((a) => !a.isPop).toList();
    if (list.length < 2) return const SizedBox.shrink();
    return _Field(
      label: tr('Konto'),
      child: AngaroSelect<String>(
        value: value,
        items: [for (final a in list) SelectItem(a.email, a.email)],
        onChanged: onChanged,
      ),
    );
  }
}

/// Mail-Funktionen am Server laufen über angaro.io – dafür braucht es das Angaro-Konto.
class _NeedsCloud extends StatelessWidget {
  const _NeedsCloud();

  @override
  Widget build(BuildContext context) => _Alert(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'));
}

String _err(Object e) => e is CloudException ? e.message : '$e';
bool _isUnsupportedError(Object e) => e is CloudException && e.code == 'unsupported';

// ------------------------------------------------------------------ Schreiben

class ComposePane extends StatelessWidget {
  const ComposePane({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final doc = c.settingsDoc('compose');
    final undo = (doc['undoSeconds'] as num?)?.toInt() ?? 5;
    final pro = c.has(Extension.mailTools);
    return KitPane(children: [
      Row(children: [
        SectionLabel(tr('Senden rückgängig')),
        const SizedBox(width: 8),
        const ProPill(),
      ]),
      if (!pro) const _ProNote(),
      _Hint(tr('Nach dem Senden bleibt kurz Zeit, die Mail zurückzuholen – etwa wenn der Anhang fehlt.')),
      const SizedBox(height: 10),
      Opacity(
        opacity: pro ? 1 : .5,
        child: IgnorePointer(
          ignoring: !pro,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Segmented<int>(
              items: [for (final n in [0, 5, 10, 20, 30]) (n, n == 0 ? tr('Aus') : tr('{n} s', {'n': n}))],
              value: undo,
              onChanged: (n) => c.setSettingsDoc('compose', {...doc, 'undoSeconds': n}),
            ),
          ),
        ),
      ),
      // Angaro Free: Hinweis „Gesendet mit Angaro Mail“ ausblenden – wie im Webmailer
      if (!c.isPro) ...[
        const SizedBox(height: 22),
        SectionLabel(tr('Hinweis unter gesendeten Mails')),
        ToggleRow(
          title: tr('„Gesendet mit Angaro Mail“ ausblenden'),
          subtitle: tr('Mit Angaro Free steht unter deinen Mails ein kurzer Hinweis auf Angaro. Hier kannst du ihn ausblenden.'),
          value: doc['noFooter'] == true,
          onChanged: (v) => c.setSettingsDoc('compose', {...doc, 'noFooter': v}),
        ),
      ],
      // Verschlüsselung (PGP, Angaro Pro) – wie im Webmailer
      const SizedBox(height: 22),
      const _PgpSection(),
      // Geteilte große Dateien (Angaro Pro) – wie im Webmailer
      if (c.has(Extension.largeFiles) && c.cloud.isSignedIn) ...[
        const SizedBox(height: 22),
        const _SharedFiles(),
      ],
    ]);
  }
}

/// PGP: eigener Schlüssel je Konto (erzeugen, importieren, veröffentlichen, entfernen),
/// Autocrypt und die Schlüssel der Kontakte – gleiche Daten wie im Webmailer
class _PgpSection extends StatefulWidget {
  const _PgpSection();

  @override
  State<_PgpSection> createState() => _PgpSectionState();
}

class _PgpSectionState extends State<_PgpSection> {
  final _busy = <String>{};
  final _status = <String, String>{};

  static String _fp(String f) => [for (var i = 0; i < f.length; i += 4) f.substring(i, math.min(i + 4, f.length))].join(' ');

  Future<void> _run(String email, Future<void> Function() job) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(email));
    try {
      await job();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy.remove(email));
    }
  }

  Future<void> _import(Account account) async {
    final key = TextEditingController(), pass = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Vorhandenen Schlüssel importieren')),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: key,
              maxLines: 8,
              minLines: 5,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(hintText: tr('Privaten Schlüssel einfügen (-----BEGIN PGP PRIVATE KEY BLOCK-----)')),
            ),
            const SizedBox(height: 10),
            TextField(controller: pass, obscureText: true, decoration: InputDecoration(labelText: tr('Passwort des Schlüssels (falls vorhanden)'))),
          ]),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Importieren'))),
        ])],
      ),
    );
    final armored = key.text, passphrase = pass.text;
    key.dispose();
    pass.dispose();
    if (ok != true || armored.trim().isEmpty || !mounted) return;
    await _run(account.email, () => AppScope.read(context).pgpImport(account.email, armored, passphrase));
  }

  Future<void> _remove(String email) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Schlüssel entfernen')),
        content: Text(tr('Schlüssel wirklich entfernen? Verschlüsselte Mails an dich lassen sich danach nicht mehr öffnen.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Schlüssel entfernen'))),
        ])],
      ),
    );
    if (ok == true && mounted) AppScope.read(context).pgpRemoveOwn(email);
  }

  Future<void> _addPeer() async {
    final mail = TextEditingController(), key = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Schlüssel hinzufügen')),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: mail, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: tr('E-Mail-Adresse'))),
            const SizedBox(height: 10),
            TextField(
              controller: key,
              maxLines: 8,
              minLines: 5,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(hintText: tr('Öffentlichen Schlüssel einfügen (-----BEGIN PGP PUBLIC KEY BLOCK-----)')),
            ),
          ]),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Übernehmen'))),
        ])],
      ),
    );
    final email = mail.text.trim(), armored = key.text;
    mail.dispose();
    key.dispose();
    if (ok != true || email.isEmpty || !mounted) return;
    if (AppScope.read(context).pgpAddPeer(email, armored: armored, source: 'manual') == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Dieser Schlüssel gehört nicht zu der Adresse.'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final pro = c.has(Extension.pgp);
    final peers = c.pgpPeerKeys..sort((a, b) => a.email.compareTo(b.email));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        SectionLabel(tr('Verschlüsselung (PGP)')),
        const SizedBox(width: 8),
        const ProPill(),
      ]),
      if (!pro) const _ProNote(),
      _Hint(tr('Ende-zu-Ende verschlüsselte Mails nach dem OpenPGP-Standard – kompatibel mit Thunderbird, Proton, GnuPG und anderen.')),
      if (pro) ...[
        const SizedBox(height: 8),
        for (final account in c.accounts) ...[
          Builder(builder: (context) {
            final own = c.pgpOwnFor(account.email);
            final busy = _busy.contains(account.email);
            final status = _status[account.email];
            return KitRow(
              leading: Icon(own == null ? Icons.lock_open_rounded : Icons.lock_outline_rounded, size: 18, color: own == null ? k.sub : k.accent),
              title: account.email,
              subtitle: own == null
                  ? tr('Für {email} gibt es noch keinen Schlüssel.', {'email': account.email})
                  : '${tr('Fingerabdruck')}: ${_fp(own.fingerprint)}${status == null ? '' : '\n$status'}',
              trailing: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : PopupMenuButton<String>(
                      tooltip: tr('Mehr'),
                      icon: Icon(Icons.more_horiz_rounded, color: k.sub),
                      onSelected: (v) async {
                        final messenger = ScaffoldMessenger.of(context);
                        switch (v) {
                          case 'gen':
                            await _run(account.email, () => c.pgpGenerate(account.displayName, account.email));
                          case 'import':
                            await _import(account);
                          case 'copy':
                            await Clipboard.setData(ClipboardData(text: own!.armoredPublic));
                            messenger.showSnackBar(SnackBar(content: Text(tr('Kopiert'))));
                          case 'publish':
                            await _run(account.email, () async {
                              final r = await c.pgpPublish(own!);
                              _status[account.email] = r == 'published'
                                  ? tr('Veröffentlicht – andere finden deinen Schlüssel jetzt.')
                                  : tr('Fast fertig: keys.openpgp.org hat dir eine Bestätigungs-Mail geschickt.');
                            });
                          case 'remove':
                            await _remove(account.email);
                        }
                      },
                      itemBuilder: (_) => own == null
                          ? [
                              PopupMenuItem(value: 'gen', child: Text(tr('Schlüssel erzeugen'))),
                              PopupMenuItem(value: 'import', child: Text(tr('Vorhandenen Schlüssel importieren'))),
                            ]
                          : [
                              PopupMenuItem(value: 'copy', child: Text(tr('Öffentlichen Schlüssel kopieren'))),
                              PopupMenuItem(value: 'publish', child: Text(tr('Auf keys.openpgp.org veröffentlichen'))),
                              PopupMenuItem(value: 'remove', child: Text(tr('Schlüssel entfernen'))),
                            ],
                    ),
            );
          }),
        ],
        ToggleRow(
          title: tr('Öffentlichen Schlüssel automatisch mitsenden (Autocrypt)'),
          value: c.pgpAutocrypt,
          onChanged: (v) => c.pgpAutocrypt = v,
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: SectionLabel(tr('Schlüssel deiner Kontakte'))),
          TextButton(onPressed: _addPeer, child: Text(tr('Schlüssel hinzufügen'))),
        ]),
        if (peers.isEmpty)
          _Hint(tr('Noch keine. Schlüssel werden automatisch übernommen, wenn dir jemand eine Mail mit Schlüssel schickt – oder beim Verschlüsseln im Internet gesucht.'))
        else
          for (final p in peers)
            KitRow(
              leading: Icon(Icons.key_outlined, size: 18, color: k.sub),
              title: p.email,
              subtitle: _fp(p.fingerprint),
              trailing: IconButton(
                tooltip: tr('Löschen'),
                icon: Icon(Icons.delete_outline_rounded, color: k.sub),
                onPressed: () => c.pgpRemovePeer(p.email),
              ),
            ),
      ],
    ]);
  }
}

/// Liste der eigenen geteilten großen Dateien: Größe, gültig bis, Downloads, Link kopieren, löschen
class _SharedFiles extends StatefulWidget {
  const _SharedFiles();

  @override
  State<_SharedFiles> createState() => _SharedFilesState();
}

class _SharedFilesState extends State<_SharedFiles> {
  Map<String, int>? _live; // id → Downloads (nur Dateien, die es am Server noch gibt)
  String? _copied;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.read(context).cloud.api.get('/v1/files');
      final files = (r['files'] as List? ?? const []).cast<Map>();
      if (mounted) setState(() => _live = {for (final f in files) f['id'] as String: (f['downloads'] as num?)?.toInt() ?? 0});
    } catch (_) {
      if (mounted) setState(() => _live = {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final live = _live;
    final list = live == null
        ? const <(String, Map<String, Object?>)>[]
        : (c.store.docs('shared_files').where((d) => live.containsKey(d.$1)).toList()
          ..sort((a, b) => ((b.$2['createdAt'] as num?) ?? 0).compareTo((a.$2['createdAt'] as num?) ?? 0)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        SectionLabel(tr('Deine geteilten Dateien')),
        const SizedBox(width: 8),
        const ProPill(),
      ]),
      if (live == null)
        const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
      else if (list.isEmpty)
        _Hint(tr('Noch keine großen Dateien geteilt.'))
      else
        for (final (id, f) in list)
          KitRow(
            leading: Icon(Icons.attach_file_rounded, size: 18, color: k.sub),
            title: f['name'] as String? ?? '',
            subtitle: [
              fileSize((f['size'] as num?)?.toInt() ?? 0),
              tr('bis {date}', {'date': numericDate(DateTime.fromMillisecondsSinceEpoch((f['expiresAt'] as num?)?.toInt() ?? 0))}),
              tr('{n}× geladen', {'n': live[id] ?? 0}),
            ].join(' · '),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: f['link'] as String? ?? ''));
                  setState(() => _copied = id);
                  Future.delayed(const Duration(milliseconds: 1500), () { if (mounted) setState(() => _copied = null); });
                },
                child: Text(_copied == id ? tr('Kopiert') : tr('Link kopieren')),
              ),
              IconButton(
                tooltip: tr('Löschen'),
                icon: Icon(Icons.delete_outline_rounded, color: k.sub),
                onPressed: () async {
                  try {
                    await c.cloud.api.delete('/v1/files/${Uri.encodeComponent(id)}');
                  } catch (_) {}
                  c.store.deleteDoc('shared_files', id);
                  setState(() => _live?.remove(id));
                },
              ),
            ]),
          ),
    ]);
  }
}

// ------------------------------------------------------------ Lesebestätigung

class ReceiptsPane extends StatelessWidget {
  const ReceiptsPane({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final doc = c.settingsDoc('receipts');
    return KitPane(children: [
      SectionLabel(tr('Lesebestätigung anfordern')),
      _Hint(tr('Die übliche Lesebestätigung aller Mail-Programme: Der Empfänger wird beim Öffnen gefragt, ob er eine Bestätigung zurückschickt. Gratis.')),
      const SizedBox(height: 6),
      ToggleRow(
        title: tr('Bei jeder Mail eine Lesebestätigung anfordern'),
        subtitle: tr('Im Verfassen-Fenster für einzelne Mails ein- und ausschaltbar.'),
        value: doc['mdn'] == true,
        onChanged: (v) => c.setSettingsDoc('receipts', {'enabled': false, 'notify': true, ...doc, 'mdn': v}),
      ),
    ]);
  }
}

// ---------------------------------------------------- Automatische Antworten

class RepliesPane extends StatefulWidget {
  const RepliesPane({super.key});

  @override
  State<RepliesPane> createState() => _RepliesPaneState();
}

class _RepliesPaneState extends State<RepliesPane> {
  String _email = '';
  Map<String, Object?>? _v;
  bool _dates = true;
  bool _unsupported = false;
  String _error = '';
  bool _busy = false;
  bool _saved = false;
  final _subject = TextEditingController();
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    final c = AppScope.read(context);
    final list = c.accounts.where((a) => !a.isPop).toList();
    _email = list.isEmpty ? '' : list.first.email;
    _load();
  }

  @override
  void dispose() {
    _subject.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final c = AppScope.read(context);
    if (_email.isEmpty || !c.cloud.isSignedIn) return;
    setState(() {
      _v = null;
      _error = '';
      _unsupported = false;
      _saved = false;
    });
    try {
      final r = await c.cloud.webMail('vacationGet', _email);
      final v = (r['vacation'] as Map?)?.cast<String, Object?>() ?? {'enabled': false, 'subject': '', 'text': '', 'days': 3};
      if (!mounted) return;
      _subject.text = v['subject'] as String? ?? '';
      _text.text = v['text'] as String? ?? '';
      setState(() {
        _v = v;
        _dates = r['dates'] != false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_isUnsupportedError(e)) {
          _unsupported = true;
        } else {
          _error = _err(e);
        }
      });
    }
  }

  void _set(Map<String, Object?> p) => setState(() {
        _saved = false;
        _v = {..._v!, ...p};
      });

  Future<void> _save() async {
    final v = {..._v!, 'subject': _subject.text, 'text': _text.text};
    if (v['enabled'] == true && _text.text.trim().isEmpty) {
      setState(() => _error = tr('Bitte einen Text eingeben'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final r = await AppScope.read(context).cloud.webMail('vacationSet', _email, {'vacation': v});
      if (!mounted) return;
      setState(() {
        _v = (r['vacation'] as Map?)?.cast<String, Object?>() ?? v;
        _dates = r['dates'] != false;
        _saved = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate(String key) async {
    final cur = DateTime.tryParse(_v?[key] as String? ?? '');
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: cur ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (d == null) return;
    _set({key: '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'});
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final v = _v;
    Widget dateBox(String key, String label) {
      final value = DateTime.tryParse(v?[key] as String? ?? '');
      return Expanded(
        child: _Field(
          label: '$label (${tr('optional')})',
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _pickDate(key),
                style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, minimumSize: const Size.fromHeight(44)),
                child: Text(value == null ? '—' : dayWithYear(value), style: TextStyle(color: a.text)),
              ),
            ),
            if (value != null)
              IconButton(icon: Icon(Icons.close_rounded, size: 18, color: a.sub), onPressed: () => _set({key: null})),
          ]),
        ),
      );
    }

    return KitPane(children: [
      const SizedBox(height: 4),
      _Hint(tr('Die automatische Antwort läuft direkt bei deinem Mailanbieter – auch wenn kein Gerät eingeschaltet ist.')),
      const SizedBox(height: 14),
      if (!c.cloud.isSignedIn)
        const _NeedsCloud()
      else ...[
        _AccountPicker(value: _email, onChanged: (e) {
          _email = e;
          _load();
        }),
        if (_unsupported)
          _Alert(tr('{account}: Dein Anbieter erlaubt es nicht, automatische Antworten von außen einzurichten. Richte sie im Webmail oder Kundenbereich deines Anbieters ein.',
              {'account': _email})),
        if (_error.isNotEmpty) _Alert(_error, error: true),
        if (v == null && !_unsupported && _error.isEmpty)
          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (v != null) ...[
          ToggleRow(title: tr('Automatische Antwort einschalten'), value: v['enabled'] == true, onChanged: (x) => _set({'enabled': x})),
          const SizedBox(height: 8),
          _Field(
            label: '${tr('Betreff')} (${tr('optional')})',
            child: TextField(controller: _subject, maxLength: 200, onChanged: (_) => setState(() => _saved = false), decoration: const InputDecoration(counterText: '')),
          ),
          _Field(
            label: tr('Text'),
            child: TextField(controller: _text, maxLines: 6, minLines: 4, maxLength: 5000, onChanged: (_) => setState(() => _saved = false), decoration: const InputDecoration(counterText: '')),
          ),
          if (_dates)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              dateBox('start', tr('Von')),
              const SizedBox(width: 12),
              dateBox('end', tr('Bis')),
            ])
          else ...[
            _Hint(tr('Dein Mailserver kann keinen Zeitraum – die Antwort gilt, bis du sie ausschaltest.')),
            const SizedBox(height: 12),
          ],
          _Field(
            label: tr('Demselben Absender erneut antworten nach (Tagen)'),
            child: SizedBox(
              width: 120,
              child: TextFormField(
                key: ValueKey('days-$_email'),
                initialValue: '${(v['days'] as num?)?.toInt() ?? 3}',
                keyboardType: TextInputType.number,
                onChanged: (s) => _set({'days': math.min(30, math.max(1, int.tryParse(s) ?? 1))}),
              ),
            ),
          ),
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PillButton(label: tr('Speichern'), kind: PillKind.primary, small: true, busy: _busy, onPressed: _save),
            if (_saved) _Saved(tr('Gespeichert')),
          ]),
        ],
      ],
    ]);
  }
}

// ------------------------------------------------------------------ Regeln

class RulesPane extends StatefulWidget {
  const RulesPane({super.key});

  @override
  State<RulesPane> createState() => _RulesPaneState();
}

class _RulesPaneState extends State<RulesPane> {
  String _email = '';
  List<Map<String, Object?>>? _rules;
  bool _flags = true;
  bool _unsupported = false;

  /// Server ohne Sieve: Regeln speichert und wendet Angaro selbst an
  bool get _local => _unsupported;
  String _error = '';
  bool _busy = false;
  bool _saved = false;
  int _gen = 0; // Neuaufbau der Eingabefelder nach dem Laden
  final _wish = TextEditingController();
  bool _wishBusy = false;
  String _wishNote = '';

  @override
  void dispose() {
    _wish.dispose();
    super.dispose();
  }

  /// PEYK: Regel aus einer Beschreibung – wird unten angehängt, gespeichert wird erst mit „Regeln speichern“
  Future<void> _ruleFromWish(List<Folder> folders) async {
    final c = AppScope.read(context);
    if (_wish.text.trim().isEmpty || !await requirePro(context, Extension.ai) || !mounted) return;
    if (!await AiConsent.ensure(context) || !mounted) return;
    setState(() {
      _wishBusy = true;
      _wishNote = '';
      _error = '';
    });
    try {
      final r = await c.cloud.ruleFromText(_wish.text.trim(), [
        for (final f in folders)
          if (f.selectable && !f.isSenderGuard && f.role != FolderRole.inbox) f.path,
      ]);
      if (!mounted) return;
      setState(() {
        _saved = false;
        _rules!.add(_norm({...r.rule, 'id': DateTime.now().microsecondsSinceEpoch.toRadixString(36)}));
        _gen++;
        _wish.clear();
        _wishNote = r.missing != null
            ? tr('Regel unten ergänzt – den Ordner „{folder}“ gibt es noch nicht. Lege ihn an oder wähle einen anderen, dann speichern.', {'folder': r.missing})
            : tr('Regel unten ergänzt – bitte prüfen und dann „Regeln speichern“.');
      });
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _wishBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    final list = AppScope.read(context).accounts.where((a) => !a.isPop).toList();
    _email = list.isEmpty ? '' : list.first.email;
    _load();
  }

  Future<void> _load() async {
    final c = AppScope.read(context);
    if (_email.isEmpty || !c.cloud.isSignedIn) return;
    setState(() {
      _rules = null;
      _error = '';
      _unsupported = false;
      _saved = false;
    });
    try {
      final r = await c.cloud.webMail('rulesGet', _email);
      if (!mounted) return;
      setState(() {
        _rules = [for (final x in (r['rules'] as List? ?? const [])) _norm((x as Map).cast<String, Object?>())];
        _flags = r['flags'] != false;
        _gen++;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_isUnsupportedError(e)) {
          _unsupported = true;
          _rules = [for (final x in c.localRules(_email)) if (x is Map) _norm(x.cast<String, Object?>())];
          _gen++;
        } else {
          _error = _err(e);
        }
      });
    }
  }

  static Map<String, Object?> _norm(Map<String, Object?> r) => {
        ...r,
        'conds': [for (final c in (r['conds'] as List? ?? const [])) (c as Map).cast<String, Object?>()],
        'actions': (r['actions'] as Map?)?.cast<String, Object?>() ?? <String, Object?>{},
      };

  Map<String, Object?> _newRule() => {
        'id': DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        'name': '',
        'enabled': true,
        'match': 'all',
        'conds': [
          {'field': 'from', 'op': 'contains', 'value': ''},
        ],
        'actions': {'fileinto': null, 'seen': false, 'flag': false, 'forward': null, 'stop': false},
      };

  void _upd(int i, Map<String, Object?> p) => setState(() {
        _saved = false;
        _rules![i] = {..._rules![i], ...p};
      });

  static Map<String, Object?> _actsOf(Map<String, Object?> r) => (r['actions'] as Map?)?.cast<String, Object?>() ?? <String, Object?>{};

  List<Map<String, Object?>> _conds(int i) => (_rules![i]['conds'] as List).cast<Map<String, Object?>>();
  Map<String, Object?> _acts(int i) => (_rules![i]['actions'] as Map).cast<String, Object?>();

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final list = [
        for (final (i, r) in _rules!.indexed)
          {...r, 'name': (r['name'] as String? ?? '').trim().isEmpty ? '${tr('Regeln')} ${i + 1}' : (r['name'] as String).trim()},
      ];
      if (_local) {
        AppScope.read(context).setLocalRules(_email, [for (final r in list) {...r, 'actions': {..._actsOf(r), 'forward': null}}]);
        setState(() {
          _saved = true;
          _gen++;
        });
        return;
      }
      final r = await AppScope.read(context).cloud.webMail('rulesSet', _email, {'rules': list});
      if (!mounted) return;
      setState(() {
        _rules = [for (final x in (r['rules'] as List? ?? const [])) _norm((x as Map).cast<String, Object?>())];
        _saved = true;
        _gen++;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final pro = c.has(Extension.rules);
    final account = c.accounts.where((x) => x.email == _email).firstOrNull;
    final folders = account == null ? const <Folder>[] : (c.folders[account.id] ?? const <Folder>[]);

    Widget dropdown<T>(T value, List<(T, String)> items, ValueChanged<T> onChanged, {double? width}) => SizedBox(
          width: width,
          child: AngaroSelect<T>(
            value: value,
            dense: true,
            items: [for (final (v, l) in items) SelectItem(v, l)],
            onChanged: pro ? onChanged : null,
          ),
        );

    Widget check(String label, bool value, ValueChanged<bool> onChanged) => InkWell(
          onTap: pro ? () => onChanged(!value) : null,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(value: value, onChanged: pro ? (v) => onChanged(v ?? false) : null),
            Flexible(child: Text(label, style: TextStyle(color: a.text))),
          ]),
        );

    Widget rule(int i) {
      final r = _rules![i];
      final conds = _conds(i);
      final acts = _acts(i);
      return Container(
        key: ValueKey('${r['id']}-$_gen'),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: a.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: TextFormField(
                initialValue: r['name'] as String? ?? '',
                enabled: pro,
                decoration: InputDecoration(isDense: true, hintText: '${tr('Name')} …'),
                onChanged: (s) => _upd(i, {'name': s}),
              ),
            ),
            const SizedBox(width: 10),
            Switch(value: r['enabled'] == true, onChanged: pro ? (v) => _upd(i, {'enabled': v}) : null),
            Text(tr('Aktiv'), style: TextStyle(color: a.text)),
            IconButton(
              tooltip: tr('Regel löschen'),
              icon: Icon(Icons.delete_outline_rounded, color: a.sub),
              onPressed: pro ? () => setState(() {
                    _saved = false;
                    _rules!.removeAt(i);
                  }) : null,
            ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Text(tr('Wenn'), style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
            if (conds.length > 1) ...[
              const SizedBox(width: 10),
              dropdown<String>(r['match'] as String? ?? 'all', [('all', tr('alle Bedingungen zutreffen')), ('any', tr('eine Bedingung zutrifft'))],
                  (v) => _upd(i, {'match': v}), width: 240),
            ],
          ]),
          const SizedBox(height: 8),
          for (final (k, cond) in conds.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                dropdown<String>(cond['field'] as String? ?? 'from', [('from', tr('Absender')), ('to', tr('Empfänger')), ('subject', tr('Betreff'))],
                    (v) => _upd(i, {'conds': [for (final (n, x) in conds.indexed) n == k ? {...x, 'field': v} : x]}), width: 140),
                const SizedBox(width: 8),
                dropdown<String>(cond['op'] as String? ?? 'contains',
                    [('contains', tr('enthält')), ('is', tr('ist genau')), ('not_contains', tr('enthält nicht'))],
                    (v) => _upd(i, {'conds': [for (final (n, x) in conds.indexed) n == k ? {...x, 'op': v} : x]}), width: 150),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    initialValue: cond['value'] as String? ?? '',
                    enabled: pro,
                    decoration: const InputDecoration(isDense: true),
                    onChanged: (s) => _upd(i, {'conds': [for (final (n, x) in conds.indexed) n == k ? {...x, 'value': s} : x]}),
                  ),
                ),
                if (conds.length > 1)
                  IconButton(
                    icon: Icon(Icons.remove_rounded, color: a.sub),
                    onPressed: pro ? () => _upd(i, {'conds': [for (final (n, x) in conds.indexed) if (n != k) x]}) : null,
                  ),
              ]),
            ),
          TextButton(
            onPressed: pro ? () => setState(() {
                  _saved = false;
                  _rules![i] = {...r, 'conds': [...conds, {'field': 'subject', 'op': 'contains', 'value': ''}]};
                  _gen++;
                }) : null,
            child: Text('+ ${tr('Bedingung hinzufügen')}'),
          ),
          Text(tr('Dann'), style: TextStyle(fontWeight: FontWeight.w700, color: a.text)),
          const SizedBox(height: 8),
          _Field(
            label: tr('In Ordner verschieben'),
            child: dropdown<String>(acts['fileinto'] as String? ?? '', [
              ('', tr('– nicht verschieben –')),
              for (final f in folders)
                if (f.selectable && !f.isSenderGuard && f.role != FolderRole.inbox) (f.path, f.label),
            ], (v) => _upd(i, {'actions': {...acts, 'fileinto': v.isEmpty ? null : v}})),
          ),
          if (_flags || _local) check(tr('Als gelesen markieren'), acts['seen'] == true, (v) => _upd(i, {'actions': {...acts, 'seen': v}})),
          if (_flags || _local) check(tr('Mit Fahne markieren'), acts['flag'] == true, (v) => _upd(i, {'actions': {...acts, 'flag': v}})),
          const SizedBox(height: 6),
          // Weiterleiten geht nur am Mailserver
          if (!_local) _Field(
            label: tr('Weiterleiten an'),
            child: TextFormField(
              initialValue: acts['forward'] as String? ?? '',
              enabled: pro,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(isDense: true, hintText: 'name@beispiel.at'),
              onChanged: (s) => _upd(i, {'actions': {...acts, 'forward': s}}),
            ),
          ),
          check(tr('Danach keine weiteren Regeln anwenden'), acts['stop'] == true, (v) => _upd(i, {'actions': {...acts, 'stop': v}})),
        ]),
      );
    }

    return KitPane(children: [
      const SizedBox(height: 4),
      if (!pro) const _ProNote(),
      _Hint(tr('Regeln laufen direkt am Mailserver – sie wirken auch, wenn Angaro gerade nicht offen ist, und auf allen Geräten.')),
      const SizedBox(height: 14),
      if (!c.cloud.isSignedIn)
        const _NeedsCloud()
      else ...[
        _AccountPicker(value: _email, onChanged: (e) {
          _email = e;
          _load();
        }),
        if (_unsupported)
          _Alert(tr('Der Mailserver von {account} kann keine Regeln (kein Sieve). Angaro wendet diese Regeln deshalb selbst an, sobald neue Mails eintreffen – auf deinen Geräten mit Angaro.',
              {'account': _email})),
        if (_error.isNotEmpty) _Alert(_error, error: true),
        if (_rules == null && !_unsupported && _error.isEmpty)
          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (_rules != null) ...[
          if (pro) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Color.alphaBlend(a.accent.withValues(alpha: .05), a.pane),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Color.alphaBlend(a.accent.withValues(alpha: .30), a.border)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.auto_awesome_rounded, color: a.accent, size: 18),
                  const SizedBox(width: 6),
                  Text('PEYK', style: TextStyle(color: a.accent, fontSize: 16, fontFamily: 'Oxanium', fontWeight: FontWeight.w600, letterSpacing: 1.2)),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: _wish,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(isDense: true, hintText: tr('Beschreib die Regel, z. B. „Rechnungen von Stripe in den Ordner Buchhaltung“')),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                PillButton(
                  label: tr('Regel erstellen'),
                  small: true,
                  busy: _wishBusy,
                  onPressed: _wishBusy || _wish.text.trim().isEmpty ? null : () => _ruleFromWish(folders),
                ),
                if (_wishNote.isNotEmpty) ...[const SizedBox(height: 8), _Hint(_wishNote)],
              ]),
            ),
            const SizedBox(height: 14),
          ],
          if (_rules!.isEmpty) ...[_Hint(tr('Noch keine Regeln.')), const SizedBox(height: 12)],
          for (var i = 0; i < _rules!.length; i++) rule(i),
          Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            PillButton(
              label: '+ ${tr('Neue Regel')}',
              small: true,
              onPressed: pro ? () => setState(() {
                    _saved = false;
                    _rules!.add(_newRule());
                  }) : null,
            ),
            PillButton(label: tr('Regeln speichern'), small: true, kind: PillKind.primary, busy: _busy, onPressed: pro ? _save : null),
            if (_saved) _Saved(tr('Gespeichert – der Mailserver wendet die Regeln ab sofort an.')),
          ]),
        ],
      ],
    ]);
  }
}

// ---------------------------------------------------- Blockieren & Stumm (Pro)

class SendersPane extends StatelessWidget {
  const SendersPane({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final blocked = c.blockedSenders.keys.toList()..sort();
    final muted = c.mutedSenders.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    Widget row(IconData icon, String email, String? sub, String action, VoidCallback onTap) => Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
          decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(icon, size: 17, color: k.sub),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(text: email, children: [
                  if (sub != null) TextSpan(text: ' · $sub', style: TextStyle(color: k.sub, fontSize: 12.5)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: k.text),
              ),
            ),
            TextButton(onPressed: onTap, child: Text(action)),
          ]),
        );
    final guard = c.guardPrefs;
    final allowed = guard.allow.keys.toList()..sort();
    return KitPane(children: [
      if (!c.isPro) const _ProNote(),
      // Sender Guard: ein Schalter für alle Postfächer
      Row(children: [SectionLabel('Sender Guard'), const SizedBox(width: 8), const ProPill()]),
      ToggleRow(
        title: tr('Sender Guard einschalten'),
        subtitle: tr('Mails von Absendern, die dir noch nie geschrieben haben, warten im Ordner „Sender Guard“, bis du sie durchlässt. Gilt für alle Postfächer. Kontakte, Antworten auf deine Mails und Adressen, denen du geschrieben hast, kommen immer direkt durch.'),
        value: guard.on,
        onChanged: c.isPro ? (v) => c.setGuardOn(v) : null,
      ),
      if (guard.on) ...[
        const SizedBox(height: 8),
        SectionLabel(tr('Durchgelassen')),
        if (allowed.isEmpty) _Hint(tr('Noch niemand durchgelassen.')),
        for (final e in allowed.take(300))
          row(Icons.check_circle_outline_rounded, e, null, tr('Entfernen'), () => c.setGuardPrefs(guard.disallow(e))),
        if (allowed.length > 300) _Hint('+ ${allowed.length - 300}'),
      ],
      const SizedBox(height: 14),
      _Hint(tr('Blockierte Absender landen im Spam-Ordner, stummgeschaltete melden sich nicht. Gilt auf allen deinen Geräten.')),
      Row(children: [SectionLabel(tr('Blockierte Absender')), const SizedBox(width: 8), const ProPill()]),
      if (blocked.isEmpty) _Hint(tr('Niemand blockiert.')),
      for (final e in blocked)
        row(Icons.block_rounded, e, null, tr('Blockierung aufheben'), () => c.blockSender(e, false)),
      const SizedBox(height: 14),
      Row(children: [SectionLabel(tr('Automatisch aufräumen')), const SizedBox(width: 8), const ProPill()]),
      if (c.expiringSenders.isEmpty) _Hint(tr('Keine Absender.')),
      for (final e in (c.expiringSenders.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
        row(Icons.timer_outlined, e.key,
            e.value.delete ? tr('nach {n} Tagen löschen', {'n': e.value.days}) : tr('nach {n} Tagen archivieren', {'n': e.value.days}),
            tr('Nicht mehr aufräumen'), () => c.setExpire(e.key, null)),
      const SizedBox(height: 14),
      Row(children: [SectionLabel(tr('Stummgeschaltete Absender')), const SizedBox(width: 8), const ProPill()]),
      if (muted.isEmpty) _Hint(tr('Niemand stummgeschaltet.')),
      for (final m in muted)
        row(Icons.notifications_off_outlined, m.key,
            m.value == 0 ? tr('Stumm') : tr('Stumm bis {until}', {'until': SenderMenu.untilLabel(m.value)}),
            tr('Stummschaltung aufheben'), () => c.muteSender(m.key, null)),
    ]);
  }
}
