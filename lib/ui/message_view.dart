import 'home_shell.dart' show EmptyReader;
import 'dart:convert';
import 'dart:typed_data';
import 'dart:async';

import '../services/errors.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../calendar/calendar_data.dart';
import '../calendar/calendar_view.dart' show CalendarScreen, whenText;
import '../calendar/mail_event.dart';
import '../state/app_controller.dart';
import 'actions.dart';
import 'ai.dart';
import 'attachment_preview.dart';
import 'contacts_screen.dart';
import 'composer_screen.dart';
import 'format.dart';
import 'kit.dart';
import 'mail_images.dart';
import 'mail_webview.dart';
import 'pro_screen.dart';
import 'style.dart';
import 'move_dialog.dart';
import 'vault_screen.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'contact_log.dart' show LoggedAtChips, showLogMailSheet;
import '../services/qr_scan.dart';
import '../services/pdf_render.dart';

/// Vollbild-Seite für schmale Bildschirme.
class MessageScreen extends StatelessWidget {
  const MessageScreen({super.key, required this.messageRef});

  final MessageRef messageRef;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    // Wurde die Nachricht gelöscht/verschoben → zurück zur Liste.
    final ref = c.openMessage;
    if (ref == null || c.store.message(ref) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold();
    }
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) c.open(null);
      },
      // eigener Seitenhintergrund (Farbverlauf) wie auf jeder Seite
      child: AngaroBackdrop(child: MessageView(key: ValueKey(ref), messageRef: ref, standalone: true)),
    );
  }
}

/// Lesebereich einer Nachricht.
class MessageView extends StatefulWidget {
  const MessageView({super.key, required this.messageRef, this.standalone = false});

  final MessageRef messageRef;
  final bool standalone;

  @override
  State<MessageView> createState() => _MessageViewState();
}

/// Vorab geladene Mails (Handy: erst laden, dann die Seite zeigen) – je Mail und Einstellung „Bilder laden“
final preloadedContent = <(MessageRef, bool), MessageContent>{};

class _MessageViewState extends State<MessageView> with SingleTickerProviderStateMixin {
  /// Löschen: Mail fällt kleiner werdend nach unten weg, erst danach wird gelöscht
  late final _trash = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
  bool _trashing = false;
  late Future<MessageContent> _content;

  /// Inhalt erst zeigen, wenn die Seite fertig hereingeglitten ist – sonst baut die Mail-Ansicht
  /// (Webansicht, Safety Check) mitten im Übergang auf und der Wechsel hakt
  Future<void>? _routeDone;
  late Future<MessageContent> _shown;

  Future<void> _whenRouteDone() {
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null || anim.status == AnimationStatus.completed) return Future.value();
    final done = Completer<void>();
    void l(AnimationStatus s) {
      if (s == AnimationStatus.forward || s == AnimationStatus.reverse) return;
      anim.removeStatusListener(l);
      if (!done.isCompleted) done.complete();
    }
    anim.addStatusListener(l);
    return done.future.timeout(const Duration(seconds: 1), onTimeout: () {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeDone == null) {
      _routeDone = _whenRouteDone();
      _shown = _content.then((m) async {
        await _routeDone;
        return m;
      });
      _shown.ignore();
    }
  }
  bool _allowRemote = false;

  /// Hält die aufgebaute Mail fest: tauchen darüber Hinweise auf oder verschwinden (z. B. nach dem
  /// Abgleich beim Zurückkehren in die App), wird die Mail sonst neu aufgebaut und die Bilder blinken
  final _bodyKey = GlobalKey();
  /// Safety Check aufgeklappt: null = automatisch (bei gelb/rot offen), sonst wie zuletzt angetippt
  bool? _trustOpen;
  // Paketverfolgung: einmal pro geladener Mail erkennen (nicht bei jedem Neuaufbau)
  MessageContent? _parcelFor;
  List<Parcel> _parcels = const [];

  // Teure Auswertungen des Mailtexts nur einmal je geöffneter Mail – nicht bei jedem Neuaufbau der Ansicht
  // (der passiert bei jedem Abgleich, Zähler oder Timer irgendwo in der App)
  static final _meetingsCache = Expando<List<MeetingLink>>();
  static final _ibansCache = Expando<List<String>>();
  List<MeetingLink> _meetingsOf(MessageContent content) => _meetingsCache[content] ??= findMeetings([content.html, content.plainText]);
  Object? _blockedFor;
  Set<String>? _blockedSet;
  List<SuspiciousLink> _blockedLinks = const [];

  List<Parcel> _parcelsOf(MessageContent content, MessageSummary summary) {
    if (identical(_parcelFor, content)) return _parcels;
    _parcelFor = content;
    return _parcels = Parcels.detect(subject: summary.subject, text: content.plainText, html: content.html, from: summary.from.email);
  }

  /// PGP: verschlüsselte Mail ließ sich nicht öffnen (kein/kein passender Schlüssel)
  bool _pgpFailed = false;

  /// Safety Check: Hosts dieser Mail, die auf der Sperrliste stehen
  Set<String> _blocked = const {};
  /// QR-Codes in Bildern/PDFs und gefährliche Links in PDFs (Safety Check)
  List<SuspiciousLink> _qr = const [];
  /// Tiefere Prüfungen (Pro): Domain-Alter, Erstkontakt, Anhänge, Zielseite
  ({String domain, int days})? _domainAge;
  ({int count, int? first})? _history;
  String? _lockedZip, _htmlForm;
  ({String host, String asks, String? brand})? _page;
  /// Eigene Absenderprüfung (DKIM/DMARC), wenn der Mailserver kein Ergebnis mitliefert
  SelfAuthResult? _selfAuth;

  /// Safety Check: Bewertung + was nur die Ansicht kennt (Kontakte, frühere IBANs, Sperrliste)
  TrustInfo? _trustOf(AppController c, MessageContent? content) {
    final server = content?.trust;
    if (server == null) return null;
    final base = _selfAuth == null ? server : server.withExtras(selfAuth: _selfAuth);
    if (!c.isPro) return base;
    final from = content!.summary.from;
    final hostBlocked = _blocked.contains;
    final senderBlocked = from.email.contains('@') && TrustInfo.hostCandidates(from.email.split('@')[1]).any(hostBlocked);
    final found = _ibansCache[content] ??= TrustInfo.ibansIn(content.plainText ?? MimeUtils.htmlToText(content.html ?? ''));
    if (!identical(_blockedFor, content) || !identical(_blockedSet, _blocked)) {
      _blockedFor = content;
      _blockedSet = _blocked;
      _blockedLinks = TrustInfo.blockedLinks(content.html, hostBlocked);
    }
    return base.withExtras(
      flag: senderBlocked ? 'red' : c.safetyFlagFor(from.email),
      impostor: c.safetyImpostor(from),
      ibanChanged: TrustInfo.ibanChange(found, c.safetyIbans(from.email)),
      blocked: _blockedLinks,
      lureWord: c.safetyLureWord(content.summary.subject),
      reported: c.safetyReported(from.email),
      brand: from.email.contains('@') ? c.safetyBrandCached(from.email.split('@')[1]) : null,
      qr: _qr,
      domainAge: _domainAge,
      history: _history,
      lockedZip: _lockedZip,
      htmlForm: _htmlForm,
      page: _page,
      spamFolder: c.folderRoleOf(content.summary.ref.accountId, content.summary.ref.folderPath) == FolderRole.junk,
      ai: c.safetyAi ? c.aiCheckOf(_aiKey(content.summary.ref)) : null,
    );
  }

  static String _aiKey(MessageRef r) => '${r.accountId}|${r.folderPath}|${r.uid}';

  /// Sperrliste abfragen; Bankverbindungen grüner Mails für spätere Vergleiche merken
  Future<void> _safetyAfterLoad(AppController c, MessageContent m) async {
    if (!c.isPro) return;
    final hosts = [
      for (final t in TrustInfo.linkTargets(m.html)) t.host,
      if (m.summary.from.email.contains('@')) m.summary.from.email.split('@')[1],
    ];
    final blocked = await c.safetyBlocked(hosts, TrustInfo.linkHrefs(m.html));
    if (!mounted) return;
    if (blocked.isNotEmpty) setState(() => _blocked = blocked);
    // Marke bestätigt? (BIMI setzt eine echte Signatur voraus)
    final base = m.trust;
    if (base != null && (base.dmarc == 'pass' || (base.dkim == 'pass' && base.spf == 'pass')) && m.summary.from.email.contains('@')) {
      final b = await c.safetyBrand(m.summary.from.email.split('@')[1]);
      if (b != null && mounted) setState(() {});
    }
    await _scanQr(c, m);
    if (!mounted) return;
    await _checkHiddenLinks(c, m);
    if (!mounted) return;
    await _deepChecks(c, m);
    if (!mounted) return;
    final t = _trustOf(c, m);
    // Treffer je Regel zählen (für die Übersicht im Admin) und unsichere Mails zusätzlich von Peyk prüfen lassen
    if (t != null) {
      final key = _aiKey(m.summary.ref);
      final vr = t.verdictRule;
      c.countSafetyRule(key, vr.rule, sources: vr.verdict == TrustVerdict.danger ? SafetyLookup.sourcesFor(_blocked) : const []);
      c.shareRedDomain(m.summary.from.email, t);
      final known = c.data.contactForEmail(m.summary.from.email) != null;
      if (c.safetyAi && t.ai == null && t.needsAiCheck(known: known)) {
        unawaited(c.runAiCheck(key, t,
            from: m.summary.from.email,
            fromName: m.summary.from.name ?? '',
            subject: m.summary.subject,
            hosts: [for (final l in TrustInfo.linkTargets(m.html)) l.host].toSet().toList(),
            text: m.plainText ?? MimeUtils.htmlToText(m.html ?? ''),
            lang: Tr.lang));
      }
    }
    final found = TrustInfo.ibansIn(m.plainText ?? MimeUtils.htmlToText(m.html ?? ''));
    final addr = m.summary.from.email;
    final known = c.safetyIbans(addr);
    final fresh = [for (final i in found) if (!known.contains(i)) i];
    if (t != null && t.ibanChanged == null && fresh.isNotEmpty && t.verdict == TrustVerdict.ok) {
      c.safetyRememberIbans(addr, [...known, ...fresh]);
    }
  }

  /// Server lieferte kein Prüfergebnis: DKIM und DMARC selbst prüfen. DNS über Angaro Cloud (wie das Domain-Alter),
  /// Ergebnis je Mail gespeichert – Schlüssel werden später oft ausgetauscht, dann wäre die Prüfung nicht mehr möglich.
  Future<void> _selfAuthCheck(AppController c, MessageContent m) async {
    final t = m.trust;
    if (t == null || t.spf != null || t.dkim != null || t.dmarc != null) return;
    final ref = m.summary.ref;
    final key = 'protect.selfauth.${ref.accountId}|${ref.folderPath}|${ref.uid}';
    final saved = c.store.kvGet(key);
    if (saved != null) {
      final p = saved.split('|');
      final r = SelfAuthResult(dkim: p[0].isEmpty ? null : p[0], dmarc: p.length > 1 && p[1].isNotEmpty ? p[1] : null);
      if (r.any && mounted) setState(() => _selfAuth = r);
      return;
    }
    if (!c.cloud.isSignedIn) return;
    try {
      final raw = c.store.rawBody(ref) ?? await c.service.rawMessage(ref);
      if (raw.length > 30000000) return;
      final r = await SelfAuth.check(raw, m.summary.from.email, (name) async => (await c.cloud.api.dnsTxt([name]))[name]);
      if (!r.any) return;
      c.store.kvSet(key, '${r.dkim ?? ''}|${r.dmarc ?? ''}');
      if (mounted && widget.messageRef == ref) setState(() => _selfAuth = r);
    } catch (_) {}
  }

  /// Domain-Alter (RDAP über Angaro Cloud), Erstkontakt (lokal), Anhänge (lokal) und – nur bei schon auffälligen Mails –
  /// die Zielseiten der Links (über angaro.io: fragen sie nach Passwort oder Kartendaten?)
  Future<void> _deepChecks(AppController c, MessageContent m) async {
    final addr = m.summary.from.email.trim().toLowerCase();
    if (!addr.contains('@')) return;
    final host = addr.split('@')[1];
    final dom = TrustInfo.baseDomain(host);
    final history = c.store.senderHistory(addr, skip: widget.messageRef);
    final reg = c.cloud.isSignedIn ? await c.cloud.api.domainRegistered(dom) : null;
    String? locked, form;
    final text = m.plainText ?? MimeUtils.htmlToText(m.html ?? '');
    for (final a in m.attachments.take(8)) {
      final name = a.fileName;
      final size = a.size ?? 0;
      final zip = RegExp(r'\.zip$', caseSensitive: false).hasMatch(name) || a.mimeType.contains('zip');
      final html = RegExp(r'\.(s?html?|xhtml|svg)$', caseSensitive: false).hasMatch(name) || RegExp('html|svg').hasMatch(a.mimeType);
      if (!(zip && size < 25000000 && TrustInfo.passwordInText(text)) && !(html && size < 3000000)) continue;
      final b = a.bytes ?? await c.service.attachment(widget.messageRef, a.fetchId).catchError((Object _) => null);
      if (b == null) continue;
      if (zip && TrustInfo.zipEncrypted(b)) locked ??= name.isEmpty ? 'archive.zip' : name;
      if (html && TrustInfo.htmlAttachmentRisk(utf8.decode(b, allowMalformed: true))) form ??= name.isEmpty ? 'attachment.html' : name;
    }
    if (!mounted) return;
    setState(() {
      _history = history;
      _domainAge = reg == null ? null : (domain: dom, days: DateTime.now().difference(reg).inDays.clamp(0, 1 << 30));
      _lockedZip = locked;
      _htmlForm = form;
    });
    final pre = _trustOf(c, m)?.verdict;
    if (pre != TrustVerdict.warn && pre != TrustVerdict.danger) return;
    final targets = TrustInfo.linkTargets(m.html).where((l) => l.href.startsWith(RegExp('https?:', caseSensitive: false)) && TrustInfo.baseDomain(l.host) != dom).take(3);
    for (final l in targets) {
      final p = await c.cloud.api.checkPage(l.href, host);
      if (p != null) {
        if (mounted) setState(() => _page = p);
        return;
      }
    }
  }

  /// Kurzlinks und Freigabe-Links automatisch über angaro.io prüfen: wohin sie führen, ob ein Programm/Archiv dahinter steckt
  Future<void> _checkHiddenLinks(AppController c, MessageContent m) async {
    if (!c.isPro) return;
    final hrefs = TrustInfo.checkableLinks(m.html);
    if (hrefs.isEmpty) return;
    final results = <({String href, String target, bool resolved, String? file})>[
      for (final r in await Future.wait(hrefs.map((h) async => (h, await c.cloud.api.resolveLink(h)))))
        if (r.$2 case final x?) (href: r.$1, target: x.target, resolved: x.resolved, file: x.file),
    ];
    if (results.isEmpty) return;
    final hosts = [for (final r in results) if (r.resolved) TrustInfo.linkHost(r.target)].whereType<String>().toList();
    final bad = hosts.isEmpty ? <String>{} : await c.safetyBlocked(hosts, [for (final r in results) if (r.resolved) r.target]);
    final found = TrustInfo.resolvedLinks(results, blocked: bad.contains);
    if (mounted && found.isNotEmpty) setState(() => _qr = [..._qr, ...found.where((f) => !_qr.any((q) => q.host == f.host))]);
  }

  /// QR-Codes in Bildern und PDFs lesen, Links in PDFs prüfen – lokal auf dem Gerät
  Future<void> _scanQr(AppController c, MessageContent m) async {
    final imgs = m.attachments.where((a) => QrScan.isImage(a.mimeType, a.fileName, a.size)).take(6).toList();
    final pdfs = m.attachments.where((a) => QrScan.isPdf(a.mimeType, a.fileName, a.size)).take(4).toList();
    // Externe Bilder (Bild-Links in der Mail) über angaro.io laden – der Absender erfährt davon nichts
    final remote = QrScan.remoteImages(m.html);
    if (imgs.isEmpty && pdfs.isEmpty && remote.isEmpty && !QrScan.mayHaveTable(m.html ?? '')) return;
    Future<List<Uint8List>> load(List<MailAttachment> list) async => [
          for (final a in list)
            if (await (a.bytes != null ? Future.value(a.bytes) : c.service.attachment(widget.messageRef, a.fetchId).catchError((Object _) => null)) case final b?) b,
        ];
    try {
      final pdfBytes = await load(pdfs);
      final remoteBytes = [
        for (final u in remote)
          if (await c.cloud.api.safetyImage(u) case final b?) b,
      ];
      final r = await QrScan.scan(images: [...await load(imgs), ...remoteBytes], pdfs: pdfBytes, html: m.html);
      // Gezeichnete QR-Codes in PDFs: erste Seiten rendern – nur, wenn noch kein QR-Code als Bild gefunden wurde
      final drawn = pdfBytes.isEmpty || r.qr.isNotEmpty ? const <String>[] : await PdfRender.qrCodes(pdfBytes);
      final qrAll = [...r.qr, ...drawn.where((t) => !r.qr.contains(t))];
      if (qrAll.isEmpty && r.pdfLinks.isEmpty) return;
      final from = m.summary.from.email;
      final hosts = [...TrustInfo.qrLinks(qrAll, from).map((l) => l.host), ...r.pdfLinks.map(TrustInfo.linkHost).whereType<String>()];
      final bad = hosts.isEmpty ? <String>{} : await c.safetyBlocked(hosts);
      final found = [...TrustInfo.qrLinks(qrAll, from, blocked: bad.contains), ...TrustInfo.pdfLinks(r.pdfLinks, blocked: bad.contains)];
      if (mounted && found.isNotEmpty) setState(() => _qr = found);
    } catch (_) {/* Bild/PDF unlesbar – kein Befund */}
  }

  /// „Neue Bankverbindung ist korrekt“
  void _acceptIban(AppController c, MessageContent m) {
    final found = TrustInfo.ibansIn(m.plainText ?? MimeUtils.htmlToText(m.html ?? ''));
    final addr = m.summary.from.email;
    c.safetyRememberIbans(addr, [...c.safetyIbans(addr).where((i) => !found.contains(i)), ...found]);
    setState(() {});
  }

