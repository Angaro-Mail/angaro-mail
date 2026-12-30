import 'dart:async';

import 'dart:io';

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'actions.dart';
import 'composer_screen.dart';
import 'drag_state.dart';
import 'contacts_screen.dart';
import 'format.dart';
import 'search_screen.dart';
import '../services/haptics.dart';
import '../services/update_check.dart';
import 'briefing_card.dart';
import 'home_shell.dart';
import 'recap_card.dart';
import 'kit.dart';
import 'pro_screen.dart';
import 'style.dart';
import 'move_dialog.dart';
import '../state/fresh_mail.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';


/// Die Hauptliste: großer Titel, Bereiche, "Wartet auf Antwort" und Karten.
class MessageList extends StatefulWidget {
  const MessageList({super.key, required this.onOpen, this.onMenu, this.bottomPadding = 24});

  final void Function(MessageRef ref) onOpen;

  /// Öffnet die Ordnerliste (Drawer); null = Ordner sind dauerhaft sichtbar.
  final VoidCallback? onMenu;

  /// Platz für die schwebende Leiste auf dem Handy.
  final double bottomPadding;

  @override
  State<MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<MessageList> {
  final _scroll = ScrollController();
  // Suchfeld oben filtert direkt die Liste (keine eigene Seite)
  final _filter = TextEditingController();
  String _q = '';

  /// Unterhaltungen: aufgeklappte (Konto + Betreff ohne Re:/AW:)
  final Set<String> _openThreads = {};

  /// Zuletzt gebaute Zeilen (Mail, Merkmale, Widget) – unverändert → kein Neuaufbau
  final _rows = <MessageRef, (MessageSummary, int, Widget)>{};

  static bool _matches(MessageSummary m, String q) {
    bool has(String? v) => v != null && v.toLowerCase().contains(q);
    return has(m.subject) || has(m.from.name) || has(m.from.email) || has(m.preview) ||
        m.to.any((a) => has(a.name) || has(a.email));
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) AppScope.read(context).loadMore();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final sel = c.selection;
    final q = _q.trim().toLowerCase();
    final messages = q.isEmpty ? c.messages : c.messages.where((m) => _matches(m, q)).toList();
    final isInbox = sel is InboxSelection;
    final showAccount = c.accounts.length > 1 && !(sel is InboxSelection && sel.accountId != null);
    // Design → „Kompakte Mail-Liste“ aus: Vorschauzeile unter dem Betreff
    final preview = !c.appearance.compact;
    // Design → „Unterhaltungen zusammenfassen“: gleicher Betreff im selben Konto = eine Zeile (neueste oben, Rest aufklappbar)
    final threads = <MessageRef, ({String key, int count, bool child})>{};
    var shown = messages;
    if (c.appearance.threads && sel is! AwaitingSelection && sel is! ScheduledSelection) {
      final groups = <String, List<MessageSummary>>{};
      for (final m in messages) {
        if (c.isPinned(m)) continue;
        final s = threadSubject(m.subject);
        if (s.isEmpty) continue;
        (groups['${m.accountId}\u0000$s'] ??= []).add(m);
      }
      for (final e in groups.entries) {
        if (e.value.length < 2) continue;
        for (var i = 0; i < e.value.length; i++) {
          threads[e.value[i].ref] = (key: e.key, count: e.value.length, child: i > 0);
        }
      }
      if (threads.isNotEmpty) {
        shown = [
          for (final m in messages)
            if (threads[m.ref] case final t?)
              if (!t.child) ...[
                m,
                if (_openThreads.contains(t.key)) ...groups[t.key]!.skip(1),
              ] else ...[]
            else
              m,
        ];
      }
    }

    return AngaroBackdrop(child: Material(
      color: Colors.transparent,
      child: SafeArea(
        bottom: false,
        // Kopfzeile fest oben (wie bei Kontakten, Zusagen und Kalender) – nur die Liste darunter scrollt
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Header(
              filter: _filter,
              onFilter: (v) => setState(() => _q = v),
              onMenu: widget.onMenu,
              pills: isInbox || (sel is FolderSelection && !c.isDraftsFolder(sel.accountId, sel.path)) ? _KindPills(selection: sel) : null),
          Expanded(
        // Herunterziehen: kurz vibrieren und abrufen – ohne eigenen Kreis in der Mitte (rechts oben dreht sich schon einer)
        child: RefreshIndicator(
          color: Colors.transparent,
          backgroundColor: Colors.transparent,
          elevation: 0,
          onRefresh: () async {
            Haptics.tap();
            unawaited(c.refresh());
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth == 0) {
                if (n is ScrollStartNotification) listScrolling.value = true;
                if (n is ScrollEndNotification) listScrolling.value = false;
              }
              return false;
            },
            child: CustomScrollView(
            controller: _scroll,
            // Zeilen schon vorab aufbauen (rund zwei Bildschirme), nicht erst, wenn sie ins Bild rutschen
            cacheExtent: 1600,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              // Neue Version (iPhone/iPad/Android; am Computer in der Seitenleiste)
              if (isInbox && sel.kind == MailKind.all && (Platform.isIOS || Platform.isAndroid))
                SliverToBoxAdapter(child: _UpdateStrip(store: c.store)),
              // KI-Tagesbriefing (Pro, wie im Webmailer)
              if (isInbox && sel.kind == MailKind.all && c.has(Extension.ai))
                const SliverToBoxAdapter(child: BriefingCard()),
              if (isInbox && sel.kind == MailKind.all && c.birthdayStrip.isNotEmpty)
                SliverToBoxAdapter(child: _BirthdayStrip(items: c.birthdayStrip, onDismiss: c.hideBirthdays)),
              // Monatsrückblick am Handy (ohne Lesebereich) über der Liste
              if (isInbox && sel.kind == MailKind.all && c.recap != null && !HomeShell.split(context))
                SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 4), child: Center(child: RecapCard(r: c.recap!)))),
              // Sender Guard (Pro): wartende Mails unbekannter Absender
              if (isInbox && sel.kind == MailKind.all && c.guardWaiting > 0)
                SliverToBoxAdapter(child: _GuardStrip(count: c.guardWaiting)),
              if (isInbox && sel.kind == MailKind.all && c.awaiting.isNotEmpty)
                SliverToBoxAdapter(child: _AwaitingStrip(items: c.awaiting)),
              if (sel is ScheduledSelection)
                c.scheduled.isEmpty
                    ? SliverFillRemaining(hasScrollBody: false, child: _EmptyState(selection: sel, syncing: false))
                    : SliverPadding(
                        padding: EdgeInsets.fromLTRB(12, 4, 12, widget.bottomPadding),
                        sliver: SliverList.separated(
                          itemCount: c.scheduled.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => _ScheduledCard(mail: c.scheduled[i]),
                        ),
                      )
              else if (c.messages.isEmpty)
                SliverFillRemaining(hasScrollBody: false, child: _EmptyState(selection: sel, syncing: c.isSyncing))
              else if (messages.isEmpty)
                SliverToBoxAdapter(child: _NoMatches(query: _q.trim()))
              else
                SliverPadding(
                  padding: AngaroColors.of(context).calm
                      ? EdgeInsets.fromLTRB(0, 4, 0, c.loadingMore ? 0 : widget.bottomPadding)
                      : EdgeInsets.fromLTRB(12, 10, 12, c.loadingMore ? 0 : widget.bottomPadding),
                  sliver: _AnimatedMessages(
                    // neuer Ordner/Filter: ohne Animation neu aufbauen
                    scope: '${c.title}|${c.subtitle}|${sel.runtimeType}|$q',
                    messages: shown,
                    itemBuilder: (context, m) {
                      final th = threads[m.ref];
                      final i = sel is AwaitingSelection ? c.messages.indexOf(m) : -1;
                      // Unveränderte Zeile: dasselbe Widget zurückgeben – Flutter baut sie dann nicht neu auf.
                      // Sonst baute jede Änderung irgendwo in der App (Abgleich, Zähler) alle Zeilen neu.
                      final awaitingItem = sel is AwaitingSelection && i >= 0 && i < c.awaiting.length ? c.awaiting[i] : null;
                      final now = DateTime.now();
                      final sig = Object.hashAll([
                        // was die Zeile zeigt
                        m.subject, m.from.label, m.from.email, m.to.isEmpty ? null : m.to.first.label, m.date, m.isSeen, m.isFlagged,
                        m.isAnswered, m.hasAttachments, m.snoozedUntil, m.readAt,
                        // Zustand rundherum
                        c.openMessage == m.ref, c.picked.contains(m.ref), c.picking,
                        showAccount ? c.account(m.accountId)?.colorValue : null, awaitingItem?.days, c.isPinned(m),
                        c.showLogos, c.showContactPhotos, Tr.lang, now.day, now.hour == 0, preview, m.preview,
                        th?.count, th?.child, th != null && _openThreads.contains(th.key),
                      ]);
                      final hit = _rows[m.ref];
                      if (hit != null && hit.$2 == sig) return hit.$3;
                      if (_rows.length > 3000) _rows.clear();
                      final card = MessageCard(
                        message: m,
                        selected: c.openMessage == m.ref,
                        accountColor: showAccount ? c.account(m.accountId)?.colorValue : null,
                        awaiting: awaitingItem,
                        onTap: () => widget.onOpen(m.ref),
                        picked: c.picked.contains(m.ref),
                        picking: c.picking,
                        onPick: (range) => c.togglePick(m.ref, range: range),
                        preview: preview,
                        threadCount: th?.count,
                        threadChild: th?.child ?? false,
                        threadOpen: th != null && _openThreads.contains(th.key),
                        onThread: th == null
                            ? null
                            : () => setState(() => _openThreads.contains(th.key) ? _openThreads.remove(th.key) : _openThreads.add(th.key)),
                      );
                      // Antworten einer aufgeklappten Unterhaltung: eingerückt, mit Linie in der Akzentfarbe
                      final Widget row = th != null && th.child ? _ThreadIndent(child: card) : card;
                      _rows[m.ref] = (m, sig, row);
                      return row;
                    },
                  ),
                ),
              if (c.messages.isNotEmpty && c.loadingMore)
                SliverPadding(
                  padding: EdgeInsets.only(bottom: widget.bottomPadding),
                  sliver: const SliverToBoxAdapter(
                    child: Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
                  ),
                ),
            ],
          ),
          ),
        ),
          ),
        ]),
      ),
    ));
  }
}

