import 'dart:convert';
import 'dart:io';
import '../services/errors.dart';
import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../services/haptics.dart';
import '../services/scan_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' show QuillEditor, QuillEditorConfig, EmbedBuilder, EmbedContext;
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'actions.dart';
import 'ai.dart';
import 'format.dart';
import 'pro_screen.dart';
import 'signature_preview.dart';
import 'style.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'kit.dart';
import 'rich_body.dart';

/// Neue Nachricht, Antwort oder Weiterleitung.
class ComposerScreen extends StatefulWidget {
  const ComposerScreen({
    super.key,
    this.mode = ComposeMode.newMessage,
    this.original,
    this.prefillTo = const [],
    this.prefillCc = const [],
    this.prefillBcc = const [],
    this.prefillSubject,
    this.prefillBody,
    this.prefillAttachments = const [],
    this.draft,
    this.window = false,
    this.onDismiss,
  });

  /// Im Fenster-Bereich (ComposeHost) statt als eigene Seite: schließt über diesen Rückruf.
  final VoidCallback? onDismiss;

  /// Als schwebendes Fenster unten rechts (Desktop/Tablet) wie im Webmailer.
  final bool window;
  final ComposeMode mode;
  final MessageContent? original;
  final List<Address> prefillTo;

  /// mailto:-Links (cc=, bcc=)
  final List<Address> prefillCc, prefillBcc;
  final String? prefillSubject;
  final String? prefillBody;

  /// Aus dem Teilen-Menü anderer Apps
  final List<OutgoingAttachment> prefillAttachments;

  /// Gespeicherter Entwurf, der weiterbearbeitet wird – der alte Stand wird nach Senden/Speichern gelöscht
  final MessageContent? draft;

  static Future<void> open(
    BuildContext context, {
    ComposeMode mode = ComposeMode.newMessage,
    MessageContent? original,
    List<Address> prefillTo = const [],
    List<Address> prefillCc = const [],
    List<Address> prefillBcc = const [],
    String? prefillSubject,
    String? prefillBody,
    List<OutgoingAttachment> prefillAttachments = const [],
    MessageContent? draft,
  }) {
    final window = MediaQuery.sizeOf(context).width >= 760;
    // Wie im Webmailer: schwebendes Fenster über dem Posteingang, der dahinter bedienbar bleibt
    final host = window ? ComposeHostState._active : null;
    if (host != null && host.mounted && (ModalRoute.of(host.context)?.isCurrent ?? true)) {
      return host._add((dismiss) => ComposerScreen(
            mode: mode,
            original: original,
            prefillTo: prefillTo,
            prefillCc: prefillCc,
            prefillBcc: prefillBcc,
            prefillSubject: prefillSubject,
            prefillBody: prefillBody,
            prefillAttachments: prefillAttachments,
            draft: draft,
            window: true,
            onDismiss: dismiss,
          ));
    }
    final screen = ComposerScreen(
      mode: mode,
      original: original,
      prefillTo: prefillTo,
      prefillCc: prefillCc,
      prefillBcc: prefillBcc,
      prefillSubject: prefillSubject,
      prefillBody: prefillBody,
      prefillAttachments: prefillAttachments,
      draft: draft,
      window: window,
    );
    if (!window) {
      return Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => screen));
    }
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color(0xFF0A1220).withValues(alpha: .12),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, a1, a2) => screen,
      transitionBuilder: (ctx, anim, a2, child) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(CurvedAnimation(parent: anim, curve: Curves.easeOut)),
          child: child,
        ),
      ),
    );
  }

  /// `Max <max@x.at>, anna@y.at` → Adressen; ungültige Einträge → null.
  static List<Address>? parseAddresses(String input) {
    final result = <Address>[];
    for (final raw in input.split(RegExp(r'[,;\n]'))) {
      final part = raw.trim();
      if (part.isEmpty) continue;
      final m = RegExp(r'^"?([^"<]*?)"?\s*<([^>]+)>$').firstMatch(part);
      final email = (m != null ? m.group(2)! : part).trim();
      if (!RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(email)) return null;
      final name = m?.group(1)?.trim();
      result.add(Address(email, (name == null || name.isEmpty) ? null : name));
    }
    return result;
  }

  @override
  State<ComposerScreen> createState() => _ComposerScreenState();
}

class _ComposerScreenState extends State<ComposerScreen> {
  final _to = TextEditingController();
  final _cc = TextEditingController();
  final _bcc = TextEditingController();
  final _subject = TextEditingController();
  final _body = RichBody();
  final _bodyFocus = FocusNode();
  final _bodyKey = GlobalKey();