  /// Quarantäne: Links sind gesperrt – nur Hinweis, nichts öffnen
  Future<bool> _blockedLink(String url) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: const Icon(Icons.gpp_maybe_outlined, color: Color(0xFFB4412B)),
        title: Text(textAlign: TextAlign.center, tr('Vorsicht bei diesem Link')),
        content: Text(tr('Die Mail liegt in der Quarantäne – Links sind gesperrt. Hol sie zuerst zurück in den Posteingang, wenn du sicher bist, dass sie echt ist.')),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Fertig')))],
      ),
    );
    return true;
  }

  /// Link antippen (Safety Check, Pro): Mail grün → sofort öffnen; gelb oder rot → immer zuerst warnen.
  /// Ohne Ergebnis: nur bei verdächtigem Link nachfragen. Kurzlinks (share.google, bit.ly …) werden dabei
  /// über angaro.io aufgelöst und das echte Ziel geprüft.
  Future<bool> _checkLink(String url, [TrustVerdict? verdict]) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (verdict == TrustVerdict.ok) {
      return launchUrl(Uri.tryParse(TrustInfo.cleanTrackingLink(uri.toString())) ?? uri, mode: LaunchMode.externalApplication);
    }
    final why = TrustInfo.linkRisk(url, null, blocked: _blocked.contains);
    final host = TrustInfo.linkHost(url) ?? url;
    final c = AppScope.read(context);
    final redirect = why == null && c.isPro && TrustInfo.isRedirectorHost(host);
    final alarm = verdict == TrustVerdict.warn || verdict == TrustVerdict.danger;
    if (why != null || redirect || alarm) {
      String reasonFor(LinkWhy w) => switch (w) {
            LinkWhy.blocked => tr('Die Seite steht auf einer Sperrliste für Phishing.'),
            LinkWhy.ip => tr('Er zeigt auf eine IP-Adresse statt auf einen Namen.'),
            LinkWhy.mismatch => tr('Der angezeigte Text nennt eine andere Adresse.'),
            LinkWhy.file => tr('Der Link lädt direkt eine Datei herunter – Programme und Archive (.exe, .zip …) können Schadsoftware enthalten.'),
            _ => tr('Die Adresse ahmt eine bekannte Seite nach oder ist verschleiert.'),
          };
      final resolving = redirect ? c.cloud.api.resolveLink(url) : null;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
          icon: Icon(Icons.gpp_maybe_outlined, color: why == null && verdict == TrustVerdict.warn ? const Color(0xFF9A6A00) : const Color(0xFFB4412B)),
          title: Text(textAlign: TextAlign.center, tr('Vorsicht bei diesem Link')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Der Link führt zu: {host}', {'host': host}), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(why != null
                ? reasonFor(why)
                : redirect
                    ? tr('Kurzlink: das eigentliche Ziel ist verschleiert.')
                    : verdict == TrustVerdict.danger
                        ? tr('Der Safety Check stuft diese Mail als gefährlich ein. Öffne den Link nur, wenn du sicher bist, dass die Mail echt ist.')
                        : tr('Der Safety Check stuft diese Mail als auffällig ein. Öffne den Link nur, wenn du sicher bist, dass die Mail echt ist.')),
            if (resolving != null)
              FutureBuilder<({String target, bool resolved, String? file})?>(
                future: resolving,
                builder: (_, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(tr('Echtes Ziel wird ermittelt …'), style: const TextStyle(fontStyle: FontStyle.italic)),
                    );
                  }
                  final r = snap.data;
                  if (r == null || !r.resolved) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(tr('Das echte Ziel ließ sich nicht ermitteln – besser nicht öffnen.'), style: const TextStyle(fontStyle: FontStyle.italic)),
                    );
                  }
                  final tWhy = r.file != null ? LinkWhy.file : TrustInfo.linkRisk(r.target, null, blocked: _blocked.contains);
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(height: 8),
                    Text(tr('Führt tatsächlich zu: {host}', {'host': TrustInfo.linkHost(r.target) ?? r.target}),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (tWhy != null) ...[
                      const SizedBox(height: 6),
                      Text(reasonFor(tWhy), style: const TextStyle(color: Color(0xFFB4412B), fontWeight: FontWeight.w600)),
                    ],
                  ]);
                },
              ),
          ]),
          actions: [DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Trotzdem öffnen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          ])],
        ),
      );
      if (ok != true) return true; // nicht öffnen, aber auch nicht an den Standard weitergeben
    }
    // Tracking-Link-Schutz: ohne utm_…, fbclid & Co. öffnen
    return launchUrl(Uri.tryParse(TrustInfo.cleanTrackingLink(uri.toString())) ?? uri, mode: LaunchMode.externalApplication);
  }

  // Handy: Antworten-Leiste blendet beim Lesen (nach unten scrollen) aus und kommt beim Zurückscrollen,
  // am Ende der Mail oder beim Antippen wieder
  bool _barShown = true;

  void _showBar(bool v) {
    if (_barShown != v && mounted) setState(() => _barShown = v);
  }

  void _pokeBar() => _showBar(true);

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification) {
      final d = n.scrollDelta ?? 0;
      final atEnd = n.metrics.pixels >= n.metrics.maxScrollExtent - 24;
      if (atEnd || n.metrics.pixels <= 0) {
        _showBar(true);
      } else if (d > 4) {
        _showBar(false);
      } else if (d < -4) {
        _showBar(true);
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _allowRemote = AppScope.read(context).loadRemoteImages;
    _load();
    _askFolderHint();
  }

  /// Ordner vorschlagen: frühere Mails des Absenders liegen in einem eigenen Ordner
  Folder? _folderHint;

  Future<void> _askFolderHint() async {
    final c = AppScope.read(context);
    final m = c.store.message(widget.messageRef);
    if (m == null) return;
    final f = await c.folderHintFor(m);
    if (mounted && f != null) setState(() => _folderHint = f);
  }

  @override
  void dispose() {
    _trash.dispose();
    super.dispose();
  }

  void _load() {
    final c = AppScope.read(context);
    final ready = preloadedContent.remove((widget.messageRef, _allowRemote));
    _content = (ready != null ? Future.value(ready) : c.service.content(widget.messageRef, allowRemote: _allowRemote)).then((m) async {
      // „Bilder von diesem Absender immer anzeigen“ – nie bei roten Mails
      if (!_allowRemote && m.hasRemoteImages && m.trust?.verdict != TrustVerdict.danger && c.imagesFor(m.summary.from.email)) {
        _allowRemote = true;
        m = await c.service.content(widget.messageRef, allowRemote: true);
      }
      // Schutz-Statistik: nur Summen je Tag, siehe ProtectStats (geöffnet = geprüft, auch ohne Pro)
      ProtectStats(c.cloud.store).countChecked('${widget.messageRef.accountId}/${widget.messageRef.folderPath}/${widget.messageRef.uid}');
      ProtectStats(c.cloud.store).countMail('${widget.messageRef.accountId}/${widget.messageRef.folderPath}/${widget.messageRef.uid}',
          trackers: m.trackers, scripts: m.scripts, links: TrustInfo.trackingLinkCount(m.html), warned: m.trust?.verdict == TrustVerdict.warn, danger: m.trust?.verdict == TrustVerdict.danger);
      c.scheduleWeeklyReport();
      // PGP (Pro): Schlüssel aus der Autocrypt-Kopfzeile übernehmen, verschlüsselte Mails im Hintergrund öffnen
      c.pgpAdoptAutocrypt(m);
      _pgpFailed = false;
      _blocked = const {};
      _qr = const [];
      _domainAge = null;
      _history = null;
      _lockedZip = null;
      _htmlForm = null;
      _page = null;
      _selfAuth = null;
      unawaited(_selfAuthCheck(c, m));
      if (m.pgp.encrypted != null && c.has(Extension.pgp)) {
        try {
          final open = await c.pgpOpen(m);
          if (open != null) {
            unawaited(_safetyAfterLoad(c, open));
            return open;
          }
        } catch (_) {
          _pgpFailed = true;
        }
      }
      unawaited(_safetyAfterLoad(c, m));
      return m;
    });
    // Mail inzwischen verschoben/gelöscht (anderes Gerät, Wischen): kein unbehandelter Fehler –
    // die Ansicht zeigt dann den Hinweis „existiert nicht mehr“.
    _content.ignore();
    final routeDone = _routeDone;
    if (routeDone != null) {
      _shown = _content.then((m) async {
        await routeDone;
        return m;
      });
      _shown.ignore();
    }
  }

  Future<void> _reply(ComposeMode mode, {String? body}) async {
    final content = await _content;
    if (!mounted) return;
    await ComposerScreen.open(context, mode: mode, original: content, prefillBody: body);
  }

  /// Ordner wählen: Fenster „Verschieben nach“ (wie im Webmailer)
  Future<String?> _pickFolder(MessageSummary m, List<Folder> folders) =>
      showMoveDialog(context, accountId: m.accountId, folders: folders, current: m.folderPath, subtitle: moveSubtitle([m], folders));

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final summary = c.store.message(widget.messageRef);
    if (summary == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(errorText('E502'), textAlign: TextAlign.center, style: TextStyle(color: AngaroColors.of(context).sub)),
        ),
      );
    }
    final account = c.account(summary.accountId);
    final folders = c.folders[summary.accountId] ?? const <Folder>[];

    final k = AngaroColors.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 720;

    // Leiste wie im Webmailer: links Antworten · Allen antworten · Weiterleiten,
    // rechts Erledigt · Verschieben · Markieren · Ungelesen · Löschen (je als runde Gruppe)
    final right = <Widget>[
      if (MailActions.canDone(context, summary))
        _RoundIcon(Icons.archive_outlined, tr('Erledigt'), () => MailActions.done(context, summary), big: narrow),
      if (!narrow)
        _RoundIcon(Icons.folder_outlined, tr('Verschieben'), () async {
          final path = await _pickFolder(summary, folders);
          if (path != null) await c.move(summary.ref, path);
        }),
      _RoundIcon(summary.isFlagged ? Icons.flag_rounded : Icons.outlined_flag_rounded,
          summary.isFlagged ? tr('Markierung entfernen') : tr('Markieren'), () => c.toggleFlag(summary),
          on: summary.isFlagged, big: narrow),
      if (!narrow) _RoundIcon(Icons.circle, tr('Als ungelesen markieren'), () => c.toggleSeen(summary), iconSize: 10),
      if (!narrow) _RoundIcon(Icons.lock_outline_rounded, tr('In den Tresor'), () => VaultScreen.moveTo(context, summary)),
      if (!narrow) _RoundIcon(Icons.download_rounded, tr('Als .eml-Datei speichern'), () => _saveEml(context, summary)),
      if (!narrow) _RoundIcon(Icons.contact_page_outlined, tr('Zum Kontakt ablegen'), () => showLogMailSheet(context, summary)),
      if (!narrow && MailActions.canRemind(context))
        _RoundIcon(Icons.checklist_rounded, tr('Als Erinnerung'), () => MailActions.toReminder(context, summary)),
      if (!narrow && MailActions.canThings(context))
        _RoundIcon(Icons.check_box_outlined, tr('An Things senden'), () => MailActions.toThings(context, summary)),
      if (!narrow && (MailActions.canMicrosoft(context) || MailActions.canTodoist(context) || MailActions.canEvernote(context) || MailActions.canNotion(context) || MailActions.canDropbox(context) || MailActions.canDrive(context) || MailActions.canBox(context) || MailActions.canSlack(context)))
        PopupMenuButton<String>(
          tooltip: tr('Erweiterungen'),
          onSelected: (v) async {
            if (v == 'onedrive') await MailActions.toOneDrive(context, summary);
            if (v == 'onenote' && context.mounted) await MailActions.toOneNote(context, summary);
            if (v == 'todo' && context.mounted) await MailActions.toTodo(context, summary);
            if (v == 'todoist' && context.mounted) await MailActions.toTodoist(context, summary);
            if (v == 'evernote' && context.mounted) await MailActions.toEvernote(context, summary);
            if (v == 'notion' && context.mounted) await MailActions.toNotion(context, summary);
            if (v == 'dropbox' && context.mounted) await MailActions.toDropbox(context, summary);
            if (v == 'gdrive' && context.mounted) await MailActions.toDrive(context, summary);
            if (v == 'box' && context.mounted) await MailActions.toBox(context, summary);
            if (v == 'slack' && context.mounted) await MailActions.toSlack(context, summary);
          },
          itemBuilder: (_) => _extItems(context),
          child: _RoundIcon(Icons.cloud_upload_outlined, 'Microsoft', null),
        ),
      _RoundIcon(Icons.delete_outline_rounded, tr('Löschen'), () => _animatedDelete(c, summary), big: narrow),
      if (narrow)
        PopupMenuButton<String>(
          tooltip: tr('Mehr'),
          onSelected: (v) async {
            if (v == 'unread') c.toggleSeen(summary);
            if (v == 'vault' && context.mounted) await VaultScreen.moveTo(context, summary);
            if (v == 'eml' && context.mounted) await _saveEml(context, summary);
            if (v == 'contact' && context.mounted) await showLogMailSheet(context, summary);
            if (v == 'remind' && context.mounted) await MailActions.toReminder(context, summary);
            if (v == 'things' && context.mounted) await MailActions.toThings(context, summary);
            if (v == 'onedrive' && context.mounted) await MailActions.toOneDrive(context, summary);
            if (v == 'onenote' && context.mounted) await MailActions.toOneNote(context, summary);
            if (v == 'todo' && context.mounted) await MailActions.toTodo(context, summary);
            if (v == 'todoist' && context.mounted) await MailActions.toTodoist(context, summary);
            if (v == 'evernote' && context.mounted) await MailActions.toEvernote(context, summary);
            if (v == 'notion' && context.mounted) await MailActions.toNotion(context, summary);
            if (v == 'dropbox' && context.mounted) await MailActions.toDropbox(context, summary);
            if (v == 'gdrive' && context.mounted) await MailActions.toDrive(context, summary);
            if (v == 'box' && context.mounted) await MailActions.toBox(context, summary);
            if (v == 'slack' && context.mounted) await MailActions.toSlack(context, summary);
            if (v == 'move') {
              final path = await _pickFolder(summary, folders);
              if (path != null) c.move(summary.ref, path);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'move', child: Row(children: [const Icon(Icons.folder_outlined, size: 18), const SizedBox(width: 12), Text(tr('Verschieben'))])),
            PopupMenuItem(value: 'unread', child: Row(children: [const Icon(Icons.circle, size: 10), const SizedBox(width: 16), Text(tr('Als ungelesen markieren'))])),
            PopupMenuItem(value: 'vault', child: Row(children: [const Icon(Icons.lock_outline_rounded, size: 18), const SizedBox(width: 12), Text(tr('In den Tresor'))])),
            PopupMenuItem(value: 'eml', child: Row(children: [const Icon(Icons.download_rounded, size: 18), const SizedBox(width: 12), Text(tr('Als .eml-Datei speichern'))])),
            PopupMenuItem(value: 'contact', child: Row(children: [const Icon(Icons.contact_page_outlined, size: 18), const SizedBox(width: 12), Text(tr('Zum Kontakt ablegen'))])),

            if (MailActions.canRemind(context))
              PopupMenuItem(value: 'remind', child: Row(children: [const Icon(Icons.checklist_rounded, size: 18), const SizedBox(width: 12), Text(tr('Als Erinnerung'))])),
            if (MailActions.canThings(context))
              PopupMenuItem(value: 'things', child: Row(children: [const Icon(Icons.check_box_outlined, size: 18), const SizedBox(width: 12), Text(tr('An Things senden'))])),
            ..._extItems(context),
          ],
          child: _RoundIcon(Icons.more_horiz_rounded, tr('Mehr'), null, big: true),
        ),
    ];

    final bar = Container(
      // als eigene Seite: Höhe und Abstand wie die Kopfzeile aller Seiten (Zurück an derselben Stelle)
      height: widget.standalone ? kToolbarHeight : null,
      padding: widget.standalone ? const EdgeInsets.fromLTRB(13, 0, 10, 0) : EdgeInsets.fromLTRB(narrow ? 12 : 16, 10, narrow ? 12 : 16, 10),
      decoration: widget.standalone ? null : BoxDecoration(color: k.pane, border: Border(bottom: BorderSide(color: k.border))),
      child: Row(children: [
        if (widget.standalone)
          _BackPill(onTap: () => Navigator.of(context).maybePop())
        else if (!narrow)
          _Group(children: [
            _RoundIcon(Icons.reply_rounded, tr('Antworten'), () => _reply(ComposeMode.reply)),
            _RoundIcon(Icons.reply_all_rounded, tr('Allen antworten'), () => _reply(ComposeMode.replyAll)),
            _RoundIcon(Icons.forward_rounded, tr('Weiterleiten'), () => _reply(ComposeMode.forward)),
          ]),
        const Spacer(),
        _Group(children: right),
      ]),
    );

    final body = FutureBuilder<MessageContent>(
      future: _shown,
      builder: (context, snap) {
        final content = snap.data;
        final trust = _trustOf(c, content);
        // Volles Ergebnis an die Liste weitergeben: das Bild dort übernimmt den neuen Status
        if (trust != null) {
          final v = trust.verdict;
          final summary = content!.summary;
          WidgetsBinding.instance.addPostFrameCallback((_) => c.noteOpenedVerdict(summary, v));
        }
        // Gelb/Rot: Details gleich offen (mit „–“ zuklappbar); grün/ungeprüft erst nach Tipp auf das Schild
        // Quarantäne (Pro): Links und Bilder gesperrt, „zurück in den Posteingang“
        final quarantined = c.isPro && c.inQuarantine(summary.ref);
        // Safety Check immer als Karte, zugeklappt (nur Kopf); Antippen klappt auf (Wunsch des Inhabers 28.12.)
        final trustShown = c.isPro && trust != null;
        final subject = summary.subject.trim().isEmpty ? tr('(kein Betreff)') : summary.subject;
        final list = ListView(padding: EdgeInsets.fromLTRB(narrow ? 16 : 28, narrow ? 18 : 24, narrow ? 16 : 28, narrow ? 150 + MediaQuery.paddingOf(context).bottom : 40), children: [
          if (content != null && c.store.folderByRole(summary.accountId, FolderRole.drafts)?.path == summary.folderPath)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(children: [
                Icon(Icons.edit_note_rounded, size: 20, color: k.sub),
                const SizedBox(width: 8),
                Expanded(child: Text(tr('Das ist ein Entwurf.'), style: TextStyle(color: k.sub))),
                PillButton(label: tr('Weiter bearbeiten'), small: true, kind: PillKind.gold, onPressed: () => ComposerScreen.open(context, draft: content)),
              ]),
            ),
          MailHeader(
            summary: summary,
            subject: subject,
            accountEmail: account?.email,
            narrow: narrow,
            trust: c.isPro ? null : trust,
            onTrust: () async {
              if (!c.isPro) {
                await ProScreen.open(context);
                return;
              }
              setState(() => _trustOpen = !trustShown);
            },
          ),
          // „Abgelegt bei …“ (Kontakt-Verlauf) – Antippen öffnet den Kontakt
          LoggedAtChips(message: summary, accountEmail: account?.email ?? ''),
          if (trustShown)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TrustPanel(
                summary: summary,
                trust: trust,
                me: account?.email ?? '',
                onIbanOk: () => _acceptIban(c, content!),
                expanded: _trustOpen ?? false,
                onToggle: () => setState(() => _trustOpen = !(_trustOpen ?? false)),
                onQuarantine: c.isPro && !quarantined && !(account?.isPop ?? false)
                    ? () async {
                        await c.quarantine(summary.ref);
                        if (context.mounted) Navigator.maybePop(context);
                      }
                    : null,
              ),
            ),
          // Reihenfolge (Wunsch des Inhabers 28.12.): Safety Check, PEYK, danach alle übrigen Hinweise; verschlüsselte Mails gehen nicht an den KI-Dienst
          if (content != null && content.pgp.encrypted == null)
            Padding(padding: const EdgeInsets.only(top: 14), child: _AiBox(content: content, onUse: (text) => _reply(ComposeMode.reply, body: '$text\n\n'))),
          if (c.isPro && c.inSenderGuard(summary.ref))
            Padding(padding: const EdgeInsets.only(top: 14), child: _Banner(
              icon: Icons.shield_outlined,
              text: tr('Unbekannter Absender – diese Mail wartet im Sender Guard.'),
              actions: [
                PillButton(
                    label: tr('Blockieren'),
                    small: true,
                    onPressed: () async {
                      await c.guardBlock(summary.ref, summary.from.email);
                      if (context.mounted) Navigator.maybePop(context);
                    }),
                PillButton(
                    label: tr('Durchlassen'),
                    small: true,
                    kind: PillKind.primary,
                    onPressed: () async {
                      await c.guardLet(summary.from.email);
                      if (context.mounted) Navigator.maybePop(context);
                    }),
              ],
            )),
          if (_folderHint != null && !(c.isPro && c.inSenderGuard(summary.ref)))
            Padding(padding: const EdgeInsets.only(top: 14), child: _Banner(
              icon: Icons.folder_outlined,
              color: const Color(0xFF1D9E75),
              text: tr('Weitere Mails von {name} liegen im Ordner {folder}.',
                  {'name': summary.from.label, 'folder': c.folderTrail(summary.ref.accountId, _folderHint!)}),
              actions: [
                PillButton(
                    label: tr('Nein'),
                    small: true,
                    onPressed: () {
                      c.folderHintNo(summary);
                      setState(() => _folderHint = null);
                    }),
                PillButton(
                    label: tr('Immer so'),
                    small: true,
                    onPressed: () async {
                      final f = _folderHint!;
                      setState(() => _folderHint = null);
                      await c.folderHintAlways(summary, f);
                      if (context.mounted) Navigator.maybePop(context);
                    }),
                PillButton(
                    label: tr('Verschieben'),
                    small: true,
                    kind: PillKind.primary,
                    onPressed: () async {
                      final f = _folderHint!;
                      setState(() => _folderHint = null);
                      await c.folderHintMove(summary, f);
                      if (context.mounted) Navigator.maybePop(context);
                    }),
              ],
            )),
          if (quarantined)
            Padding(padding: const EdgeInsets.only(top: 14), child: _Banner(
              icon: Icons.gpp_maybe_outlined,
              error: true,
              text: tr('In Quarantäne: Links und Bilder sind gesperrt.'),
              actions: [
                PillButton(
                    label: tr('Ist sicher – zurück in den Posteingang'),
                    small: true,
                    onPressed: () async {
                      await c.release(summary.ref);
                      if (context.mounted) Navigator.maybePop(context);
                    }),
              ],
            )),
          // Überall 14 px zwischen den Karten (Safety Check, PEYK, Hinweise); Hinweis-Karten bringen ihre 14 px unten selbst mit
          SizedBox(height: (c.isPro && c.inSenderGuard(summary.ref)) || _folderHint != null || quarantined ? 0 : 14),
          if (c.isPro && c.isBlocked(summary.from.email))
            _Banner(
              icon: Icons.block_rounded,
              error: true,
              text: tr('Absender blockiert – neue Mails von {sender} landen im Spam-Ordner.', {'sender': summary.from.label}),
              actions: [
                PillButton(label: tr('Blockierung aufheben'), small: true, onPressed: () => SenderMenu.block(context, summary.from, false)),
              ],
            ),
          if (snap.hasError)
            _ErrorBox(message: '${snap.error}', onRetry: () => setState(_load))
          else if (content == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else ...[
            if (content.pgp.encrypted != null) _PgpBanner(content: content, failed: _pgpFailed),
            if (content.pgp.keys.isNotEmpty && c.has(Extension.pgp) && c.pgpPeerFor(summary.from.email) == null)
              _TakeKey(email: summary.from.email, armored: content.pgp.keys.first, who: summary.from.label),
            if (summary.readAt != null) _ReadBadge(at: summary.readAt!),
            if (summary.readReceiptPending) _ReadReceiptRequest(summary: summary),
            if (summary.category == MailCategory.newsletter && summary.unsubscribe != null) _NewsletterBanner(summary: summary),
            // Online-Besprechung (Teams, Zoom, Meet …) – nie bei roten oder gesperrten Mails
            if (!quarantined && trust?.verdict != TrustVerdict.danger)
              for (final m in _meetingsOf(content)) _MeetingBanner(link: m),
            if (content.hasRemoteImages && !_allowRemote && !quarantined)
              RemoteBanner(
                onAllow: () => setState(() {
                  _allowRemote = true;
                  _load();
                }),
                onAlways: content.summary.from.email.isEmpty || trust?.verdict == TrustVerdict.danger
                    ? null
                    : () => setState(() {
                          c.setImageSender(content.summary.from.email, true);
                          _allowRemote = true;
                          _load();
                        }),
              ),
            // Termin (.ics-Anhang oder Terminbestätigung im Text) → „Im Kalender eintragen“ – nie bei roten oder gesperrten Mails
            if (!quarantined && trust?.verdict != TrustVerdict.danger)
              _MailEventCard(key: ValueKey('ev:${summary.ref.uid}'), content: content),
            // Paketverfolgung – nie bei gelben/roten oder gesperrten Mails (Phishing mit „Ihr Paket …“)
            if (!quarantined && trust?.verdict != TrustVerdict.danger && trust?.verdict != TrustVerdict.warn)
              for (final p in _parcelsOf(content, summary)) ParcelCard(parcel: p),
            MailBody(key: _bodyKey, content: content, onLink: quarantined ? _blockedLink : (c.isPro ? (url) => _checkLink(url, trust?.verdict) : null), allowRemote: _allowRemote && !quarantined),
            if (content.attachments.any((a) => !a.isInline)) _Attachments(messageRef: summary.ref, attachments: content.attachments),
            _RuleLink(summary: summary),
          ],
        ]);
        // Schattenlinie oben beim Scrollen kommt vom Scroll-Verhalten der App (liegt auch über der Mail)
        if (!narrow || content == null) return list;
        // Handy: Antworten unten in Daumennähe (wie im Webmailer)
        return Stack(children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _pokeBar, child: list),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: SafeArea(
              top: false,
              child: IgnorePointer(
                ignoring: !_barShown,
                child: AnimatedSlide(
                  offset: _barShown ? Offset.zero : const Offset(0, 1.6),
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: _barShown ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: _ReplyBar(onReply: (mode) => _reply(mode)),
                  ),
                ),
              ),
            ),
          ),
        ]);
      },
    );

    return Material(
      color: widget.standalone ? Colors.transparent : k.pane,
      child: SafeArea(
        bottom: false,
        left: false,
        right: false,
        top: widget.standalone,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          bar,
          Expanded(
            child: AnimatedBuilder(
              animation: _trash,
              child: body,
              builder: (context, child) {
                final t = Curves.easeInCubic.transform(_trash.value);
                if (t == 0) return child!;
                // kleiner werden, leicht kippen und nach unten wegfallen, dabei ausblenden –
                // dahinter dieselbe Ansicht wie „Keine Nachricht ausgewählt“ (statt leerer Fläche)
                return Stack(fit: StackFit.expand, children: [
                  EmptyReader(hints: MediaQuery.sizeOf(context).width >= 700),
                  Opacity(
                    opacity: (1 - t).clamp(0, 1),
                    child: Transform(
                      alignment: Alignment.topCenter,
                      transform: Matrix4.identity()
                        ..translateByDouble(0, 220 * t, 0, 1)
                        ..rotateZ(-.06 * t)
                        ..scaleByDouble(1 - .35 * t, 1 - .35 * t, 1, 1),
                      child: child,
                    ),
                  ),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }

  /// Löschen mit Animation: erst wegfallen lassen, dann löschen (die nächste Mail erscheint danach)
  Future<void> _animatedDelete(AppController c, MessageSummary m) async {
    if (_trashing) return;
    if (!await MailActions.confirmDelete(context, [m]) || !mounted) return;
    final ref = m.ref;
    _trashing = true;
    HapticFeedback.lightImpact();
    // Wegfallen nur bei „Verspielt“ – bei „Ruhig“ wird sofort gelöscht
    if (!AngaroColors.of(context).calm) {
      try {
        await _trash.forward(from: 0);
      } catch (_) {}
    }
    await c.delete(ref);
    if (mounted) {
      _trash.value = 0;
      _trashing = false;
    }
  }
}

/// Runde Gruppe von Symbol-Schaltflächen (wie `.bar .grp` im Webmailer)
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: k.chip, borderRadius: BorderRadius.circular(k.calm ? 8 : 999), border: Border.all(color: k.border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 2), children[i]],
      ]),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon(this.icon, this.tooltip, this.onTap, {this.on = false, this.big = false, this.iconSize = 19});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool on;
  final bool big;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final size = big ? 40.0 : 36.0;
    final child = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: on ? k.pane : Colors.transparent, shape: BoxShape.circle),
      child: Icon(icon, size: iconSize, color: on ? k.accent : k.sub),
    );
    // Ohne onTap (im Menü-Knopf): nur das Aussehen, Klick übernimmt das Menü
    if (onTap == null) return Tooltip(message: tooltip, child: child);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, hoverColor: k.pane, child: child),
      ),
    );
  }
}