/// Suchfeld oben: keine Treffer in der Liste – Angebot, überall zu suchen
class _NoMatches extends StatelessWidget {
  const _NoMatches({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Column(children: [
        Icon(Icons.search_off_rounded, size: 36, color: k.sub),
        const SizedBox(height: 10),
        Text(tr('Keine Treffer für „{v}“', {'v': query}), textAlign: TextAlign.center, style: TextStyle(color: k.sub)),
        const SizedBox(height: 14),
        TextButton.icon(
          icon: btnIcon(context, const Icon(Icons.travel_explore_rounded, size: 18)),
          label: Text(tr('In allen Nachrichten suchen')),
          onPressed: () => SearchScreen.open(context, query: query),
        ),
      ]),
    );
  }
}

/// Mail-Liste mit sanften Übergängen: gelöschte/verschobene Mails klappen zu und die darunter rutschen
/// nach oben, neue gleiten herein. Große Wechsel (anderer Ordner, Nachladen vieler Mails) ohne Animation.
class _AnimatedMessages extends StatefulWidget {
  const _AnimatedMessages({required this.scope, required this.messages, required this.itemBuilder});

  final String scope;
  final List<MessageSummary> messages;
  final Widget Function(BuildContext, MessageSummary) itemBuilder;

  /// Per Wischen hinausgeschobene Mails (mit ihrer Zeilenhöhe): beim Entfernen nur die leere Lücke
  /// zuklappen – die Karte ist schon draußen. Ein einziger, durchgehender Zug ohne Stocken.
  static final swiped = <MessageRef, double>{};

  @override
  State<_AnimatedMessages> createState() => _AnimatedMessagesState();
}

class _AnimatedMessagesState extends State<_AnimatedMessages> {
  static const _dur = Duration(milliseconds: 320);
  var _key = GlobalKey<SliverAnimatedListState>();
  late List<MessageSummary> _shown = List.of(widget.messages);

  @override
  void didUpdateWidget(_AnimatedMessages old) {
    super.didUpdateWidget(old);
    final next = widget.messages;
    if (widget.scope != old.scope) return _reset(next);
    final nextRefs = {for (final m in next) m.ref};
    final oldRefs = {for (final m in _shown) m.ref};
    final removed = _shown.where((m) => !nextRefs.contains(m.ref)).length;
    final added = next.where((m) => !oldRefs.contains(m.ref)).length;
    if (removed == 0 && added == 0) {
      _shown = List.of(next); // nur Inhalt/Reihenfolge geändert
      return;
    }
    if (removed > 25 || added > 8) return _reset(next); // Nachladen, Abgleich vieler Mails
    final list = _key.currentState;
    if (list == null) return _reset(next);
    // 1. Entfernte zuklappen (von hinten, damit die Positionen stimmen)
    for (var i = _shown.length - 1; i >= 0; i--) {
      final m = _shown[i];
      if (nextRefs.contains(m.ref)) continue;
      _shown.removeAt(i);
      final gap = _AnimatedMessages.swiped.remove(m.ref);
      if (gap != null) {
        list.removeItem(
          i,
          (context, a) => SizeTransition(
            sizeFactor: CurvedAnimation(parent: a, curve: Curves.easeInOutCubic),
            axisAlignment: -1,
            child: SizedBox(height: gap + 4),
          ),
          duration: const Duration(milliseconds: 190),
        );
      } else {
        list.removeItem(i, (context, a) => _transition(context, m, a), duration: _dur);
      }
    }
    // 2. Neue an ihrer Stelle einblenden; Reihenfolge danach wie geliefert
    final shownRefs = {for (final m in _shown) m.ref};
    for (var i = 0; i < next.length; i++) {
      if (shownRefs.contains(next[i].ref)) continue;
      final at = i.clamp(0, _shown.length);
      _shown.insert(at, next[i]);
      list.insertItem(at, duration: _dur);
    }
    if (_shown.length == next.length) _shown = List.of(next);
  }

  void _reset(List<MessageSummary> next) {
    _AnimatedMessages.swiped.clear();
    _key = GlobalKey<SliverAnimatedListState>();
    _shown = List.of(next);
  }

  Widget _transition(BuildContext context, MessageSummary m, Animation<double> a) {
    final curved = CurvedAnimation(parent: a, curve: Curves.easeInOutCubic);
    return SizeTransition(
      sizeFactor: curved,
      axisAlignment: -1,
      child: FadeTransition(
        opacity: curved,
        child: Padding(padding: const EdgeInsets.only(bottom: 6), child: IgnorePointer(child: widget.itemBuilder(context, m))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SliverAnimatedList(
      key: _key,
      initialItemCount: _shown.length,
      itemBuilder: (context, i, a) {
        if (i >= _shown.length) return const SizedBox.shrink();
        final m = _shown[i];
        // Ruhig: Zeilen ohne Abstand (Trennlinie in der Karte)
        final child = Padding(padding: EdgeInsets.only(bottom: AngaroColors.of(context).calm ? 0 : 6), child: widget.itemBuilder(context, m));
        // fertig gebaute Zeilen behalten (auch außerhalb des Bildschirms) – beim Zurückscrollen nichts neu aufbauen
        if (a.status == AnimationStatus.completed) return _KeepAlive(key: ValueKey(m.ref), child: child);
        final curved = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return KeyedSubtree(
          key: ValueKey(m.ref),
          child: SizeTransition(sizeFactor: curved, axisAlignment: -1, child: FadeTransition(opacity: curved, child: child)),
        );
      },
    );
  }
}

class _KeepAlive extends StatefulWidget {
  const _KeepAlive({super.key, required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Kopf wie im Webmailer: großer Titel (Fraunces), Suchfeld, Pillen.
class _Header extends StatelessWidget {
  const _Header({required this.filter, required this.onFilter, this.onMenu, this.pills});

  final TextEditingController filter;
  final ValueChanged<String> onFilter;
  final VoidCallback? onMenu;
  final Widget? pills;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final counts = c.countLine;
    final subtitle = [c.subtitle, counts].whereType<String>().join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ColumnHead(
          title: c.title,
          subtitle: subtitle,
          leading: onMenu == null ? null : IconButton(onPressed: onMenu, tooltip: tr('Ordner'), icon: Icon(Icons.menu_rounded, color: k.text)),
          busy: c.isSyncing,
          actions: [
            if (c.emptyableRole != null && !c.picking && c.messages.isNotEmpty) _EmptyFolderButton(role: c.emptyableRole!),
            // Alle als gelesen markieren – nur, wenn es Ungelesene gibt (wie im Webmailer)
            if (c.emptyableRole == null && !c.picking && c.messages.any((m) => !m.isSeen))
              RoundIconButton(
                  icon: Icons.done_all_rounded,
                  tooltip: tr('Alle als gelesen markieren'),
                  onPressed: () {
                    Haptics.tap();
                    c.markAllRead();
                  }),
            if (!c.isSyncing)
              RoundIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: tr('Jetzt abrufen'),
                  onPressed: () {
                    Haptics.tap();
                    c.refresh();
                  }),
          ],
        ),
        const SizedBox(height: 10),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (c.picking)
          const _SelectionBar()
        else ...[
        // Suchfeld: filtert die Liste direkt beim Tippen
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: filter,
          builder: (context, v, _) => SearchPill(
            hint: tr('In {v} suchen', {'v': c.title}),
            controller: filter,
            onChanged: onFilter,
            trailing: v.text.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close_rounded, size: 18, color: k.sub),
                    tooltip: tr('Leeren'),
                    onPressed: () {
                      filter.clear();
                      onFilter('');
                    },
                  ),
          ),
        ),
        if (pills != null) ...[const SizedBox(height: 10), pills!],
        ],
        ])),
      ]),
    );
  }
}

/// Papierkorb: „Alle löschen“ (endgültig) · Spam: „Alle in den Papierkorb“ – wie im Webmailer
class _EmptyFolderButton extends StatefulWidget {
  const _EmptyFolderButton({required this.role});

  final FolderRole role;

  @override
  State<_EmptyFolderButton> createState() => _EmptyFolderButtonState();
}

class _EmptyFolderButtonState extends State<_EmptyFolderButton> {
  bool _busy = false;