  /// Handy: Nachrichtenfeld nach dem Antippen über die Tastatur holen (sonst verdeckt)
  void _revealBody() {
    if (widget.window || !_bodyFocus.hasFocus) return;
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      final ctx = _bodyKey.currentContext;
      if (!mounted || ctx == null || !_bodyFocus.hasFocus) return;
      Scrollable.ensureVisible(ctx, alignment: 0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }
  final _attachments = <OutgoingAttachment>[];
  late String _accountId;
  bool _showCc = false;
  bool _sending = false;
  bool _readReceipt = false;
  bool _aiBusy = false;
  String? _toError;
  String? _signatureText;

  /// Gestaltete HTML-Signatur aus dem Webmailer (Vorschau unter dem Text, beim Senden eingesetzt)
  String? _sigHtml;

  bool get _isReply => widget.mode == ComposeMode.reply || widget.mode == ComposeMode.replyAll;

  @override
  void initState() {
    super.initState();
    _bodyFocus.addListener(_revealBody);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _snapshot = _snap(); });
    final c = AppScope.read(context);
    final original = widget.original;
    final draft = widget.draft;
    _accountId = draft?.summary.accountId ?? original?.summary.accountId ?? c.currentFolder?.accountId ?? c.accounts.first.id;
    final account = c.account(_accountId)!;
    if (original != null && widget.mode != ComposeMode.newMessage) {
      final p = MessageComposer.prefill(mode: widget.mode, account: account, original: original.summary, content: original);
      _to.text = p.to.join(', ');
      _cc.text = p.cc.join(', ');
      _showCc = p.cc.isNotEmpty;
      _subject.text = p.subject;
      _body.text = p.quote;
    }
    if (widget.prefillTo.isNotEmpty) _to.text = widget.prefillTo.join(', ');
    if (widget.prefillCc.isNotEmpty || widget.prefillBcc.isNotEmpty) {
      _cc.text = widget.prefillCc.join(', ');
      _bcc.text = widget.prefillBcc.join(', ');
      _showCc = true;
    }
    if (widget.prefillSubject != null) _subject.text = widget.prefillSubject!;
    if (widget.prefillBody != null) _body.text = widget.prefillBody! + _body.text;
    _attachments.addAll(widget.prefillAttachments);
    if (draft != null) {
      // Entwurf weiterbearbeiten: Inhalt übernehmen, Signatur steckt schon im Text
      _to.text = draft.summary.to.join(', ');
      _cc.text = draft.summary.cc.join(', ');
      _showCc = draft.summary.cc.isNotEmpty;
      _subject.text = draft.summary.subject;
      // Zeilenenden vereinheitlichen (Mails speichern \r\n) – sonst wird das Zitat nicht erkannt und nicht als Karte gezeigt
      var text = (draft.plainText ?? MimeUtils.htmlToText(draft.html ?? '')).replaceAll('\r\n', '\n').trimRight();
      if ((draft.html ?? '').contains('angaro-signature')) {
        // Gestaltete Signatur: ihre Textfassung („-- “ bis zum Zitat) aus dem Text nehmen und wieder als Vorschau zeigen
        final s0 = text.indexOf('\n\n-- \n');
        if (s0 >= 0) {
          var e = text.length;
          for (final m in MessageComposer.quoteMarkers) {
            final i = text.indexOf(m, s0 + 1);
            if (i >= 0 && i < e) e = i;
          }
          text = text.substring(0, s0) + text.substring(e);
        }
        _sigHtml = _htmlSig(c, 'accounts', account.email);
      } else {
        // Text-Signatur merken, damit „Signatur“ sie austauschen kann statt eine zweite einzufügen
        final sig = account.signature?.trim();
        if (sig != null && sig.isNotEmpty && text.contains('\n\n-- \n$sig')) _signatureText = sig;
      }
      _body.text = text;
      _loadDraftAttachments(c, draft);
    } else {
      _applySignature(account.signature, html: _htmlSig(c, 'accounts', account.email));
    }
    _styleQuote();
    // Gestaltete Signatur bei Antworten als Block zwischen eigenem Text und Zitat (wie beim Versand)
    _body.onSigRemoved = () { if (mounted) setState(() => _sigHtml = null); };
    _placeSig();
    _body.selection = TextSelection.collapsed(offset: widget.prefillBody?.length ?? 0);
    if (widget.window) _loadGeo();
    // Einstellung „Lesebestätigung bei jeder Mail anfordern“ (wie im Webmailer)
    _readReceipt = c.requestReceiptByDefault;
    // Antwort auf eine verschlüsselte Mail: wieder verschlüsselt
    _encrypt = c.has(Extension.pgp) && original?.pgpSig != null;
    for (final f in [_to, _cc, _bcc]) {
      f.addListener(_pgpRecheck);
    }
    if (_encrypt) WidgetsBinding.instance.addPostFrameCallback((_) => _pgpRecheck());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isReply || widget.prefillTo.isNotEmpty) _bodyFocus.requestFocus();
    });
  }

  /// Anhänge des Entwurfs laden (eingebettete Bilder bleiben außen vor)
  Future<void> _loadDraftAttachments(AppController c, MessageContent draft) async {
    final list = draft.attachments.where((a) => !a.isInline).toList();
    if (list.isEmpty) return;
    setState(() => _loadingDraft = true);
    for (final a in list) {
      try {
        final bytes = a.bytes ?? await c.service.attachment(draft.summary.ref, a.fetchId);
        if (bytes != null && mounted) _attachments.add(OutgoingAttachment(fileName: a.fileName, bytes: bytes, mimeType: a.mimeType));
      } catch (_) {/* Anhang fehlt – Rest trotzdem bearbeiten */}
    }
    if (!mounted) return;
    setState(() => _loadingDraft = false);
    _snapshot = _snap();
  }

  bool _loadingDraft = false;

  /// Alten Stand des weiterbearbeiteten Entwurfs entfernen (nach Senden oder neuem Speichern)
  void _dropOldDraft(AppController c) {
    final d = widget.draft;
    if (d != null) unawaited(c.delete(d.summary.ref, permanent: true));
  }

  /// Zitat der vorigen Mail als Karte zeigen (Text bleibt unverändert)
  void _styleQuote() {
    final text = _body.text;
    var at = -1;
    for (final m in MessageComposer.quoteMarkers) {
      final i = text.indexOf(m);
      if (i >= 0 && (at < 0 || i < at)) at = i;
    }
    if (at >= 0) _body.styleQuote(at);
  }

  @override
  void dispose() {
    for (final c in [_to, _cc, _bcc, _subject, _body]) {
      c.dispose();
    }
    _bodyFocus.dispose();
    super.dispose();
  }

  /// Anfang der Kopfzeile des Zitats („Am … schrieb …“) im Klartext, sonst -1
  static int _quoteLineAt(String text) {
    var at = -1;
    for (final m in MessageComposer.quoteMarkers) {
      final i = text.indexOf(m);
      if (i >= 0 && (at < 0 || i < at)) at = i;
    }
    return at < 0 ? -1 : at + 2;
  }

  void _placeSig() => _body.setSig(_sigHtml, _quoteLineAt);

  void _removeSig() {
    setState(() => _sigHtml = null);
    _placeSig();
  }

  /// Formatierter Text vor dem Zitat als HTML (das Zitat geht wie bisher als Text mit)
  String? _bodyHtml() {
    final text = _body.text;
    var at = text.length;
    for (final m in MessageComposer.quoteMarkers) {
      final i = text.indexOf(m);
      if (i >= 0 && i < at) at = i;
    }
    return _body.html(end: at);
  }

  // ---------------------------------------------------------- Signatur

  /// HTML-Signatur aus dem Webmailer (siehe [AppController.htmlSignature])
  static String? _htmlSig(AppController c, String group, String key) => c.htmlSignature(group, key);

  /// Signatur vor dem Zitat einsetzen bzw. austauschen. Mit [html] (gestaltete Signatur)
  /// steht nichts im Text – sie erscheint als Vorschau darunter, wie im Webmailer.
  void _applySignature(String? text, {String? html}) {
    final old = _signatureText;
    var body = _body.text;
    if (old != null) body = body.replaceFirst('\n\n-- \n$old', '');
    _sigHtml = html;
    if (html != null) {
      _signatureText = null;
      _body.text = body;
      _placeSig();
      return;
    }
    _signatureText = (text == null || text.trim().isEmpty) ? null : text.trim();
    if (_signatureText != null) {
      final block = '\n\n-- \n$_signatureText';
      final markers = ['\n\nAm ', tr('\n\n---------- Weitergeleitete Nachricht')];
      final i = markers.map(body.indexOf).where((i) => i >= 0).fold<int>(-1, (a, b) => a < 0 || b < a ? b : a);
      body = i >= 0 ? '${body.substring(0, i)}$block${body.substring(i)}' : '$body$block';
    }
    _body.text = body;
    _placeSig();
  }

  Future<void> _pickSignature() async {
    final c = AppScope.read(context);
    if (!await requirePro(context, Extension.accountsPlus) || !mounted) return;
    final account = c.account(_accountId)!;
    final sigs = c.data.signatures(accountEmail: account.email);
    final chosen = await showModalBottomSheet<(String, String?)>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: Text(tr('Standard-Signatur')),
              onTap: () => Navigator.pop(ctx, (account.signature ?? '', _htmlSig(c, 'accounts', account.email)))),
          ListTile(title: Text(tr('Keine Signatur')), onTap: () => Navigator.pop(ctx, ('', null))),
          for (final s in sigs)
            ListTile(
              title: Text(s.name),
              subtitle: Text(s.text, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, (s.text, _htmlSig(c, 'extras', s.id))),
            ),
          if (sigs.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(tr('Weitere Signaturen legst du in den Einstellungen an.')),
            ),
        ]),
      ),
    );
    if (chosen != null) setState(() => _applySignature(chosen.$1, html: chosen.$2));
  }

  // ----------------------------------------------------------- Vorlagen

  Future<void> _insertTemplate() async {
    final c = AppScope.read(context);
    if (!await requirePro(context, Extension.templates) || !mounted) return;
    final t = await showModalBottomSheet<MailTemplate>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: c.templates.isEmpty
            ? Padding(padding: EdgeInsets.all(24), child: Text(tr('Noch keine Vorlagen. Lege sie in den Einstellungen an.')))
            : ListView(shrinkWrap: true, children: [
                for (final t in c.templates)
                  ListTile(
                    leading: const Icon(Icons.text_snippet_outlined),
                    title: Text(t.title),
                    subtitle: Text(t.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(ctx, t),
                  ),
              ]),
      ),
    );
    if (t == null) return;
    setState(() {
      if (_subject.text.trim().isEmpty && t.subject.isNotEmpty) _subject.text = t.subject;
      final sel = _body.selection;
      final at = sel.isValid ? sel.start : 0;
      _body.replaceRange(at, sel.isValid ? sel.end : 0, t.body);
    });
  }

  // ---------------------------------------------------------------- KI

  Future<void> _aiReply() async {
    final c = AppScope.read(context);
    final original = widget.original;
    if (original == null || !await requirePro(context, Extension.ai) || !mounted) return;
    if (!await AiConsent.ensure(context) || !mounted) return;
    final instruction = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final ctrl = TextEditingController();
        return AlertDialog(actionsAlignment: MainAxisAlignment.center,
          icon: const Icon(Icons.auto_awesome_rounded),
          title: Text(textAlign: TextAlign.center, tr('Antwort vorschlagen')),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: tr('Worauf soll es hinauslaufen? (optional)'),
              hintText: tr('z. B. „Termin passt, Preis 590 €“'),
            ),
          ),
          actions: [DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('Vorschlagen'))),
          ])],
        );
      },
    );
    if (instruction == null) return;
    setState(() => _aiBusy = true);
    try {
      final text = await c.cloud.suggestReply(original,
          instruction: instruction, senderName: c.account(_accountId)?.displayName);
      if (!mounted) return;
      setState(() {
        _body.text = '$text${_body.text}';
        _body.selection = TextSelection.collapsed(offset: text.length);
      });
    } on CloudException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  // ------------------------------------------------- PEYK schreibt mit

  /// Eigener Text (vor Signatur und Zitat) und der Rest dahinter
  ({String own, String rest}) _ownSplit() {
    final text = _body.text;
    var at = text.length;
    for (final m in [...MessageComposer.quoteMarkers, '\n-- \n']) {
      final i = text.indexOf(m);
      if (i >= 0 && i < at) at = i;
    }
    return (own: text.substring(0, at).trimRight(), rest: text.substring(at));
  }

  Future<void> _peyk() async {
    final c = AppScope.read(context);
    if (!await requirePro(context, Extension.ai) || !mounted) return;
    if (!await AiConsent.ensure(context) || !mounted) return;
    final instr = TextEditingController();
    String? busy;
    String error = '';
    ({String text, String subject})? undo;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final k = AngaroColors.of(ctx);
        Future<void> run(String kind) async {
          final split = _ownSplit();
          final quote = widget.original == null ? null : split.rest;
          setSheet(() {
            busy = kind;
            error = '';
          });
          try {
            final before = (text: _body.text, subject: _subject.text);
            if (kind == 'subject') {
              final s = await c.cloud.compose(mode: 'subject', lang: Tr.lang, text: split.own.isEmpty ? _body.text : split.own, quote: quote);
              if (s.isNotEmpty) setState(() => _subject.text = s);
            } else {
              final out = kind == 'write'
                  ? await c.cloud.compose(mode: 'write', lang: Tr.lang, instruction: instr.text.trim(), text: split.own, quote: quote, senderName: c.account(_accountId)?.displayName)
                  : await c.cloud.compose(mode: 'rewrite', lang: Tr.lang, tone: kind, text: split.own, quote: quote);
              if (out.isEmpty) return;
              setState(() {
                _body.text = split.rest.isEmpty ? out : '$out\n\n${split.rest.trimLeft()}';
                _body.selection = TextSelection.collapsed(offset: out.length);
              });
              if (kind == 'write') instr.clear();
            }
            undo = before;
          } on CloudException catch (e) {
            error = e.message;
          } finally {
            if (ctx.mounted) setSheet(() => busy = null);
          }
        }

        final hasText = _ownSplit().own.trim().isNotEmpty;
        Widget chip(String kind, String label, {bool enabled = true}) =>
            PillButton(label: label, small: true, busy: busy == kind, onPressed: busy != null || !enabled ? null : () => run(kind));
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(Icons.auto_awesome_rounded, color: k.accent, size: 20),
              const SizedBox(width: 8),
              Text('PEYK', style: TextStyle(color: k.accent, fontSize: 16, fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: instr,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: tr('Worum geht’s? z. B. „Termin Freitag 10 Uhr bestätigen, Preis 590 €“')),
              onChanged: (_) => setSheet(() {}),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: PillButton(
                label: tr('Schreiben'),
                kind: PillKind.primary,
                small: true,
                busy: busy == 'write',
                onPressed: busy != null || instr.text.trim().isEmpty ? null : () => run('write'),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              chip('friendly', tr('Freundlicher'), enabled: hasText),
              chip('formal', tr('Förmlicher'), enabled: hasText),
              chip('casual', tr('Lockerer'), enabled: hasText),
              chip('short', tr('Kürzer'), enabled: hasText),
              chip('fix', tr('Korrigieren'), enabled: hasText),
              chip('subject', tr('Betreff vorschlagen'), enabled: _body.text.trim().isNotEmpty),
              if (undo != null)
                PillButton(
                  label: '↶ ${tr('Rückgängig')}',
                  small: true,
                  onPressed: () {
                    final u = undo!;
                    setState(() {
                      _body.text = u.text;
                      _subject.text = u.subject;
                    });
                    setSheet(() => undo = null);
                  },
                ),
            ]),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(error, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ],
            const SizedBox(height: 10),
            Text(tr('Nur diese eine Mail wird an den KI-Dienst übermittelt.'), style: TextStyle(fontSize: 12, color: k.sub)),
          ]),
        );
      }),
    );
    instr.dispose();
  }

  // ------------------------------------------------------- Anhänge/Senden

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(dialogTitle: tr('Dateien anhängen'));
    if (files.isEmpty) return;
    final picked = <OutgoingAttachment>[];
    for (final f in files) {
      picked.add(OutgoingAttachment(fileName: f.name, bytes: await f.readAsBytes()));
    }
    if (!mounted) return;
    setState(() => _attachments.addAll(picked));
  }

  /// Große Datei (Angaro Pro): verschlüsselt hochladen, Link in den Text (vor Signatur/Zitat)
  double? _bigProgress;

  Future<void> _pickBig() async {
    final c = AppScope.read(context);
    if (!await requirePro(context, Extension.largeFiles) || !mounted) return;
    if (!c.cloud.isSignedIn) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'))));
      return;
    }
    final files = await FilePicker.pickFiles(dialogTitle: tr('Große Datei'));
    if (files.isEmpty || !mounted) return;
    final path = files.first.path;
    if (path == null) return;
    setState(() => _bigProgress = 0);
    try {
      final sf = await LargeFiles.upload(c.cloud, File(path), Tr.lang, onProgress: (p) {
        if (mounted) setState(() => _bigProgress = p);
      });
      if (!mounted) return;
      final line = '${tr('📎 {name} ({size}) – sicher verschlüsselter Download bis {date}:', {
        'name': sf.name,
        'size': fileSize(sf.size),
        'date': dayWithYear(sf.expiresAt),
      })}\n${sf.link}\n';
      final text = _body.text;
      final sigAt = text.lastIndexOf('\n-- \n');
      final pos = sigAt >= 0 ? sigAt : text.length;
      _body.text = '${text.substring(0, pos).trimRight()}\n\n$line${text.substring(pos)}';
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Hochladen fehlgeschlagen: {msg}', {'msg': e is CloudException ? e.message : '$e'}))));
      }
    } finally {
      if (mounted) setState(() => _bigProgress = null);
    }
  }

  // ── PGP (Angaro Pro): Ende-zu-Ende verschlüsselt senden, wie im Webmailer ──
  bool _encrypt = false;
  /// Passwortgeschützt senden (Pro): Empfänger öffnet per Link + Passwort
  ({String password, int days, String hint})? _secure;
  bool _secureBusy = false;
  bool _pgpBusy = false;

  /// Schon im Internet gesucht (Adresse → gefunden?) und gerade gesucht
  final _pgpTried = <String, bool>{};
  final _pgpSearching = <String>{};

  List<String> get _pgpRecipients {
    List<Address> parse(String t) => ComposerScreen.parseAddresses(t) ?? const <Address>[];
    return {for (final a in [...parse(_to.text), ...parse(_cc.text), ...parse(_bcc.text)]) a.email.trim().toLowerCase()}.toList();
  }

  List<String> _pgpMissing(AppController c) => [for (final e in _pgpRecipients) if (c.pgpPeerFor(e) == null) e];

  /// Fehlende Schlüssel der Empfänger im Internet suchen (je Adresse einmal)
  void _pgpRecheck() {
    if (!_encrypt || !mounted) return;
    final c = AppScope.read(context);
    for (final e in _pgpMissing(c)) {
      if (_pgpTried.containsKey(e) || _pgpSearching.contains(e)) continue;
      _pgpSearching.add(e);
      c.pgpLookup(e).then((k) {
        _pgpTried[e] = k != null;
        _pgpSearching.remove(e);
        if (mounted) setState(() {});
      });
    }
    setState(() {});
  }

  Future<void> _toggleEncrypt() async {
    if (!_encrypt && !await requirePro(context, Extension.pgp)) return;
    setState(() => _encrypt = !_encrypt);
    _pgpRecheck();
  }

  /// Öffentlichen Schlüssel eines Empfängers von Hand einfügen
  Future<void> _pgpPaste(String email) async {
    final ctl = TextEditingController();
    final armored = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Schlüssel hinzufügen')),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(email, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            TextField(
              controller: ctl,
              maxLines: 8,
              minLines: 5,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(hintText: tr('Öffentlichen Schlüssel einfügen (-----BEGIN PGP PUBLIC KEY BLOCK-----)')),
            ),
          ]),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(tr('Übernehmen'))),
        ])],
      ),
    );
    ctl.dispose();
    if (armored == null || armored.trim().isEmpty || !mounted) return;
    final k = AppScope.read(context).pgpAddPeer(email, armored: armored, source: 'manual');
    if (k == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Dieser Schlüssel gehört nicht zu der Adresse.'))));
    }
    setState(() {});
  }

  Widget _pgpLine(AppController c, AngaroColors a) {
    final account = c.account(_accountId);
    final own = account == null ? null : c.pgpOwnFor(account.email);
    final missing = _pgpMissing(c);
    const good = Color(0xFF1D7A58), bad = Color(0xFFB4412B);
    Widget state(String text, {Color? color, IconData icon = Icons.lock_outline_rounded}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: color ?? a.sub),
          const SizedBox(width: 6),
          Flexible(child: Text(text, style: TextStyle(fontSize: 13, color: color ?? a.sub))),
        ]);
    final children = <Widget>[];
    if (own == null) {
      children.add(state(tr('Für dieses Konto gibt es noch keinen Schlüssel – unter Einstellungen → Schreiben erzeugen.'), color: bad));
    } else if (_pgpSearching.isNotEmpty) {
      children.add(state(tr('Suche Schlüssel …')));
    } else if (missing.isNotEmpty) {
      children
        ..add(state(tr('Kein Schlüssel für: {list}', {'list': missing.join(', ')}), color: bad))
        ..add(Text(tr('Diese Empfänger nutzen (noch) kein PGP oder haben ihren Schlüssel nicht veröffentlicht. Ohne ihren öffentlichen Schlüssel kann nicht verschlüsselt werden – füge ihn ein oder sende ohne Verschlüsselung.'),
            style: TextStyle(fontSize: 12.5, color: a.sub)))
        ..add(Wrap(spacing: 8, runSpacing: 6, children: [
          for (final e in missing)
            PillButton(label: missing.length > 1 ? '${tr('Schlüssel hinzufügen')} ($e)' : tr('Schlüssel hinzufügen'), small: true, onPressed: () => _pgpPaste(e)),
          PillButton(label: tr('Ohne Verschlüsselung senden'), small: true, onPressed: () => setState(() => _encrypt = false)),
        ]));
    } else if (_pgpRecipients.isNotEmpty) {
      children.add(state('${tr('Verschlüsselt an alle Empfänger')} · ${tr('Der Betreff wird nicht verschlüsselt.')}', color: good));
    }
    if (widget.mode == ComposeMode.forward) {
      children.add(Text(tr('Dateien aus der Original-Mail werden beim verschlüsselten Weiterleiten nicht mitgesendet.'),
          style: TextStyle(fontSize: 12.5, color: a.sub)));
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 6), children[i]],
      ]),
    );
  }

  /// Prüft die Eingaben und baut die Nachricht – oder null.
  Future<OutgoingMessage?> _build() async {
    final to = ComposerScreen.parseAddresses(_to.text);
    final cc = ComposerScreen.parseAddresses(_cc.text);
    final bcc = ComposerScreen.parseAddresses(_bcc.text);
    if (to == null || cc == null || bcc == null) {
      setState(() => _toError = tr('Bitte gültige E-Mail-Adressen eingeben'));
      return null;
    }
    if (to.isEmpty && cc.isEmpty && bcc.isEmpty) {
      setState(() => _toError = tr('Mindestens ein Empfänger'));
      return null;
    }
    // Pro: Tippfehler in Adressen (gmail.con …) – nachfragen und auf Wunsch korrigieren
    final app = AppScope.read(context);
    if (app.isPro) {
      final known = [for (final c in app.contacts) ...c.emails];
      final found = <(String, String)>[
        for (final a in [...to, ...cc, ...bcc])
          if (suggestAddress(a.email, known) case final s?) (a.email, s),
      ];
      if (found.isNotEmpty) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
            title: Text(textAlign: TextAlign.center, tr('Meintest du diese Adresse?')),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (a, b) in found)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: a, style: const TextStyle(decoration: TextDecoration.lineThrough)),
                    const TextSpan(text: '  →  '),
                    TextSpan(text: b, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ])),
                ),
            ]),
            actions: [DialogActions(children: [
              TextButton(onPressed: () => Navigator.pop(ctx, 'send'), child: Text(tr('Trotzdem senden'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, 'fix'), child: Text(tr('Korrigieren'))),
            ])],
          ),
        );
        if (!mounted || choice == null) return null;
        if (choice == 'fix') {
          String fix(String v) {
            for (final (a, b) in found) {
              v = v.replaceAll(RegExp(RegExp.escape(a), caseSensitive: false), b);
            }
            return v;
          }
          setState(() {
            _to.text = fix(_to.text);
            _cc.text = fix(_cc.text);
            _bcc.text = fix(_bcc.text);
          });
          return null; // korrigiert – erst nach einem Blick erneut senden
        }
      }
    }
    if (!mounted) return null;
    if (_subject.text.trim().isEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
          title: Text(textAlign: TextAlign.center, tr('Ohne Betreff senden?')),
          actions: [DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Senden'))),
          ])],
        ),
      );
      if (ok != true) return null;
    }
    if (!mounted) return null;
    setState(() => _toError = null);
    final c = AppScope.read(context);
    final account = c.account(_accountId)!;
    // Safety Check (Pro): Kartennummer oder Passwort an andere – einmal nachfragen (verschlüsselt ist es kein Problem)
    if (c.isPro && !_encrypt && [...to, ...cc, ...bcc].any((x) => x.email.toLowerCase() != account.email.toLowerCase())) {
      final kinds = TrustInfo.sensitiveData(_body.text);
      if (kinds.isNotEmpty) {
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
            icon: const Icon(Icons.gpp_maybe_outlined, color: Color(0xFFB4412B)),
            title: Text(textAlign: TextAlign.center, tr('Sensible Daten in dieser Mail')),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final k in kinds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(k == 'card' ? tr('Die Mail enthält eine Kartennummer.') : tr('Die Mail enthält ein Passwort, eine PIN oder TAN.'),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              const SizedBox(height: 4),
              Text(tr('Mails sind meist nicht Ende-zu-Ende verschlüsselt – solche Daten besser auf anderem Weg weitergeben oder die Mail verschlüsseln.')),
            ]),
            actions: [DialogActions(children: [
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Trotzdem senden'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            ])],
          ),
        );
        if (go != true || !mounted) return null;
      }
    }
    final autocrypt = c.pgpAutocryptFor(account.email);
    if (_secure != null) {
      final s = _secure!;
      final messenger = ScaffoldMessenger.of(context);
      if (s.password.length < 8) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Mindestens 8 Zeichen.'))));
        return null;
      }
      final size = _body.text.length + _attachments.fold<int>(0, (n, f) => n + f.bytes.length * 4 ~/ 3);
      if (size > 6500000) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Höchstens 5 MB (Text und Anhänge zusammen). Für große Dateien: „Große Anhänge“.'))));
        return null;
      }
      final name = account.displayName.isEmpty ? account.email : account.displayName;
      setState(() => _secureBusy = true);
      try {
        final e = await SecureMail.encrypt({
          'v': 1,
          'subject': _subject.text.trim(),
          'text': _body.text,
          'from': '$name <${account.email}>',
          'attachments': [for (final f in _attachments) {'name': f.fileName, 'type': f.mimeType ?? 'application/octet-stream', 'data': base64Encode(f.bytes)}],
        }, s.password);
        final r = await c.cloud.api.post('/v1/secure', {
          'ct': e.ct, 'salt': e.salt, 'iv': e.iv, 'iter': e.iter, 'days': s.days, 'sender': '$name <${account.email}>',
          if (s.hint.trim().isNotEmpty) 'hint': s.hint.trim(),
        });
        final until = DateTime.fromMillisecondsSinceEpoch((r['expiresAt'] as num).toInt());
        return OutgoingMessage(
          accountId: _accountId,
          to: to,
          cc: cc,
          bcc: bcc,
          subject: tr('Geschützte Nachricht von {name}', {'name': name}),
          body: tr('Hallo,\n\n{name} hat dir eine passwortgeschützte Nachricht geschickt.\n\nÖffnen: {url}\n\nDas Passwort bekommst du von {name} auf anderem Weg. Der Link gilt bis {date}.\n\nGeschützt mit Angaro Mail – Inhalt Ende-zu-Ende verschlüsselt.',
              {'name': name, 'url': '${r['url']}#${e.fragment}', 'date': longDate(until)}),
          autoSignature: false,
          mode: widget.mode,
          original: widget.original?.summary.ref,
          requestReadReceipt: _readReceipt,
        );
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
        return null;
      } finally {
        if (mounted) setState(() => _secureBusy = false);
      }
    }
    if (_encrypt) {
      final own = c.pgpOwnFor(account.email);
      final messenger = ScaffoldMessenger.of(context);
      if (own == null) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Für dieses Konto gibt es noch keinen Schlüssel – unter Einstellungen → Schreiben erzeugen.'))));
        return null;
      }
      final missing = _pgpMissing(c);
      if (missing.isNotEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(tr('Kein Schlüssel für: {list}', {'list': missing.join(', ')}))));
        return null;
      }
      final keys = [for (final e in _pgpRecipients) c.pgpPeerFor(e)!.armored];
      final inner = Pgp.buildMime(_body.text, [
        for (final f in _attachments)
          (name: f.fileName, type: f.mimeType ?? 'application/octet-stream', data: f.bytes),
      ], subject: _subject.text.trim());
      String armored;
      setState(() => _pgpBusy = true);
      try {
        armored = await Isolate.run(() => Pgp.encrypt(inner, keys, own));
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
        return null;
      } finally {
        if (mounted) setState(() => _pgpBusy = false);
      }
      return OutgoingMessage(
        accountId: _accountId,
        to: to,
        cc: cc,
        bcc: bcc,
        subject: _subject.text.trim(),
        body: '',
        autoSignature: false,
        mode: widget.mode,
        original: widget.original?.summary.ref,
        requestReadReceipt: _readReceipt,
        pgpEncrypted: armored,
        autocrypt: autocrypt,
      );
    }
    return OutgoingMessage(
      accountId: _accountId,
      to: to,
      cc: cc,
      bcc: bcc,
      subject: _subject.text.trim(),
      body: _body.text, // Text-Signatur steht schon im Text
      bodyHtml: _bodyHtml(),
      signatureHtml: _sigHtml,
      autoSignature: false,
      attachments: List.of(_attachments),
      mode: widget.mode,
      original: widget.original?.summary.ref,
      requestReadReceipt: _readReceipt,
      autocrypt: autocrypt,
    );
  }

  Future<void> _toggleSecure() async {
    if (_secure == null && !await requirePro(context, Extension.pgp)) return;
    if (!mounted) return;
    setState(() {
      _secure = _secure == null ? (password: SecureMail.newPassword(), days: 7, hint: '') : null;
      if (_secure != null) _encrypt = false;
    });
  }

  /// Einstellungen der passwortgeschützten Mail (Passwort, Gültigkeit, Hinweis)
  Widget _secureLine(AngaroColors a) {
    final s = _secure!;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(a.accent.withValues(alpha: .05), a.pane),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Color.alphaBlend(a.accent.withValues(alpha: .35), a.border)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Passwortgeschützte Mail'), style: TextStyle(fontWeight: FontWeight.w600, color: a.text)),
        const SizedBox(height: 4),
        Text(tr('Der Empfänger bekommt einen Link und öffnet die Mail mit dem Passwort – auch ohne Angaro. Text und Anhänge werden auf deinem Gerät verschlüsselt; Angaro kann sie nicht lesen.'),
            style: TextStyle(fontSize: 12.5, color: a.sub)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: SelectableText(s.password, style: const TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          TextButton(onPressed: () => setState(() => _secure = (password: SecureMail.newPassword(), days: s.days, hint: s.hint)), child: Text(tr('Vorschlagen'))),
          IconButton(
            tooltip: tr('Passwort'),
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () async {
              final ctl = TextEditingController(text: s.password);
              final v = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
                  title: Text(textAlign: TextAlign.center, tr('Passwort')),
                  content: TextField(controller: ctl, autofocus: true, autocorrect: false, enableSuggestions: false),
                  actions: [DialogActions(children: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
                    FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(tr('Übernehmen'))),
                  ])],
                ),
              );
              if (v != null && mounted) setState(() => _secure = (password: v, days: _secure!.days, hint: _secure!.hint));
            },
          ),
        ]),
        Wrap(spacing: 8, children: [
          for (final d in const [1, 7, 30])
            ChoiceChip(
              label: Text(tr('Gültig: {d} Tage', {'d': '$d'})),
              selected: s.days == d,
              onSelected: (_) => setState(() => _secure = (password: s.password, days: d, hint: s.hint)),
            ),
        ]),
        TextField(
          decoration: InputDecoration(isDense: true, hintText: tr('Hinweis zum Passwort (optional, für alle sichtbar)')),
          maxLength: 200,
          onChanged: (v) => _secure = (password: _secure!.password, days: _secure!.days, hint: v),
        ),
        Text(tr('Schick das Passwort auf anderem Weg (Telefon, SMS, Messenger) – nie in derselben Mail.'),
            style: TextStyle(fontSize: 12.5, color: a.accent, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  /// „Senden rückgängig“ (Angaro Pro, wie im Webmailer): Sekunden bis zum Versand, 0 = sofort
  int _countdown = 0;
  bool _undo = false;

  Future<void> _send() async {
    if (_countdown > 0 || _loadingDraft) return;
    // Große Datei lädt noch: sonst käme die Mail ohne Download-Link an
    if (_bigProgress != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Die große Datei wird noch hochgeladen – bitte warte, bis der Link im Text steht.'))));
      return;
    }
    final msg = await _build();
    if (msg == null || !mounted) return;
    final pre = AppScope.read(context);
    final undoSecs = pre.has(Extension.mailTools) ? ((pre.settingsDoc('compose')['undoSeconds'] as num?)?.toInt() ?? 5) : 0;
    if (undoSecs > 0) {
      _undo = false;
      // Countdown nach der echten Uhr: iOS hält die App im Hintergrund an – zurück in der App geht's
      // sofort weiter. Wird die App während des Countdowns verlassen, geht die Mail gleich raus
      // (iOS gibt dafür nur wenige Sekunden).
      final deadline = DateTime.now().add(Duration(seconds: undoSecs));
      var leave = false;
      final life = AppLifecycleListener(onHide: () => leave = true, onPause: () => leave = true);
      try {
        while (true) {
          if (_undo || !mounted) {
            if (mounted) setState(() => _countdown = 0);
            return;
          }
          final left = deadline.difference(DateTime.now()).inMilliseconds;
          if (left <= 0 || leave) break;
          final n = (left / 1000).ceil();
          if (n != _countdown) setState(() => _countdown = n);
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      } finally {
        life.dispose();
      }
      if (!mounted) return;
      setState(() => _countdown = 0);
    }
    setState(() => _sending = true);
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      // nie endlos warten (z. B. Verbindung im Hintergrund abgebrochen) – sonst reagiert das Fenster nicht mehr
      final queued = await c.send(msg).timeout(const Duration(seconds: 60));
      Haptics.success();
      _dropOldDraft(c);
      _dismiss(navigator);
      messenger.showSnackBar(SnackBar(content: Text(queued
          ? tr('Keine Verbindung – die Mail wird gesendet, sobald du wieder online bist.')
          : tr('Nachricht gesendet'))));
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      Haptics.error();
      messenger.showSnackBar(SnackBar(content: Text(tr('Senden fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
    }
  }

  Future<void> _sendLater() async {
    // Große Datei lädt noch: sonst käme die Mail ohne Download-Link an
    if (_bigProgress != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Die große Datei wird noch hochgeladen – bitte warte, bis der Link im Text steht.'))));
      return;
    }
    // Free: „Später senden“ 2× im Monat (Cloud zählt) – wie Webmailer `canSchedule` (29.12.)
    final c = AppScope.read(context);
    final free = !c.has(Extension.templates);
    if (_encrypt) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Verschlüsselte Mails können nicht geplant werden.'))));
      return;
    }
    final at = await MailActions.pickSnoozeTime(context);
    if (at == null || !mounted) return;
    final msg = await _build();
    if (msg == null || !mounted) return;
    if (free) {
      try {
        await c.scheduleSend(msg, at);
      } on CloudException catch (e) {
        if (!mounted) return;
        if (e.freeQuota) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Dein Free-Kontingent für diesen Monat ist aufgebraucht – mit Angaro Pro unbegrenzt.'))));
          await ProScreen.open(context, highlight: Extension.templates);
        }
        return;
      }
      if (!mounted) return;
    } else {
      unawaited(c.scheduleSend(msg, at));
    }
    Haptics.success();
    _dropOldDraft(AppScope.read(context));
    _dismiss(Navigator.of(context));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Wird {v} gesendet', {'v': snoozeLabel(at)}))));
  }

  /// Klassische Lesebestätigung anfordern – gratis (wie im Webmailer)
  Future<void> _toggleReadReceipt() async => setState(() => _readReceipt = !_readReceipt);

  /// Stand beim Öffnen – geschlossen wird nur als Entwurf gespeichert, was sich seither geändert hat
  String? _snapshot;
  String _snap() => [_to.text, _cc.text, _bcc.text, _subject.text, _body.text, _attachments.length].join('\u0000');

  bool get _isDirty => _snapshot != null && _snap() != _snapshot;

  Future<bool> _confirmDiscard() async {
    if (!_isDirty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Entwurf verwerfen?')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Weiter bearbeiten'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Verwerfen'))),
        ])],
      ),
    );
    return ok ?? false;
  }

  // -------------------------------------------------------------- UI

  /// Schließen (×, Zurück, Esc): Geändertes landet als Entwurf im Entwürfe-Ordner
  Future<void> _close() async {
    // Doppelt ausgelöst (z. B. × und Zurück-Wischen, während der Entwurf gespeichert wird) → nur einmal schließen
    if (_closing) return;
    _closing = true;
    final navigator = Navigator.of(context);
    if (_isDirty) await _saveDraft();
    _dismiss(navigator);
  }

  bool _closing = false;

  /// Papierkorb-Schaltfläche: wirklich verwerfen (mit Rückfrage)
  Future<void> _discard() async {
    if (_closing) return;
    final navigator = Navigator.of(context);
    if (await _confirmDiscard() && !_closing) {
      _closing = true;
      _dismiss(navigator);
    }
  }

  Future<void> _saveDraft() async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    List<Address> parse(String t) => ComposerScreen.parseAddresses(t) ?? const <Address>[];
    final msg = OutgoingMessage(
      accountId: _accountId,
      to: parse(_to.text),
      cc: parse(_cc.text),
      bcc: parse(_bcc.text),
      subject: _subject.text.trim(),
      body: _body.text,
      bodyHtml: _bodyHtml(),
      signatureHtml: _sigHtml,
      autoSignature: false,
      attachments: List.of(_attachments),
      mode: widget.mode,
      original: widget.original?.summary.ref,
    );
    try {
      final ok = await c.service.saveDraft(msg);
      if (ok) _dropOldDraft(c);
      messenger.showSnackBar(SnackBar(content: Text(ok ? tr('Als Entwurf gespeichert') : tr('Kein Entwürfe-Ordner – Entwurf nicht gespeichert'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Entwurf konnte nicht gespeichert werden: {e}', {'e': friendlyError(e)}))));
    }
  }

  void _dismiss(NavigatorState navigator) {
    final d = widget.onDismiss;
    if (d != null) {
      d();
    } else if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      navigator.pop();
    } else if (mounted) {
      // Etwas liegt noch darüber (Dialog, Blatt) – genau diese Seite entfernen statt blind das oberste
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) navigator.removeRoute(route);
    }
  }

  // ------------------------------------------------ Fenster (Desktop/Tablet)
  // Verschieben (Titelleiste ziehen), Größe ändern (Ränder/Ecken), maximieren, minimieren –
  // Position und Größe bleiben gespeichert, wie im Webmailer.
  static const _minW = 420.0, _minH = 340.0, _margin = 8.0, _geoKey = 'ui.composeGeo';
  _WinMode _mode = _WinMode.float;
  Rect? _geo;
  Rect? _dragStart;
  Offset _dragOrigin = Offset.zero;
  Size _area = Size.zero;

  Rect _clamp(Rect g) {
    final w = math.min(math.max(g.width, _minW), _area.width - 2 * _margin);
    final h = math.min(math.max(g.height, _minH), _area.height - 2 * _margin);
    final x = math.min(math.max(g.left, _margin), _area.width - w - _margin);
    final y = math.min(math.max(g.top, _margin), _area.height - h - _margin);
    return Rect.fromLTWH(x, y, w, h);
  }

  /// Breite der Optionen in einer Zeile (gemessen) – Fenster mindestens so breit, wenn der Platz reicht (wie im Webmailer)
  final _toolsKey = GlobalKey();
  double _toolsNeed = 0;
  double get _fitW => _toolsNeed > 0 ? _toolsNeed + 32 + 2 : 0;

  Rect get _floatRect {
    final g = _geo;
    if (g != null) {
      final c = _clamp(g);
      final w = math.min(math.max(c.width, _fitW), _area.width - 2 * _margin);
      return Rect.fromLTWH(math.max(_margin, math.min(c.left, _area.width - w - _margin)), c.top, w, c.height);
    }
    final w = math.min(math.max(680.0, _fitW), _area.width - 32), h = math.min(680.0, _area.height - 40);
    return Rect.fromLTWH(_area.width - w - 24, _area.height - h - 16, w, h);
  }

  void _dragBegin(DragStartDetails d) {
    _dragStart = _floatRect;
    _dragOrigin = d.globalPosition;
  }

  void _dragUpdate(String dir, DragUpdateDetails d) {
    final s = _dragStart;
    if (s == null) return;
    final dx = d.globalPosition.dx - _dragOrigin.dx, dy = d.globalPosition.dy - _dragOrigin.dy;
    var l = s.left, t = s.top, w = s.width, h = s.height;
    if (dir == 'move') {
      l += dx;
      t += dy;
    } else {
      if (dir.contains('e')) w = s.width + dx;
      if (dir.contains('s')) h = s.height + dy;
      if (dir.contains('w')) {
        w = math.max(_minW, s.width - dx);
        l = s.right - w;
      }
      if (dir.contains('n')) {
        h = math.max(_minH, s.height - dy);
        t = s.bottom - h;
      }
    }
    setState(() => _geo = _clamp(Rect.fromLTWH(l, t, w, h)));
  }

  void _dragEnd() {
    _dragStart = null;
    final g = _geo;
    if (g == null) return;
    AppScope.read(context).store.kvSet(_geoKey, [g.left, g.top, g.width, g.height].map((v) => v.round()).join(','));
  }

  void _loadGeo() {
    final v = (AppScope.read(context).store.kvGet(_geoKey) ?? '').split(',').map(double.tryParse).toList();
    if (v.length == 4 && v.every((x) => x != null)) _geo = Rect.fromLTWH(v[0]!, v[1]!, v[2]!, v[3]!);
  }

  List<Widget> _resizeHandles() {
    const e = 6.0, c = 14.0;
    Widget h(String dir, MouseCursor cursor, {double? left, double? top, double? right, double? bottom, double? width, double? height}) =>
        Positioned(
          left: left, top: top, right: right, bottom: bottom, width: width, height: height,
          child: MouseRegion(
            cursor: cursor,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: _dragBegin,
              onPanUpdate: (d) => _dragUpdate(dir, d),
              onPanEnd: (_) => _dragEnd(),
            ),
          ),
        );
    return [
      h('n', SystemMouseCursors.resizeUpDown, left: c, right: c, top: 0, height: e),
      h('s', SystemMouseCursors.resizeUpDown, left: c, right: c, bottom: 0, height: e),
      h('w', SystemMouseCursors.resizeLeftRight, top: c, bottom: c, left: 0, width: e),
      h('e', SystemMouseCursors.resizeLeftRight, top: c, bottom: c, right: 0, width: e),
      h('nw', SystemMouseCursors.resizeUpLeftDownRight, left: 0, top: 0, width: c, height: c),
      h('se', SystemMouseCursors.resizeUpLeftDownRight, right: 0, bottom: 0, width: c, height: c),
      h('ne', SystemMouseCursors.resizeUpRightDownLeft, right: 0, top: 0, width: c, height: c),
      h('sw', SystemMouseCursors.resizeUpRightDownLeft, left: 0, bottom: 0, width: c, height: c),
    ];
  }

  /// Zeile wie im Webmailer: Beschriftung links, Eingabe rechts, feine Linie darunter.
  Widget _row(String label, Widget child, {Widget? trailing, bool? open, VoidCallback? onLabel}) {
    final a = AngaroColors.of(context);
    // „An“ mit Pfeil wie bei Aufklappmenüs: öffnet bzw. schließt Cc und Bcc
    Widget title(double size) {
      final text = Text(label, style: TextStyle(color: a.sub, fontSize: size, fontWeight: FontWeight.w600));
      if (open == null) return text;
      return Semantics(
        button: true,
        label: tr('Cc/Bcc'),
        child: InkWell(
          onTap: onLabel,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: text),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: open ? .5 : 0,
                duration: const Duration(milliseconds: 180),
                child: Icon(Icons.expand_more_rounded, size: 20, color: a.sub),
              ),
            ]),
          ),
        ),
      );
    }

    // Handy (Neugestaltung): jede Zeile als eigene, abgerundete Fläche; im Fenster wie bisher mit Linie
    if (!widget.window) {
      return Container(
        constraints: const BoxConstraints(minHeight: 44),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(color: a.pane.withValues(alpha: .9), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          SizedBox(width: 76, child: Align(alignment: Alignment.centerLeft, child: title(13))),
          Expanded(child: child),
          if (trailing != null) trailing,
        ]),
      );
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: a.border))),
      child: Row(children: [
        SizedBox(width: 88, child: Align(alignment: Alignment.centerLeft, child: title(13.5))),
        Expanded(child: child),
        if (trailing != null) trailing,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final title = switch (widget.mode) {
      ComposeMode.newMessage => tr('Neue Nachricht'),
      ComposeMode.reply || ComposeMode.replyAll => tr('Antworten'),
      ComposeMode.forward => tr('Weiterleiten'),
    };
    final forwardedAttachments = widget.mode == ComposeMode.forward
        ? widget.original?.attachments.where((a) => !a.isInline).toList() ?? const []
        : const <MailAttachment>[];
    final account = c.account(_accountId);
    final fieldStyle = TextStyle(fontSize: 15, color: a.text);

    // Navy-Kopfleiste: Betreff als Titel, Minimieren, Maximieren, Schließen; am Fenster ziehbar
    final minimized = widget.window && _mode == _WinMode.min;
    final maxed = _mode == _WinMode.max;
    Widget header = Container(
      // Kopfleiste immer kräftig (bei heller eigener Spaltenfarbe Navy) – weiße Schrift bleibt lesbar
      color: a.strong,
      padding: EdgeInsets.fromLTRB(18, widget.window ? 0 : MediaQuery.paddingOf(context).top, 8, 0),
      height: (widget.window ? 52 : 56) + (widget.window ? 0 : MediaQuery.paddingOf(context).top),
      child: Row(children: [
        Expanded(
          child: ListenableBuilder(
            listenable: _subject,
            builder: (_, __) => Text(
              widget.window && _subject.text.trim().isNotEmpty ? _subject.text.trim() : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        ),
        if (widget.window) ...[
          IconButton(
            tooltip: minimized ? tr('Verkleinern') : tr('Minimieren'),
            icon: Icon(minimized ? Icons.add_rounded : Icons.remove_rounded, size: 19, color: const Color(0xFFE9E2D4)),
            onPressed: () => setState(() => _mode = minimized ? _WinMode.float : _WinMode.min),
          ),
          if (!minimized)
            IconButton(
              tooltip: maxed ? tr('Verkleinern') : tr('Maximieren'),
              icon: Icon(maxed ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded, size: 17, color: const Color(0xFFE9E2D4)),
              onPressed: () => setState(() => _mode = maxed ? _WinMode.float : _WinMode.max),
            ),
        ],
        IconButton(tooltip: tr('Schließen'), icon: Icon(Icons.close_rounded, size: 20, color: const Color(0xFFE9E2D4)), onPressed: _close),
      ]),
    );
    if (widget.window) {
      header = MouseRegion(
        cursor: _mode == _WinMode.float ? SystemMouseCursors.grab : (minimized ? SystemMouseCursors.click : MouseCursor.defer),
        child: GestureDetector(
          onTap: minimized ? () => setState(() => _mode = _WinMode.float) : null,
          onPanStart: _mode == _WinMode.float ? _dragBegin : null,
          onPanUpdate: _mode == _WinMode.float ? (d) => _dragUpdate('move', d) : null,
          onPanEnd: _mode == _WinMode.float ? (_) => _dragEnd() : null,
          child: header,
        ),
      );
    }

    final fields = Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.window ? 20 : 14),
      child: Column(children: [
        _row(
          tr('Absender'),
          c.accounts.length > 1 && widget.original == null
              ? _SenderPicker(
                  accounts: c.accounts,
                  value: _accountId,
                  onChanged: (v) => setState(() {
                    _accountId = v;
                    final acc = c.account(_accountId);
                    _applySignature(acc?.signature, html: acc == null ? null : _htmlSig(c, 'accounts', acc.email));
                  }),
                )
              : Text(account == null ? '' : '${account.displayName} <${account.email}>', style: fieldStyle, overflow: TextOverflow.ellipsis),
        ),
        _row(
          tr('An'),
          _RecipientField(
            controller: _to,
            hint: '',
            autofocus: widget.mode == ComposeMode.newMessage && widget.prefillTo.isEmpty || widget.mode == ComposeMode.forward,
          ),
          open: _showCc,
          // Zuklappen nur, wenn Cc und Bcc leer sind – sonst gingen Empfänger unsichtbar mit
          onLabel: () {
            if (_showCc && (_cc.text.trim().isNotEmpty || _bcc.text.trim().isNotEmpty)) return;
            setState(() => _showCc = !_showCc);
          },
        ),
        if (_toError != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 88, top: 4),
              child: Text(_toError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 13)),
            ),
          ),
        if (_showCc) ...[
          _row(tr('Cc'), _RecipientField(controller: _cc, hint: '')),
          _row(tr('Bcc'), _RecipientField(controller: _bcc, hint: '')),
        ],
        _row(
          tr('Betreff'),
          TextField(
            controller: _subject,
            style: fieldStyle,
            textCapitalization: TextCapitalization.sentences,
            decoration: _bare(),
          ),
        ),
      ]),
    );

    final attachments = (_attachments.isNotEmpty || forwardedAttachments.isNotEmpty || _loadingDraft)
        ? Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (_loadingDraft) _Attachment(icon: Icons.hourglass_empty_rounded, label: tr('Anhänge werden geladen …')),
              for (final f in forwardedAttachments) _Attachment(icon: Icons.forward_rounded, label: f.fileName),
              for (final f in _attachments)
                _Attachment(
                  icon: Icons.attach_file_rounded,
                  label: '${f.fileName}  ${fileSize(f.bytes.length)}',
                  onRemove: () => setState(() => _attachments.remove(f)),
                ),
            ]),
          )
        : const SizedBox.shrink();

    final editor = QuillEditor.basic(
        controller: _body.controller,
        focusNode: _bodyFocus,
        config: QuillEditorConfig(
          placeholder: tr('Nachricht'),
          scrollable: widget.window,
          expands: widget.window,
          minHeight: widget.window ? null : 14 * 15.5 * 1.5,
          padding: const EdgeInsets.symmetric(vertical: 8),
          textCapitalization: TextCapitalization.sentences,
          customStyles: RichBody.styles(context, a.text, a.sub, a.accent),
          embedBuilders: [_SigEmbed(html: _sigHtml, onRemove: _removeSig)],
        ),
      );
    // Gestaltete Signatur (wie im Webmailer): bei Antworten als Block im Text vor dem Zitat, sonst unter dem Text
    final sigHtml = _sigHtml;
    final sigInline = sigHtml == null || _body.sigInline
        ? null
        : SignaturePreview(html: sigHtml, maxHeight: 180, inline: true, onRemove: _removeSig);
    final body = widget.window
        ? Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: editor),
              if (sigInline != null) sigInline,
            ]),
          )
        // Handy: Nachricht als Karte, bleibt über der Tastatur sichtbar (siehe unten)
        : Container(
            key: _bodyKey,
            margin: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: a.pane,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: a.accent.withValues(alpha: .35), width: 1.2),
              boxShadow: softShadow(context),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              editor,
              if (sigInline != null) sigInline,
            ]),
          );

    // Helle Leiste mit Pillen – gleiche Reihenfolge wie im Webmailer:
    // Verschlüsseln · Mit Passwort · Lesebestätigung · PEYK · Vorlagen · Signatur
    final toolChips = <Widget>[
        _ToolChip(
          icon: Icons.lock_outline_rounded,
          label: _pgpBusy ? tr('Wird verschlüsselt …') : tr('Verschlüsseln'),
          locked: !c.has(Extension.pgp),
          selected: _encrypt,
          onTap: _pgpBusy ? null : _toggleEncrypt,
        ),
        _ToolChip(
          icon: Icons.key_rounded,
          label: _secureBusy ? tr('Wird verschlüsselt …') : tr('Mit Passwort'),
          locked: !c.has(Extension.pgp),
          selected: _secure != null,
          onTap: _secureBusy ? null : _toggleSecure,
        ),
        _ToolChip(
          icon: Icons.done_rounded,
          label: tr('Lesebestätigung'),
          locked: false,
          selected: _readReceipt,
          onTap: _toggleReadReceipt,
        ),
        _ToolChip(icon: Icons.edit_note_rounded, label: tr('PEYK schreibt mit'), locked: !c.has(Extension.ai), onTap: _peyk),
        if (_isReply)
          _ToolChip(
            icon: Icons.auto_awesome_rounded,
            label: _aiBusy ? tr('Schreibt …') : tr('Antwort vorschlagen'),
            locked: !c.has(Extension.ai),
            onTap: _aiBusy ? null : _aiReply,
          ),
        _ToolChip(icon: Icons.text_snippet_outlined, label: tr('Vorlagen'), locked: !c.has(Extension.templates), onTap: _insertTemplate),
        _ToolChip(icon: Icons.draw_outlined, label: tr('Signatur'), locked: !c.has(Extension.accountsPlus), onTap: _pickSignature),
    ];
    // Handy: eine wischbare Zeile – so bleibt mit offener Tastatur genug Platz für das Nachrichtenfeld
    final tools = widget.window
        ? Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(color: a.chip, border: Border(top: BorderSide(color: a.border), bottom: BorderSide(color: a.border))),
            child: Wrap(spacing: 8, runSpacing: 8, children: toolChips),
          )
        : SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              itemCount: toolChips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) => toolChips[i],
            ),
          );

    final footer = Padding(
      padding: EdgeInsets.fromLTRB(14, widget.window ? 12 : 6, 10,
          (widget.window ? 12 : 8) + (widget.window || MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : MediaQuery.paddingOf(context).bottom)),
      child: Row(children: [
        if (_countdown > 0)
          _UndoPill(seconds: _countdown, onUndo: () => setState(() => _undo = true))
        else
          _SendButton(sending: _sending, onSend: _send, onSendLater: _sendLater, locked: false),
        const SizedBox(width: 6),
        IconButton(
          tooltip: tr('Datei anhängen'),
          icon: Icon(Icons.attach_file_rounded, color: a.sub),
          onPressed: _sending ? null : _pickFiles,
        ),
        // Große Datei (wie im Webmailer neben der Büroklammer)
        _bigProgress != null
            ? Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(tr('Wird verschlüsselt hochgeladen … {p} %', {'p': (_bigProgress! * 100).round()}),
                    style: TextStyle(fontSize: 13, color: a.sub)),
              )
            : _ToolChip(
                icon: Icons.upload_rounded,
                label: tr('Große Datei'),
                locked: !c.has(Extension.largeFiles),
                onTap: _sending ? null : _pickBig,
              ),
        const Spacer(),
        IconButton(tooltip: tr('Verwerfen'), icon: Icon(Icons.delete_outline_rounded, color: a.sub), onPressed: _discard),
      ]),
    );

    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Handy: Kopfzeile ist die normale AppBar (gleiche Höhe und Lage wie auf allen anderen Seiten)
      if (widget.window) header,
      if (_aiBusy) LinearProgressIndicator(minHeight: 2, color: a.accent),
      if (widget.window) ...[
        fields,
        if (_encrypt) _pgpLine(c, a),
        if (_secure != null) _secureLine(a),
        attachments,
        Expanded(child: body),
      ] else
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [fields, if (_encrypt) _pgpLine(c, a), if (_secure != null) _secureLine(a), attachments, body]),
        ),
      RichToolbar(body: _body),
      tools,
      // unsichtbar: wie breit die Optionen in einer Zeile wären – das Fenster wird so breit, wenn der Platz reicht
      if (widget.window)
        Offstage(
          child: OverflowBox(
            maxWidth: double.infinity,
            alignment: Alignment.centerLeft,
            child: Row(key: _toolsKey, mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < toolChips.length; i++) ...[if (i > 0) const SizedBox(width: 8), toolChips[i]],
            ]),
          ),
        ),
      footer,
    ]);
    if (widget.window) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final w = _toolsKey.currentContext?.size?.width;
        if (w != null && mounted && (w - _toolsNeed).abs() > 1) setState(() => _toolsNeed = w);
      });
    }

    Widget page;
    if (widget.window) {
      Widget panel(Widget child, BorderRadius radius) => Material(
            color: a.pane,
            elevation: 18,
            shadowColor: Colors.black.withValues(alpha: .35),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: a.border)),
            child: child,
          );
      page = LayoutBuilder(builder: (context, box) {
        _area = box.biggest;
        if (minimized) {
          return Stack(children: [
            Positioned(right: 24, bottom: 0, width: 340, child: panel(header, const BorderRadius.vertical(top: Radius.circular(14)))),
          ]);
        }
        final g = maxed ? Rect.fromLTWH(20, 20, _area.width - 40, _area.height - 40) : _floatRect;
        return Stack(children: [
          // Großer Modus: Hintergrund leicht abgedunkelt und unscharf (wie im Webmailer);
          // Klick darauf stellt die normale Größe her – schließt nicht
          if (maxed)
            Positioned.fill(
              child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                onTap: () => setState(() => _mode = _WinMode.float),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  builder: (context, t, _) => ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 3 * t, sigmaY: 3 * t),
                      child: ColoredBox(color: const Color(0xFF0A1220).withValues(alpha: .32 * t)),
                    ),
                  ),
                ),
              )),
            ),
          Positioned.fromRect(
            rect: g,
            child: Stack(children: [
              Positioned.fill(child: panel(content, BorderRadius.circular(18))),
              if (_mode == _WinMode.float) ..._resizeHandles(),
            ]),
          ),
        ]);
      });
    } else {
      page = AngaroBackdrop(child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          // links bündig wie die „Zurück“-Schaltfläche der anderen Seiten (nicht mittig im breiten Platz)
          leading: CloseButton(onPressed: _close),
          title: Text(title),
        ),
        body: content,
      ));
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _close();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
          const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
          const SingleActivator(LogicalKeyboardKey.escape): _close,
        },
        child: _dropTarget(page),
      ),
    );
  }

  bool _dragging = false;

  /// Mac/Windows: Dateien ins Fenster ziehen = anhängen (höchstens 25 MB zusammen)
  Widget _dropTarget(Widget child) {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return child;
    final k = AngaroColors.of(context);
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (d) async {
        setState(() => _dragging = false);
        final picked = <OutgoingAttachment>[];
        var total = _attachments.fold<int>(0, (a, f) => a + f.bytes.length);
        var skipped = 0;
        for (final f in d.files) {
          if (f is DropItemDirectory) continue;
          final len = await f.length();
          if (total + len > 25 * 1024 * 1024) {
            skipped++;
            continue;
          }
          total += len;
          picked.add(OutgoingAttachment(fileName: f.name, bytes: await f.readAsBytes(), mimeType: f.mimeType));
        }
        if (!mounted) return;
        setState(() => _attachments.addAll(picked));
        if (skipped > 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Zu groß für eine Mail – {n} Datei(en) nicht angehängt', {'n': '$skipped'}))));
        }
      },
      child: Stack(children: [
        child,
        if (_dragging)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: k.pane.withValues(alpha: .86),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: k.accent, width: 2),
                ),
                alignment: Alignment.center,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.attach_file_rounded, size: 36, color: k.accent),
                  const SizedBox(height: 8),
                  Text(tr('Loslassen zum Anhängen'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: k.text)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Eingabe ohne Rahmen (Zeilen im Schreibfenster).
InputDecoration _bare({String? hint}) => InputDecoration(
      hintText: hint,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      filled: false,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
    );

class _Attachment extends StatelessWidget {
  const _Attachment({required this.icon, required this.label, this.onRemove});

  final IconData icon;
  final String label;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(10, 6, onRemove == null ? 12 : 4, 6),
      decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(a.calm ? 8 : 999), border: Border.all(color: a.border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: a.sub),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 13, color: a.text)),
        if (onRemove != null)
          InkWell(
            onTap: onRemove,
            customBorder: const CircleBorder(),
            child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 15, color: a.sub)),
          ),
      ]),
    );
  }
}