class _BackPill extends StatelessWidget {
  const _BackPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Material(
      color: k.chip,
      shape: CircleBorder(side: BorderSide(color: k.border)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        // platzsparend: nur „<“ (Name für Screenreader)
        child: Tooltip(
          message: tr('Zurück'),
          child: SizedBox(width: 38, height: 38, child: Icon(Icons.chevron_left_rounded, size: 22, color: k.text)),
        ),
      ),
    );
  }
}

/// Schwebende Leiste: Antworten (Primärfarbe) · Allen antworten · Weiterleiten
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.onReply});

  final void Function(ComposeMode mode) onReply;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    Widget b(IconData icon, String label, ComposeMode mode, {bool main = false}) => Expanded(
          child: Material(
            color: main ? k.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(k.calm ? 7 : 17),
            child: InkWell(
              borderRadius: BorderRadius.circular(k.calm ? 7 : 17),
              onTap: () => onReply(mode),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 18, color: main ? k.onAccent : k.text),
                  const SizedBox(height: 2),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600, color: main ? k.onAccent : k.text)),
                ]),
              ),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: k.pane.withValues(alpha: .96),
        borderRadius: BorderRadius.circular(k.calm ? 10 : 22),
        border: Border.all(color: k.border),
        boxShadow: k.calm ? null : [BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 30, offset: const Offset(0, 10))],
      ),
      child: Row(children: [
        b(Icons.reply_rounded, tr('Antworten'), ComposeMode.reply, main: true),
        const SizedBox(width: 4),
        b(Icons.reply_all_rounded, tr('Allen antworten'), ComposeMode.replyAll),
        const SizedBox(width: 4),
        b(Icons.forward_rounded, tr('Weiterleiten'), ComposeMode.forward),
      ]),
    );
  }
}

/// Kopf wie `.wm-head`: Bild | Name (+ Zu Kontakten), Adresse | Datum rechts; darunter An/Cc.
class MailHeader extends StatelessWidget {
  const MailHeader({required this.summary, required this.narrow, this.accountEmail, this.trust, this.onTrust, this.subject});

  /// Betreff oben in der Karte (wie Webmailer .wm-head .hd-subj)
  final String? subject;

  final MessageSummary summary;
  final bool narrow;
  final String? accountEmail;
  final TrustInfo? trust;
  final VoidCallback? onTrust;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final d = summary.date;
    final day = dayWithYear(d);
    final time = clockTime(d);
    final hasName = summary.from.name != null && summary.from.name!.trim().isNotEmpty;
    Widget rcpt(String label, List<Address> list) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 44,
              child: Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(label.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6, color: k.sub)),
              ),
            ),
            Expanded(
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                if (list.isEmpty) Text(accountEmail ?? '—', style: TextStyle(fontSize: 13, color: k.sub)),
                for (final a in list)
                  Tooltip(
                    message: a.email,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(k.calm ? 6 : 999), border: Border.all(color: k.border)),
                      child: Text(a.label, style: TextStyle(fontSize: 13, color: k.text)),
                    ),
                  ),
              ]),
            ),
          ]),
        );
    final hp = narrow ? 16.0 : 22.0;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: k.pane,
        borderRadius: BorderRadius.circular(k.calm ? 10 : 20),
        border: Border.all(color: Color.alphaBlend(k.accent.withValues(alpha: .16), k.border)),
        boxShadow: k.calm ? null : [BoxShadow(color: const Color(0xFF5A1478).withValues(alpha: .18), blurRadius: 40, offset: const Offset(0, 14), spreadRadius: -26)],
      ),
      // Rand über dem Inhalt – sonst übermalt die getönte Fläche ihn in den Rundungen
      foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(k.calm ? 10 : 20), border: Border.all(color: Color.alphaBlend(k.accent.withValues(alpha: .16), k.border))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (subject != null)
          Padding(
            padding: EdgeInsets.fromLTRB(hp, narrow ? 14 : 18, hp, narrow ? 10 : 14),
            child: SelectableText(subject!, style: serif(narrow ? 20 : 24, color: k.text).copyWith(height: 1.22)),
          ),
        Container(
          padding: EdgeInsets.symmetric(horizontal: hp, vertical: narrow ? 12 : 14),
          decoration: BoxDecoration(
            gradient: k.calm ? null : LinearGradient(colors: [Color.alphaBlend(k.accent.withValues(alpha: .06), k.pane), k.pane], stops: const [0, .6]),
            border: subject == null ? null : Border(top: BorderSide(color: Color.alphaBlend(k.accent.withValues(alpha: .12), k.border))),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          // Safety Check gelb/rot: kein Firmenlogo – gefälschte Mails tragen oft das echte Logo
          SenderAvatar(summary.from, radius: narrow ? 20 : 24, noLogo: AppScope.read(context).listVerdict(summary) != null),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(summary.from.label, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: k.text)),
                _ContactButton(address: summary.from),
                if (trust != null) _TrustPill(verdict: trust!.verdict, onTap: onTrust),
                SenderMenu(address: summary.from),
                _MutedChip(email: summary.from.email),
              ]),
              if (hasName) ...[
                const SizedBox(height: 2),
                SelectableText(summary.from.email, maxLines: 1, style: TextStyle(fontSize: 12.5, color: k.sub, fontFamily: 'monospace', fontFamilyFallback: const ['Menlo', 'Consolas', 'Courier'])),
              ],
              if (narrow) ...[
                const SizedBox(height: 2),
                Text('$day · $time', style: TextStyle(fontSize: 13, color: k.sub, fontWeight: FontWeight.w500)),
              ],
            ]),
          ),
          if (!narrow) ...[
            const SizedBox(width: 14),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(day, style: TextStyle(fontSize: 13, color: k.sub)),
                const SizedBox(height: 1),
                Text(time, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: k.text)),
              ]),
            ),
          ],
        ]),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(hp, 4, hp, narrow ? 12 : 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            rcpt(tr('An'), summary.to),
            if (summary.cc.isNotEmpty) rcpt(tr('Cc'), summary.cc),
          ]),
        ),
      ]),
    );
  }
}

/// KI-Assistent wie im Webmailer: ✦ Zusammenfassen · Antwort vorschlagen · Hinweis
class _AiBox extends StatefulWidget {
  const _AiBox({required this.content, required this.onUse});

  final MessageContent content;
  final void Function(String text) onUse;

  @override
  State<_AiBox> createState() => _AiBoxState();
}

class _AiBoxState extends State<_AiBox> {
  // zugeklappt wie der Safety Check; bleibt für diese Sitzung so, wie man es zuletzt gewählt hat
  static bool _expanded = false;
  final _instr = TextEditingController();
  String? _busy;
  String _summary = '';
  ({String? subject, String translation})? _translation;
  List<({String kind, String text})>? _points;
  ({String summary, int count})? _thread;
  String _draft = '';
  String _error = '';
  bool _open = false;
  bool _attPick = false;
  ({String name, String text})? _attSum;
  // null = noch nicht gefragt; (found: false) = nichts erkannt
  ({bool found, AiInvoice? inv})? _inv;
  ({bool found, AiEvent? ev})? _ev;

  static final _reSig = RegExp(r'\.(asc|sig|p7s)$', caseSensitive: false);
  static final _reImg = RegExp(r'^image/(jpeg|png|gif|webp)$');
  static final _reTxt = RegExp(r'\.(txt|csv|md)$', caseSensitive: false);

  /// Anhänge, die PEYK lesen kann: PDF, Bild (JPEG/PNG/GIF/WebP) oder Text, höchstens 8 MB
  List<MailAttachment> get _readable => [
        for (final a in widget.content.attachments)
          if ((a.size ?? 0) <= 8 * 1024 * 1024 &&
              !_reSig.hasMatch(a.fileName) &&
              (a.mimeType.toLowerCase().contains('pdf') ||
                  a.fileName.toLowerCase().endsWith('.pdf') ||
                  _reImg.hasMatch(a.mimeType.toLowerCase()) ||
                  a.mimeType.toLowerCase().startsWith('text/') ||
                  _reTxt.hasMatch(a.fileName)))
            a,
      ];