  Future<void> _run() async {
    final c = AppScope.read(context);
    final trash = widget.role == FolderRole.trash;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        content: Text(trash
            ? tr('Alle Mails im Papierkorb endgültig löschen? Das kann nicht rückgängig gemacht werden.')
            : tr('Alle Mails im Spam-Ordner in den Papierkorb verschieben?')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(
            style: trash ? FilledButton.styleFrom(backgroundColor: const Color(0xFFC2453A)) : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(trash ? tr('Alle löschen') : tr('Alle in den Papierkorb')),
          ),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    final n = await c.emptyCurrent();
    if (mounted) setState(() => _busy = false);
    if (n != null) {
      messenger?.showSnackBar(SnackBar(
          content: Text(trash ? tr('Papierkorb geleert') : tr('Spam in den Papierkorb verschoben')),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final trash = widget.role == FolderRole.trash;
    const red = Color(0xFFC2453A);
    final fg = trash ? red : k.text;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Material(
        color: trash ? Color.alphaBlend(red.withValues(alpha: .07), k.pane) : k.chip,
        shape: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: trash ? red.withValues(alpha: .3) : k.border)) : StadiumBorder(side: BorderSide(color: trash ? red.withValues(alpha: .3) : k.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _busy ? null : _run,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _busy
                  ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                  : Icon(Icons.delete_outline_rounded, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(trash ? tr('Alle löschen') : tr('Alle in den Papierkorb'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Mindestbreite der Liste, damit Auswahlleiste und Suche nie abgeschnitten werden
/// (Texte in der jeweiligen Sprache + 5 Schaltflächen, wie im Webmailer).
double messageListMinWidth(BuildContext context) {
  // Schmale Spalte erlaubt: die Auswahlleiste wird kompakt (6 Symbole à 40 px + Polster),
  // die Pillen werden bei Platzmangel zum Auswahlmenü
  return (MediaQuery.textScalerOf(context).scale(14) / 14 * 296).clamp(280.0, 360.0).ceilToDouble();
}

/// Massenauswahl: Anzahl, Alle auswählen, Erledigt · Verschieben · Gelesen · Löschen (wie im Webmailer)
class _SelectionBar extends StatelessWidget {
  const _SelectionBar();

  static void _toast(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 2)));

  Future<void> _move(BuildContext context) async {
    final c = AppScope.read(context);
    final list = c.pickedMessages;
    final accs = list.map((m) => m.accountId).toSet();
    if (accs.length != 1) {
      _toast(context, tr('Verschieben geht nur innerhalb eines Kontos'));
      return;
    }
    final folders = c.store.folders(accs.first).where((f) => f.selectable && !f.isSenderGuard).toList();
    final path = await showMoveDialog(context, accountId: accs.first, folders: folders, current: list.every((m) => m.folderPath == list.first.folderPath) ? list.first.folderPath : '', subtitle: moveSubtitle(list, folders));
    if (path == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final n = await c.bulk('move', path: path);
    messenger?.showSnackBar(SnackBar(
        content: Text(tr('{n} Mails verschoben', {'n': n})), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 2)));
  }

  Future<void> _run(BuildContext context, String action) async {
    final c = AppScope.read(context);
    if (action == 'delete' && !await MailActions.confirmDelete(context, c.pickedMessages)) return;
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final n = await c.bulk(action);
    final text = switch (action) {
      'done' => tr('{n} Mails erledigt', {'n': n}),
      'delete' => tr('{n} Mails gelöscht', {'n': n}),
      _ => null,
    };
    if (text != null) {
      messenger?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 2)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final list = c.pickedMessages;
    final anyUnread = list.any((m) => !m.isSeen);
    final oneAccount = list.map((m) => m.accountId).toSet().length == 1;
    // Schmale Spalte: kompakte Schaltflächen, „Alle auswählen“ als Symbol
    return LayoutBuilder(builder: (context, box) {
    final narrow = box.maxWidth < 420;
    Widget btn(IconData icon, String label, VoidCallback? onTap) => IconButton(
          tooltip: label,
          onPressed: onTap,
          visualDensity: narrow ? VisualDensity.compact : null,
          icon: Icon(icon, size: 20, color: onTap == null ? k.sub.withValues(alpha: .4) : k.text),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 2, 4, 2),
      decoration: BoxDecoration(color: k.chip, borderRadius: BorderRadius.circular(k.calm ? 8 : 999), border: Border.all(color: k.border)),
      child: Row(children: [
        btn(Icons.close_rounded, tr('Auswahl aufheben'), c.clearPicks),
        Flexible(
          child: Text(narrow ? '${c.picked.length}' : tr('{n} ausgewählt', {'n': c.picked.length}),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: k.text)),
        ),
        if (c.picked.length < c.messages.length)
          narrow
              ? btn(Icons.select_all_rounded, tr('Alle auswählen'), c.pickAll)
              : TextButton(onPressed: c.pickAll, child: Text(tr('Alle auswählen'), maxLines: 1)),
        const Spacer(),
        btn(Icons.archive_outlined, tr('Erledigt'), () => _run(context, 'done')),
        btn(Icons.drive_file_move_outline, tr('Verschieben'), oneAccount ? () => _move(context) : null),
        btn(anyUnread ? Icons.mark_email_read_outlined : Icons.mark_email_unread_outlined,
            anyUnread ? tr('Als gelesen markieren') : tr('Als ungelesen markieren'), () => _run(context, anyUnread ? 'seen' : 'unseen')),
        btn(Icons.delete_outline_rounded, tr('Löschen'), () => _run(context, 'delete')),
      ]),
    );
    });
  }
}

/// Pillen: Alle · Bestellungen · Newsletter · Rechnungen (ungelesene je Pille)
class _KindPills extends StatelessWidget {
  const _KindPills({required this.selection});

  /// Posteingang: alle Pillen · andere Ordner: nur „Alle“ und „Ungelesen“
  final MailboxSelection selection;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final folder = selection is FolderSelection;
    final current = switch (selection) {
      InboxSelection(:final kind) => kind,
      FolderSelection(:final kind) => kind,
      _ => MailKind.all,
    };
    final labels = {
      MailKind.all: tr('Alle'),
      MailKind.unread: tr('Ungelesen'),
      MailKind.flagged: tr('Markiert'),
      if (!folder) ...{
        MailKind.orders: tr('Bestellungen'),
        MailKind.newsletter: tr('Newsletter'),
        MailKind.invoices: tr('Rechnungen'),
      },
    };
    int count(MailKind k) => k == MailKind.all
        ? 0
        : folder
            ? (k == MailKind.unread ? (c.currentFolder?.unreadCount ?? 0) : 0)
            : (c.kindUnread[k] ?? 0);
    return LayoutBuilder(builder: (context, box) {
      // Passen nicht alle Pillen nebeneinander → ein Auswahlmenü (wie im Webmailer)
      final style = const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5);
      final scale = MediaQuery.textScalerOf(context);
      var need = 0.0;
      for (final e in labels.entries) {
        final tp = TextPainter(text: TextSpan(text: e.value, style: style), textDirection: TextDirection.ltr, textScaler: scale)..layout();
        need += tp.width + 26 + 6 + (count(e.key) > 0 ? 22 : 0);
      }
      if (need <= box.maxWidth) {
        return Row(children: [
          for (final e in labels.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _Pill(
                label: e.value,
                count: count(e.key),
                selected: current == e.key,
                onTap: () => c.selectKind(e.key),
              ),
            ),
        ]);
      }
      final others = labels.keys.where((x) => x != MailKind.all).fold<int>(0, (a, x) => a + count(x));
      return PillDropdown<MailKind>(
        labels: labels,
        current: current,
        count: count,
        pillCount: current == MailKind.all ? others : count(current),
        onSelected: c.selectKind,
      );
    });
  }
}

/// Pille mit Pfeil, die ein Auswahlmenü öffnet (Mail-Liste „Alle“, Zusagen)
class PillDropdown<T> extends StatelessWidget {
  const PillDropdown({super.key, required this.labels, required this.current, required this.count, required this.onSelected, this.pillCount});

  final Map<T, String> labels;
  final T current;
  final int Function(T) count;
  final ValueChanged<T> onSelected;

  /// Zahl auf der Pille selbst (Standard: die der Auswahl)
  final int? pillCount;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Align(
        alignment: Alignment.centerLeft,
        child: PopupMenuButton<T>(
          tooltip: '',
          position: PopupMenuPosition.under,
          offset: const Offset(0, 6),
          color: k.pane,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: k.border)),
          onSelected: onSelected,
          itemBuilder: (_) => [
            for (final e in labels.entries)
              PopupMenuItem<T>(
                value: e.key,
                height: 42,
                child: Row(children: [
                  SizedBox(
                    width: 22,
                    child: e.key == current ? Icon(Icons.check_rounded, size: 18, color: k.accent) : null,
                  ),
                  Expanded(
                    child: Text(e.value,
                        style: TextStyle(fontWeight: e.key == current ? FontWeight.w700 : FontWeight.w500, color: k.text, fontSize: 14)),
                  ),
                  if (count(e.key) > 0)
                    Container(
                      margin: const EdgeInsets.only(left: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: k.chip, borderRadius: BorderRadius.circular(999), border: Border.all(color: k.border)),
                      child: Text('${count(e.key)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: k.sub)),
                    ),
                ]),
              ),
          ],
          child: IgnorePointer(
            child: _Pill(
              label: labels[current] ?? labels.values.first,
              count: pillCount ?? count(current),
              selected: true,
              onTap: () {},
              trailing: Icons.expand_more_rounded,
            ),
          ),
        ),
      );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.count, required this.selected, required this.onTap, this.trailing});

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  /// Auswahlmenü: Pfeil nach unten
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final bg = selected ? k.accent : k.pane;
    final fg = selected ? k.onAccent : k.text;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(k.calm ? 8 : 999),
        border: Border.all(color: selected ? bg : k.border),
        boxShadow: k.calm ? null : selected ? [BoxShadow(color: k.accent.withValues(alpha: .35), blurRadius: 8, offset: const Offset(0, 2))] : softShadow(context),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13.5)),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Text('$count', style: TextStyle(color: fg.withValues(alpha: .8), fontWeight: FontWeight.w700, fontSize: 12.5)),
            ],
            if (trailing != null) ...[
              const SizedBox(width: 4),
              Icon(trailing, size: 18, color: fg),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Heute/morgen Geburtstag.
class _BirthdayStrip extends StatelessWidget {
  const _BirthdayStrip({required this.items, required this.onDismiss});

  final List<UpcomingBirthday> items;
  final void Function(List<UpcomingBirthday>) onDismiss;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final b = items.first;
    // mehrere am selben Tag: „Anna, Ben und Clara haben heute Geburtstag“ (ohne Alter, ohne Gratulieren)
    final same = items.where((x) => x.daysAway == b.daysAway).toList();
    final group = same.length > 1;
    final rest = items.length - (group ? same.length : 1);
    final more = rest > 0 ? tr(' und {v} weitere', {'v': rest}) : '';
    final names = group
        ? tr('{a} und {b}', {'a': same.take(same.length - 1).map((x) => x.contact.displayName).join(', '), 'b': same.last.contact.displayName})
        : '';
    final when = switch (b.daysAway) { 0 => tr('heute'), 1 => tr('morgen'), _ => tr('in {daysAway} Tagen', {'daysAway': b.daysAway}) };
    // Namen fett: Platzhalter im übersetzten Satz suchen (Stellung je Sprache verschieden)
    final groupText = tr('{names} haben {when} Geburtstag', {'when': when, 'names': '\u0000'});
    final cut = groupText.indexOf('\u0000');
    // gut sichtbar: Verlauf in der Farbwelt (Akzent → Rosa) mit Rand und weichem Schatten, wie eine Karte.
    // Wischen zeigt wie bei Mails eine Schaltfläche „Ausblenden“ (weit durchwischen blendet direkt aus).
    final hide = SwipeAction(Icons.visibility_off_outlined, tr('Ausblenden'), const Color(0xFF7B8597), () async => onDismiss(items),
        removes: true);
    // Abstand außen, damit die Wischfläche wie bei Mails nur so breit wie die Karte ist
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2), // Abstand zur Trennlinie oben
      child: SwipeActions(
      key: ValueKey('bday-${items.map((b) => '${b.contact.id}${b.daysAway}').join()}'),
      start: [hide],
      end: [hide],
      radius: 20,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          // deckend (auf der Kartenfarbe gemischt), damit beim Wischen die Schaltfläche darunter nicht durchscheint
          color: k.calm ? k.pane : null,
          gradient: k.calm ? null : LinearGradient(colors: [
            Color.alphaBlend(k.accent.withValues(alpha: .24), k.pane),
            Color.alphaBlend(const Color(0xFFE8609E).withValues(alpha: .20), k.pane),
          ]),
          border: Border.all(color: k.calm ? k.border : k.accent.withValues(alpha: .35)),
          boxShadow: k.calm ? null : [BoxShadow(color: k.accent.withValues(alpha: .18), blurRadius: 18, offset: const Offset(0, 6))],
        ),
        child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => ContactsScreen.open(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(children: [
              Text(b.isToday ? '🎂' : '🎁', style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 12),
              // Name oben, darunter etwas kleiner „hat heute Geburtstag“ / „wird morgen 36 Jahre“
              Expanded(
                child: group
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text.rich(
                          TextSpan(style: TextStyle(color: k.text, fontWeight: FontWeight.w500, fontSize: 15), children: [
                            if (cut > 0) TextSpan(text: groupText.substring(0, cut)),
                            TextSpan(text: names, style: const TextStyle(fontWeight: FontWeight.w700)),
                            TextSpan(text: cut >= 0 ? groupText.substring(cut + 1) : groupText),
                          ]),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (more.isNotEmpty)
                          Text(more.trim(), style: TextStyle(color: k.text.withValues(alpha: .78), fontWeight: FontWeight.w500, fontSize: 13)),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(b.contact.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: k.text, fontWeight: FontWeight.w700, fontSize: 15.5)),
                  const SizedBox(height: 1),
                  Text('${birthdayLine(b)}$more', maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: k.text.withValues(alpha: .78), fontWeight: FontWeight.w500, fontSize: 13)),
                ]),
              ),
              if (b.isToday && !group)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AngaroColors.of(context).accent, foregroundColor: Colors.white,
                    shape: AngaroColors.of(context).calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18), visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => congratulate(context, b.contact),
                  child: Text(tr('Gratulieren')),
                ),
            ]),
          ),
        ),
      ),
      ),
      ),
    );
  }
}