/// Pille in der Leiste unter dem Text (wie „✓ Lesebestätigung“ im Webmailer).
class _ToolChip extends StatelessWidget {
  const _ToolChip({required this.icon, required this.label, required this.locked, required this.onTap, this.selected = false});

  final IconData icon;
  final String label;
  final bool locked;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    // Ruhig: eckig, ohne Symbol neben dem Text (außer Schloss bei gesperrten Funktionen und PEYK-Stern)
    final showIcon = !a.calm || locked || icon == Icons.auto_awesome_rounded;
    final side = BorderSide(color: selected ? a.accent : a.border);
    final ShapeBorder shape = a.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: side) : StadiumBorder(side: side);
    return Material(
      color: selected ? a.sel : a.pane,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (showIcon) ...[
              Icon(locked ? Icons.lock_outline_rounded : icon, size: 15, color: selected ? a.accent : a.sub),
              const SizedBox(width: 7),
            ],
            Text(label, style: TextStyle(fontSize: 13.5, color: a.text, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}

/// „Senden“ als Navy-Pille, daneben der Pfeil für „Später senden“.
class _SendButton extends StatelessWidget {
  const _SendButton({required this.sending, required this.onSend, required this.onSendLater, required this.locked});

  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onSendLater;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final bg = a.accent;
    final fg = a.onAccent;
    final send = InkWell(
      onTap: sending ? null : onSend,
      child: Padding(
        padding: a.calm ? const EdgeInsets.fromLTRB(18, 12, 18, 12) : const EdgeInsets.fromLTRB(22, 12, 16, 12),
        child: Row(children: [
          if (sending) ...[
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
            const SizedBox(width: 9),
          ] else if (!a.calm) ...[
            Icon(Icons.send_rounded, size: 17, color: fg),
            const SizedBox(width: 9),
          ],
          Text(tr('Senden'), style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15.5)),
        ]),
      ),
    );
    final more = PopupMenuButton<String>(
          tooltip: tr('Später senden'),
          enabled: !sending,
          onSelected: (_) => onSendLater(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'later',
              child: Row(children: [
                Icon(locked ? Icons.lock_outline : Icons.schedule_send_outlined, size: 18),
                const SizedBox(width: 12),
                Text(tr('Später senden …')),
              ]),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Icon(Icons.keyboard_arrow_down_rounded, color: fg, size: 20),
          ),
        );
    // Ruhig: zwei getrennte eckige Schaltflächen, ohne Schatten (wie im Webmailer)
    if (a.calm) {
      Widget box(Widget child) => Material(
          color: bg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), clipBehavior: Clip.antiAlias, child: child);
      return Row(mainAxisSize: MainAxisSize.min, children: [box(send), const SizedBox(width: 4), box(more)]);
    }
    return Material(
      color: bg,
      shape: const StadiumBorder(),
      elevation: 3,
      shadowColor: bg.withValues(alpha: .4),
      clipBehavior: Clip.antiAlias,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        send,
        Container(width: 1, height: 24, color: fg.withValues(alpha: .25)),
        more,
      ]),
    );
  }
}