  Future<void> _runExtra(String kind, {MailAttachment? att}) async {
    final c = AppScope.read(context);
    if (!await _allowed() || !mounted) return;
    setState(() {
      _busy = kind;
      _error = '';
      _attPick = false;
    });
    try {
      if (kind == 'att' && att != null) {
        final bytes = att.bytes ?? await c.service.attachment(widget.content.summary.ref, att.fetchId);
        if (bytes == null) throw CloudException(400, 'bad_attachment', tr('Der Anhang ist nicht lesbar'));
        final mime = att.fileName.toLowerCase().endsWith('.pdf') ? 'application/pdf' : att.mimeType;
        final t = await c.cloud.summarizeAttachment(name: att.fileName, mime: mime, bytes: bytes, lang: Tr.lang);
        if (mounted) setState(() => _attSum = (name: att.fileName, text: t));
      } else if (kind == 'inv') {
        final r = await c.cloud.readInvoice(widget.content, lang: Tr.lang, today: localToday());
        if (mounted) setState(() => _inv = (found: r != null, inv: r));
      } else if (kind == 'ev') {
        final r = await c.cloud.readEvent(widget.content, lang: Tr.lang, today: localToday());
        if (mounted) setState(() => _ev = (found: r != null, ev: r));
      }
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = tr(e.message));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Entwurf im Kalender öffnen – eingetragen wird erst nach „Speichern“ (wie „Termin erkannt“)
  void _openDraft(CalEvent ev) {
    final c = AppScope.read(context);
    c.pendingEventDraft = ev;
    if (MediaQuery.sizeOf(context).width >= 1100) {
      c.setPage('calendar');
    } else {
      CalendarScreen.open(context);
    }
  }

  String _money(AiInvoice i) {
    if (i.amount == null) return '';
    final v = i.amount!.toStringAsFixed(2);
    return '${Tr.lang == 'en' ? v : v.replaceAll('.', ',')} ${i.currency}';
  }

  String _day(String iso) {
    final d = DateTime.tryParse('${iso}T12:00:00');
    return d == null ? iso : numericDate(d);
  }

  void _copy(String v) {
    Clipboard.setData(ClipboardData(text: v));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Kopiert'))));
  }

  @override
  void dispose() {
    _instr.dispose();
    super.dispose();
  }

  Future<bool> _allowed() async {
    if (!await requirePro(context, Extension.ai) || !mounted) return false;
    return AiConsent.ensure(context);
  }

  Future<void> _run(String kind) async {
    final c = AppScope.read(context);
    if (!await _allowed() || !mounted) return;
    setState(() {
      _busy = kind;
      _error = '';
    });
    try {
      if (kind == 'sum') {
        final s = await c.cloud.summarize(widget.content, lang: Tr.lang);
        if (mounted) setState(() => _summary = s);
      } else if (kind == 'thread') {
        final t = await _summarizeThread(c);
        if (mounted) setState(() => _thread = t);
      } else if (kind == 'key') {
        final p = await c.cloud.keyPoints(widget.content, lang: Tr.lang);
        if (mounted) setState(() => _points = p);
      } else if (kind == 'tr') {
        final t = await c.cloud.translate(widget.content, lang: Tr.lang);
        if (mounted) setState(() => _translation = t);
      } else {
        final s = await c.cloud.suggestReply(widget.content,
            instruction: _instr.text.trim().isEmpty ? null : _instr.text.trim(), senderName: c.account(widget.content.summary.accountId)?.displayName);
        if (mounted) setState(() => _draft = s);
      }
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Gehört die Mail zu einer Unterhaltung? (Antwort/Weiterleitung oder Verweise)
  /// Nur anzeigen, wenn es wirklich weitere Mails im Verlauf gibt (gleicher Betreff auf dem Gerät)
  String? _threadKey;
  bool _threadHas = false;
  bool get _inThread {
    final s = widget.content.summary;
    final key = '${s.accountId}|${s.folderPath}|${s.uid}';
    if (key == _threadKey) return _threadHas;
    _threadKey = key;
    final looks = s.references.isNotEmpty || s.inReplyTo != null || MailStore.threadSubject(s.subject) != s.subject.trim().toLowerCase();
    try {
      _threadHas = looks && AppScope.of(context).store.thread(s).length >= 2;
    } catch (_) {
      _threadHas = false;
    }
    return _threadHas;
  }

  /// Mails mit gleichem Betreff in diesem Konto laden (höchstens 12), Zitate abschneiden, an PEYK
  Future<({String summary, int count})> _summarizeThread(AppController c) async {
    final cur = widget.content.summary;
    final list = c.store.thread(cur);
    String textOf(MessageContent m) {
      final t = (m.plainText?.trim().isNotEmpty ?? false) ? m.plainText! : MimeUtils.htmlToText(m.html ?? '');
      // Zitierte ältere Teile weg – die stehen ohnehin als eigene Mail im Verlauf
      return t.split(RegExp(r'\n(?:>|Am .{5,80} schrieb|On .{5,80} wrote|-{2,} ?(?:Original|Ursprüngliche)|From: .+\nSent: )')).first.trim();
    }
    final msgs = <({String from, String date, String text})>[];
    for (final m in list) {
      MessageContent? content;
      if (m.folderPath == cur.folderPath && m.uid == cur.uid) {
        content = widget.content;
      } else {
        try {
          content = await c.service.content(m.ref);
        } catch (_) {
          content = null; // nicht erreichbar → auslassen
        }
      }
      if (content == null) continue;
      final text = textOf(content);
      if (text.isEmpty) continue;
      msgs.add((from: m.from.toString(), date: '${numericDate(m.date)} ${clockTime(m.date)}', text: text));
    }
    if (msgs.length < 2) throw CloudException(400, 'too_few', tr('Zu dieser Mail gibt es keine weiteren Mails im Verlauf.'));
    return c.cloud.threadSummary(msgs, lang: Tr.lang);
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final gold = k.accent;
    return Container(

      clipBehavior: k.calm ? Clip.none : Clip.antiAlias,
      // Ruhig: weiß mit grauem Rand wie die anderen Karten (kein Farbstrich mehr)
      decoration: k.calm
          ? BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(10), border: Border.all(color: k.border))
          : BoxDecoration(
        color: k.pane,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Color.alphaBlend(gold.withValues(alpha: .26), k.border)),
      ),
      foregroundDecoration: k.calm ? null : BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: Color.alphaBlend(gold.withValues(alpha: .26), k.border))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Kopf wie beim Safety Check: Stern-Kachel, Titel, Hinweis, Trennlinie – Antippen klappt auf/zu
        InkWell(onTap: () => setState(() => _expanded = !_expanded), child: Container(
          // Schlanke Zeile (Wichtigkeit 28.12.): PEYK ist ein Werkzeug, keine Warnung – kleiner als Betreff und Safety Check
          padding: k.calm ? const EdgeInsets.fromLTRB(18, 12, 18, 12) : const EdgeInsets.fromLTRB(16, 10, 18, 10),
          decoration: BoxDecoration(
            gradient: k.calm ? null : LinearGradient(colors: [Color.alphaBlend(gold.withValues(alpha: .16), k.pane), Color.alphaBlend(gold.withValues(alpha: .06), k.pane), k.pane], stops: const [0, .6, 1]),
            border: Border(bottom: BorderSide(color: _expanded ? Color.alphaBlend(gold.withValues(alpha: .18), k.border) : Colors.transparent)),
          ),
          child: Row(children: [
              if (k.calm)
                CustomPaint(size: const Size(18, 18), painter: _StarPainter(gold))
              else
                Container(
                  width: 30, height: 30,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(gold, Colors.white, .2)!, Color.lerp(gold, const Color(0xFF4A1A9E), .25)!]),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Center(child: CustomPaint(size: const Size(14, 14), painter: _StarPainter(Colors.white))),
                ),
              const SizedBox(width: 12),
              Text('PEYK', style: TextStyle(color: k.calm ? k.text : Color.lerp(gold, k.text, .3), fontSize: 13, fontFamily: 'Oxanium', fontWeight: FontWeight.w600, letterSpacing: 1.6)),
              const SizedBox(width: 12),
              Expanded(child: Text(tr('Zusammenfassen, antworten …'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: k.sub))),
              PlusMinus(open: _expanded, color: k.sub, size: 16),
            ]),
        )),
        Fold(open: _expanded, child: Padding(
          padding: k.calm ? const EdgeInsets.fromLTRB(18, 16, 18, 18) : const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(tr('Nur diese eine Mail wird an den KI-Dienst übermittelt.'), style: TextStyle(fontSize: 13, color: k.sub)),
            ),
            // Handy: alle Schaltflächen gleich breit untereinander, linksbündig (PillGroup, wie Webmailer .wm-ai .acts)
            PillGroup(children: [
              PillButton(label: tr('Zusammenfassen'), small: true, icon: Icons.notes_rounded, kind: PillKind.primary, busy: _busy == 'sum', onPressed: _busy != null ? null : () => _run('sum')),
              PillButton(
                label: tr('Das Wichtigste'),
                icon: Icons.star_outline_rounded,
                small: true,
                busy: _busy == 'key',
                onPressed: _busy != null ? null : () => _points != null ? setState(() => _points = null) : _run('key'),
              ),
              if (_inThread)
                PillButton(
                  label: tr('Verlauf zusammenfassen'),
                  icon: Icons.layers_outlined,
                  small: true,
                  busy: _busy == 'thread',
                  onPressed: _busy != null ? null : () => _thread != null ? setState(() => _thread = null) : _run('thread'),
                ),
              PillButton(label: tr('Antwort vorschlagen'), small: true, icon: Icons.reply_rounded, onPressed: _busy != null ? null : () => setState(() => _open = !_open)),
              PillButton(
                label: tr('Übersetzen'),
                icon: Icons.translate_rounded,
                small: true,
                busy: _busy == 'tr',
                onPressed: _busy != null ? null : () => _translation != null ? setState(() => _translation = null) : _run('tr'),
              ),
              if (_readable.isNotEmpty)
                PillButton(
                  label: tr('Anhang zusammenfassen'),
                  icon: Icons.attach_file_rounded,
                  small: true,
                  busy: _busy == 'att',
                  onPressed: _busy != null
                      ? null
                      : () => _attSum != null
                          ? setState(() => _attSum = null)
                          : _readable.length == 1
                              ? _runExtra('att', att: _readable.first)
                              : setState(() => _attPick = !_attPick),
                ),
              PillButton(
                label: tr('Rechnung erkennen'),
                icon: Icons.receipt_long_outlined,
                small: true,
                busy: _busy == 'inv',
                onPressed: _busy != null ? null : () => _inv != null ? setState(() => _inv = null) : _runExtra('inv'),
              ),
              PillButton(
                label: tr('Termin übernehmen'),
                icon: Icons.event_outlined,
                small: true,
                busy: _busy == 'ev',
                onPressed: _busy != null ? null : () => _ev != null ? setState(() => _ev = null) : _runExtra('ev'),
              ),
            ]),
            if (_attPick) ...[
              const SizedBox(height: 8),
              Text(tr('Welchen Anhang?'), style: TextStyle(fontSize: 12, color: k.sub)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final a in _readable) PillButton(label: a.fileName, small: true, icon: Icons.attach_file, onPressed: () => _runExtra('att', att: a)),
              ]),
            ],
            if (_summary.isNotEmpty) ...[
              const SizedBox(height: 8),
              SelectableText(_summary, style: TextStyle(height: 1.5, color: k.text)),
            ],
            if (_thread != null) ...[
              const SizedBox(height: 8),
              Text(tr('Verlauf aus {n} Mails', {'n': _thread!.count}).toUpperCase(),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .6, color: k.sub)),
              const SizedBox(height: 4),
              SelectableText(_thread!.summary, style: TextStyle(height: 1.5, color: k.text)),
            ],
            if (_points != null) ...[
              const SizedBox(height: 8),
              for (final p in _points!)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _KeyTag(kind: p.kind),
                    const SizedBox(width: 10),
                    Expanded(child: SelectableText(p.text, style: TextStyle(height: 1.45, color: k.text))),
                  ]),
                ),
            ],
            if (_translation != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(10), border: Border.all(color: k.border)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_translation!.subject == null ? tr('Übersetzung') : '${tr('Übersetzung')}: ${_translation!.subject}', style: TextStyle(fontWeight: FontWeight.w600, color: k.text)),
                  const SizedBox(height: 6),
                  SelectableText(_translation!.translation, style: TextStyle(height: 1.5, color: k.text)),
                ]),
              ),
            ],
            if (_attSum != null) ...[
              const SizedBox(height: 8),
              Text('📎 ${_attSum!.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: k.sub)),
              const SizedBox(height: 4),
              SelectableText(_attSum!.text, style: TextStyle(height: 1.5, color: k.text)),
              const SizedBox(height: 4),
              Text(tr('Nur dieser eine Anhang wird an den KI-Dienst übermittelt.'), style: TextStyle(fontSize: 12, color: k.sub)),
            ],
            if (_inv != null) ...[
              const SizedBox(height: 8),
              if (!_inv!.found)
                Text(tr('In dieser Mail ist keine Rechnung zu erkennen.'), style: TextStyle(fontSize: 13, color: k.sub))
              else
                _AiCard(children: [
                  Text(_inv!.inv!.payee.isEmpty ? tr('Rechnung') : '${tr('Rechnung')} · ${_inv!.inv!.payee}', style: TextStyle(fontWeight: FontWeight.w700, color: k.text)),
                  const SizedBox(height: 6),
                  if (_inv!.inv!.amount != null) _AiRow(label: tr('Betrag'), value: _money(_inv!.inv!)),
                  if (_inv!.inv!.due != null) _AiRow(label: tr('Fällig am'), value: _day(_inv!.inv!.due!)),
                  if (_inv!.inv!.iban != null) _AiRow(label: 'IBAN', value: _inv!.inv!.iban!.replaceAllMapped(RegExp(r'.{4}'), (m) => '${m[0]} ').trim(), onCopy: () => _copy(_inv!.inv!.iban!)),
                  if (_inv!.inv!.reference != null) _AiRow(label: tr('Verwendungszweck'), value: _inv!.inv!.reference!, onCopy: () => _copy(_inv!.inv!.reference!)),
                  if (_inv!.inv!.invoiceNo != null) _AiRow(label: tr('Rechnungsnummer'), value: _inv!.inv!.invoiceNo!),
                  if (_inv!.inv!.paid) Text('✓ ${tr('Bereits bezahlt bzw. wird abgebucht')}', style: TextStyle(fontSize: 12.5, color: k.sub))
                  else ...[
                    if (_inv!.inv!.note.isNotEmpty) Text(_inv!.inv!.note, style: TextStyle(fontSize: 12.5, color: k.sub)),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: PillButton(
                        label: tr('Erinnerung im Kalender'),
                        small: true,
                        kind: PillKind.gold,
                        onPressed: () {
                          final i = _inv!.inv!;
                          final who = [i.payee, _money(i)].where((v) => v.isNotEmpty).join(' · ');
                          _openDraft(reminderFromInvoice(
                            title: tr('Rechnung bezahlen: {v}', {'v': who.isEmpty ? widget.content.summary.subject : who}),
                            due: i.due,
                            lines: [
                              if (i.iban != null) 'IBAN: ${i.iban}',
                              if (i.reference != null) '${tr('Verwendungszweck')}: ${i.reference}',
                              if (i.invoiceNo != null) '${tr('Rechnungsnummer')}: ${i.invoiceNo}',
                              tr('Aus der Mail „{v}“', {'v': widget.content.summary.subject}),
                            ],
                          ));
                        },
                      ),
                    ),
                  ],
                ]),
            ],
            if (_ev != null) ...[
              const SizedBox(height: 8),
              if (!_ev!.found)
                Text(tr('In dieser Mail ist kein Termin zu erkennen.'), style: TextStyle(fontSize: 13, color: k.sub))
              else
                Builder(builder: (context) {
                  final a = _ev!.ev!;
                  final draft = eventFromAi(title: a.title, date: a.date, start: a.start, end: a.end, endDate: a.endDate, location: a.location, description: tr('Aus der Mail „{v}“', {'v': widget.content.summary.subject}));
                  return _AiCard(children: [
                    Text('${tr('Termin')} · ${a.title}', style: TextStyle(fontWeight: FontWeight.w700, color: k.text)),
                    const SizedBox(height: 4),
                    if (draft != null) Text([whenText(draft), if ((a.location ?? '').isNotEmpty) a.location!].join(' · '), style: TextStyle(fontSize: 13.5, color: k.text)),
                    const SizedBox(height: 4),
                    Text(tr('Bitte im Kalender kurz prüfen – PEYK kann sich irren.'), style: TextStyle(fontSize: 12, color: k.sub)),
                    if (draft != null) ...[
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerLeft, child: PillButton(label: tr('Im Kalender eintragen'), small: true, kind: PillKind.gold, onPressed: () => _openDraft(draft))),
                    ],
                  ]);
                }),
            ],
            if (_open) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _instr,
                    onSubmitted: (_) => _run('reply'),
                    decoration: InputDecoration(isDense: true, hintText: tr('Worauf soll die Antwort hinauslaufen? (optional)')),
                  ),
                ),
                const SizedBox(width: 8),
                PillButton(
                  label: tr('Antwort vorschlagen'),
                  small: true,
                  kind: PillKind.primary,
                  busy: _busy == 'reply',
                  onPressed: _busy != null ? null : () => _run('reply'),
                ),
              ]),
            ],
            if (_draft.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(10), border: Border.all(color: k.border)),
                child: SelectableText(_draft, style: TextStyle(height: 1.45, color: k.text)),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: PillButton(label: tr('Als Antwort verwenden'), small: true, kind: PillKind.gold, onPressed: () => widget.onUse(_draft)),
              ),
            ],
            if (_busy != null) ...[
              const SizedBox(height: 6),
              Text(tr('PEYK denkt nach …'), style: TextStyle(fontSize: 12, color: k.sub)),
            ],
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 8),
              _Banner(text: _error, error: true),
            ],
                ]),
        )),
      ]),
    );
  }
}

/// Hinweisleiste wie `.alert.info.wm-banner` (goldhell) bzw. `.alert.err`
class _Banner extends StatelessWidget {
  const _Banner({required this.text, this.icon, this.actions = const [], this.error = false, this.color});

  final String text;
  final IconData? icon;
  final List<Widget> actions;
  final bool error;

  /// Kachelfarbe der Hinweis-Karte (ohne Angabe: Akzent, bei Fehler Rot)
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // mit Symbol = Hinweis-Karte wie Safety Check/PEYK (Kachel 46 px, Web NoteCard); ohne Symbol = schlichte Leiste (Fehler in PEYK)
    if (icon != null) {
      return _NoteCard(icon: icon!, color: color ?? (error ? const Color(0xFFD6334A) : AngaroColors.of(context).accent), text: text, actions: actions);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (bg, fg) = error
        ? (dark ? const Color(0xFF3A1A15) : const Color(0xFFFBEAE6), dark ? const Color(0xFFF2B8AC) : const Color(0xFF8A2F1F))
        : (dark ? const Color(0xFF2B2414) : const Color(0xFFF6E9D2), dark ? const Color(0xFFECD29C) : const Color(0xFF6B4A14));
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 6)],
            Flexible(child: Text(text, style: TextStyle(color: fg, fontSize: 14))),
          ]),
          // Schaltflächen umbrechen, wenn sie nicht nebeneinander passen (schmale Handys, lange Texte)
          if (actions.isNotEmpty) PillGroup(spacing: 8, runSpacing: 8, children: actions),
        ],
      ),
    );
  }
}

/// „Mails von … immer unter …“ – Link, darunter Personen · Updates · Newsletter
class _RuleLink extends StatefulWidget {
  const _RuleLink({required this.summary});

  final MessageSummary summary;

  @override
  State<_RuleLink> createState() => _RuleLinkState();
}

class _RuleLinkState extends State<_RuleLink> {
  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final m = widget.summary;
    // Wie im Webmailer: Frage und die drei Pillen immer sichtbar
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Mails von {email} immer unter …', {'email': m.from.email}), style: TextStyle(fontSize: 13, color: k.sub)),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final cat in MailCategory.values)
            _RulePill(label: cat.label, on: m.category == cat, onTap: () => c.setSenderCategory(m, cat)),
        ]),
      ]),
    );
  }
}

class _RulePill extends StatelessWidget {
  const _RulePill({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    // Feste Pillenform ohne Material-Schatten/Tintenreste (sonst blieb ein Strich unter einer Pille)
    final side = BorderSide(color: on ? k.text : k.border);
    final ShapeBorder shape = k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: side) : StadiumBorder(side: side);
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: ShapeDecoration(color: on ? k.text : k.chip, shape: shape),
        child: InkWell(
          customBorder: shape,
          onTap: on ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: on ? k.pane : k.sub)),
          ),
        ),
      ),
    );
  }
}

/// Hintergrundbilder ohne gültige Adresse (z. B. `about:blank`) entfernen – sonst bricht das Laden ab
String _safeBackgrounds(String html) => html
    .replaceAllMapped(RegExp(r'url\(([^)]*)\)', caseSensitive: false), (m) {
      // Anführungszeichen und Leerraum weg – auch halbe, z. B. url(about:blank#…') nach dem Blockieren
      final v = m.group(1)!.replaceAll(RegExp(r'''["'\s]|&quot;|&#39;'''), '').toLowerCase();
      return v.startsWith('http://') || v.startsWith('https://') || v.startsWith('data:image/') ? m.group(0)! : 'none';
    })
    .replaceAll(RegExp(r'''\sbackground\s*=\s*(["'])(?!https?:)[^"']*\1''', caseSensitive: false), '');

class MailBody extends StatelessWidget {
  const MailBody({super.key, required this.content, this.onLink, this.allowRemote = false});

  /// Externe Bilder erlaubt (sonst sperrt die Browser-Ansicht alle Fremdinhalte per CSP)
  final bool allowRemote;

  /// Safety Check: Link prüfen und ggf. nachfragen; sonst direkt öffnen
  final Future<bool> Function(String url)? onLink;

  /// Für schmale Bildschirme vorbereitetes HTML – einmal je Nachricht, nicht bei jedem Neuaufbau
  static final _fitted = Expando<String>();

  /// Gleicher Stil (gleiches Objekt) für gleiche Schriftgröße – nur Größe und Farbe, nichts vom Design
  static final _styles = <String, TextStyle>{};
  static TextStyle _bodyStyle(TextStyle? base) {
    final size = base?.fontSize ?? 14;
    final family = base?.fontFamily;
    return _styles.putIfAbsent('$size|$family', () => TextStyle(fontSize: size, fontFamily: family, color: Colors.black87));
  }

