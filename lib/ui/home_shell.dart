import 'whats_new.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../services/default_mail_app.dart';
import '../services/home_widgets.dart';
import '../services/mailto_links.dart';
import '../services/share_inbox.dart';
import '../state/app_controller.dart';
import 'actions.dart';
import 'dialog_actions.dart';
import 'composer_screen.dart';
import 'contact_detail.dart';
import 'contacts_screen.dart';
import 'vault_screen.dart';
import 'commitments_screen.dart';
import 'attachments_screen.dart';
import 'chapar_screen.dart';
import '../calendar/calendar_view.dart';
import 'message_list.dart';
import 'message_view.dart';
import 'recap_card.dart';
import 'search_screen.dart';
import 'kit.dart';
import 'sidebar.dart';
import 'style.dart';
import '../l10n/tr.dart';

/// Adaptives Grundlayout:
///  * breit (Desktop/Tablet quer): Seitenleiste | Liste | Lesebereich
///  * mittel: Liste | Lesebereich, Seitenleiste im Drawer
///  * schmal (Handy): Liste mit schwebender Leiste, Nachricht als eigene Seite
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static const wideBreakpoint = 1100.0;
  static const mediumBreakpoint = 720.0;

  /// Liste und Mail nebeneinander? Am Handy (auch quer) nie – sonst wird die Liste zu schmal
  static bool split(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if ((Platform.isIOS || Platform.isAndroid) && size.shortestSide < 600) return false;
    return size.width >= mediumBreakpoint;
  }

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _fab = FabScrollState();
  late final AppLifecycleListener _lifecycle;
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _listenerAttached = false;
  StreamSubscription<MessageRef>? _noteSub;
  StreamSubscription<Uri?>? _widgetSub;
  StreamSubscription<SharedToAngaro>? _shareSub;
  StreamSubscription<MailtoRequest>? _mailtoSub;

  /// Gelegentlich fragen, ob Angaro Standard-Mail-App werden soll (Regeln in default_mail_app.dart)
  Future<void> _askDefaultMail() async {
    if (!mounted) return;
    final c = AppScope.read(context);
    final store = c.store;
    if (c.accounts.isEmpty || !DefaultMailApp.due(store, now: DateTime.now())) return;
    String? other;
    String? package;
    if (Platform.isAndroid) {
      final s = await DefaultMailApp.status();
      // Angaro schon Standard oder keine App fest eingestellt (Android fragt dann selbst) → später wieder prüfen
      if (s.isDefault != false) return DefaultMailApp.later(store);
      other = s.label;
      package = s.package;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final text = Platform.isIOS
        ? tr('Dann öffnen E-Mail-Links aus anderen Apps direkt in Angaro. Tippe in den Einstellungen auf „E-Mail“ und wähle Angaro.')
        : tr('E-Mail-Links öffnen derzeit in {app}. Tippe in den Einstellungen von {app} auf „Standardmäßig öffnen“ → „Standardeinstellungen löschen“. Beim nächsten E-Mail-Link wählst du Angaro und „Immer“.')
            .replaceAll('{app}', other ?? '');
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Angaro als Standard-Mail-App?')),
        content: Text(text),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'never'), child: Text(tr('Nicht mehr fragen'))),
          TextButton(onPressed: () => Navigator.pop(ctx, 'later'), child: Text(tr('Später'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'open'), child: Text(tr('Zu den Einstellungen'))),
        ])],
      ),
    );
    switch (choice) {
      case 'never':
        DefaultMailApp.never(store);
      case 'open':
        // iOS kann nicht prüfen, ob es geklappt hat → nicht mehr fragen; Android prüft beim nächsten Mal selbst
        if (Platform.isIOS) {
          DefaultMailApp.never(store);
        } else {
          DefaultMailApp.later(store);
        }
        await DefaultMailApp.openSettings(package: package);
      default:
        DefaultMailApp.later(store);
    }
  }

  /// mailto:-Link aus einer anderen App (Angaro als Standard-Mail-App)
  void _onMailto(MailtoRequest r) {
    if (!mounted || AppScope.read(context).accounts.isEmpty) return;
    ComposerScreen.open(context, prefillTo: r.to, prefillCc: r.cc, prefillBcc: r.bcc, prefillSubject: r.subject,
        prefillBody: r.body == null ? null : '${r.body}\n');
  }

  /// Widget am Home-Bildschirm angetippt: Mail, Posteingang, Schreiben, Kalender oder neuer Termin
  void _onShared(SharedToAngaro r) {
    if (!mounted || AppScope.read(context).accounts.isEmpty) return;
    ComposerScreen.open(context, prefillAttachments: r.attachments, prefillBody: r.text == null ? null : '${r.text}\n', prefillSubject: r.subject);
  }

  void _onWidgetTap(Uri? uri) {
    final tap = HomeWidgets.parse(uri);
    if (tap == null || !mounted) return;
    final c = AppScope.read(context);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    void calendar() {
      if (wide) {
        c.setPage('calendar');
      } else {
        Navigator.of(context).popUntil((r) => r.isFirst);
        CalendarScreen.open(context);
      }
    }

    switch (tap.action) {
      case WidgetAction.mail:
        unawaited(c.openFromNotification(tap.ref!));
      case WidgetAction.inbox:
        Navigator.of(context).popUntil((r) => r.isFirst);
        c.setPage('mail');
        c.select(const InboxSelection());
      case WidgetAction.compose:
        ComposerScreen.open(context);
      case WidgetAction.calendar:
        calendar();
      case WidgetAction.newEvent:
        c.pendingNewEvent = true;
        calendar();
    }
  }

  void _openFromNote(MessageRef ref) {
    if (!mounted) return;
    final c = AppScope.read(context);
    if (c.pendingNotificationOpen != ref) return; // schon erledigt
    c.pendingNotificationOpen = null;
    if (HomeShell.split(context)) return; // Lesebereich daneben zeigt sie
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst);
    nav.push(mailRoute(MessageScreen(messageRef: ref)));
  }

  static bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final c = AppScope.read(context);
        c.setFocused(true);
        c.setForeground(true);
      },
      // Desktop: Fenster im Hintergrund → neue Mails wieder melden (wie der Webmailer bei inaktivem Tab)
      onInactive: () => AppScope.read(context).setFocused(false),
      onPause: () {
        final c = AppScope.read(context);
        c.setForeground(false);
        // Mobil übernimmt der Hintergrund-Abruf; Verbindungen schließen spart Akku.
        if (_isMobile) unawaited(c.service.stopWatching());
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_listenerAttached) {
      _listenerAttached = true;
      final c = AppScope.read(context);
      _errors = c.errors;
      c.errors.addListener(_showError);
      // Angetippte Benachrichtigung → genau diese Mail öffnen (am Handy als eigene Seite)
      _noteSub = c.notificationOpens.listen(_openFromNote);
      final pending = c.pendingNotificationOpen;
      if (pending != null) WidgetsBinding.instance.addPostFrameCallback((_) => _openFromNote(pending));
      _widgetSub = HomeWidgets.taps.listen(_onWidgetTap);
      // „Was ist neu“ nach einem Update (einmal je Version auf diesem Gerät)
      Future<void>.delayed(const Duration(seconds: 2), () { if (mounted) WhatsNewDialog.maybeShow(context); });
      unawaited(HomeWidgets.initialTap().then((u) {
        if (u != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onWidgetTap(u));
      }));
      // Teilen-Menü anderer Apps → neue Mail mit Anhängen
      _shareSub = ShareInbox.stream.listen(_onShared);
      _mailtoSub = MailtoLinks.stream.listen(_onMailto);
      unawaited(MailtoLinks.initial().then((r) {
        if (r != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onMailto(r));
      }));
      unawaited(ShareInbox.initial().then((r) {
        if (r != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onShared(r));
      }));
      // Angaro als Standard-Mail-App? Kurz nach dem Start, damit nichts anderes überdeckt wird
      if (DefaultMailApp.supported) {
        unawaited(Future<void>.delayed(const Duration(seconds: 3), _askDefaultMail));
      }
    }
  }

  /// Fehler-Meldungen des Controllers (beim Schließen wieder abmelden – sonst ruft er eine tote Seite auf)
  ValueNotifier<String?>? _errors;

  void _showError() {
    if (!mounted) return; // vor context: nach dispose wirft context
    final c = AppScope.read(context);
    final msg = c.errors.value;
    if (msg == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
    c.errors.value = null;
  }

  @override
  void dispose() {
    _errors?.removeListener(_showError);
    _noteSub?.cancel();
    _widgetSub?.cancel();
    _shareSub?.cancel();
    _mailtoSub?.cancel();
    _fab.dispose();
    _lifecycle.dispose();
    super.dispose();
  }

  void _compose() => ComposerScreen.open(context);

  // Spaltenbreiten (mit der Maus ziehbar, bleiben gespeichert)
  double _sideW = 264;
  double _listW = 400;
  bool _widthsLoaded = false;

  void _loadWidths() {
    if (_widthsLoaded) return;
    _widthsLoaded = true;
    final store = AppScope.read(context).store;
    _sideW = double.tryParse(store.kvGet('ui.sideWidth') ?? '') ?? _sideW;
    _listW = double.tryParse(store.kvGet('ui.listWidth') ?? '') ?? _listW;
    _sideCollapsed = store.kvGet('ui.sideCollapsed') == '1';
  }

  /// Seitenleiste eingeklappt (nur Symbole) – bleibt gespeichert
  bool _sideCollapsed = false;
  static const _railW = 64.0;

  void _toggleSide() {
    setState(() => _sideCollapsed = !_sideCollapsed);
    AppScope.read(context).store.kvSet('ui.sideCollapsed', _sideCollapsed ? '1' : null);
  }

  double _listMin = 340;

  // Kontakte und Tresor in den Spalten (wie im Webmailer): Auswahl rechts im Lesebereich
  String? _contactId;
  bool _contactNew = false;
  (String, Map<String, Object?>)? _vaultMail;

  Widget _contactsPage(AppController c, double listW, double width) {
    final contact = _contactId == null ? null : c.contacts.where((x) => x.id == _contactId).firstOrNull;
    return Row(children: [
      SizedBox(
        width: listW,
        child: ContactsHost(
          onOpen: (x, {bool isNew = false}) => setState(() {
            _contactId = x?.id;
            _contactNew = isNew;
          }),
          child: const ContactsScreen(embedded: true),
        ),
      ),
      _Splitter(onDrag: (d) => _resize(list: d, width: width), onEnd: _saveWidths, line: true),
      Expanded(
        child: contact != null && !_contactNew
            ? ContactPage(key: ValueKey(contact.id), id: contact.id, onClose: () => setState(() => _contactId = null))
            : _contactNew
            ? ContactEditScreen(
                key: const ValueKey('new'),
                onDone: () => setState(() {
                  _contactId = null;
                  _contactNew = false;
                }),
              )
            : EmptyReader(text: tr('Wähle einen Kontakt aus.')),
      ),
    ]);
  }

  Widget _vaultPage(double listW, double width) {
    final open = _vaultMail;
    return Row(children: [
      SizedBox(
        width: listW,
        child: VaultHost(
          onOpen: (id, item) => setState(() => _vaultMail = (id, item)),
          onLocked: () => setState(() => _vaultMail = null),
          child: const VaultScreen(embedded: true),
        ),
      ),
      _Splitter(onDrag: (d) => _resize(list: d, width: width), onEnd: _saveWidths, line: true),
      Expanded(
        child: open != null
            ? VaultMail(key: ValueKey(open.$1), id: open.$1, item: open.$2, onDone: () => setState(() => _vaultMail = null))
            : EmptyReader(text: tr('Wähle eine Mail im Tresor aus.')),
      ),
    ]);
  }

  ChaparMail? _chaparMail;
  int _chaparRev = 0;

  Widget _chaparPage(String aliasId, double listW, double width) {
    final open = _chaparMail;
    return Row(children: [
      SizedBox(
        width: listW,
        child: ChaparScreen(
          key: ValueKey('$aliasId#$_chaparRev'),
          aliasId: aliasId,
          onOpenMail: (m) async {
            setState(() => _chaparMail = m);
            return false;
          },
        ),
      ),
      _Splitter(onDrag: (d) => _resize(list: d, width: width), onEnd: _saveWidths, line: true),
      Expanded(
        child: ReaderPane(
          child: open != null
              ? ChaparMailScreen(key: ValueKey(open.id), mail: open, onDeleted: () {
                  setState(() {
                    _chaparMail = null;
                    _chaparRev++;
                  });
                  AppScope.read(context).loadChapar();
                })
              : EmptyReader(text: tr('Keine Nachricht ausgewählt')),
        ),
      ),
    ]);
  }

  void _resize({double side = 0, double list = 0, required double width}) {
    setState(() {
      _sideW = (_sideW + side).clamp(200.0, 380.0);
      // Lesebereich behält mindestens 420 px
      final sideNow = width >= HomeShell.wideBreakpoint ? (_sideCollapsed ? _railW : _sideW) : 0;
      final maxList = _listMin > 720 ? _listMin : (width - sideNow - 420).clamp(_listMin, 720.0).toDouble();
      _listW = (_listW + list).clamp(_listMin, maxList).toDouble();
    });
  }

  void _saveWidths() {
    final store = AppScope.read(context).store;
    store.kvSet('ui.sideWidth', _sideW.round().toString());
    store.kvSet('ui.listWidth', _listW.round().toString());
  }

  MessageSummary? _open(AppController c) {
    final ref = c.openMessage;
    return ref == null ? null : c.store.message(ref);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    _loadWidths();
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= HomeShell.wideBreakpoint;
    final medium = HomeShell.split(context);

    final look = c.appearance.palette == 'custom' ? c.appearance : null;
    final list0 = MessageList(
      onOpen: (ref) {
        // Entwürfe öffnen direkt zum Weiterschreiben
        if (c.store.folderByRole(ref.accountId, FolderRole.drafts)?.path == ref.folderPath) {
          c.service.content(ref).then((m) {
            if (context.mounted) ComposerScreen.open(context, draft: m);
          }).catchError((Object e) {
            c.open(ref);
          });
          return;
        }
        if (!medium) {
          unawaited(_openOnPhone(c, ref));
          return;
        }
        c.open(ref);
      },
      onMenu: wide ? null : () => _scaffold.currentState?.openDrawer(),
      bottomPadding: medium ? 24 : 96,
    );
    final list = _col(context, list0, look?.mid);
    Widget reader() => _col(context, _reader(c.openMessage), look?.right);

    // Grenzen dürfen sich nie überkreuzen (schmale Bildschirme: width * 0.6 < 300)
    _listMin = messageListMinWidth(context);
    // Lesebereich hat Vorrang: auf kleinen Laptops bekommt die Liste nur, was übrig bleibt
    // (Lesebereich mindestens 520 px), höchstens 720 px
    final sideNow = wide ? (_sideCollapsed ? _railW : _sideW) : 0.0;
    // Liste höchstens 42 % des Platzes neben der Seitenleiste – auf Laptops bleibt der Lesebereich breit
    // Nie mit vertauschten Grenzen begrenzen (z. B. sehr breite Zusagen-Pillen, Fenster gerade im Aufbau)
    double fit(double v, double lo, double hi) => !v.isFinite || hi < lo ? lo : v.clamp(lo, hi).toDouble();
    final share = fit((width - sideNow) * 0.42, _listMin, 720.0 < _listMin ? _listMin : 720.0);
    final maxW = fit(width - sideNow - 520, _listMin, wide ? share : fit(width * 0.6, _listMin, 720.0 < _listMin ? _listMin : 720.0));
    final listW = fit(_listW, _listMin, maxW);
    final body = wide
        ? Row(children: [
            if (_sideCollapsed)
              SizedBox(width: _railW, child: SidebarRail(onExpand: _toggleSide))
            else ...[
              SizedBox(width: _sideW, child: Sidebar(onCollapse: _toggleSide)),
              _Splitter(onDrag: (d) => _resize(side: d, width: width), onEnd: _saveWidths),
            ],
            // Reiter Kalender und Zusagen (wie im Webmailer) ersetzen Liste und Lesebereich
            if (c.page == 'calendar')
              const Expanded(child: CalendarView())
            else if (c.page == 'contacts')
              Expanded(child: _contactsPage(c, listW, width))
            else if (c.page == 'vault')
              Expanded(child: _vaultPage(listW, width))
            else if (c.page == 'commitments')
              Expanded(child: CommitmentsView(listWidth: listW))
            else if (c.page == 'attachments')
              Expanded(child: AttachmentsScreen(embedded: true, listWidth: listW))
            else if (c.page == 'chapar' && c.chaparOpen != null)
              Expanded(child: _chaparPage(c.chaparOpen!, listW, width))
            else ...[
              SizedBox(width: listW, child: list),
              _Splitter(onDrag: (d) => _resize(list: d, width: width), onEnd: _saveWidths, line: true),
              Expanded(child: reader()),
            ],
          ])
        : medium
            ? Row(children: [
                SizedBox(width: listW, child: list),
                _Splitter(onDrag: (d) => _resize(list: d, width: width), onEnd: _saveWidths, line: true),
                Expanded(child: reader()),
              ])
            : list;

    final open = _open(c);
    return ComposeHost(child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _compose,
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): _compose,
        const SingleActivator(LogicalKeyboardKey.f5): () => c.refresh(),
        const SingleActivator(LogicalKeyboardKey.keyR, meta: true): () => c.refresh(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => SearchScreen.open(context),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () => SearchScreen.open(context),
        if (open != null) ...{
          // E = Erledigt, H = Später (wie bei gängigen Mail-Apps)
          const SingleActivator(LogicalKeyboardKey.keyE): () => MailActions.done(context, open),
          const SingleActivator(LogicalKeyboardKey.keyH): () => MailActions.snooze(context, open),
          const SingleActivator(LogicalKeyboardKey.delete): () => MailActions.delete(context, open),
          const SingleActivator(LogicalKeyboardKey.backspace, meta: true): () => MailActions.delete(context, open),
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: _scaffold,
          drawer: wide ? null : const Drawer(shape: RoundedRectangleBorder(), child: Sidebar()),
          body: NotificationListener<ScrollNotification>(onNotification: _fab.onScroll, child: _statusStrip(context, wide, body)),
          // Handy/Tablet: „Schreiben“ in der Primärfarbe (am Desktop in der Seitenleiste); beim Scrollen nur der Stift
          floatingActionButton: wide
              ? null
              : ValueListenableBuilder<bool>(
                  valueListenable: _fab,
                  builder: (context, small, _) =>
                      ShrinkFab(icon: Icons.edit_outlined, label: tr('Schreiben'), small: small, onPressed: _compose),
                ),
        ),
      ),
    ));
  }

  bool _opening = false;

  /// Handy: Mail erst fertig laden (Ladeanzeige über der Liste), dann die Seite hereingleiten lassen –
  /// so baut sich während des Übergangs nichts mehr auf
  Future<void> _openOnPhone(AppController c, MessageRef ref) async {
    if (_opening) return;
    _opening = true;
    listScrolling.value = true; // Neuladen und Abgleich warten
    OverlayEntry? loader;
    // kurze Ladezeit (Mail schon auf dem Gerät): keine aufblitzende Anzeige
    final show = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      loader = OverlayEntry(builder: (_) => const _OpenLoader());
      Overlay.of(context).insert(loader!);
    });
    final remote = c.loadRemoteImages;
    try {
      preloadedContent[(ref, remote)] = await c.service.content(ref, allowRemote: remote).timeout(const Duration(seconds: 15));
    } catch (_) {
      // Fehler zeigt die Mail-Seite selbst an
    }
    show.cancel();
    loader?.remove();
    _opening = false;
    if (!mounted) {
      listScrolling.value = false;
      return;
    }
    final route = mailRoute(MessageScreen(messageRef: ref));
    Navigator.of(context).push(route);
    final anim = route.animation;
    if (anim != null) {
      void l(AnimationStatus st) {
        listScrolling.value = st == AnimationStatus.forward || st == AnimationStatus.reverse;
        if (st == AnimationStatus.dismissed) anim.removeStatusListener(l);
      }
      anim.addStatusListener(l);
    } else {
      listScrolling.value = false;
    }
    c.open(ref);
  }

  /// iPad (breite Ansicht): Die Statusleiste (Uhrzeit, Akku) hat eine einzige Textfarbe für die ganze Breite.
  /// Über der dunklen Seitenleiste wäre dunkle Schrift kaum lesbar – daher ein durchgehender Streifen in der
  /// Farbe der Seitenleiste mit heller Schrift.
  Widget _statusStrip(BuildContext context, bool wide, Widget body) {
    final top = MediaQuery.paddingOf(context).top;
    if (!wide || top <= 0 || !Platform.isIOS) return body;
    final k = AngaroColors.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Column(children: [
        Container(height: top, color: k.side),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: body)),
      ]),
    );
  }

  /// Eigene Spaltenfarbe (Design → Eigene Farben, Pro): Theme mit eigenen Flächen- und Schriftfarben
  Widget _col(BuildContext context, Widget child, String? hex) {
    final argb = hex == null ? null : int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    if (argb == null || hex!.length != 7) return child;
    final theme = Theme.of(context);
    final k = AngaroColors.of(context).column(Color(0xFF000000 | argb), dark: theme.brightness == Brightness.dark);
    return Theme(
      data: theme.copyWith(
        extensions: [k],
        colorScheme: theme.colorScheme.copyWith(surface: k.pane, onSurface: k.text, onSurfaceVariant: k.sub, surfaceContainerLow: k.chip, surfaceContainer: k.chip),
        scaffoldBackgroundColor: k.pane,
        canvasColor: k.pane,
      ),
      child: ColoredBox(color: k.pane, child: DefaultTextStyle.merge(style: TextStyle(color: k.text), child: child)),
    );
  }

  Widget _reader(MessageRef? ref) => ref == null
      ? const EmptyReader()
      : MessageView(key: ValueKey(ref), messageRef: ref);
}