/// Empfängerfeld mit Vorschlägen aus Kontakten und bisherigen Empfängern.
class _RecipientField extends StatefulWidget {
  const _RecipientField({required this.controller, this.hint, this.autofocus = false});

  final TextEditingController controller;
  final String? hint;
  final bool autofocus;

  @override
  State<_RecipientField> createState() => _RecipientFieldState();
}

class _RecipientFieldState extends State<_RecipientField> {
  final _focus = FocusNode();

  Future<void> _scan(TextEditingController ctrl) async {
    // Tastatur zuerst schließen – sonst liegt sie über dem Kamera-Streifen
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    final text = await ScanText.scan(
      title: tr('E-Mail-Adresse scannen'),
      hint: tr('Adresse in den Rahmen halten'),
      auto: tr('Wird automatisch übernommen'),
    );
    if (!mounted || text == null) return;
    var found = ScanText.emailsIn(text);
    if (found.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Keine E-Mail-Adresse erkannt'))));
      return;
    }
    // Mehrere erkannt: auswählen lassen
    if (found.length > 1) {
      final pick = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(tr('Welche Adresse?')),
          children: [for (final e in found) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, e), child: Text(e))],
        ),
      );
      if (!mounted || pick == null) return;
      found = [pick];
    }
    final parts = ctrl.text.split(RegExp(r'[,;]')).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    for (final e in found) {
      if (!parts.any((p) => p.toLowerCase().contains(e))) parts.add(e);
    }
    ctrl.text = '${parts.join(', ')}, ';
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.read(context).store;
    final controller = widget.controller;
    return RawAutocomplete<Address>(
      textEditingController: controller,
      focusNode: _focus,
      optionsBuilder: (value) {
        final current = value.text.split(RegExp(r'[,;]')).last.trim();
        if (current.length < 2) return const [];
        return store.suggestAddresses(current);
      },
      displayStringForOption: (a) {
        final parts = controller.text.split(RegExp(r'[,;]'))..removeLast();
        return '${[...parts.map((p) => p.trim()).where((p) => p.isNotEmpty), a.toString()].join(', ')}, ';
      },
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextField(
        controller: ctrl,
        focusNode: focus,
        autofocus: widget.autofocus,
        keyboardType: TextInputType.emailAddress,
        autocorrect: false,
        style: TextStyle(fontSize: 15, color: AngaroColors.of(context).text),
        decoration: ScanText.available
            ? _bare(hint: widget.hint).copyWith(
                // Adresse mit der Kamera erfassen (iPhone/iPad/Android, Erkennung auf dem Gerät)
                suffixIcon: IconButton(
                  tooltip: tr('Adresse mit der Kamera scannen'),
                  icon: Icon(Icons.document_scanner_outlined, size: 20, color: AngaroColors.of(context).sub),
                  onPressed: () => _scan(ctrl),
                ),
                suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              )
            : _bare(hint: widget.hint),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 280),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 6), children: [
              for (final a in options)
                ListTile(
                  dense: true,
                  leading: SenderAvatar(a, radius: 14),
                  title: Text(a.name ?? a.email),
                  subtitle: a.name == null ? null : Text(a.email),
                  onTap: () => onSelected(a),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

enum _WinMode { float, max, min }

/// Fläche für schwebende Schreibfenster über dem Posteingang (Desktop/Tablet).
/// Liegt außen um die Hauptansicht, damit Tastenkürzel der Liste nicht ins Schreiben greifen.
class ComposeHost extends StatefulWidget {
  const ComposeHost({super.key, required this.child});

  final Widget child;

  @override
  State<ComposeHost> createState() => ComposeHostState();
}

class ComposeHostState extends State<ComposeHost> {
  static ComposeHostState? _active;
  final _windows = <({Key key, Widget child})>[];

  @override
  void initState() {
    super.initState();
    _active = this;
  }

  @override
  void dispose() {
    if (_active == this) _active = null;
    super.dispose();
  }

  Future<void> _add(Widget Function(VoidCallback dismiss) build) {
    final done = Completer<void>();
    final key = UniqueKey();
    void dismiss() {
      if (mounted) setState(() => _windows.removeWhere((w) => w.key == key));
      if (!done.isCompleted) done.complete();
    }
    setState(() => _windows.add((key: key, child: KeyedSubtree(key: key, child: build(dismiss)))));
    return done.future;
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: widget.child),
        for (final w in _windows) Positioned.fill(child: w.child),
      ]);
}