  final MessageContent content;

  /// Link „webcal://…“: nachfragen und Kalender abonnieren (läuft neben den Kalendern der Mail-Konten)
  static Future<bool> _subscribeWebcal(BuildContext context, String url) async {
    final c = AppScope.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void toast(String t) => messenger?.showSnackBar(SnackBar(content: Text(t), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3)));
    if (!c.cloud.isSignedIn) {
      toast(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'));
      return true;
    }
    final host = Uri.tryParse(url.replaceFirst(RegExp(r'^webcals?:', caseSensitive: false), 'https:'))?.host ?? url;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        content: Text(tr('Kalender „{name}“ abonnieren?', {'name': host})),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Abonnieren'))),
        ])],
      ),
    );
    if (ok != true) return true;
    try {
      final f = await CalendarRepo(c).subscribe(url);
      toast(tr('Abonniert: {name}', {'name': f.name}));
    } catch (_) {
      toast(tr('Unter dieser Adresse wurde kein Kalender gefunden.'));
    }
    return true;
  }

  Future<bool> _openLink(String url) async {
    final uri = Uri.tryParse(TrustInfo.cleanTrackingLink(url));
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final html = content.html;
    final theme = Theme.of(context);
    if (html != null && html.trim().isNotEmpty) {
      bool tap(String u) {
        if (RegExp(r'^webcals?:', caseSensitive: false).hasMatch(u)) {
          unawaited(_subscribeWebcal(context, u));
        } else {
          unawaited((onLink ?? _openLink)(u));
        }
        return true;
      }

      // iPhone, iPad, Mac, Android: echte Browser-Ansicht – Newsletter sehen aus wie gestaltet
      if (MailWebView.supported) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: MailWebView(html: html, allowRemote: allowRemote, onLink: tap),
            ),
          ),
        );
      }
      // HTML-Mails sind meist für hellen Hintergrund gestaltet.
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.all(12),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.black87),
          child: HtmlWidget(
            _fitted[content] ??= fitHtmlForScreen(_safeBackgrounds(html)),
            // Inhalt im Hintergrund aufbauen und bis dahin einen Ladespinner zeigen (auch je Bild)
            buildAsync: true,
            factoryBuilder: MailWidgetFactory.new,
            // Ladekreis nur beim ersten Laden – schon geladene Bilder kommen aus dem Speicher
            onLoadingBuilder: (context, element, progress) =>
                element.localName == 'img' && MailImage.isCached(element.attributes['src']) ? null : Padding(
              padding: EdgeInsets.symmetric(vertical: element.localName == 'img' ? 6 : 24),
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, value: progress))),
            ),
            onTapUrl: (u) => RegExp(r'^webcals?:', caseSensitive: false).hasMatch(u) ? _subscribeWebcal(context, u) : (onLink ?? _openLink)(u),
            // Schrift unabhängig vom Hell/Dunkel-Design: iOS schaltet beim Wechsel in den Hintergrund kurz
            // zwischen beiden um (Vorschaubilder für den App-Umschalter). Ein anderer Textstil baut die
            // ganze Mail neu auf – mit Ladekreisen, die Mail „flackerte“ nach dem Zurückkehren in die App.
            textStyle: _bodyStyle(theme.textTheme.bodyMedium),
            customWidgetBuilder: (element) {
              if (element.localName == 'img' && element.attributes['data-blocked'] == '1') {
                return const SizedBox.shrink();
              }
              return null;
            },
          ),
        ),
      );
    }
    // Text-Mails in derselben Karte wie HTML-Mails – sonst stehen manche Mails auf weißem Grund, andere direkt
    // auf dem Seitenhintergrund (gleiche Rundung, etwas mehr Rand für Fließtext)
    final k = AngaroColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: k.pane,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: QuotedPlainText(content.plainText ?? '', style: theme.textTheme.bodyMedium?.copyWith(height: 1.45)),
        ),
      ),
    );
  }
}

/// Text-Mail mit Zitaten („> …“): jede frühere Mail als eigene, eingerückte Karte – wie im Webmailer
class QuotedPlainText extends StatelessWidget {
  const QuotedPlainText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    if (!lines.any((l) => MessageComposer.quoteDepth(l) > 0)) return SelectableText(text, style: style);
    // aufeinanderfolgende Zeilen gleicher Tiefe zu Blöcken zusammenfassen
    final blocks = <(int, String)>[];
    for (final l in lines) {
      final d = MessageComposer.quoteDepth(l);
      final t = l.replaceFirst(RegExp(r'^(?:[ \t]*> ?)+'), '');
      if (blocks.isNotEmpty && blocks.last.$1 == d) {
        blocks[blocks.length - 1] = (d, '${blocks.last.$2}\n$t');
      } else {
        blocks.add((d, t));
      }
    }
    final a = AngaroColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (d, t) in blocks)
            if (t.trim().isNotEmpty)
              d == 0
                  ? Text(t.trim(), style: style)
                  : Container(
                      margin: EdgeInsets.only(left: (d - 1) * 14.0, top: 8, bottom: 8),
                      padding: d == 1 ? const EdgeInsets.fromLTRB(14, 10, 14, 10) : const EdgeInsets.only(left: 12, top: 2, bottom: 2),
                      decoration: BoxDecoration(
                        color: d == 1 ? accent.withValues(alpha: 0.05) : null,
                        borderRadius: d == 1 ? const BorderRadius.horizontal(right: Radius.circular(12)) : null,
                        border: Border(left: BorderSide(color: accent.withValues(alpha: 0.3), width: 3)),
                      ),
                      child: Text(t.trim(), style: style?.copyWith(color: a.sub)),
                    ),
        ],
      ),
    );
  }
}

/// Absender ins Adressbuch: „+ Zu Kontakten“ oder „✓ In Kontakten“ (öffnet den Kontakt).
/// „…“ neben dem Absender (wie im Webmailer): Stummschalten 1 Std. / 1 Woche / dauerhaft, Blockieren – Angaro Pro
class SenderMenu extends StatelessWidget {
  const SenderMenu({super.key, required this.address});

  final Address address;

  static Future<bool> _pro(BuildContext context) async {
    final c = AppScope.read(context);
    if (c.isPro) return true;
    await ProScreen.open(context);
    return c.isPro;
  }

  static void _toast(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3)));

  static String _wd(DateTime d) => weekdayShort(d.weekday - 1);

  static String untilLabel(int until) {
    final d = DateTime.fromMillisecondsSinceEpoch(until);
    return '${_wd(d)}, ${dayMonth(d)} ${clockTime(d)}';
  }

  static Future<void> block(BuildContext context, Address a, bool on) async {
    if (!await _pro(context) || !context.mounted) return;
    final c = AppScope.read(context);
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
          title: Text(textAlign: TextAlign.center, tr('Absender blockieren')),
          content: Text(tr('Alle Mails von {sender} kommen in den Spam-Ordner – auch künftige. Blockieren?', {'sender': a.label})),
          actions: [DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB4412B)),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Absender blockieren'))),
          ])],
        ),
      );
      if (ok != true || !context.mounted) return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final n = await c.blockSender(a.email, on);
    final text = !on
        ? tr('Blockierung von {sender} aufgehoben', {'sender': a.label})
        : n > 0
            ? '${tr('{sender} ist blockiert – Mails kommen in den Spam-Ordner', {'sender': a.label})} · ${tr('{n} Mails in den Spam-Ordner verschoben', {'n': n})}'
            : tr('{sender} ist blockiert – Mails kommen in den Spam-Ordner', {'sender': a.label});
    messenger?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 3)));
  }

  /// Automatisch aufräumen: Archivieren oder Löschen, nach 7 / 30 / 90 Tagen
  static Future<void> expire(BuildContext context, Address a) async {
    if (!await _pro(context) || !context.mounted) return;
    final c = AppScope.read(context);
    final cur = c.expireOf(a.email);
    var delete = cur?.delete ?? false;
    var days = cur?.days ?? 30;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final k = AngaroColors.of(ctx);
        const red = Color(0xFFC2453A);
        Widget act(bool del, IconData icon, String label) {
          final on = delete == del;
          final col = del ? red : k.accent;
          return Expanded(
            child: Material(
              color: on ? Color.alphaBlend(col.withValues(alpha: .08), k.pane) : k.pane,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? col : k.border, width: 1.5)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => set(() => delete = del),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(color: on ? col : k.chip, shape: BoxShape.circle),
                      child: Icon(icon, size: 19, color: on ? Colors.white : k.sub),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: k.text))),
                    if (on) Icon(Icons.check_circle_rounded, size: 18, color: col),
                  ]),
                ),
              ),
            ),
          );
        }

        return Dialog(
          backgroundColor: k.pane,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: k.accent.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
                    child: Icon(Icons.timer_outlined, color: k.accent, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('Mails von {sender} automatisch aufräumen', {'sender': a.label}),
                          style: serif(18, color: k.text, weight: FontWeight.w700).copyWith(height: 1.3)),
                      const SizedBox(height: 6),
                      Text(tr('Ältere Mails verlassen den Posteingang automatisch – ideal für Benachrichtigungen und Angebote.'),
                          style: TextStyle(fontSize: 14, height: 1.5, color: k.sub)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 18),
                Row(children: [
                  act(false, Icons.archive_outlined, tr('Archivieren')),
                  const SizedBox(width: 10),
                  act(true, Icons.delete_outline_rounded, tr('Löschen')),
                ]),
                const SizedBox(height: 14),
                Segmented<int>(
                  value: days,
                  items: [for (final n in const [7, 30, 90]) (n, tr('nach {n} Tagen', {'n': n}))],
                  onChanged: (v) => set(() => days = v),
                ),
                const SizedBox(height: 18),
                Row(children: [
                  if (cur != null)
                    TextButton(
                        style: TextButton.styleFrom(foregroundColor: red),
                        onPressed: () => Navigator.pop(ctx, 'off'),
                        child: Text(tr('Nicht mehr aufräumen'))),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
                  const SizedBox(width: 6),
                  FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('Speichern'))),
                ]),
              ]),
            ),
          ),
        );
      }),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (result == 'off') {
      await c.setExpire(a.email, null);
      messenger?.showSnackBar(SnackBar(content: Text(tr('Mails von {sender} werden nicht mehr aufgeräumt', {'sender': a.label})), behavior: SnackBarBehavior.floating));
      return;
    }
    await c.setExpire(a.email, (days: days, delete: delete));
    messenger?.showSnackBar(SnackBar(
        content: Text(delete
            ? tr('Mails von {sender} werden nach {n} Tagen gelöscht', {'sender': a.label, 'n': days})
            : tr('Mails von {sender} werden nach {n} Tagen archiviert', {'sender': a.label, 'n': days})),
        behavior: SnackBarBehavior.floating));
  }

  static Future<void> mute(BuildContext context, Address a, int? until) async {
    if (!await _pro(context) || !context.mounted) return;
    AppScope.read(context).muteSender(a.email, until);
    _toast(
        context,
        until == null
            ? tr('{sender} meldet sich wieder', {'sender': a.label})
            : until == 0
                ? tr('Keine Meldungen mehr von {sender}', {'sender': a.label})
                : tr('Keine Meldungen von {sender} bis {until}', {'sender': a.label, 'until': untilLabel(until)}));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final blocked = c.isBlocked(address.email);
    final muted = c.mutedUntil(address.email) != null;
    final pro = c.isPro;
    Widget item(IconData? icon, String label, {Color? color, bool badge = false}) => Row(children: [
          SizedBox(width: 26, child: icon == null ? null : Icon(icon, size: 18, color: color ?? k.text)),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: TextStyle(color: color ?? k.text))),
          if (badge && !pro) ...[
            const SizedBox(width: 10),
            const ProPill(small: true),
          ],
        ]);
    final now = DateTime.now().millisecondsSinceEpoch;
    return PopupMenuButton<String>(
      tooltip: tr('Optionen für Absender'),
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (v) => switch (v) {
        'unmute' => mute(context, address, null),
        'm1h' => mute(context, address, now + const Duration(hours: 1).inMilliseconds),
        'm1w' => mute(context, address, now + const Duration(days: 7).inMilliseconds),
        'mForever' => mute(context, address, 0),
        'unblock' => block(context, address, false),
        'expire' => expire(context, address),
        _ => block(context, address, true),
      },
      itemBuilder: (_) => [
        if (muted)
          PopupMenuItem(value: 'unmute', child: item(Icons.notifications_active_outlined, tr('Stummschaltung aufheben')))
        else ...[
          PopupMenuItem(enabled: false, height: 34, child: item(Icons.notifications_off_outlined, tr('Stummschalten'), color: k.sub, badge: true)),
          PopupMenuItem(value: 'm1h', child: item(null, tr('1 Stunde'))),
          PopupMenuItem(value: 'm1w', child: item(null, tr('1 Woche'))),
          PopupMenuItem(value: 'mForever', child: item(null, tr('Dauerhaft'))),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(value: 'expire', child: item(Icons.timer_outlined, tr('Automatisch aufräumen …'), badge: true)),
        const PopupMenuDivider(),
        if (blocked)
          PopupMenuItem(value: 'unblock', child: item(Icons.check_rounded, tr('Blockierung aufheben')))
        else
          PopupMenuItem(value: 'block', child: item(Icons.block_rounded, tr('Absender blockieren'), color: const Color(0xFFB4412B), badge: true)),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: k.chip, borderRadius: BorderRadius.circular(k.calm ? 6 : 999), border: Border.all(color: k.border)),
        child: Icon(Icons.more_horiz_rounded, size: 15, color: k.text),
      ),
    );
  }
}

class _MutedChip extends StatelessWidget {
  const _MutedChip({required this.email});

  final String email;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final until = c.isPro ? c.mutedUntil(email) : null;
    if (until == null) return const SizedBox.shrink();
    final k = AngaroColors.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.notifications_off_outlined, size: 13, color: k.sub),
      const SizedBox(width: 4),
      Text(until == 0 ? tr('Stumm') : tr('Stumm bis {until}', {'until': SenderMenu.untilLabel(until)}),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: k.sub)),
    ]);
  }
}

/// Schild neben dem Absender: Geprüft / Auffällig / Gefahr / Nicht geprüft (wie im Webmailer).
/// Gelb und Rot pulsieren sanft, damit man sie nicht übersieht.
class _TrustPill extends StatefulWidget {
  const _TrustPill({required this.verdict, this.onTap});

  final TrustVerdict verdict;
  final VoidCallback? onTap;

  @override
  State<_TrustPill> createState() => _TrustPillState();
}

class _TrustPillState extends State<_TrustPill> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  bool get _alert => widget.verdict == TrustVerdict.warn || widget.verdict == TrustVerdict.danger;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_TrustPill old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    // „Bewegung reduzieren“ in den Systemeinstellungen respektieren
    final reduce = WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (_alert && !reduce) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final verdict = widget.verdict;
    final (color, icon, label) = switch (verdict) {
      TrustVerdict.ok => (const Color(0xFF1D7A58), Icons.verified_user_outlined, tr('Geprüft')),
      TrustVerdict.warn => (const Color(0xFF9A6A00), Icons.error_outline_rounded, tr('Auffällig')),
      TrustVerdict.danger => (const Color(0xFFB4412B), Icons.gpp_maybe_outlined, tr('Gefahr')),
      TrustVerdict.unknown => (k.sub, Icons.shield_outlined, tr('Nicht geprüft')),
    };
    final pill = Material(
      color: verdict == TrustVerdict.unknown ? k.chip : color.withValues(alpha: .1),
      shape: k.calm
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: verdict == TrustVerdict.unknown ? k.border : color.withValues(alpha: .45)))
          : StadiumBorder(side: BorderSide(color: verdict == TrustVerdict.unknown ? k.border : color.withValues(alpha: .45))),
      child: InkWell(
        customBorder: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : const StadiumBorder(),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (!k.calm) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
          ]),
        ),
      ),
    );
    if (!_alert || k.calm) return pill;
    return AnimatedBuilder(
      animation: _pulse,
      child: pill,
      builder: (context, child) {
        // wie die ungelesene Mail: nur der Rand atmet (Deckkraft) – kein wachsender Schatten
        final t = Curves.easeInOutSine.transform(_pulse.value);
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: t), width: 1.8, strokeAlign: BorderSide.strokeAlignInside)),
          ),
          child: child,
        );
      },
    );
  }
}

/// Details: Prüfungen, Kontakt, Antwortadresse, Links – und warum die Mail ankommt
class TrustPanel extends StatelessWidget {
  const TrustPanel({super.key, required this.summary, required this.trust, required this.me, this.onIbanOk, this.expanded = true, this.onToggle, this.onQuarantine});

  /// Quarantäne (Pro): „In Quarantäne verschieben“ bei gelb/rot
  final VoidCallback? onQuarantine;

  /// „–“ rechts oben: Karte ausblenden
  final bool expanded;
  final VoidCallback? onToggle;

  /// „Neue Bankverbindung ist korrekt“
  final VoidCallback? onIbanOk;