/// Neue Version im App Store / bei Google Play: Hinweis oben im Posteingang.
/// Wegwischen blendet ihn bis zur nächsten Version aus.
class _UpdateStrip extends StatelessWidget {
  const _UpdateStrip({required this.store});

  final MailStore store;

  @override
  Widget build(BuildContext context) {
    final u = UpdateCheck.instance;
    return ValueListenableBuilder<String?>(
      valueListenable: u.available,
      builder: (context, version, _) {
        if (version == null || store.kvGet('update.hidden') == u.dismissKey) return const SizedBox.shrink();
        final k = AngaroColors.of(context);
        return StatefulBuilder(builder: (context, setState) {
          if (store.kvGet('update.hidden') == u.dismissKey) return const SizedBox.shrink();
          final hide = SwipeAction(Icons.visibility_off_outlined, tr('Ausblenden'), const Color(0xFF7B8597), () async {
            store.kvSet('update.hidden', u.dismissKey);
            setState(() {});
          }, removes: true);
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
            child: SwipeActions(
              key: ValueKey('update-${u.dismissKey}'),
              start: [hide],
              end: [hide],
              radius: 20,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: k.calm ? k.pane : null,
                  gradient: k.calm ? null : LinearGradient(colors: [
                    Color.alphaBlend(k.accent.withValues(alpha: .20), k.pane),
                    Color.alphaBlend(const Color(0xFF4A8CFF).withValues(alpha: .16), k.pane),
                  ]),
                  border: Border.all(color: k.calm ? k.border : k.accent.withValues(alpha: .30)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  child: Row(children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: k.accent, borderRadius: BorderRadius.circular(12)),
                      child: const Icon(Icons.system_update_alt_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(version.isEmpty ? tr('Neue Version verfügbar') : tr('Neue Version {version} verfügbar', {'version': version}),
                          style: TextStyle(color: k.text, fontWeight: FontWeight.w800, fontSize: 15)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: k.accent, foregroundColor: Colors.white, shape: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 16), visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onPressed: () => unawaited(u.open()),
                      child: Text(tr('Aktualisieren')),
                    ),
                  ]),
                ),
              ),
            ),
          );
        });
      },
    );
  }
}

class _ScheduledCard extends StatelessWidget {
  const _ScheduledCard({required this.mail});

  final ScheduledMail mail;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final theme = Theme.of(context);
    final to = mail.message.to.isEmpty ? '' : mail.message.to.first.label;
    final here = c.store.accountByEmail(mail.accountEmail) != null;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(children: [
          Icon(Icons.schedule_send_outlined, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('An {to}', {'to': to}), style: theme.textTheme.titleSmall),
              Text(mail.message.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text('${snoozeLabel(mail.sendAt)} · ${mail.accountEmail}${here ? '' : ' ${tr('(anderes Gerät)')}'}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          IconButton(
            tooltip: tr('Jetzt senden'),
            icon: const Icon(Icons.send_rounded),
            onPressed: here
                ? () {
                    c.data.schedule(ScheduledMail(
                        id: mail.id, accountEmail: mail.accountEmail, sendAt: DateTime.now(), message: mail.message));
                    c.sender.sendDue();
                  }
                : null,
          ),
          IconButton(
            tooltip: tr('Nicht senden'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () => c.cancelScheduled(mail),
          ),
        ]),
      ),
    );
  }
}