/// Absender wählen: Name fett, Adresse darunter, Farbpunkt des Kontos, Häkchen beim gewählten
/// (statt der einfachen Auswahlliste – gleich wie im Webmailer).
class _SenderPicker extends StatelessWidget {
  const _SenderPicker({required this.accounts, required this.value, required this.onChanged});

  final List<Account> accounts;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final cur = accounts.firstWhere((x) => x.id == value, orElse: () => accounts.first);
    Widget dot(Account acc) => Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: Color(acc.colorValue), shape: BoxShape.circle),
        );
    return PopupMenuButton<String>(
      tooltip: '',
      position: PopupMenuPosition.under,
      offset: const Offset(-8, 4),
      constraints: const BoxConstraints(minWidth: 300, maxWidth: 440),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: a.border)),
      color: a.pane,
      elevation: 12,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final acc in accounts)
          PopupMenuItem<String>(
            value: acc.id,
            height: 56,
            child: Row(children: [
              dot(acc),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(acc.displayName.isEmpty ? acc.email : acc.displayName,
                      overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: a.text, fontSize: 14.5)),
                  if (acc.displayName.isNotEmpty)
                    Text(acc.email, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.sub, fontSize: 13)),
                ]),
              ),
              if (acc.id == value) ...[const SizedBox(width: 10), Icon(Icons.check_rounded, size: 18, color: a.accent)],
            ]),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          dot(cur),
          const SizedBox(width: 10),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: cur.displayName.isEmpty ? cur.email : cur.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (cur.displayName.isNotEmpty) TextSpan(text: '  ${cur.email}', style: TextStyle(color: a.sub)),
              ]),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, color: a.text),
            ),
          ),
          const SizedBox(width: 6),
          Icon(Icons.expand_more_rounded, size: 20, color: a.sub),
        ]),
      ),
    );
  }
}