  final MessageSummary summary;
  final TrustInfo trust;
  final String me;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    const good = Color(0xFF1D9E75);
    final t = trust;
    final known = c.data.contactForEmail(summary.from.email) != null;
    final aiRunning = c.safetyAi && c.aiCheckRunning('${summary.ref.accountId}|${summary.ref.folderPath}|${summary.ref.uid}');
    final checks = <(bool?, String, String)>[
      if (aiRunning) (null, tr('Peyk prüft die Mail …'), 'ai_pending'),
      if (t.ai case final a?)
        a.verdict == 'phishing'
            ? (false, tr('Peyk: wahrscheinlich Phishing – {reason}', {'reason': a.reason}), 'ai_phishing')
            : a.verdict == 'suspicious'
                ? (false, tr('Peyk: verdächtig – {reason}', {'reason': a.reason}), 'ai_suspicious')
                : t.verdict == TrustVerdict.ok
                    ? (true, tr('Peyk hat nichts Auffälliges gefunden.'), 'ai_ok')
                    : (null, tr('PEYK hat im Text keine weiteren Warnzeichen gefunden.'), 'ai_ok'),
      if (t.lookalike != null) (false, tr('Absenderadresse ahmt {domain} nach', {'domain': t.lookalike}), 'lookalike_domain'),
      if (t.impostor != null) (false, tr('Name wie dein Kontakt „{name}“ – aber eine andere Adresse', {'name': t.impostor}), 'impostor'),
      if (t.page != null)
        (false, t.page!.asks == 'card'
            ? (t.page!.brand != null
                ? tr('Achtung! Die Seite {host} fragt nach Kartendaten und gibt sich als {brand} aus.', {'host': t.page!.host, 'brand': t.page!.brand})
                : tr('Achtung! Die Seite {host} hinter dem Link fragt nach Kartendaten.', {'host': t.page!.host}))
            : (t.page!.brand != null
                ? tr('Achtung! Die Seite {host} fragt nach deinem Passwort und gibt sich als {brand} aus.', {'host': t.page!.host, 'brand': t.page!.brand})
                : tr('Achtung! Die Seite {host} hinter dem Link fragt nach einem Passwort.', {'host': t.page!.host})), 'page'),
      if (t.htmlForm != null) (false, tr('Der Anhang {file} ist eine Webseite mit Anmeldeformular oder Weiterleitung – nicht öffnen.', {'file': t.htmlForm}), 'html_form'),
      if (t.lockedZip != null) (false, tr('Verschlüsseltes Archiv ({file}), das Passwort steht in der Mail – so umgehen Schadprogramme Virenprüfungen.', {'file': t.lockedZip}), 'locked_zip'),
      if (t.doubleExt != null) (false, tr('Doppelte Endung: {file} ist in Wahrheit ein Programm.', {'file': t.doubleExt}), 'double_extension'),
      if (t.hidden != null)
        (false, t.hidden == 'bidi'
            ? tr('Versteckte Zeichen drehen die Schrift um – ein Dateiname oder Betreff zeigt etwas anderes, als er ist.')
            : t.hidden == 'zw'
                ? tr('Unsichtbare Zeichen mitten in Wörtern – ein Trick, um Spamfilter zu umgehen.')
                : t.hidden == 'il'
                    ? tr('Der Name tarnt Buchstaben (großes I statt kleinem l oder umgekehrt) – er soll wie „{name}“ aussehen, ist es aber nicht.', {'name': TrustInfo.ilFix(summary.from.name) ?? ''})
                    : tr('Der Name mischt lateinische mit kyrillischen oder griechischen Buchstaben – sieht echt aus, ist es aber nicht.'), t.hidden == 'il' ? 'hidden_il' : 'hidden'),
      if (t.subjectIl != null) (false, tr('Der Betreff tarnt Buchstaben (kleines l statt großem I) – eigentlich: „{text}“', {'text': t.subjectIl}), 'hidden_il_subject'),
      if (t.throwaway != null && !(t.throwaway == 'host' && t.dkim == 'pass'))
        (false, tr('Der Absender wirkt wie eine Wegwerf-Adresse ({host}) – so verschicken Betrüger Massenmails.', {'host': summary.from.email.contains('@') ? summary.from.email.split('@')[1] : ''}), 'throwaway'),
      if (t.subjectAccent != null) (false, tr('Der Betreff tarnt ein Warnwort mit einem Akzent-Buchstaben – eigentlich: „{text}“', {'text': t.subjectAccent}), 'hidden_accent_subject'),
      if (t.mailboxLure != null) (false, tr('Der Betreff droht mit Postfach oder Passwort („{word}“) – solche Hinweise kommen nur vom eigenen Mailanbieter, nie von fremden Absendern.', {'word': t.mailboxLure!.replaceFirst('~', '')}), 'mailbox_lure'),
      if ((t.rcptBody || t.rcptAddrBody) && !t.rcptBait) (false, tr('Der Text nennt gleich am Anfang die eigene Domain oder Adresse – typisch für Phishing über gehackte Firmenkonten.'), 'rcpt_body'),
      if (t.rcptBait) (false, tr('Der Betreff nennt die eigene Adresse oder Domain – ein Trick, damit die Mail persönlich und dringend wirkt.'), 'rcpt_bait'),
      if (t.prize != null) (false, tr('Der Betreff lockt mit einem Gewinn („{word}“) – Gewinnspiel-, Casino- und Krypto-Mails sind fast immer Betrug.', {'word': t.prize}), 'prize'),
      if (t.callback != null)
        (false, t.callback!.brand != null
            ? tr('Rückruf-Masche: Du sollst {phone} anrufen – wegen einer angeblichen Abbuchung von {brand}. Nicht anrufen.', {'phone': t.callback!.phone, 'brand': t.callback!.brand})
            : tr('Rückruf-Masche: Du sollst {phone} anrufen – wegen einer angeblichen Abbuchung. Nicht anrufen.', {'phone': t.callback!.phone}), 'callback_phone'),
      if (t.domainAge != null && t.domainAge!.days < 90)
        (false, tr('Die Domain {domain} wurde erst vor {days} Tagen registriert.', {'domain': t.domainAge!.domain, 'days': '${t.domainAge!.days}'}), 'domain_age'),
      if (t.brandClaim != null) (false, tr('Die Mail gibt sich als {brand} aus – kommt aber von {domain}.', {'brand': t.brandClaim, 'domain': summary.from.email.contains('@') ? summary.from.email.split('@')[1] : ''}), 'brand_claim'),
      if (t.brandClaim == null && t.subjectBrand != null) (false, tr('Die Mail gibt sich als {brand} aus – kommt aber von {domain}.', {'brand': t.subjectBrand!.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' '), 'domain': summary.from.email.contains('@') ? summary.from.email.split('@')[1] : ''}), 'brand_claim'),
      if (t.brandClaim != null && t.brandLink != null) (false, tr('Der Link führt zu {host} – nicht zu {brand}.', {'host': t.brandLink, 'brand': t.brandClaim}), 'brand_link'),
      if (t.spam) (false, tr('Dein Mailanbieter hat diese Mail als Spam eingestuft.'), 'spam_marked'),
      if (t.fakeReply) (false, tr('Der Betreff tut so, als wäre es eine Antwort („Re:“) – es gibt aber keine frühere Mail dazu.'), 'fake_reply'),
      if (t.freemailOrg != null)
        (false, tr('Gesendet von einer Gratis-Adresse ({free}), der Text nennt aber eine Firmenadresse ({org})', {'free': t.freemailOrg!.free, 'org': t.freemailOrg!.org}), 'freemail_org'),
      if (t.freemailOrg == null && t.freemail != null)
        (null, tr('Gratis-Adresse ({domain}): „echt“ heißt nur, dass die Mail aus diesem Postfach kommt – nicht, wer dahinter steckt.', {'domain': t.freemail}), 'freemail'),
      if (t.ibanChanged != null)
        (false, tr('Bankverbindung geändert: {now} statt bisher {before}', {
          'now': TrustInfo.formatIban(t.ibanChanged!.now),
          'before': TrustInfo.formatIban(t.ibanChanged!.before),
        }), 'iban_changed'),
      if (t.dmarc == 'pass') (true, tr('Absender bestätigt (DMARC)'), 'dmarc_pass') else if (t.dmarc == 'fail') (false, tr('Absender nicht bestätigt – Prüfung fehlgeschlagen (DMARC)'), 'dmarc_fail'),
      if (t.spf == 'pass') (true, tr('Von einem erlaubten Server versendet (SPF)'), 'spf_pass') else if (t.spf == 'fail' || t.spf == 'softfail') (false, tr('Von einem nicht erlaubten Server versendet (SPF)'), 'spf_fail'),
      if (t.dkim == 'pass') (true, tr('Digital signiert und unverändert (DKIM)'), 'dkim_pass') else if (t.dkim == 'fail') (false, tr('Digitale Signatur ungültig (DKIM)'), 'dkim_fail'),
      if (t.spf == null && t.dkim == null && t.dmarc == null) (null, tr('Dein Mailserver hat keine Absenderprüfung mitgeliefert.'), 'auth_none'),
      if (t.selfAuth && (t.dkim != null || t.dmarc != null)) (null, tr('Von Angaro selbst geprüft – dein Mailserver hat kein Ergebnis mitgeliefert.'), 'self_auth'),
      (known ? true : null, known ? tr('In deinen Kontakten') : tr('Nicht in deinen Kontakten'), 'contact'),
      if (t.history != null)
        t.history!.count == 0
            ? (null, tr('Erste Mail von dieser Adresse.'), 'history')
            : (true, tr('Ihr habt schon {count} Mails ausgetauscht, seit {date}.', {
                'count': '${t.history!.count}',
                'date': t.history!.first == null ? '' : monthYear(DateTime.fromMillisecondsSinceEpoch(t.history!.first!)),
              }), 'history'),
      if (t.replyToOther != null) (false, tr('Antworten gehen an eine andere Domain: {domain}', {'domain': t.replyToOther}), 'reply_to_other'),
      if (t.brand != null && (t.dmarc == 'pass' || (t.dkim == 'pass' && t.spf == 'pass'))) ...[
        (true, tr('Marke bestätigt: {org} (Mail-Logo mit Zertifikat)', {'org': t.brand}), 'brand_verified'),
        if (t.nameMismatch != null) (false, tr('Das zertifizierte Logo gehört zu {org} – der Absendername nennt {name}', {'org': t.brand, 'name': t.nameMismatch}), 'brand_other_name'),
      ],
      if (t.lureWord != null) (false, tr('Betreff enthält eine verdächtige Formulierung: „{word}“', {'word': t.lureWord}), 'lure_word')
      else if (t.lureHit != null)
        (false, t.lureHit!.where == 'subject'
            ? tr('Betreff enthält eine verdächtige Formulierung: „{word}“', {'word': t.lureHit!.word})
            : tr('Text enthält eine verdächtige Formulierung: „{word}“', {'word': t.lureHit!.word}), 'lure_word'),
      if (t.reported != null)
        (false, t.reported == 'many' ? tr('Von mehreren Nutzern gemeldet – wird vom Angaro-Team geprüft') : tr('Von dir gemeldet – wird vom Angaro-Team geprüft'), 'reported'),
      if (t.nameMismatch != null)
        (false, tr('Name „{name}“ passt nicht zur Absenderadresse ({domain})', {'name': t.nameMismatch, 'domain': summary.from.email.split('@').last}), 'name_mismatch'),
      for (final f in t.riskyFiles) (false, tr('Anhang ist ein Programm oder eine Webseite: {file}', {'file': f}), 'risky_attachment'),
    ];
    final flag = switch (t.flag) {
      'red' => (false, tr('Vom Angaro-Team als gefährlich eingestuft')),
      'yellow' => (false, tr('Vom Angaro-Team als auffällig eingestuft')),
      'green' => (true, tr('Vom Angaro-Team geprüft')),
      _ => null,
    };
    final mine = me.toLowerCase();
    final why = <String>[
      if (summary.to.any((a) => a.email.toLowerCase() == mine))
        tr('Sie ist direkt an dich adressiert ({email}).', {'email': me})
      else if (summary.cc.any((a) => a.email.toLowerCase() == mine))
        tr('Du bist in Kopie (Cc): {email}.', {'email': me})
      else if (t.deliveredTo != null && t.deliveredTo != mine)
        tr('Sie wurde an {email} zugestellt und an dich weitergeleitet.', {'email': t.deliveredTo})
      else
        tr('Deine Adresse steht nicht bei den Empfängern – du bekommst sie als Blindkopie (Bcc) oder über einen Verteiler.'),
      if (t.listId != null) tr('Sie kommt über die Mailingliste {list}.', {'list': t.listId}),
      if (summary.unsubscribe != null) tr('Es ist ein Newsletter – du kannst ihn mit einem Klick abbestellen.')
      else if (summary.category == MailCategory.updates) tr('Sie wurde automatisch verschickt (z. B. Bestellung, Konto oder Benachrichtigung).'),
      if (known) tr('Der Absender ist in deinen Kontakten.'),
    ];
    String linkOf(SuspiciousLink l) => switch (l.why) {
          LinkWhy.mismatch => tr('„{text}“ führt zu {host}', {'text': l.text, 'host': l.host}),
          LinkWhy.ip => tr('Link auf eine IP-Adresse: {host}', {'host': l.host}),
          LinkWhy.punycode => tr('Link mit verwechselbaren Zeichen: {host}', {'host': l.host}),
          LinkWhy.userinfo => tr('Verschleierter Link – führt zu {host}', {'host': l.host}),
          LinkWhy.redirect => l.via == 'translate.goog'
              ? tr('Link versteckt sein Ziel hinter Google Übersetzer – führt zu {host}', {'host': l.host})
              : tr('Link führt über eine Umleitung: {host}', {'host': l.host}),
          LinkWhy.lookalike => tr('Link ahmt eine bekannte Seite nach: {host}', {'host': l.host}),
          LinkWhy.blocked => tr('Link steht auf einer Sperrliste für Phishing: {host}', {'host': l.host}),
          LinkWhy.qr => tr('QR-Code in einem Bild oder PDF führt zu {host}', {'host': l.host}),
          LinkWhy.file => l.via != null
              ? tr('Achtung! Der Link {via} führt zu einer Datei: {file}', {'via': l.via, 'file': l.text})
              : tr('Link lädt eine Datei herunter: {file} ({host})', {'file': l.text, 'host': l.host}),
        };
    String link(SuspiciousLink l) => l.text == 'QR' && l.why != LinkWhy.qr
        ? '${tr('QR-Code:')} ${linkOf(l)}'
        : l.text == 'PDF'
            ? '${tr('Link in PDF:')} ${linkOf(l)}'
            : linkOf(l);
    final relaxed = t.verdict == TrustVerdict.ok;
    // Farbe der Stufe (wie Webmailer .wm-trust-panel.sc)
    final vc = switch (t.verdict) {
      TrustVerdict.ok => const Color(0xFF1D9E75),
      TrustVerdict.warn => const Color(0xFFD18F06),
      TrustVerdict.danger => const Color(0xFFC62F3A),
      TrustVerdict.unknown => const Color(0xFF8A8F98),
    };
    Color mix(Color a, double f) => Color.alphaBlend(a.withValues(alpha: f), k.pane);
    final bads = [for (final c in checks) if (c.$1 == false) c];
    // kurze geprüfte Punkte als Pillen, längere neutrale Hinweise als Zeilen
    final pills = [
      // Reihenfolge (Wunsch des Inhabers 28.12.): erst Haken, dann neutrale („–“)
      for (final c in checks) if (c.$1 == true) c,
      for (final c in checks) if (c.$1 == null && (c.$3 == 'contact' || c.$3 == 'history')) c,
    ];
    final hints = [for (final c in checks) if (c.$1 == null && c.$3 != 'contact' && c.$3 != 'history') c];
    final linkCards = [for (final l in t.links) if (!(l.why == LinkWhy.mismatch && relaxed)) l];
    final maybeFile = t.links.any((l) => l.why == LinkWhy.redirect) && !t.links.any((l) => l.why == LinkWhy.file);
    final warnCount = bads.length + linkCards.length + (maybeFile ? 1 : 0);
    IconData iconOf(String code) => code.startsWith('link_')
        ? Icons.link_rounded
        : code.startsWith('ai_')
            ? Icons.auto_awesome_rounded
            : RegExp(r'attachment|double|html_form|locked_zip').hasMatch(code)
                ? Icons.attach_file_rounded
                : RegExp(r'freemail|name|impostor|lookalike|throwaway|brand|dmarc|spf|dkim|reply').hasMatch(code)
                    ? Icons.person_outline_rounded
                    : Icons.gpp_maybe_outlined;
    Widget card(String? title, String text, IconData icon) => Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            color: k.calm ? k.pane : mix(vc, .05),
            borderRadius: BorderRadius.circular(k.calm ? 8 : 14),
            border: k.calm ? Border(left: BorderSide(color: vc, width: 3)) : Border.all(color: Color.alphaBlend(vc.withValues(alpha: .22), k.border)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!k.calm) ...[
              Container(
                width: 28, height: 28,
                decoration: BoxDecoration(color: mix(vc, .14), borderRadius: BorderRadius.circular(9)),
                child: Icon(icon, size: 16, color: vc),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (title != null) Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color.lerp(vc, k.text, .45))),
                Text(text, style: TextStyle(fontSize: 13, height: 1.35, color: k.sub)),
              ]),
            ),
          ]),
        );
    Widget head2(String text, {bool first = false}) => Padding(
          padding: EdgeInsets.only(top: first ? 0 : 16, bottom: 9),
          child: Text(text.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .8, color: k.sub)),
        );
    Widget hint(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.help_outline_rounded, size: 14, color: k.sub)),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(fontSize: 13, height: 1.35, color: k.sub))),
          ]),
        );
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      head2(warnCount == 1 ? tr('1 Warnzeichen') : tr('{n} Warnzeichen', {'n': '$warnCount'}), first: true),
      for (final (_, text, code) in bads) card(_trustTitle(code, t.hidden), text, iconOf(code)),
      for (final l in linkCards) card(_trustTitle('link_${l.why.name}', null), link(l), Icons.link_rounded),
      if (maybeFile)
        card(tr('Mögliche Datei hinter dem Link'),
            tr('Mindestens ein Link ist verschleiert und könnte schädliche Dateien laden (z. B. .exe, .zip) – nicht öffnen, wenn du unsicher bist.'), Icons.attach_file_rounded),
      if (t.ibanChanged != null)
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Betrüger tauschen gern die Bankverbindung aus. Frag im Zweifel telefonisch nach – nicht per Antwort auf diese Mail.'),
                style: TextStyle(fontSize: 12.5, color: k.sub)),
            if (onIbanOk != null) ...[
              const SizedBox(height: 6),
              PillButton(label: tr('Neue Bankverbindung ist korrekt'), small: true, onPressed: onIbanOk),
            ],
          ]),
        ),
    ]);
    final showNext = (onQuarantine != null && !relaxed && t.verdict != TrustVerdict.unknown) || t.verdict == TrustVerdict.warn || t.verdict == TrustVerdict.danger;
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (pills.isNotEmpty) ...[
        head2(tr('Geprüft'), first: true),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (ok, text, _) in pills)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: ok == true ? mix(good, .12) : mix(k.sub, .12),
                borderRadius: BorderRadius.circular(k.calm ? 6 : 999),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                // Zeichen auch bei neutralen Pillen („–“), damit die Texte an derselben Stelle beginnen
                if (ok == true) const Icon(Icons.check_rounded, size: 13, color: Color(0xFF17805A)) else Icon(Icons.remove_rounded, size: 13, color: k.sub),
                const SizedBox(width: 4),
                Flexible(child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: ok == true ? const Color(0xFF17805A) : k.sub))),
              ]),
            ),
        ]),
        SizedBox(height: hints.isEmpty ? 10 : 18),
      ],
      for (final (_, text, _) in hints) hint(text),
      head2(tr('Warum bekomme ich diese E-Mail?'), first: pills.isEmpty && hints.isEmpty),
      for (final w in why) hint(w),
      if (showNext) head2(tr('Was jetzt?')),
      if (onQuarantine != null && (t.verdict == TrustVerdict.warn || t.verdict == TrustVerdict.danger))
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onQuarantine,
            borderRadius: BorderRadius.circular(k.calm ? 8 : 12),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: k.calm ? k.accent : null,
                gradient: k.calm ? null : LinearGradient(colors: [Color.lerp(k.accent, Colors.white, .18)!, k.accent]),
                borderRadius: BorderRadius.circular(k.calm ? 8 : 12),
                boxShadow: k.calm ? null : [BoxShadow(color: k.accent.withValues(alpha: .35), blurRadius: 22, offset: const Offset(0, 10), spreadRadius: -12)],
              ),
              child: Row(children: [
                if (!k.calm) ...[const Icon(Icons.gpp_maybe_outlined, size: 18, color: Colors.white), const SizedBox(width: 10)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('In Quarantäne verschieben'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                    Text(tr('Die Mail kommt in den Ordner „Quarantäne“ – dort sind Links und Bilder gesperrt.'),
                        style: TextStyle(color: Colors.white.withValues(alpha: .85), fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      if (t.verdict == TrustVerdict.warn || t.verdict == TrustVerdict.danger) _SenderActions(summary: summary),
      _ReportSafety(summary: summary, trust: t, reasons: [
        for (final (ok, text, _) in checks) if (ok == false) text,
        for (final l in t.links) link(l),
      ]),
    ]);
    final lead = switch (t.verdict) {
      TrustVerdict.danger => tr('Diese Mail ist wahrscheinlich ein Betrugsversuch. Tippe keine Links an und gib keine Daten ein.'),
      TrustVerdict.warn => tr('Einige Punkte sind ungewöhnlich – sieh sie dir an, bevor du Links antippst oder antwortest.'),
      _ => checks.any((c) => c.$1 == false)
          ? tr('Absender ist echt – sieh dir trotzdem die markierten Punkte an, bevor du Links antippst.')
          // Grün kurz: nur der erste Satz (wie Webmailer)
          : tr('Nichts Auffälliges gefunden. Das ist aber keine Garantie – auch echte Konten können gehackt werden.').split(RegExp(r'(?<=\.)\s')).first,
    };
    final verdictLabel = switch (t.verdict) {
      TrustVerdict.ok => tr('Geprüft'),
      TrustVerdict.warn => tr('Auffällig'),
      TrustVerdict.danger => tr('Gefahr'),
      TrustVerdict.unknown => tr('Nicht geprüft'),
    };
    // Nach Wichtigkeit (28.12.): Grün zugeklappt = schlanke Zeile, Gelb/Rot groß mit Satz; „SAFETY CHECK“ nur als kleine Zeile
    final slim = t.verdict == TrustVerdict.ok && !expanded;
    final tile = slim ? 30.0 : 38.0;
    final label = Text('SAFETY CHECK', style: TextStyle(fontFamily: 'Oxanium', fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 1.6, color: Color.lerp(vc, k.text, .25)));
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 860;
      final top = Container(
        padding: slim ? const EdgeInsets.fromLTRB(16, 10, 12, 10) : const EdgeInsets.fromLTRB(18, 14, 12, 14),
        decoration: BoxDecoration(
          gradient: k.calm ? null : LinearGradient(colors: [mix(vc, .16), mix(vc, .06), k.pane], stops: const [0, .6, 1]),
          color: k.calm ? k.pane : null,
          border: Border(bottom: BorderSide(color: expanded ? Color.alphaBlend(vc.withValues(alpha: .18), k.border) : Colors.transparent)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (!k.calm) ...[
              Container(
                width: tile, height: tile,
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(vc, Colors.white, .2)!, vc]),
                  borderRadius: BorderRadius.circular(slim ? 9 : 12),
                  boxShadow: slim ? null : [BoxShadow(color: vc.withValues(alpha: .45), blurRadius: 14, offset: const Offset(0, 6), spreadRadius: -6)],
                ),
                child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                  Icon(relaxed ? Icons.verified_user_outlined : t.verdict == TrustVerdict.unknown ? Icons.shield_outlined : Icons.gpp_maybe_outlined, color: Colors.white, size: slim ? 16 : 19),
                  // Hat PEYK mitgeprüft: kleiner Stern unten rechts (wie Webmailer .sc-peyk)
                  if (c.safetyAi)
                    Positioned(
                      right: slim ? -5 : -6, bottom: slim ? -5 : -6,
                      child: Tooltip(
                        message: tr('Safety Check mit Peyk'),
                        child: Container(
                          width: slim ? 15 : 18, height: slim ? 15 : 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(k.accent, Colors.white, .2)!, k.accent]),
                            border: Border.all(color: k.pane, width: 2),
                          ),
                          child: Center(child: CustomPaint(size: Size.square(slim ? 7 : 9), painter: _StarPainter(Colors.white))),
                        ),
                      ),
                    ),
                ]),
              ),
              SizedBox(width: slim ? 12 : 14),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 6, children: [
                  label,
                  if (slim) Text(verdictLabel, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: vc)),
                  // Ruhig hat keine Kachel – dort steht der PEYK-Stern neben der Überschrift
                  if (k.calm && c.safetyAi) Tooltip(message: tr('Safety Check mit Peyk'), child: CustomPaint(size: const Size(14, 14), painter: _StarPainter(k.accent))),
                  // Bewertung des Angaro-Teams als Pille neben der Überschrift (wie Webmailer .sc-team)
                  if (flag != null && const ['green', 'yellow', 'red'].contains(t.flag))
                    Builder(builder: (context) {
                      final col = switch (t.flag) { 'green' => const Color(0xFF1D7A58), 'yellow' => const Color(0xFF9A6A00), _ => const Color(0xFFB4412B) };
                      return Container(
                        padding: const EdgeInsets.fromLTRB(8, 3, 10, 3),
                        decoration: BoxDecoration(color: col.withValues(alpha: .12), borderRadius: BorderRadius.circular(k.calm ? 6 : 999), border: Border.all(color: col.withValues(alpha: .38))),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(t.flag == 'green' ? Icons.check_rounded : Icons.gpp_maybe_rounded, size: 13, color: col),
                          const SizedBox(width: 5),
                          Text(flag.$2, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: col)),
                        ]),
                      );
                    }),
                ]),
                if (!slim) ...[
                  const SizedBox(height: 3),
                  Text.rich(TextSpan(children: [
                    TextSpan(text: verdictLabel, style: TextStyle(fontWeight: FontWeight.w700, color: vc)),
                    TextSpan(text: ' – $lead'),
                  ]), style: TextStyle(fontSize: 15, height: 1.35, color: Color.lerp(vc, k.text, .55))),
                ],
              ]),
            ),
            if (onToggle != null) Padding(padding: const EdgeInsets.only(left: 8, right: 6), child: PlusMinus(open: expanded, color: k.sub, size: slim ? 16 : 18)),
          ]),
        ]),
      );
      final sideBg = k.calm ? k.pane : Color.alphaBlend(k.accent.withValues(alpha: .025), k.pane);
      final body = warnCount == 0
          ? Padding(padding: const EdgeInsets.fromLTRB(22, 18, 22, 18), child: right)
          : wide
              ? IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(flex: 5, child: Padding(padding: const EdgeInsets.fromLTRB(22, 18, 22, 18), child: left)),
                    Expanded(
                      flex: 4,
                      child: Container(
                        decoration: BoxDecoration(color: sideBg, border: Border(left: BorderSide(color: k.border))),
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
                        child: right,
                      ),
                    ),
                  ]),
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: left),
                  Container(
                    decoration: BoxDecoration(color: sideBg, border: Border(top: BorderSide(color: k.border))),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: right,
                  ),
                ]);
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: k.pane,
          borderRadius: BorderRadius.circular(k.calm ? 10 : 20),
          border: Border.all(color: Color.alphaBlend(vc.withValues(alpha: .35), k.border)),
          boxShadow: k.calm ? null : [BoxShadow(color: const Color(0xFF5A1478).withValues(alpha: .18), blurRadius: 40, offset: const Offset(0, 14), spreadRadius: -26)],
        ),
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(k.calm ? 10 : 20), border: Border.all(color: Color.alphaBlend(vc.withValues(alpha: .35), k.border))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (onToggle != null) Material(type: MaterialType.transparency, child: InkWell(onTap: onToggle, child: top)) else top,
          Fold(open: expanded, child: body),
        ]),
      );
    });
  }
}