/// Hinweis-Leiste über der Liste: eigene Fragen ohne Antwort.
/// Hinweis „N Mails warten im Sender Guard“ – öffnet den Ordner
class _GuardStrip extends StatelessWidget {
  const _GuardStrip({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final k = AngaroColors.of(context);
    final r = BorderRadius.circular(k.calm ? 8 : 16);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Material(
        color: Color.alphaBlend(k.accent.withValues(alpha: .08), k.pane),
        shape: RoundedRectangleBorder(borderRadius: r, side: BorderSide(color: k.accent.withValues(alpha: .28))),
        child: InkWell(
          borderRadius: r,
          onTap: () {
            c.select(const GuardSelection());
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
            child: Row(children: [
              if (!k.calm) ...[Icon(Icons.shield_outlined, size: 18, color: k.accent), const SizedBox(width: 10)],
              Expanded(child: Text(tr('{n} Mails warten im Sender Guard', {'n': count}), style: TextStyle(color: k.text, fontSize: 13.5))),
              Text(tr('Ansehen'), style: TextStyle(color: k.accent, fontWeight: FontWeight.w700, fontSize: 13.5)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _AwaitingStrip extends StatelessWidget {
  const _AwaitingStrip({required this.items});

  final List<AwaitingReply> items;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF412402) : const Color(0xFFFAEEDA);
    final fg = dark ? const Color(0xFFFAC775) : const Color(0xFF633806);
    final first = items.first;
    final who = first.message.to.isEmpty ? '' : first.message.to.first.label;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2), // Abstand zur Trennlinie oben
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => c.select(const AwaitingSelection()),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
            child: Row(children: [
              Icon(Icons.hourglass_top_rounded, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(items.length == 1 ? tr('Wartet auf Antwort') : tr('{length} warten auf Antwort', {'length': items.length}),
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
                  Text('$who · ${waitingLabel(first.days)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg)),
                ]),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: fg),
                onPressed: () => MailActions.followUp(context, first.message),
                child: Text(tr('Nachfassen')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.selection, required this.syncing});

  final MailboxSelection selection;
  final bool syncing;

  @override
  Widget build(BuildContext context) {
    final (icon, title, text) = switch (selection) {
      _ when syncing => (Icons.downloading_rounded, tr('Nachrichten werden geladen'), tr('Einen Moment …')),
      InboxSelection(kind: MailKind.all) =>
        (Icons.wb_sunny_outlined, tr('Alles erledigt'), tr('Keine Nachrichten im Posteingang.')),
      InboxSelection(kind: MailKind.unread) => (Icons.mark_email_read_outlined, tr('Alles gelesen'), ''),
      InboxSelection(kind: MailKind.flagged) || FolderSelection(kind: MailKind.flagged) =>
        (Icons.flag_outlined, tr('Keine markierten Mails'), tr('Markiere eine Mail mit der Fahne, um sie hier wiederzufinden.')),
      InboxSelection(kind: MailKind.newsletter) => (Icons.newspaper_outlined, tr('Keine Newsletter'), tr('Newsletter landen automatisch hier.')),
      InboxSelection() => (Icons.receipt_long_outlined, tr('Nichts gefunden'), tr('Rechnungen und Bestellungen werden am Betreff erkannt.')),
      SnoozedSelection() => (Icons.schedule, tr('Nichts verschoben'),
          tr('Wische eine Nachricht nach links, um sie später wiederzusehen.')),
      ScheduledSelection() => (Icons.schedule_send_outlined, tr('Nichts geplant'),
          tr('Im Editor: Pfeil neben „Senden“ → „Später senden“.')),
      AwaitingSelection() => (Icons.hourglass_empty_rounded, tr('Niemand lässt dich warten'),
          tr('Fragen, die du stellst, erscheinen hier, wenn nach 2 Tagen keine Antwort kam.')),
      GuardSelection() => (Icons.shield_outlined, tr('Niemand wartet'), tr('Mails von Absendern, die dir noch nie geschrieben haben, warten hier, bis du sie durchlässt.')),
      FolderSelection(kind: MailKind.unread) => (Icons.mark_email_read_outlined, tr('Alles gelesen'), ''),
      FolderSelection() => (Icons.inbox_outlined, tr('Keine Nachrichten'), ''),
    };
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (syncing)
          Icon(icon, size: 44, color: k.sub)
        else
          Image.asset('assets/brand/angaro-bote.webp', width: 210, semanticLabel: ''),
        const SizedBox(height: 18),
        Text(title, style: serif(22, color: k.text)),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center, style: TextStyle(color: k.sub)),
      ]),
    );
  }
}

/// Eine Nachricht als Karte, mit Wischgesten:
/// rechts → Erledigt, links → Später.
class MessageCard extends StatelessWidget {
  const MessageCard({
    super.key,
    required this.message,
    required this.onTap,
    this.selected = false,
    this.accountColor,
    this.awaiting,
    this.picked = false,
    this.picking = false,
    this.onPick,
    this.preview = false,
    this.threadCount,
    this.threadChild = false,
    this.threadOpen = false,
    this.onThread,
  });

  /// Design → „Kompakte Mail-Liste“ aus: unter dem Betreff eine Zeile vom Text der Mail
  final bool preview;

  /// Unterhaltung: Anzahl (an der neuesten Mail), eingerückte Antwort, aufgeklappt, umschalten
  final int? threadCount;
  final bool threadChild;
  final bool threadOpen;
  final VoidCallback? onThread;

  /// Massenauswahl
  final bool picked;
  final bool picking;
  final void Function(bool range)? onPick;

  final MessageSummary message;
  final VoidCallback onTap;
  final bool selected;
  final int? accountColor;
  final AwaitingReply? awaiting;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final m = message;
    final unread = !m.isSeen;
    final isSent = awaiting != null;
    final pinned = c.isPinned(m);
    final person = isSent && m.to.isNotEmpty ? m.to.first : m.from;

    final k = AngaroColors.of(context);
    // Geöffnete Mail: deutlich markiert – Akzentfarbe als Fläche und Rahmen (wie im Webmailer)
    final base = picked
        ? Color.alphaBlend(k.accent.withValues(alpha: .16), k.pane)
        : selected
            ? Color.alphaBlend(k.accent.withValues(alpha: .20), k.pane)
            : k.pane;
    // jede Mail als eigene Karte mit weichem, breitem Schatten (Neugestaltung)
    // ungelesen: Karte pulsiert in der Farbwelt, bis die Mail gelesen ist
    // Ruhig: schlichte Zeile mit Trennlinie, ohne Leuchten, Schatten und Rundung
    final calm = k.calm;
    final radius = calm ? 0.0 : 16.0;
    final cardBody = UnreadGlow(
      active: unread && !selected && !picked && !calm,
      fresh: unread && FreshMail.take(FreshMail.keyOf(m.accountId, m.folderPath, m.uid)),
      color: k.accent,
      child: DecoratedBox(
      decoration: calm
          ? BoxDecoration(border: Border(bottom: BorderSide(color: k.border)))
          : BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: selected || picked ? null : softShadow(context, strength: .8)),
      child: Material(
      color: base,
      shape: calm
          ? const RoundedRectangleBorder()
          : RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: selected && !picked
            ? BorderSide(color: k.accent, width: 1.5)
            // neue (ungelesene) Mail: Rand in der Farbwelt
            : unread
                ? BorderSide(color: k.accent.withValues(alpha: .55), width: 1.2)
                : BorderSide(color: k.border.withValues(alpha: .55)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        hoverColor: k.hover,
        onTap: () {
          // Auswahl läuft, oder ⌘/Strg/Shift gedrückt → auswählen statt öffnen
          final keys = HardwareKeyboard.instance;
          final mod = keys.isMetaPressed || keys.isControlPressed;
          if (onPick != null && (picking || mod || keys.isShiftPressed)) {
            onPick!(keys.isShiftPressed);
            return;
          }
          onTap();
        },
        // Handy: lange drücken startet die Auswahl (wie im Webmailer)
        onLongPress: _desktop || onPick == null ? null : () {
          HapticFeedback.selectionClick();
          onPick!(false);
        },
        // Desktop: Rechtsklick öffnet ein Menü an der Maus (mit „Verschieben nach“)
        onSecondaryTapUp: _desktop ? (d) => _contextMenu(context, m, d.globalPosition) : null,
        onSecondaryTap: _desktop ? null : () => MailActions.showMenu(context, m),
        child: Stack(children: [
          // Markierung: Schleife diagonal über die obere rechte Ecke, Verlauf in der Akzentfarbe; gleitet beim Markieren
          // in die Ecke, beim Darüberfahren (Aktionsleiste am Desktop) ausgeblendet – wie im Webmailer
          // Ruhig: ausgefüllte Symbole unten rechts statt Schleife und Reißzwecke
          if (calm && (m.isFlagged || pinned))
            Positioned(
              right: 12,
              bottom: 10,
              child: IgnorePointer(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (pinned) const Icon(Icons.push_pin, size: 15, color: Color(0xFFF08C00)),
                  if (pinned && m.isFlagged) const SizedBox(width: 6),
                  if (m.isFlagged) const Icon(Icons.flag, size: 15, color: Color(0xFFE5484D)),
                ]),
              ),
            ),
          if (!calm)
          Positioned(
            top: 0,
            right: 0,
            child: _HideOnRowHover(
              child: IgnorePointer(
                child: ClipRRect(
                  // Innenradius der Karte (16 minus Rand) – Band und Schatten bleiben sauber in der Karte
                  borderRadius: const BorderRadius.only(topRight: Radius.circular(15)),
                  child: SizedBox(
                    width: 76,
                    height: 76,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: m.isFlagged ? 1 : 0),
                      duration: const Duration(milliseconds: 420),
                      curve: Curves.easeOutBack,
                      builder: (context, v, child) => Opacity(
                        opacity: v.clamp(0, 1),
                        child: Transform.translate(offset: Offset(34 * (1 - v), -34 * (1 - v)), child: child),
                      ),
                      child: _FlagSash(color: AngaroColors.of(context).accent),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
          // links etwas mehr Platz: Abstand zwischen Ungelesen-Punkt und Kontaktbild
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          // Kontaktbild senkrecht mittig in der Karte
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            _PickAvatar(
              person: person,
              verdict: isSent ? null : c.listVerdict(m),
              freeCheck: !c.isPro,
              picked: picked,
              picking: picking,
              onTap: onPick == null ? null : () => onPick!(HardwareKeyboard.instance.isShiftPressed),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(isSent ? tr('An {label}', {'label': person.label}) : person.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15, color: k.text, fontWeight: unread ? FontWeight.w700 : FontWeight.w500)),
                  ),
                  const SizedBox(width: 8),
                  // Datum weicht den Schaltflächen beim Darüberfahren (Mac/Windows)
                  _HideOnRowHover(
                    // Abstand zur Ecke nur bei markierten Mails (dort liegt die Schleife)
                    child: AnimatedPadding(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut,
                      padding: EdgeInsets.only(right: m.isFlagged && !calm ? 24 : 0),
                      child: Text(
                        m.snoozedUntil != null ? snoozeLabel(m.snoozedUntil!, short: true) : shortDate(m.date),
                        style: TextStyle(fontSize: 12.5, color: k.sub),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  // Punkt in Kontofarbe (mehrere Konten), sonst neutral
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                        color: accountColor != null ? Color(accountColor!) : (unread ? (calm ? k.accent : k.text) : k.sub.withValues(alpha: .5)),
                        shape: BoxShape.circle),
                  ),
                  if (m.hasAttachments)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(Icons.attach_file_rounded, size: 14, color: k.sub),
                    ),
                  if (m.isAnswered)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(Icons.reply_rounded, size: 14, color: k.sub),
                    ),
                  Expanded(
                    child: Text(m.subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14, color: unread ? k.text : k.sub, fontWeight: unread ? FontWeight.w600 : FontWeight.w400)),
                  ),
                  if (threadCount != null && !threadChild) _HideOnRowHover(child: _ThreadCount(count: threadCount!, open: threadOpen, onTap: onThread)),
                  if (calm && (m.isFlagged || pinned)) SizedBox(width: m.isFlagged && pinned ? 40 : 20),
                ]),
                if (preview && m.preview.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Padding(
                    // eingerückt wie der Betreff (nach dem Punkt)
                    padding: const EdgeInsets.only(left: 15),
                    child: Text(m.preview.trim().replaceAll(_reSpaces, ' '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.sub)),
                  ),
                ],
                if (awaiting != null || m.snoozedUntil != null || m.readAt != null) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (m.readAt != null) _Tag(icon: Icons.done_all_rounded, label: tr('gelesen')),
                    if (awaiting != null) ...[
                      _Tag(icon: Icons.hourglass_top_rounded, label: waitingLabel(awaiting!.days)),
                      _SmallButton(label: tr('Nachfassen'), onTap: () => MailActions.followUp(context, m)),
                      _SmallButton(label: tr('Hat sich erledigt'), onTap: () => c.dismissAwaiting(m)),
                    ],
                    if (m.snoozedUntil != null) ...[
                      _Tag(icon: Icons.schedule, label: tr('kommt {v}', {'v': snoozeLabel(m.snoozedUntil!)})),
                      _SmallButton(label: tr('Jetzt zurückholen'), onTap: () => c.unsnooze(m.ref)),
                    ],
                  ]),
                ],
              ]),
            ),
          ]),
        ),
        ]),
      ),
    )),
    );
    // Angepinnt: orange Reißzwecke genau auf der linken oberen Ecke (ragt zur Hälfte hinaus) – wie im Webmailer
    final card = pinned && !calm
        ? Stack(clipBehavior: Clip.none, children: [
            cardBody,
            Positioned(left: -8, top: -8, child: _PinTack(label: tr('Angepinnt'))),
          ])
        : cardBody;

    // Desktop (Mac, Windows): kein Wischen – Mails mit der Maus auf einen Ordner ziehen, wie im Webmailer
    if (_desktop) {
      // Beim Darüberfahren Schaltflächen wie im Webmailer (Rechtsklick-Menü bleibt zusätzlich)
      final hoverCard = _HoverTools(m: m, isSent: isSent, child: card);
      return Draggable<MessageSummary>(
        data: m,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => draggingMail.value = m,
        onDragEnd: (_) => draggingMail.value = null,
        onDraggableCanceled: (_, __) => draggingMail.value = null,
        feedback: _DragChip(m: m),
        childWhenDragging: Opacity(opacity: .45, child: card),
        child: hoverCard,
      );
    }
    if (picking) return card;
    // Handy: Wischen zeigt Schaltflächen (wie in Apple Mail)
    // nach links: Antworten · Löschen – nach rechts: Erledigt · Später (im Archiv nur Später)
    final canDone = !isSent && MailActions.canDone(context, m);
    return SwipeActions(
      key: ValueKey(m.ref),
      ref: m.ref,
      start: [
        if (canDone)
          SwipeAction(Icons.check_rounded, tr('Erledigt'), const Color(0xFF1D9E75), () => MailActions.done(context, m),
              removes: true),
        if (!isSent)
          SwipeAction(Icons.schedule, tr('Später'), AngaroColors.of(context).accent, () => MailActions.snooze(context, m)),
        if (c.canPin(m))
          SwipeAction(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, pinned ? tr('Loslösen') : tr('Anpinnen'),
              const Color(0xFF7B8597), () async => c.togglePin(m)),
      ],
      end: [
        if (!isSent)
          SwipeAction(Icons.reply_rounded, tr('Antworten'), const Color(0xFF3B6FD8), () async {
            final content = await c.service.content(m.ref, allowRemote: c.loadRemoteImages);
            if (!context.mounted) return;
            await ComposerScreen.open(context, mode: ComposeMode.reply, original: content);
          }),
        SwipeAction(Icons.delete_outline_rounded, tr('Löschen'), const Color(0xFFB4412B), () => c.delete(m.ref),
            removes: true, confirm: () => MailActions.confirmDelete(context, [m])),
      ],
      child: card,
    );
  }
}

class SwipeAction {
  const SwipeAction(this.icon, this.label, this.color, this.onTap, {this.removes = false, this.confirm});
  final IconData icon;

  /// Vorher nachfragen (z. B. markierte Mail löschen) – `false` = abbrechen, Zeile gleitet zurück
  final Future<bool> Function()? confirm;
  final String label;
  final Color color;
  final Future<void> Function() onTap;

  /// Nimmt die Mail aus der Liste (Löschen, Erledigt) → Zeile fliegt hinaus und klappt zu.
  final bool removes;
}

/// Zeile, die beim Wischen Schaltflächen freigibt. Immer nur eine Zeile ist offen.
/// Weit durchwischen löst die äußere Aktion direkt aus (links: Löschen, rechts: Erledigt).
class SwipeActions extends StatefulWidget {
  const SwipeActions({super.key, this.ref, required this.start, required this.end, required this.child, this.radius = 16});

  final MessageRef? ref;

  /// Rundung der freigelegten Fläche – gleich wie die Karte darüber
  final double radius;