/// Während „Senden rückgängig“: Countdown und Rückgängig
class _UndoPill extends StatelessWidget {
  const _UndoPill({required this.seconds, required this.onUndo});

  final int seconds;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 16, right: 4),
      decoration: BoxDecoration(color: a.strong, borderRadius: BorderRadius.circular(a.calm ? 8 : 999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(tr('Wird in {n} s gesendet …', {'n': seconds}), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        const SizedBox(width: 6),
        TextButton(
          onPressed: onUndo,
          style: TextButton.styleFrom(foregroundColor: a.accent, shape: a.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : const StadiumBorder()),
          child: Text(tr('Rückgängig'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}


/// Gestaltete Signatur als Block im Nachrichtentext (zwischen eigenem Text und Zitat) – wie Webmailer `.rte-sig`
class _SigEmbed extends EmbedBuilder {
  const _SigEmbed({required this.html, required this.onRemove});

  final String? html;
  final VoidCallback onRemove;

  @override
  String get key => RichBody.sigKey;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final h = html;
    if (h == null) return const SizedBox.shrink();
    final k = AngaroColors.of(context);
    final line = Color.alphaBlend(k.accent.withValues(alpha: .35), k.border);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Stack(clipBehavior: Clip.none, children: [
        CustomPaint(
          painter: _DashedRRect(color: line, radius: k.calm ? 8 : 12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
            child: SignaturePreview(html: h, maxHeight: 180, inline: true, onRemove: onRemove),
          ),
        ),
        Positioned(
          left: 12,
          top: -8,
          child: Container(
            color: k.pane,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(tr('Signatur').toUpperCase(),
                style: TextStyle(fontSize: 11, letterSpacing: .6, color: Color.lerp(k.accent, k.sub, .4))),
          ),
        ),
      ]),
    );
  }
}

class _DashedRRect extends CustomPainter {
  _DashedRRect({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), p);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRect o) => o.color != color || o.radius != radius;
}