/// Kurzer Titel einer Warnzeichen-Karte (gleich wie web/lib/trust-titles-i18n.ts)
String? _trustTitle(String code, String? hidden) => switch (code) {
      'ai_phishing' => tr('PEYK erkennt Betrug'),
      'ai_suspicious' => tr('PEYK findet es verdächtig'),
      'brand_other_name' => tr('Anderer Name als die Marke'),
      'lookalike_domain' => tr('Nachgeahmte Adresse'),
      'name_mismatch' => tr('Name passt nicht zur Adresse'),
      'impostor' => tr('Gibt sich als dein Kontakt aus'),
      'page' => tr('Seite fragt nach deinen Daten'),
      'html_form' => tr('Gefährlicher Webseiten-Anhang'),
      'locked_zip' => tr('Verschlüsseltes Archiv'),
      'double_extension' => tr('Getarntes Programm'),
      'hidden' => tr('Versteckte Zeichen'),
      'hidden_il' => tr('Getarnte Buchstaben'),
      'hidden_il_subject' => tr('Getarnter Betreff'),
      'throwaway' => tr('Wegwerf-Adresse'),
      'hidden_accent_subject' => tr('Getarntes Warnwort'),
      'mailbox_lure' => tr('Drohung mit Postfach oder Passwort'),
      'rcpt_body' => tr('Nennt deine Domain'),
      'rcpt_bait' => tr('Deine Adresse im Betreff'),
      'prize' => tr('Gewinn-Köder'),
      'callback_phone' => tr('Rückruf-Masche'),
      'domain_age' => tr('Sehr neue Domain'),
      'brand_claim' => tr('Gibt sich als Marke aus'),
      'brand_link' => tr('Link passt nicht zur Marke'),
      'spam_marked' => tr('Als Spam markiert'),
      'fake_reply' => tr('Falsche Antwort'),
      'freemail_org' => tr('Gratis-Adresse statt Firmenadresse'),
      'iban_changed' => tr('Bankverbindung geändert'),
      'risky_attachment' => tr('Riskanter Anhang'),
      'dmarc_fail' => tr('Absender nicht bestätigt'),
      'spf_fail' => tr('Nicht erlaubter Server'),
      'dkim_fail' => tr('Signatur ungültig'),
      'reply_to_other' => tr('Antwort geht woanders hin'),
      'lure_word' => tr('Verdächtige Formulierung'),
      'reported' => tr('Von anderen gemeldet'),
      'link_mismatch' => tr('Link führt woanders hin'),
      'link_ip' => tr('Link auf eine IP-Adresse'),
      'link_punycode' => tr('Getarnte Link-Adresse'),
      'link_redirect' => tr('Link über eine Umleitung'),
      'link_file' => tr('Link lädt eine Datei'),
      'link_lookalike' => tr('Link auf eine nachgeahmte Seite'),
      'link_blocked' => tr('Bekannte Phishing-Seite'),
      'link_userinfo' => tr('Trick mit dem @'),
      'link_qr' => tr('QR-Code führt woanders hin'),
      _ => null,
    };

/// Gelb/Rot: Absender blockieren (Pro) und Missbrauch beim Anbieter melden (Entwurf an abuse@… mit der Mail als .eml)
class _SenderActions extends StatelessWidget {
  const _SenderActions({required this.summary});

  final MessageSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final email = summary.from.email.trim().toLowerCase();
    if (!email.contains('@')) return const SizedBox.shrink();
    final to = 'abuse@${TrustInfo.baseDomain(email.split('@')[1])}';
    final blocked = c.isBlocked(email);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: PillGroup(spacing: 10, runSpacing: 6, children: [
        if (c.isPro)
          PillButton(
            label: blocked ? tr('Blockierung aufheben') : tr('Absender blockieren'),
            icon: blocked ? Icons.check_rounded : Icons.block_rounded,
            small: true,
            onPressed: () => c.blockSender(email, !blocked),
          ),
        PillButton(
          label: tr('An Anbieter melden'),
          icon: Icons.gpp_maybe_outlined,
          small: true,
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            try {
              final raw = await c.service.rawMessage(summary.ref);
              if (!context.mounted) return;
              await ComposerScreen.open(
                context,
                prefillTo: [Address(to)],
                prefillSubject: tr('Missbrauch melden: Phishing/Spam von {sender}', {'sender': email}),
                prefillBody: tr('Guten Tag,\n\nich habe die angehängte Mail von {sender} erhalten. Sie ist Phishing bzw. Spam. Bitte prüfen Sie den Absender und sperren Sie das Konto oder die Domain.\n\nDie Original-Mail mit allen Kopfzeilen liegt als .eml-Datei bei.\n\nDanke!', {'sender': email}),
                prefillAttachments: [OutgoingAttachment(fileName: emlFileName(summary.subject), bytes: raw, mimeType: 'message/rfc822')],
              );
            } catch (e) {
              messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
            }
          },
        ),
        Text(tr('Öffnet einen Entwurf an {to} mit der Mail im Anhang – du entscheidest, ob du ihn sendest.', {'to': to}), style: TextStyle(color: AngaroColors.of(context).sub, fontSize: 12.5)),
      ]),
    );
  }
}

/// Grüne/ungeprüfte Mails: „Verdächtig melden“. Gelbe/rote: „Einstufung falsch?“ mit Begründung.
/// Übermittelt nur Absender, Name, Betreff, Prüfergebnis (und den Text) an das Angaro-Team.
class _ReportSafety extends StatefulWidget {
  const _ReportSafety({required this.summary, required this.trust, required this.reasons});

  final MessageSummary summary;
  final TrustInfo trust;
  final List<String> reasons;

  @override
  State<_ReportSafety> createState() => _ReportSafetyState();
}

class _ReportSafetyState extends State<_ReportSafety> {
  bool _busy = false, _done = false, _open = false;
  final _note = TextEditingController();

  // Die eigene Meldung zählt hier nicht (sonst wird aus „Danke“ sofort „Einstufung falsch?“)
  TrustVerdict get _own => (widget.trust.reported == 'me' ? widget.trust.withExtras(reported: null) : widget.trust).verdict;
  bool get _wrong => _own == TrustVerdict.warn || _own == TrustVerdict.danger;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final c = AppScope.read(context);
    setState(() => _busy = true);
    try {
      await c.reportSafety(
        from: widget.summary.from.email,
        fromName: widget.summary.from.name,
        subject: widget.summary.subject,
        verdict: widget.trust.verdict.name,
        reasons: widget.reasons,
        wrong: _wrong ? _note.text.trim() : null,
      );
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_done || (!_wrong && widget.trust.reported == 'me'))
          Text(_wrong ? tr('Danke! Das Angaro-Team prüft die Einstufung.') : tr('Danke! Das Angaro-Team prüft den Absender.'),
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: k.text))
        else if (!_wrong)
          // schmal so breit wie „Absender blockieren“/„An Anbieter melden“
          PillGroup(stackSingle: true, children: [PillButton(label: tr('Verdächtig melden'), small: true, onPressed: _busy ? null : _send)])
        else if (!_open)
          // schmal so breit wie „Absender blockieren“/„An Anbieter melden“
          PillGroup(stackSingle: true, children: [PillButton(label: tr('Einstufung falsch? Melden'), small: true, onPressed: () => setState(() => _open = true))])
        else ...[
          Text(tr('Warum ist die Einstufung falsch?'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: k.text)),
          const SizedBox(height: 6),
          TextField(
            controller: _note,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: tr('z. B. Das ist mein Steuerberater, ich kenne die Adresse.'), isDense: true),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: _busy ? null : () => setState(() => _open = false), child: Text(tr('Abbrechen'))),
            const SizedBox(width: 6),
            PillButton(label: tr('Meldung senden'), small: true, onPressed: _busy || _note.text.trim().length < 3 ? null : _send),
          ]),
        ],
        const SizedBox(height: 6),
        Text(
            _wrong
                ? tr('Übermittelt werden Absender, Anzeigename, Betreff, die Ergebnisse der Prüfung und dein Text – kein Mailinhalt.')
                : tr('Übermittelt werden nur Absender, Anzeigename, Betreff und die Ergebnisse der Prüfung – kein Mailinhalt.'),
            style: TextStyle(fontSize: 12, color: k.sub)),
      ]),
    );
  }
}

class _ContactButton extends StatelessWidget {
  const _ContactButton({required this.address});

  final Address address;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final existing = c.data.contactForEmail(address.email);
    final known = existing != null;
    return Material(
      color: known ? Colors.transparent : k.chip,
      shape: k.calm
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: known ? Colors.transparent : k.border))
          : StadiumBorder(side: BorderSide(color: known ? Colors.transparent : k.border)),
      child: InkWell(
        customBorder: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : const StadiumBorder(),
        onTap: () => ContactEditScreen.open(context, contact: existing, prefill: address),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (!k.calm) ...[Icon(known ? Icons.check_rounded : Icons.add_rounded, size: 13, color: known ? k.sub : k.text), const SizedBox(width: 4)],
            Text(known ? tr('In Kontakten') : tr('Zu Kontakten'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: known ? k.sub : k.text)),
          ]),
        ),
      ),
    );
  }
}

class _ReadBadge extends StatelessWidget {
  const _ReadBadge({required this.at});

  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Icon(Icons.done_all_rounded, size: 18, color: scheme.primary),
        const SizedBox(width: 6),
        Text(tr('Gelesen {v}', {'v': longDate(at)}), style: TextStyle(color: scheme.primary)),
      ]),
    );
  }
}

/// Der Absender bittet um Lesebestätigung – der Nutzer entscheidet.
class _ReadReceiptRequest extends StatelessWidget {
  const _ReadReceiptRequest({required this.summary});

  final MessageSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    return _Banner(
      icon: Icons.done_all_rounded,
      color: const Color(0xFF3D7BE0),
      text: tr('{label} bittet um eine Lesebestätigung.', {'label': summary.from.label}),
      actions: [
        PillButton(label: tr('Nein'), small: true, onPressed: () => c.service.declineReadReceipt(summary.ref)),
        PillButton(
          label: tr('Senden'),
          small: true,
          kind: PillKind.primary,
          onPressed: () async {
            try {
              await c.service.sendReadReceipt(summary.ref);
            } catch (e) {
              c.errors.value = tr('Lesebestätigung fehlgeschlagen: {e}', {'e': friendlyError(e)});
            }
          },
        ),
      ],
    );
  }
}

/// Hinweis-Karte im Leser (Newsletter, externe Bilder) – wie Webmailer .wm-note-card
class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.icon, required this.color, this.title, this.text, this.actions = const []});

  final IconData icon;
  final Color color;
  final String? title;
  final String? text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final head = Row(children: [
      if (!k.calm) ...[
        Container(
          width: 46, height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, .2)!, color]),
            boxShadow: [BoxShadow(color: color.withValues(alpha: .5), blurRadius: 14, offset: const Offset(0, 6), spreadRadius: -7)],
          ),
          child: Icon(icon, size: 21, color: Colors.white),
        ),
        const SizedBox(width: 16),
      ],
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (title != null) Text(title!, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: k.text)),
          if (text != null) Text(text!, style: title == null ? TextStyle(fontSize: 14, height: 1.4, color: k.text) : TextStyle(fontSize: 13, color: k.sub)),
        ]),
      ),
    ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(22, 14, 18, 14),
      decoration: BoxDecoration(
        color: k.pane,
        borderRadius: BorderRadius.circular(k.calm ? 10 : 16),
        border: Border.all(color: k.calm ? k.border : Color.alphaBlend(color.withValues(alpha: .26), k.border)),
        boxShadow: k.calm ? null : [BoxShadow(color: const Color(0xFF5A1478).withValues(alpha: .2), blurRadius: 30, offset: const Offset(0, 10), spreadRadius: -24)],
      ),
      child: LayoutBuilder(builder: (context, box) {
        // schmal: Schaltflächen gleich breit unter dem Text (PillGroup), breit: rechts daneben
        if (actions.isEmpty) return head;
        if (box.maxWidth < 560) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 12), PillGroup(spacing: 8, runSpacing: 8, stackBelow: 10000, stackSingle: true, children: actions)]);
        }
        return Row(children: [Expanded(child: head), const SizedBox(width: 12), Wrap(spacing: 8, runSpacing: 8, children: actions)]);
      }),
    );
  }
}

class _NewsletterBanner extends StatelessWidget {
  const _NewsletterBanner({required this.summary});

  final MessageSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final done = c.store.isUnsubscribed(summary.from.email);
    return _NoteCard(
      icon: Icons.mail_outline_rounded,
      color: AngaroColors.of(context).accent,
      title: done ? tr('Du hast dich von diesem Newsletter abgemeldet.') : tr('Newsletter von {label}', {'label': summary.from.label}),
      text: done ? null : tr('Mit einem Klick abbestellen – Angaro erledigt den Rest.'),
      actions: [
        if (!done)
          PillButton(label: tr('Abbestellen'), small: true, kind: PillKind.primary, onPressed: () => MailActions.unsubscribe(context, summary)),
      ],
    );
  }
}