  final List<SwipeAction> start, end;
  final Widget child;

  @override
  State<SwipeActions> createState() => SwipeActionsState();
}

class SwipeActionsState extends State<SwipeActions> with TickerProviderStateMixin {
  static SwipeActionsState? _open;
  static const _btnW = 74.0;

  // Verschiebung in Pixeln: > 0 = nach rechts (linke Schaltflächen sichtbar)
  late final AnimationController _ctrl = AnimationController(
      vsync: this, lowerBound: -4000, upperBound: 4000, value: 0, duration: const Duration(milliseconds: 240));

  // Höhe der Zeile: 1 = normal, 0 = zugeklappt (nach Löschen/Erledigt)
  late final AnimationController _size =
      AnimationController(vsync: this, value: 1, duration: const Duration(milliseconds: 260));

  double _w = 360; // Zeilenbreite
  bool _armed = false; // weit genug gewischt → Loslassen löst die äußere Aktion aus
  bool _busy = false;
  bool _firing = false; // Durchwisch-Aktion läuft: Symbol löst sich auf, Mail verschwindet

  // + 8: Abstand der äußeren Schaltfläche zum Rand
  double get _startW => widget.start.isEmpty ? 0 : widget.start.length * _btnW + 8;
  double get _endW => widget.end.isEmpty ? 0 : widget.end.length * _btnW + 8;

  SwipeAction? get _fullStart => widget.start.isNotEmpty && widget.start.first.removes ? widget.start.first : null;
  SwipeAction? get _fullEnd => widget.end.isNotEmpty && widget.end.last.removes ? widget.end.last : null;

  double _armAt(double buttons) => (_w * .55).clamp(buttons + 48, double.infinity);

  @override
  void dispose() {
    if (_open == this) _open = null;
    _ctrl.dispose();
    _size.dispose();
    super.dispose();
  }

  void close() {
    if (_open == this) _open = null;
    _armed = false;
    _ctrl.animateTo(0, curve: Curves.easeOutCubic);
  }

  void _settle(double target) {
    if (target != 0) {
      if (_open != null && _open != this) _open!.close();
      _open = this;
    } else if (_open == this) {
      _open = null;
    }
    // leicht federnd einrasten
    _ctrl.animateTo(target, curve: target == 0 ? Curves.easeOutCubic : Curves.easeOutBack);
  }

  void _onUpdate(DragUpdateDetails d) {
    if (_busy) return;
    if (_open != null && _open != this) _open!.close();
    final x = _ctrl.value;
    // über die Schaltflächen hinaus nur, wenn es eine Durchwisch-Aktion gibt – sonst mit Widerstand
    final maxR = _fullStart != null ? _w : _startW + 24, maxL = _fullEnd != null ? _w : _endW + 24;
    final overR = x > _startW && _fullStart == null, overL = -x > _endW && _fullEnd == null;
    final dx = (overR && d.delta.dx > 0) || (overL && d.delta.dx < 0) ? d.delta.dx * .3 : d.delta.dx;
    final nx = (x + dx).clamp(-maxL, maxR);
    _ctrl.value = nx;
    final armed = (nx > 0 && _fullStart != null && nx > _armAt(_startW)) ||
        (nx < 0 && _fullEnd != null && -nx > _armAt(_endW));
    if (armed != _armed) {
      HapticFeedback.mediumImpact();
      setState(() => _armed = armed);
    }
  }

  void _onEnd(DragEndDetails d) {
    if (_busy) return;
    final v = d.primaryVelocity ?? 0, x = _ctrl.value;
    if (_armed) {
      _run(x > 0 ? _fullStart! : _fullEnd!, fromRight: x < 0);
      return;
    }
    if (x > 0) {
      _settle(v > 300 || (v > -300 && x > _startW / 2) ? _startW : 0);
    } else if (x < 0) {
      _settle(v < -300 || (v < 300 && -x > _endW / 2) ? -_endW : 0);
    }
  }

  /// Aktion ausführen – entfernende Aktionen: Zeile hinausschieben, zuklappen, dann ausführen.
  Future<void> _run(SwipeAction a, {required bool fromRight}) async {
    if (a.confirm != null && !_busy) {
      _busy = true;
      final ok = await a.confirm!();
      _busy = false;
      if (!mounted) return;
      if (!ok) {
        setState(() => _armed = false);
        _settle(0);
        return;
      }
    }
    if (!a.removes) {
      close();
      await a.onTap();
      return;
    }
    if (_open == this) _open = null;
    _busy = true;
    final height = context.size?.height ?? 72;
    setState(() {
      _armed = true;
      _firing = true;
    });
    HapticFeedback.lightImpact();
    // flott hinausschieben und gleich zuklappen (gesamt rund 0,4 s statt 0,7 s)
    await _ctrl.animateTo(fromRight ? -_w : _w, duration: const Duration(milliseconds: 170), curve: Curves.easeInCubic);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // Zuklappen übernimmt die Liste (eine Bewegung, die darunter rutschen gleichmäßig nach)
    final ref = widget.ref;
    if (ref != null) _AnimatedMessages.swiped[ref] = height;
    try {
      await a.onTap();
    } catch (_) {}
    // Bleibt die Mail doch in der Liste (Fehler), wieder hereinschieben
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    if (ref != null) _AnimatedMessages.swiped.remove(ref);
    _armed = false;
    _busy = false;
    _firing = false;
    await _ctrl.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  // Runde Schaltflächen mit Beschriftung darunter (wie im Webmailer gestaltet)
  Widget _button(SwipeAction a, {required double t, bool big = false, required bool fromRight}) {
    final k = AngaroColors.of(context);
    return SizedBox(
      width: _btnW,
      // oben und unten Luft zur farbigen Fläche; passt sich der Zeilenhöhe an – Beschriftung wird nie abgeschnitten
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Opacity(
            opacity: t,
            child: Transform.scale(
              scale: .55 + .45 * Curves.easeOutBack.transform(t),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                AnimatedScale(
                  scale: big ? 1.18 : 1,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutBack,
                  child: Material(
                    color: a.color,
                    shape: const CircleBorder(),
                    elevation: big ? 3 : 0,
                    shadowColor: a.color.withValues(alpha: .5),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _busy ? null : () => _run(a, fromRight: fromRight),
                      child: SizedBox(width: 40, height: 40, child: Icon(a.icon, color: Colors.white, size: 19)),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(a.label,
                    maxLines: 1,
                    style: TextStyle(color: big ? a.color : k.sub, fontSize: 11, fontWeight: FontWeight.w700, height: 1.1)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Freigelegte Fläche: Schaltflächen erscheinen gestaffelt (ohne farbigen Hintergrund). Ab der
  /// Schwelle läuft ein großes Symbol mit Beschriftung direkt neben der Mail mit.
  Widget _under(double x) {
    final right = x < 0; // nach links gewischt → Schaltflächen rechts
    final list = right ? widget.end : widget.start;
    final full = right ? _fullEnd : _fullStart;
    final shown = x.abs();
    final total = list.length * _btnW;
    final armed = _armed && full != null;
    final n = list.length;
    // Fortschritt zur Durchwisch-Schwelle (0…1) – färbt die freigelegte Fläche leicht ein
    final reach = full == null ? 0.0 : (shown / _armAt(total)).clamp(0.0, 1.0);
    return Stack(children: [
      // Fläche über die ganze Breite, gleich hoch wie die Karte: leicht in der Farbe der äußeren Aktion
      // (rot = Löschen, grün = Erledigt), kräftiger ab der Durchwisch-Schwelle und beim Auslösen
      Positioned.fill(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          color: full == null
              ? AngaroColors.of(context).chip
              : Color.lerp(AngaroColors.of(context).pane, full.color, _firing ? .30 : armed ? .20 : .07 + .07 * reach)!,
        ),
      ),
      // Durchgewischt: die äußere Schaltfläche bleibt fest am Rand stehen (rutscht nicht mit der Mail mit);
      // beim Auslösen löst sie sich auf. Ohne Überblenden, damit sie nahtlos aus der normalen hervorgeht.
      AnimatedOpacity(
        opacity: armed ? 1 : 0,
        duration: Duration.zero,
        child: armed
            ? Align(
                alignment: right ? Alignment.centerRight : Alignment.centerLeft,
                // gleiche Größe und Stelle wie die Schaltfläche beim Wischen, bis sie sich auflöst
                child: Container(
                  width: _btnW + 16,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: _firing ? 0 : 1,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeIn,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Material(
                            color: full.color,
                            shape: const CircleBorder(),
                            elevation: 3,
                            shadowColor: full.color.withValues(alpha: .5),
                            child: SizedBox(width: 40, height: 40, child: Icon(full.icon, color: Colors.white, size: 19)),
                          ),
                          const SizedBox(height: 4),
                          Text(full.label,
                              maxLines: 1,
                              style: TextStyle(color: full.color, fontSize: 11, fontWeight: FontWeight.w700, height: 1.1)),
                        ]),
                      ),
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
      // Normale Schaltflächen (gestaffelt), blenden beim Durchwischen aus
      // über die ganze Zeilenhöhe, damit die Schaltflächen auch bei höheren Zeilen (Vorschauzeile) mittig stehen
      if (!armed)
        Positioned.fill(child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            // Abstand zum Rand: die äußere Schaltfläche steht mittig auf der farbigen Fläche
            if (!right) const SizedBox(width: 8),
            for (var i = 0; i < n; i++)
              Builder(builder: (_) {
                // zuerst die Schaltfläche am äußeren Rand, dann die nächste
                final fromEdge = right ? n - 1 - i : i;
                final t = ((shown - fromEdge * _btnW) / _btnW).clamp(0.0, 1.0);
                return _button(list[i], t: total == 0 ? 0 : t, fromRight: right);
              }),
            if (right) const SizedBox(width: 8),
          ],
        )),
    ]);
  }

  @override
  // Zuklappen nur beim Auslösen: sonst nicht beschneiden, damit das Leuchten ungelesener Mails rund bleibt
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _size,
        builder: (context, child) => _size.value >= 1
            ? child!
            : SizeTransition(sizeFactor: _size, axisAlignment: -1, child: FadeTransition(opacity: _size, child: child)),
        child: LayoutBuilder(builder: (context, box) {
            if (box.maxWidth.isFinite) _w = box.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragUpdate: _onUpdate,
              onHorizontalDragEnd: _onEnd,
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (context, child) {
                  final x = _ctrl.value;
                  // Clip.none: die Reißzwecke angepinnter Mails ragt über die Ecke
                  return Stack(clipBehavior: Clip.none, children: [
                    if (x != 0)
                      // gleiche Maße wie die Karte der gewischten Mail (rundum etwas Luft)
                      Positioned.fill(
                          child: ClipRRect(borderRadius: BorderRadius.circular(widget.radius), child: _under(x))),
                    Transform.translate(
                      offset: Offset(x, 0),
                      // Auslösen: Mail blendet beim Hinausfliegen aus („verschwindet“)
                      child: Opacity(
                        opacity: _firing ? (1 - x.abs() / (_w == 0 ? 1 : _w)).clamp(0.0, 1.0) : 1,
                      // Offen: Tippen auf die Mail schließt die Schaltflächen
                      child: x == 0
                          ? child
                          : MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                              onTap: close,
                              // Beim Wischen: die Mail bleibt genau ihre eigene Karte – kein zusätzlicher Rahmen
                              child: AbsorbPointer(child: child),
                            )),
                      ),
                    ),
                  ]);
                },
                child: widget.child,
              ),
            );
          }),
      );
}