class EmptyReader extends StatelessWidget {
  const EmptyReader({super.key, this.text, this.hints = true});

  /// Tastatur-Hinweis zeigen (am Handy ohne Tastatur nicht)
  final bool hints;

  /// Andere Bereiche (Kontakte, Tresor): eigener Hinweis statt „Keine Nachricht ausgewählt“
  final String? text;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    // Monatsrückblick (erste 7 Tage im Monat, bis weggeklickt) statt „Keine Nachricht ausgewählt“
    final recap = text == null ? AppScope.of(context).recap : null;
    if (recap != null) {
      return ColoredBox(color: k.pane, child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: RecapCard(r: recap))));
    }
    return ColoredBox(
      color: k.pane,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Image.asset('assets/brand/angaro-bote.webp', width: 220),
          const SizedBox(height: 16),
          Text(text ?? tr('Keine Nachricht ausgewählt'), style: TextStyle(color: k.sub, fontSize: 17)),
          if (text == null && hints) ...[
            const SizedBox(height: 18),
            Text(tr('E = Erledigt · H = Später'), style: TextStyle(fontSize: 12.5, color: k.sub)),
          ],
        ]),
      ),
    );
  }
}

/// Ziehbarer Spaltentrenner (Desktop/Tablet): Mauszeiger ↔, Doppelpfeil beim Ziehen.
class _Splitter extends StatefulWidget {
  const _Splitter({required this.onDrag, required this.onEnd, this.line = false});

  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;
  final bool line;

  @override
  State<_Splitter> createState() => _SplitterState();
}

class _SplitterState extends State<_Splitter> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final active = _hover;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => widget.onEnd(),
        child: SizedBox(
          width: 7,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: active ? 3 : 1,
              color: active ? a.accent : (widget.line ? a.border : Colors.transparent),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ladeanzeige beim Öffnen einer Mail (Handy): leicht abgedunkelt, Tippen gesperrt
class _OpenLoader extends StatelessWidget {
  const _OpenLoader();

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return AbsorbPointer(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: .06),
        child: Center(
          child: Container(
            width: 64,
            height: 64,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(18), boxShadow: softShadow(context)),
            child: CircularProgressIndicator(strokeWidth: 2.4, color: k.accent),
          ),
        ),
      ),
    );
  }
}