/// „Microsoft Teams-Besprechung · Beitreten“ – Link aus der Einladung, öffnet die App des Anbieters
class _MeetingBanner extends StatelessWidget {
  const _MeetingBanner({required this.link});

  final MeetingLink link;

  @override
  Widget build(BuildContext context) => _Banner(
        icon: Icons.videocam_outlined,
        color: const Color(0xFF0E9AA7),
        text: tr('Online-Besprechung mit {v}', {'v': link.name}),
        actions: [
          PillButton(
            label: tr('Beitreten'),
            small: true,
            kind: PillKind.primary,
            onPressed: () => launchUrl(Uri.parse(link.url), mode: LaunchMode.externalApplication),
          ),
        ],
      );
}

/// Termin in der Mail: angehängte .ics-Datei oder Terminbestätigung im Text. „Im Kalender eintragen“ öffnet
/// den Kalender mit dem vorausgefüllten Termin – eingetragen wird erst nach „Speichern“.
/// Karte für PEYK-Ergebnisse (Rechnung, Termin)
class _AiCard extends StatelessWidget {
  const _AiCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(12), border: Border.all(color: k.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}

/// Zeile „Bezeichnung  Wert  [Kopieren]“
class _AiRow extends StatelessWidget {
  const _AiRow({required this.label, required this.value, this.onCopy});

  final String label;
  final String value;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 130, child: Text(label, style: TextStyle(fontSize: 13, color: k.sub))),
        Expanded(child: SelectableText(value, style: TextStyle(fontSize: 13.5, color: k.text))),
        if (onCopy != null)
          TextButton(
            onPressed: onCopy,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 28)),
            child: Text(tr('Kopieren'), style: TextStyle(fontSize: 12.5, color: k.accent, fontWeight: FontWeight.w600)),
          ),
      ]),
    );
  }
}

class _MailEventCard extends StatefulWidget {
  const _MailEventCard({super.key, required this.content});

  final MessageContent content;

  @override
  State<_MailEventCard> createState() => _MailEventCardState();
}

class _MailEventCardState extends State<_MailEventCard> {
  CalEvent? _ev;
  bool _fromIcs = false;

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  Future<void> _find() async {
    final m = widget.content;
    final ics = m.attachments.where((a) => a.mimeType.toLowerCase().startsWith('text/calendar') || a.mimeType.toLowerCase() == 'application/ics' || a.fileName.toLowerCase().endsWith('.ics')).firstOrNull;
    if (ics != null && (ics.size ?? 0) < 500000) {
      try {
        final bytes = ics.bytes ?? await AppScope.read(context).service.attachment(m.summary.ref, ics.fetchId);
        final ev = bytes == null ? null : eventFromIcs(utf8.decode(bytes, allowMalformed: true));
        if (ev != null && mounted) {
          if (ev.summary.isEmpty) ev.summary = m.summary.subject;
          setState(() {
            _ev = ev;
            _fromIcs = true;
          });
          return;
        }
      } catch (_) {/* dann aus dem Text versuchen */}
    }
    final text = (m.plainText != null && m.plainText!.trim().isNotEmpty) ? m.plainText! : MimeUtils.htmlToText(m.html ?? '');
    final ev = eventFromText(m.summary.subject, text);
    if (ev != null && mounted) setState(() => _ev = ev);
  }

  void _add() {
    final ev = _ev;
    if (ev == null) return;
    // Hinweis auf die Mail im Termin, damit man später weiß, woher er kommt
    if (ev.description.isEmpty) ev.description = tr('Aus der Mail „{v}“', {'v': widget.content.summary.subject});
    final c = AppScope.read(context);
    c.pendingEventDraft = ev;
    if (MediaQuery.sizeOf(context).width >= 1100) {
      c.setPage('calendar');
    } else {
      CalendarScreen.open(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ev = _ev;
    if (ev == null) return const SizedBox.shrink();
    final k = AngaroColors.of(context);
    final info = Row(children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: k.accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(11)),
        child: Icon(Icons.event_available_outlined, size: 21, color: k.accent),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(_fromIcs ? tr('Termin in der Mail') : tr('Termin erkannt'), style: TextStyle(fontSize: 12, color: k.sub, fontWeight: FontWeight.w600)),
          Text(ev.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: k.text)),
          Text([whenText(ev), if (ev.location.isNotEmpty) ev.location].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.sub)),
        ]),
      ),
    ]);
    Widget button({bool wide = false}) => PillButton(label: tr('Im Kalender eintragen'), small: !wide, expand: wide, kind: PillKind.primary, onPressed: _add);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(color: k.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: k.border)),
      // Schmal (Handy): Schaltfläche in voller Breite unter dem Termin, damit Titel und Datum Platz haben
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 520
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                info,
                const SizedBox(height: 10),
                button(wide: true),
              ])
            : Row(children: [Expanded(child: info), const SizedBox(width: 8), button()]),
      ),
    );
  }
}

/// Paket erkannt: Versanddienst, Sendungsnummer (lange drücken = kopieren), „Verfolgen“ öffnet die Seite des Versanddienstes
class ParcelCard extends StatelessWidget {
  const ParcelCard({super.key, required this.parcel});

  final Parcel parcel;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onLongPress: parcel.number.isEmpty ? null : () {
          Clipboard.setData(ClipboardData(text: parcel.number));
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Sendungsnummer kopiert'))));
        },
        child: _NoteCard(
          icon: Icons.local_shipping_outlined,
          color: const Color(0xFFC9781A),
          title: parcel.carrier.isEmpty ? tr('Paket') : tr('Paket · {carrier}', {'carrier': parcel.carrier}),
          text: parcel.number.isEmpty ? null : parcel.number,
          actions: [
            PillButton(
              label: tr('Verfolgen'),
              small: true,
              kind: PillKind.primary,
              onPressed: () => launchUrl(Uri.parse(parcel.url), mode: LaunchMode.externalApplication),
            ),
          ],
        ),
      );
}

class RemoteBanner extends StatelessWidget {
  const RemoteBanner({required this.onAllow, this.onAlways});

  final VoidCallback onAllow;

  /// „Immer für diesen Absender“ (fehlt bei roten Mails)
  final VoidCallback? onAlways;

  @override
  Widget build(BuildContext context) => _NoteCard(
        icon: Icons.image_outlined,
        color: const Color(0xFF3D7BE0),
        title: tr('Externe Bilder blockiert'),
        text: tr('Zum Schutz deiner Privatsphäre – so erfährt der Absender nicht, wann du die Mail liest.'),
        actions: [
          PillButton(label: tr('Nur diesmal anzeigen'), small: true, onPressed: onAllow),
          if (onAlways != null) PillButton(label: tr('Von diesem Absender immer anzeigen'), small: true, onPressed: onAlways),
        ],
      );
}

/// PGP: „Verschlüsselte Nachricht · Signatur gültig“ – oder warum sie sich nicht öffnen lässt
class _PgpBanner extends StatelessWidget {
  const _PgpBanner({required this.content, required this.failed});

  final MessageContent content;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final sig = content.pgpSig;
    if (sig != null) {
      final text = switch (sig) {
        PgpSig.valid => '✓ ${tr('Signatur gültig')}',
        PgpSig.invalid => '⚠ ${tr('Signatur ungültig!')}',
        PgpSig.unknown => tr('Signiert – Schlüssel des Absenders unbekannt'),
        PgpSig.none => tr('Nicht signiert'),
      };
      return _Banner(icon: Icons.lock_outline_rounded, error: sig == PgpSig.invalid, text: '${tr('Verschlüsselte Nachricht')} · $text');
    }
    if (!c.has(Extension.pgp)) {
      return _Banner(
        icon: Icons.lock_outline_rounded,
        text: tr('Verschlüsselte Nachricht'),
        actions: [PillButton(label: tr('Angaro Pro'), small: true, onPressed: () => ProScreen.open(context))],
      );
    }
    return _Banner(
      icon: Icons.lock_outline_rounded,
      error: true,
      text: c.pgpOwnKeys.isEmpty
          ? '${tr('Verschlüsselte Nachricht')} – ${tr('Für dieses Konto gibt es noch keinen Schlüssel – unter Einstellungen → Schreiben erzeugen.')}'
          : (failed ? tr('Diese Nachricht lässt sich mit deinen Schlüsseln nicht öffnen.') : tr('Wird entschlüsselt …')),
    );
  }
}

/// Mitgeschickten öffentlichen Schlüssel des Absenders übernehmen
class _TakeKey extends StatefulWidget {
  const _TakeKey({required this.email, required this.armored, required this.who});

  final String email;
  final String armored;
  final String who;

  @override
  State<_TakeKey> createState() => _TakeKeyState();
}

class _TakeKeyState extends State<_TakeKey> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => _Banner(
        icon: Icons.key_outlined,
        text: _done
            ? tr('Schlüssel von {who} übernommen – du kannst jetzt verschlüsselt antworten.', {'who': widget.who})
            : tr('Schlüssel von {who} übernehmen', {'who': widget.who}),
        actions: [
          if (!_done)
            PillButton(
              label: tr('Übernehmen'),
              small: true,
              onPressed: () {
                final k = AppScope.read(context).pgpAddPeer(widget.email, armored: widget.armored, source: 'attachment');
                if (k == null) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Dieser Schlüssel gehört nicht zu der Adresse.'))));
                  return;
                }
                setState(() => _done = true);
              },
            ),
        ],
      );
}

/// Mail als .eml sichern (Original, unverändert) – Dateiname aus dem Betreff
/// Menüeinträge der Erweiterung Microsoft (OneDrive, OneNote, To Do)
/// Einträge der Erweiterungen (Microsoft, Todoist, Evernote, Notion, Dropbox, Google Drive) – nur was verbunden ist
List<PopupMenuEntry<String>> _extItems(BuildContext context) {
  PopupMenuItem<String> item(String v, IconData icon, String label) =>
      PopupMenuItem(value: v, child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 12), Text(label)]));
  final ms = MailActions.canMicrosoft(context), todoist = MailActions.canTodoist(context), evernote = MailActions.canEvernote(context), notion = MailActions.canNotion(context), dropbox = MailActions.canDropbox(context), drive = MailActions.canDrive(context), box = MailActions.canBox(context), slack = MailActions.canSlack(context);
  if (!ms && !todoist && !evernote && !notion && !dropbox && !drive && !box && !slack) return const [];
  return [
    const PopupMenuDivider(),
    if (ms) ...[
      item('onedrive', Icons.cloud_upload_outlined, tr('In OneDrive speichern')),
      item('onenote', Icons.edit_note_rounded, tr('Als Notiz in OneNote')),
      item('todo', Icons.check_circle_outline_rounded, tr('Als Aufgabe in To Do')),
    ],
    if (todoist) item('todoist', Icons.task_alt_rounded, tr('Als Aufgabe in Todoist')),
    if (evernote) item('evernote', Icons.sticky_note_2_outlined, tr('Als Notiz in Evernote')),
    if (notion) item('notion', Icons.article_outlined, tr('Als Seite in Notion')),
    if (dropbox) item('dropbox', Icons.cloud_outlined, tr('In Dropbox speichern')),
    if (drive) item('gdrive', Icons.add_to_drive_outlined, tr('In Google Drive speichern')),
    if (box) item('box', Icons.inventory_2_outlined, tr('In Box speichern')),
    if (slack) item('slack', Icons.tag_rounded, tr('In Slack teilen')),
  ];
}

Future<void> _saveEml(BuildContext context, MessageSummary m) async {
  final messenger = ScaffoldMessenger.of(context);
  final service = AppScope.read(context).service;
  try {
    final bytes = await service.rawMessage(m.ref);
    final name = emlFileName(m.subject);
    final saved = await FilePicker.saveFile(dialogTitle: tr('Als .eml-Datei speichern'), fileName: name, bytes: bytes, mimeType: 'message/rfc822');
    if (saved == null) return;
    messenger.showSnackBar(SnackBar(content: Text(tr('{fileName} gespeichert', {'fileName': name}))));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Speichern fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
  }
}

/// Dateiname aus dem Betreff: ohne verbotene Zeichen, höchstens 80 Zeichen
String emlFileName(String subject) {
  var base = subject.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (base.length > 80) base = base.substring(0, 80).trim();
  return '${base.isEmpty ? 'mail' : base}.eml';
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.cloud_off_outlined),
          title: Text(tr('Inhalt konnte nicht geladen werden')),
          subtitle: Text(message),
          trailing: TextButton(onPressed: onRetry, child: Text(tr('Erneut'))),
        ),
      );
}

class _Attachments extends StatelessWidget {
  const _Attachments({required this.messageRef, required this.attachments});

  final MessageRef messageRef;
  final List<MailAttachment> attachments;

  Future<void> _save(BuildContext context, MailAttachment a) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = AppScope.read(context).service;
    try {
      final bytes = a.bytes ?? await service.attachment(messageRef, a.fetchId);
      if (bytes == null) throw StateError(tr('Anhang leer'));
      final saved = await FilePicker.saveFile(
        dialogTitle: tr('Anhang speichern'),
        fileName: a.fileName,
        bytes: bytes,
        mimeType: a.mimeType,
      );
      if (saved == null) return;
      messenger.showSnackBar(SnackBar(content: Text(tr('{fileName} gespeichert', {'fileName': a.fileName}))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Speichern fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final files = attachments.where((a) => !a.isInline).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final a in files)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            // Tippen: Vorschau (Bild in Angaro, sonst Vorschau des Systems) · Symbol rechts: speichern
            child: Material(
              color: k.chip,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: k.border)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: InkWell(
                    onTap: () => AttachmentPreview.open(context, messageRef, a),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(AttachmentPreview.isImage(a) ? Icons.image_outlined : Icons.attach_file_rounded, size: 18, color: k.text),
                        const SizedBox(width: 10),
                        Flexible(child: Text(a.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: k.text))),
                        const SizedBox(width: 10),
                        Text(fileSize(a.size), style: TextStyle(fontSize: 12, color: k.sub)),
                      ]),
                    ),
                  ),
                ),
                // Anhang in die Cloud: OneDrive, Dropbox, Google Drive – bei mehreren ein kleines Menü
                ...() {
                  final targets = <(String, IconData, String, Future<void> Function())>[
                    if (MailActions.canMicrosoft(context)) ('onedrive', Icons.cloud_upload_outlined, tr('In OneDrive speichern'), () => MailActions.attachmentToOneDrive(context, messageRef, a)),
                    if (MailActions.canDropbox(context)) ('dropbox', Icons.cloud_outlined, tr('In Dropbox speichern'), () => MailActions.attachmentToDropbox(context, messageRef, a)),
                    if (MailActions.canDrive(context)) ('gdrive', Icons.add_to_drive_outlined, tr('In Google Drive speichern'), () => MailActions.attachmentToDrive(context, messageRef, a)),
                    if (MailActions.canBox(context)) ('box', Icons.inventory_2_outlined, tr('In Box speichern'), () => MailActions.attachmentToBox(context, messageRef, a)),
                  ];
                  final icon = Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Icon(Icons.cloud_upload_outlined, size: 18, color: k.sub));
                  if (targets.isEmpty) return const <Widget>[];
                  return [
                    Container(width: 1, height: 22, color: k.border),
                    if (targets.length == 1)
                      InkWell(onTap: targets.first.$4, child: Tooltip(message: targets.first.$3, child: icon))
                    else
                      PopupMenuButton<String>(
                        tooltip: tr('Speichern in'),
                        onSelected: (v) => targets.firstWhere((t) => t.$1 == v).$4(),
                        itemBuilder: (_) => [
                          for (final t in targets) PopupMenuItem(value: t.$1, child: Row(children: [Icon(t.$2, size: 18), const SizedBox(width: 12), Text(t.$3)])),
                        ],
                        child: icon,
                      ),
                  ];
                }(),
                Container(width: 1, height: 22, color: k.border),
                InkWell(
                  onTap: () => _save(context, a),
                  child: Tooltip(
                    message: tr('Herunterladen'),
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Icon(Icons.download_rounded, size: 18, color: k.sub)),
                  ),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// PEYK-Stern (vierzackig) – gezeichnet statt Schriftzeichen, damit er genau mittig neben dem Namen sitzt
class _StarPainter extends CustomPainter {
  const _StarPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(w / 2, 0)
      ..quadraticBezierTo(w * .56, h * .44, w, h / 2)
      ..quadraticBezierTo(w * .56, h * .56, w / 2, h)
      ..quadraticBezierTo(w * .44, h * .56, 0, h / 2)
      ..quadraticBezierTo(w * .44, h * .44, w / 2, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = color..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.color != color;
}

/// Kennzeichen vor einem Punkt aus „Das Wichtigste“ (Frist, Termin, Betrag, Zu tun, Info)
class _KeyTag extends StatelessWidget {
  const _KeyTag({required this.kind});

  final String kind;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (label, fg, bg) = switch (kind) {
      'deadline' => (tr('Frist'), const Color(0xFFA3361F), const Color(0xFFFBE3DC)),
      'date' => (tr('Termin'), const Color(0xFF2A5BB5), const Color(0xFFE3ECFB)),
      'amount' => (tr('Betrag'), const Color(0xFF8A6420), const Color(0xFFF6ECD6)),
      'todo' => (tr('Zu tun'), const Color(0xFF2F7A43), const Color(0xFFE2F3E6)),
      _ => (tr('Info'), k.sub, k.border),
    };
    return Container(
      constraints: const BoxConstraints(minWidth: 64),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: dark ? fg.withValues(alpha: .22) : bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label.toUpperCase(),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .4, color: dark ? Colors.white : fg)),
    );
  }
}

/// Öffnen einer Mail (Handy): kurzes Einblenden mit leichtem Heranzoomen statt seitlichem Hereinschieben.
/// Bei einem Überblenden fällt ein einzelnes verspätetes Bild kaum auf – beim schnellen Seitwärtsschieben
/// sieht man jedes als Ruckeln. Zurück: Pfeil oben, Wischen vom linken Rand oder Zurück-Taste.
PageRoute<void> mailRoute(Widget page) => PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => _EdgeSwipeBack(child: page),
      transitionsBuilder: (_, animation, __, child) {
        final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween<double>(begin: .965, end: 1).animate(a), child: child),
        );
      },
    );

/// Dieselbe Animation für alle Seiten der App (Kontakte, Kalender, Zusagen, Einstellungen …):
/// statt seitlich hereinzuschieben kurz einblenden mit leichtem Heranzoomen; Wischen vom linken Rand geht zurück.
class FadeZoomPageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeZoomPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: a,
      child: ScaleTransition(
        scale: Tween<double>(begin: .965, end: 1).animate(a),
        child: route.isFirst ? child : _EdgeSwipeBack(child: child),
      ),
    );
  }
}

/// Vom linken Rand nach rechts wischen schließt die Mail (wie bisher unter iOS gewohnt)
class _EdgeSwipeBack extends StatefulWidget {
  const _EdgeSwipeBack({required this.child});
  final Widget child;

  @override
  State<_EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<_EdgeSwipeBack> {
  double? _start;
  double _dx = 0;

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      widget.child,
      // schmaler Streifen am linken Rand – der Rest der Mail (Links, waagrechtes Scrollen) bleibt frei
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: 22,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (d) {
            _start = d.globalPosition.dx;
            _dx = 0;
          },
          onHorizontalDragUpdate: (d) {
            if (_start != null) _dx = d.globalPosition.dx - _start!;
          },
          onHorizontalDragEnd: (d) {
            final go = _dx > 70 || (d.primaryVelocity ?? 0) > 500;
            _start = null;
            if (go) Navigator.of(context).maybePop();
          },
        ),
      ),
    ]);
  }
}