/// Nur für Tests/Vorschau: Wischzeile mit den üblichen Aktionen
@visibleForTesting
class SwipeRowPreview extends StatelessWidget {
  const SwipeRowPreview({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SwipeActions(
        start: [
          SwipeAction(Icons.check_rounded, 'Erledigt', const Color(0xFF1D9E75), () async {}, removes: true),
          SwipeAction(Icons.schedule, 'Später', AngaroColors.of(context).accent, () async {}),
        ],
        end: [
          SwipeAction(Icons.reply_rounded, 'Antworten', const Color(0xFF3B6FD8), () async {}),
          SwipeAction(Icons.delete_outline_rounded, 'Löschen', const Color(0xFFB4412B), () async {}, removes: true),
        ],
        child: child,
      );
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: scheme.onTertiaryContainer),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer)),
      ]),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 30,
        child: OutlinedButton(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            visualDensity: VisualDensity.compact,
          ),
          child: Text(label, style: const TextStyle(fontSize: 12.5)),
        ),
      );
}

bool get _desktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Was beim Ziehen am Mauszeiger hängt: Absender und Betreff
class _DragChip extends StatelessWidget {
  const _DragChip({required this.m});

  final MessageSummary m;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: a.pane,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: a.accent),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 18, offset: const Offset(0, 6))],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.mail_outline_rounded, size: 16, color: a.accent),
          const SizedBox(width: 8),
          Flexible(
            child: Text(subjectOf(m.subject), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: a.text)),
          ),
        ]),
      ),
    );
  }
}

/// Desktop: beim Darüberfahren rechts oben Schaltflächen – Erledigt, Anpinnen, Verschieben, Gelesen, Löschen
/// (wie im Webmailer). Die Zeile darunter bleibt klickbar, das Rechtsklick-Menü bleibt.
class _HoverTools extends StatefulWidget {
  const _HoverTools({required this.m, required this.isSent, required this.child});

  final MessageSummary m;
  final bool isSent;

  final Widget child;

  @override
  State<_HoverTools> createState() => _HoverToolsState();
}

class _HoverToolsState extends State<_HoverTools> {
  bool _hover = false;

  /// Maus über den Symbolen: Die Zeile selbst bekommt dann kein Darüberfahren mehr mit – Färbung hier zeichnen
  bool _overTools = false;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final m = widget.m;
    // Wie im Webmailer: kleine Schaltflächen, beim Darüberfahren je Schaltfläche eingefärbt
    Widget btn(IconData icon, String tip, VoidCallback onTap, {bool on = false, Color? color}) => Tooltip(
          message: tip,
          waitDuration: const Duration(milliseconds: 400),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              hoverColor: k.hover,
              splashColor: Colors.transparent,
              highlightColor: k.hover,
              onTap: onTap,
              child: SizedBox(
                width: 30,
                height: 28,
                child: Icon(icon, size: 16, color: color ?? (on ? k.accent : k.sub), semanticLabel: tip),
              ),
            ),
          ),
        );
    final pinned = c.isPinned(m);
    // Wie im Webmailer: helle Leiste mit runden Ecken und leichtem Schatten, rechts mittig an Stelle des Datums
    final tools = Center(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(k.calm ? 8 : 13),
            border: k.calm ? Border.all(color: k.border) : null,
            boxShadow: k.calm ? null : [BoxShadow(color: Colors.black.withValues(alpha: .10), blurRadius: 6, offset: const Offset(0, 1))],
          ),
          // Text dahinter verschwimmt – nur innerhalb der Leiste (ClipRRect begrenzt die Unschärfe)
          child: ClipRRect(
            borderRadius: BorderRadius.circular(k.calm ? 8 : 13),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: ColoredBox(
                color: k.pane.withValues(alpha: .72),
                child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
              if (!widget.isSent && MailActions.canDone(context, m))
                btn(Icons.archive_outlined, tr('Erledigt'), () => MailActions.done(context, m)),
              if (c.canPin(m))
                btn(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, pinned ? tr('Loslösen') : tr('Anpinnen'), () => c.togglePin(m), on: pinned),
              Builder(builder: (bc) => btn(Icons.drive_file_move_outline, tr('Verschieben'), () {
                    final box = bc.findRenderObject()! as RenderBox;
                    _moveMenu(bc, m, box.localToGlobal(Offset(0, box.size.height)));
                  })),
              btn(m.isSeen ? Icons.mark_email_unread_outlined : Icons.drafts_outlined,
                  m.isSeen ? tr('Als ungelesen markieren') : tr('Als gelesen markieren'), () => c.toggleSeen(m)),
              btn(Icons.delete_outline_rounded, tr('Löschen'), () => MailActions.delete(context, m), color: const Color(0xFFB4412B)),
            ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return LayoutBuilder(builder: (context, box) {
      // Schmale Liste: keine Symbole (Platz für Name und Betreff) – dort gibt es das Rechtsklick-Menü
      if (box.maxWidth < 440) return widget.child;
      return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _overTools = false;
      }),
      child: Stack(children: [
        _RowHover(hover: _hover, child: widget.child),
        if (_overTools)
          Positioned.fill(
            child: IgnorePointer(
              // Färbung über die Zeile mischen statt sie zu überdecken – Name und Betreff bleiben sichtbar
              // (hell: abdunkeln, dunkel: aufhellen; der Text bleibt dabei unverändert)
              child: DecoratedBox(decoration: BoxDecoration(
                color: k.hover,
                borderRadius: BorderRadius.circular(14),
                backgroundBlendMode: Theme.of(context).brightness == Brightness.dark ? BlendMode.lighten : BlendMode.darken,
              )),
            ),
          ),
        // Sanft einblenden: kurz verschoben und durchsichtig → an Ort und Stelle
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !_hover,
            child: AnimatedOpacity(
              opacity: _hover ? 1 : 0,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              child: AnimatedSlide(
                offset: _hover ? Offset.zero : const Offset(.06, 0),
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: MouseRegion(
                  onEnter: (_) => setState(() => _overTools = true),
                  onExit: (_) => setState(() => _overTools = false),
                  child: tools,
                ),
              ),
            ),
          ),
        ),
      ]),
    );
    });
  }
}

/// „Verschieben“ aus den Hover-Schaltflächen: Ordnerliste an der Schaltfläche
Future<void> _moveMenu(BuildContext context, MessageSummary m, Offset at) async {
  final c = AppScope.read(context);
  final folders = (c.folders[m.accountId] ?? const <Folder>[]).where((f) => f.selectable && !f.isSenderGuard && f.path != m.folderPath).toList();
  if (folders.isEmpty) return;
  final path = await showMoveDialog(context, accountId: m.accountId, folders: folders, current: m.folderPath, subtitle: moveSubtitle([m], c.folders[m.accountId] ?? const []));
  if (path != null && context.mounted) await c.move(m.ref, path);
}

/// Rechtsklick-Menü am Desktop: Erledigt, Später, Gelesen, Markieren, Verschieben nach …, Löschen
Future<void> _contextMenu(BuildContext context, MessageSummary m, Offset at) async {
  final c = AppScope.read(context);
  final folders = (c.folders[m.accountId] ?? const <Folder>[]).where((f) => f.selectable && !f.isSenderGuard && f.path != m.folderPath).toList();
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final choice = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      if (MailActions.canDone(context, m)) PopupMenuItem(value: 'done', child: Text(tr('Erledigt'))),
      PopupMenuItem(value: 'snooze', child: Text(tr('Später'))),
      PopupMenuItem(value: 'seen', child: Text(m.isSeen ? tr('Als ungelesen markieren') : tr('Als gelesen markieren'))),
      PopupMenuItem(value: 'flag', child: Text(m.isFlagged ? tr('Markierung entfernen') : tr('Markieren'))),
      if (c.canPin(m)) PopupMenuItem(value: 'pin', child: Text(c.isPinned(m) ? tr('Loslösen') : tr('Anpinnen'))),
      if (folders.isNotEmpty) PopupMenuItem(value: 'move', child: Text(tr('Verschieben nach …'))),
      const PopupMenuDivider(),
      PopupMenuItem(value: 'delete', child: Text(tr('Löschen'), style: const TextStyle(color: Color(0xFFB4412B)))),
    ],
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'done':
      await MailActions.done(context, m);
    case 'snooze':
      await MailActions.snooze(context, m);
    case 'seen':
      c.toggleSeen(m);
    case 'flag':
      c.toggleFlag(m);
    case 'pin':
      c.togglePin(m);
    case 'delete':
      await MailActions.delete(context, m);
    case 'move':
      final path = await showMoveDialog(context, accountId: m.accountId, folders: folders, current: m.folderPath, subtitle: moveSubtitle([m], c.folders[m.accountId] ?? const []));
      if (path != null && context.mounted) await c.move(m.ref, path);
  }
}

/// Absenderbild; bei der Massenauswahl ein Kreis mit Haken (Hover am Desktop zeigt ihn schon vorher)
class _PickAvatar extends StatefulWidget {
  const _PickAvatar({required this.person, required this.picked, required this.picking, this.onTap, this.verdict, this.freeCheck = false});

  /// Free: Vorab-Check – „!“ bleibt beim Darüberfahren stehen, Hinweis per Darüberfahren/Antippen
  final bool freeCheck;

  final Address person;

  /// Safety Check gelb/rot: Ring am Bild (rot zusätzlich mit Warnzeichen), kein Logo
  final TrustVerdict? verdict;
  final bool picked;
  final bool picking;
  final VoidCallback? onTap;

  @override
  State<_PickAvatar> createState() => _PickAvatarState();
}

class _PickAvatarState extends State<_PickAvatar> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final showBox = widget.picked || widget.picking || (_hover && _desktop);
    final free = widget.freeCheck && widget.verdict != null;
    final avatar = TrustRing(verdict: widget.verdict, noBadge: free, child: SenderAvatar(widget.person, radius: 20, noLogo: widget.verdict != null));
    // Kleiner Kreis (24 px) mittig an der Stelle des Absenderbilds
    final box = SizedBox(
      width: 40,
      height: 40,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.picked ? k.accent : k.pane,
            border: widget.picked ? null : Border.all(color: k.border, width: 2),
          ),
          child: widget.picked ? const Icon(Icons.check_rounded, color: Colors.white, size: 16) : null,
        ),
      ),
    );
    final pick = Semantics(
      checked: widget.picked,
      label: tr('Auswählen'),
      child: MouseRegion(
        cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: showBox ? box : avatar,
        ),
      ),
    );
    if (!free) return pick;
    return Stack(clipBehavior: Clip.none, children: [
      pick,
      const Positioned(right: -5, bottom: -5, child: FreeCheckBadge()),
    ]);
  }
}

/// Free: Vorab-Check am Absenderbild (29.12., Wunsch des Inhabers) – gelbes „!“ für auffällig und gefährlich,
/// Darüberfahren zeigt die dunkle Karte, Antippen öffnet sie mit dem Weg zu Pro (wie FreeCheckTip im Webmailer)
class FreeCheckBadge extends StatelessWidget {
  const FreeCheckBadge({super.key});

  static const _amber = Color(0xFFF2A100);

  Future<void> _open(BuildContext context) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Vorab-Check').toUpperCase(),
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1, color: Color(0xFFB07A00))),
            const SizedBox(height: 6),
            Text(tr('Bitte sei bei dieser Mail vorsichtig.'), textAlign: TextAlign.center),
          ]),
          content: Text(tr('Der Vorab-Check hat Auffälligkeiten gefunden. Angaro Pro prüft die Mail genauer – ob es Betrug ist und warum.'),
              textAlign: TextAlign.center, style: const TextStyle(height: 1.45)),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Schließen'))),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                ProScreen.open(context);
              },
              child: Text(tr('Angaro Pro ansehen')),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Tooltip(
      richMessage: TextSpan(children: [
        TextSpan(text: '${tr('Vorab-Check').toUpperCase()}\n', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, color: Color(0xFFF5C84C))),
        TextSpan(text: '${tr('Bitte sei bei dieser Mail vorsichtig.')}\n', style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: tr('Der Vorab-Check hat Auffälligkeiten gefunden. Angaro Pro prüft die Mail genauer – ob es Betrug ist und warum.')),
      ]),
      triggerMode: TooltipTriggerMode.longPress,
      waitDuration: const Duration(milliseconds: 200),
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: const Color(0xFF1C0D33), borderRadius: BorderRadius.circular(k.calm ? 8 : 14)),
      textStyle: const TextStyle(color: Colors.white, fontSize: 13, height: 1.45),
      child: MouseRegion(
        cursor: SystemMouseCursors.help,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context),
          child: Container(
            width: 19,
            height: 19,
            decoration: BoxDecoration(color: _amber, shape: BoxShape.circle, border: Border.all(color: k.pane, width: 2)),
            child: const Icon(Icons.priority_high_rounded, size: 13, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Ob die Maus über der Zeile ist (für Teile der Zeile, die den Schaltflächen weichen)
class _RowHover extends InheritedWidget {
  const _RowHover({required this.hover, required super.child});

  final bool hover;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_RowHover>()?.hover ?? false;

  @override
  bool updateShouldNotify(_RowHover old) => old.hover != hover;
}

/// Blendet sein Kind aus, solange die Schaltflächen der Zeile sichtbar sind (Platz bleibt erhalten)
class _HideOnRowHover extends StatelessWidget {
  const _HideOnRowHover({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        opacity: _RowHover.of(context) ? 0 : 1,
        duration: const Duration(milliseconds: 120),
        child: child,
      );
}

/// Ersteinschätzung des Safety Checks am Absenderbild: gelber Ring, roter Ring mit pulsierendem Warnzeichen
class TrustRing extends StatefulWidget {
  const TrustRing({super.key, required this.verdict, required this.child, this.size = 40, this.noBadge = false});

  final TrustVerdict? verdict;

  /// Abzeichen zeichnet jemand anderes (Free: [FreeCheckBadge] über dem Auswahl-Kreis)
  final bool noBadge;
  final Widget child;
  final double size;

  @override
  State<TrustRing> createState() => _TrustRingState();
}

class _TrustRingState extends State<TrustRing> with SingleTickerProviderStateMixin {
  // Rot: Warnzeichen pulsiert (Lichthof wächst und verblasst), damit es in der Liste sofort auffällt
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(TrustRing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.verdict == TrustVerdict.danger && !still) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final verdict = widget.verdict;
    final color = switch (verdict) {
      TrustVerdict.warn => const Color(0xFFF2A100), // kräftiges Gelb-Orange – das frühere Senfgelb ging neben dem Logo-Rand unter
      TrustVerdict.danger => const Color(0xFFD7261E),
      _ => null,
    };
    if (color == null) return widget.child;
    final k = AngaroColors.of(context);
    const badge = 19.0;
    return Semantics(
      label: verdict == TrustVerdict.danger ? tr('Gefahr') : tr('Auffällig'),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(clipBehavior: Clip.none, children: [
          widget.child,
          Positioned.fill(child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: 3))))),
          // Auffällig: ruhiges Abzeichen mit „!“ (ohne Puls) – nur der Ring allein war zu unauffällig
          if (verdict == TrustVerdict.warn && !widget.noBadge)
            Positioned(
              right: -5,
              bottom: -5,
              child: IgnorePointer(
                child: Container(
                  width: badge,
                  height: badge,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: k.pane, width: 2)),
                  child: const Icon(Icons.priority_high_rounded, size: 13, color: Colors.white),
                ),
              ),
            ),
          if (verdict == TrustVerdict.danger)
            Positioned(
              right: -5,
              bottom: -5,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, child) {
                    final t = _pulse.value;
                    return SizedBox(
                      width: badge,
                      height: badge,
                      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                        // Lichthof
                        Transform.scale(
                          scale: 1 + t * 1.1,
                          child: Container(
                            width: badge,
                            height: badge,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: .55 * (1 - t))),
                          ),
                        ),
                        Transform.scale(scale: 1 + .12 * (1 - (2 * t - 1).abs()), child: child),
                      ]),
                    );
                  },
                  child: Container(
                    width: badge,
                    height: badge,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: k.pane, width: 2)),
                    child: const Icon(Icons.priority_high_rounded, size: 13, color: Colors.white),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}


/// Betreff ohne „Re:“, „AW:“, „Fwd:“ … (auch mehrfach, mit [2]) – Schlüssel einer Unterhaltung (wie im Webmailer)
final _reSpaces = RegExp(r'\s+');
final _reThreadPrefix = RegExp(r'^(re|aw|wg|fw|fwd|sv|vs|antw|antwort|tr|rif|r|odp|ynt|ha|res|enc|doorst|vb|vl)\s*(\[\d+\]|\(\d+\))?\s*[:：]\s*',
    caseSensitive: false);
final _threadSubjects = <String, String>{};

/// Betreff ohne „Re:/AW:/WG: …“ – einmal je Betreff berechnet (die Liste ruft das bei jedem Neuaufbau für alle Mails auf)
String threadSubject(String subject) {
  final hit = _threadSubjects[subject];
  if (hit != null) return hit;
  var s = subject.trim();
  for (var i = 0; i < 10 && _reThreadPrefix.hasMatch(s); i++) {
    s = s.replaceFirst(_reThreadPrefix, '');
  }
  if (_threadSubjects.length > 5000) _threadSubjects.clear();
  return _threadSubjects[subject] = s.replaceAll(_reSpaces, ' ').toLowerCase();
}

/// Anzahl der Mails einer Unterhaltung – Tipp klappt sie auf oder zu
class _ThreadCount extends StatelessWidget {
  const _ThreadCount({required this.count, required this.open, this.onTap});
  final int count;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Semantics(
        button: true,
        label: '${tr('{n} Mails', {'n': count})} – ${open ? tr('Unterhaltung zuklappen') : tr('Unterhaltung aufklappen')}',
        child: Material(
          color: k.accent.withValues(alpha: .08),
          shape: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: k.border)) : StadiumBorder(side: BorderSide(color: k.border)),
          child: InkWell(
            customBorder: k.calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)) : const StadiumBorder(),
            onTap: () {
              Haptics.tap();
              onTap?.call();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 5, 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: k.text)),
                AnimatedRotation(
                  turns: open ? .5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(Icons.expand_more_rounded, size: 16, color: k.sub),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Antwort in einer aufgeklappten Unterhaltung: eingerückt, Linie links
class _ThreadIndent extends StatelessWidget {
  const _ThreadIndent({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    // Stack statt IntrinsicHeight: die Zeile (Wischen, Ziehen) misst sich selbst
    return Stack(children: [
      Padding(padding: const EdgeInsets.only(left: 20), child: child),
      Positioned(
        left: 6,
        top: 8,
        bottom: 8,
        width: 2,
        child: DecoratedBox(decoration: BoxDecoration(color: k.accent.withValues(alpha: .35), borderRadius: BorderRadius.circular(2))),
      ),
    ]);
  }
}

/// Schleife für markierte Mails: Band diagonal über die obere rechte Ecke (Verlauf Pink → Akzentfarbe)
/// Angepinnt: orange Reißzwecke (wie `.wm-pin-tack` im Webmailer), ploppt beim Anpinnen herein
class _PinTack extends StatelessWidget {
  const _PinTack({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutBack,
          builder: (context, v, child) => Opacity(
            opacity: v.clamp(0, 1),
            child: Transform.translate(offset: Offset(0, -6 * (1 - v)), child: Transform.scale(scale: v, child: child)),
          ),
          child: Container(
            width: 22,
            height: 22,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(center: Alignment(-.3, -.4), radius: .9, colors: [Color(0xFFFFD28A), Color(0xFFFF7A18)], stops: [0, .7]),
              boxShadow: [BoxShadow(color: Color(0x4D3C0050), blurRadius: 5, offset: Offset(0, 3))],
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.push_pin_rounded, size: 13, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _FlagSash extends StatelessWidget {
  const _FlagSash({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Stack(clipBehavior: Clip.none, children: [
      // höher in der Ecke: das Band verlässt die Karte rechts weit oberhalb der unteren Rundung
      Positioned(
        top: 0,
        right: -27,
        child: Transform.rotate(
          angle: 0.7853981633974483, // 45°
          child: Container(
            width: 88,
            height: 16,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [const Color(0xFFFF4FD8), color]),
              boxShadow: [BoxShadow(color: const Color(0xFF3C0050).withValues(alpha: .2), blurRadius: 4, offset: const Offset(0, 2))],
            ),
          ),
        ),
      ),
    ]);
  }
}
