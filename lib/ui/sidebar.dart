import 'dart:async';
import 'dart:io';

import 'flag.dart';
import 'package:material_ui/material_ui.dart';
import '../services/errors.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'add_account_screen.dart';
import 'composer_screen.dart';
import 'contacts_screen.dart';
import 'drag_state.dart';
import 'pro_screen.dart';
import 'format.dart';
import 'report_problem.dart';
import 'settings_screen.dart';
import 'account_screen.dart';
import 'style.dart';
import 'vault_screen.dart';
import 'chapar_screen.dart';
import '../l10n/language.dart';
import '../calendar/calendar_view.dart';
import 'commitments_screen.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import '../services/update_check.dart';
import 'device_switch.dart';
import 'search_screen.dart';

/// Bereiche, Konten und Ordner – wie die Seitenleiste im Webmailer (Navy, Gold).
/// Am Desktop dauerhaft, mobil im Drawer.
class Sidebar extends StatelessWidget {
  const Sidebar({super.key, this.showCompose = true, this.onCollapse});

  final bool showCompose;

  /// Desktop: Schaltfläche zum Einklappen (schmale Leiste mit Symbolen)
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final inDrawer = Scaffold.maybeOf(context)?.hasDrawer ?? false;
    final sel = c.selection;

    void close() {
      if (inDrawer) Navigator.of(context).maybePop();
    }

    void select(MailboxSelection s) {
      c.select(s);
      close();
    }

    final allInboxes = sel is InboxSelection && sel.accountId == null && c.page == 'mail';
    // Tresor und Chapar – Modern: eigene Gruppe „Schutz & Privatsphäre“ unter den Konten
    final protect = <Widget>[
      // Tresor (Pro) – wie im Webmailer
      _Item(
        icon: Icons.lock_outline_rounded,
        label: tr('Tresor'),
        selected: c.page == 'vault',
        onTap: () {
          close();
          VaultScreen.open(context);
        },
      ),
      // Chapar (Pro): Wegwerf-Adressen als Ordner mit Unterordnern – wie im Webmailer
      if (c.chaparVisible && c.chapar != null) ...[
        _Item(
          icon: Icons.account_balance_outlined,
          label: 'Chapar',
          count: c.chapar!.unread,
          selected: false,
          onTap: () {
            close();
            final first = c.chapar!.aliases.firstOrNull;
            if (first == null) {
              openNewChapar(context);
            } else {
              ChaparScreen.open(context, first.id);
            }
          },
        ),
        for (final x in c.chapar!.aliases)
          _Item(
            icon: Icons.alternate_email_rounded,
            label: x.label,
            count: x.unread,
            indent: 1,
            dim: x.state != ChaparState.active,
            selected: false,
            onTap: () {
              close();
              ChaparScreen.open(context, x.id);
            },
          ),
        if (c.chapar!.aliases.length < c.chapar!.max)
          _Item(
            icon: Icons.add_rounded,
            label: tr('Neue Chapar-Adresse'),
            indent: 1,
            muted: true,
            selected: false,
            trailing: Text('${c.chapar!.aliases.length}/${c.chapar!.max}', style: TextStyle(fontSize: 12, color: AngaroColors.of(context).sideMuted)),
            onTap: () {
              close();
              openNewChapar(context);
            },
          ),
      ],
    ];

    return Material(
      color: k.side,
      // unten keinen Rand: die getönte Fläche von „Konto & Einstellungen“ reicht bis ganz nach unten
      child: SafeArea(
        right: false,
        bottom: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Logo + Free/Pro
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Flexible(
                child: Align(
                  alignment: Alignment.centerLeft,
                  // Schrumpft auf schmalen Spalten mit, damit Plan-Abzeichen und Einklappen sichtbar bleiben
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200, maxHeight: 54),
                    // Helle eigene Spaltenfarbe: dunkles Logo
                    child: Image.asset(k.sideLight ? 'assets/brand/logo-mail-dark.png' : 'assets/brand/logo-mail-inverted.png',
                        fit: BoxFit.contain, semanticLabel: 'Angaro Mail'),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (!k.modern) _PlanBadge(pro: c.entitlements.pro),
              if (onCollapse != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: IconButton(
                    tooltip: tr('Seitenleiste einklappen'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 20,
                    color: k.sideMuted,
                    icon: const Icon(Icons.keyboard_double_arrow_left_rounded),
                    onPressed: onCollapse,
                  ),
                ),
            ]),
          ),
          // Modern: am Handy schreibt man über die runde Schaltfläche in der Liste – kein zweites „Schreiben“
          if (showCompose && !(k.modern && inDrawer))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
              child: _ComposeButton(onTap: () {
                close();
                ComposerScreen.open(context);
              }),
            ),
          // Mail | Kontakte (wie die Reiter im Webmailer)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: k.sideTint.withValues(alpha: .06), borderRadius: BorderRadius.circular(14)),
              // Heller Hintergrund gleitet zum gewählten Bereich (wie im Webmailer)
              child: Stack(children: [
                Positioned.fill(child: _Glide(index: const ['mail', 'calendar', 'commitments', 'contacts'].indexOf(c.page), count: 4)),
                Row(children: [
                _Tab(
                  icon: Icons.inbox_outlined,
                  label: tr('Mail'),
                  on: c.page == 'mail',
                  count: c.unifiedUnread,
                  onTap: () => select(const InboxSelection()),
                ),
                _Tab(
                  icon: Icons.calendar_today_outlined,
                  label: tr('Kalender'),
                  on: c.page == 'calendar',
                  onTap: () {
                    close();
                    if (MediaQuery.sizeOf(context).width >= 1100) {
                      c.setPage('calendar');
                    } else {
                      CalendarScreen.open(context);
                    }
                  },
                ),
                _Tab(
                  icon: Icons.handshake_outlined,
                  label: tr('Zusagen'),
                  on: c.page == 'commitments',
                  onTap: () {
                    close();
                    if (MediaQuery.sizeOf(context).width >= 1100) {
                      c.setPage('commitments');
                    } else {
                      CommitmentsScreen.open(context);
                    }
                  },
                ),
                _Tab(
                  icon: Icons.person_add_alt_outlined,
                  label: tr('Kontakte'),
                  on: c.page == 'contacts',
                  badge: c.upcomingBirthdays.any((b) => b.isToday),
                  onTap: () {
                    close();
                    ContactsScreen.open(context);
                  },
                ),
                ]),
              ]),
            ),
          ),
          const _UpdateNotice(),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
              if (k.modern) _SectionTitle(tr('Postfächer')),
              _Item(
                icon: Icons.inbox_outlined,
                label: tr('Alle Posteingänge'),
                count: c.unifiedUnread,
                selected: allInboxes,
                onTap: () => select(const InboxSelection()),
              ),
              // Gespeicherte Suchen (wie im Webmailer)
              if (c.savedSearches.isNotEmpty) ...[
                _SectionTitle(tr('Gespeicherte Suchen')),
                for (final x in c.savedSearches)
                  _Item(
                    icon: Icons.search_rounded,
                    label: x.name,
                    selected: false,
                    indent: 1,
                    onTap: () {
                      close();
                      SearchScreen.open(context, query: x.q);
                    },
                    trailing: IconButton(
                      tooltip: tr('Entfernen'),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () => c.removeSearch(x.q),
                    ),
                  ),
              ],
              if (!k.modern) ...protect,
              // Nur wenn etwas darin liegt (der Webmailer kennt diese Bereiche nicht als feste Einträge)
              if (c.snoozedCount > 0 || sel is SnoozedSelection)
              _Item(
                icon: Icons.schedule,
                label: tr('Später'),
                count: c.snoozedCount,
                muted: true,
                selected: sel is SnoozedSelection,
                onTap: () => select(const SnoozedSelection()),
              ),
              if (c.scheduled.isNotEmpty || sel is ScheduledSelection)
                _Item(
                  icon: Icons.schedule_send_outlined,
                  label: tr('Geplant'),
                  count: c.scheduled.length,
                  muted: true,
                  selected: sel is ScheduledSelection,
                  onTap: () => select(const ScheduledSelection()),
                ),
              if (c.awaiting.isNotEmpty || sel is AwaitingSelection)
              _Item(
                icon: Icons.hourglass_top_rounded,
                label: tr('Wartet auf Antwort'),
                count: c.awaiting.length,
                muted: true,
                selected: sel is AwaitingSelection,
                onTap: () => select(const AwaitingSelection()),
              ),
              if (k.modern) ...[const SizedBox(height: 6), _SectionTitle(tr('Konten'))],
              for (final a in c.accounts) ...[
                SizedBox(height: k.modern ? 6 : 14),
                _GreyWhenForeign(accountId: a.id, child: _AccountHeader(
                  account: a,
                  collapsed: _isCollapsed(c, a),
                  onTap: () {
                    // Klick auf das Konto klappt seine Ordner ein und aus (gemerkt je Gerät)
                    c.store.kvSet('ui.collapsed.${a.id}', _isCollapsed(c, a) ? null : '1');
                    c.dataChanged();
                  },
                )),
                if (!_isCollapsed(c, a))
                for (final f in c.folders[a.id] ?? const <Folder>[])
                  if (f.selectable)
                    _FolderDrop(
                      accountId: a.id,
                      folder: f,
                      child: _Item(
                      icon: folderIcon(f.role),
                      label: f.label,
                      onRename: () => renameFolderDialog(context, a, f),
                      indent: folderDepth(f.path),
                      count: f.role == FolderRole.inbox || f.role == FolderRole.junk || f.role == FolderRole.other ? f.unreadCount : 0,
                      selected: (f.role == FolderRole.inbox && sel is InboxSelection && sel.accountId == a.id) ||
                          sel is FolderSelection && sel.sameFolder(a.id, f.path),
                      onTap: () => select(f.role == FolderRole.inbox
                          ? InboxSelection(accountId: a.id)
                          : FolderSelection(a.id, f.path)),
                    )),
              ],
              const SizedBox(height: 12),
              _AddAccount(onTap: () {
                close();
                AddAccountScreen.open(context);
              }),
              if (k.modern) ...[const SizedBox(height: 10), _SectionTitle(tr('Schutz & Privatsphäre')), ...protect],
            ]),
          ),
          // Unten wie im Webmailer: „Konto & Einstellungen“ (einklappbar) mit Einstellungen,
          // Konto & Abo, Abmelden, Sprache und Version
          _Bottom(close: close),
        ]),
      ),
    );
  }
}

/// „Pro“ golden, „Free“ als Umriss – Tipp führt zu Angaro Pro.
class _PlanBadge extends StatelessWidget {
  const _PlanBadge({required this.pro});

  final bool pro;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => ProScreen.open(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: pro ? LinearGradient(colors: [k.accent, Color.lerp(k.accent, const Color(0xFFFF4FA3), .65)!]) : null,
            border: pro ? null : Border.all(color: k.sideInk.withValues(alpha: .35)),
            boxShadow: pro ? [BoxShadow(color: k.accent.withValues(alpha: .45), blurRadius: 10, offset: const Offset(0, 2))] : null,
          ),
          child: Text(pro ? 'PRO' : 'FREE',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9, color: pro ? Colors.white : k.sideInk)),
        ),
      ),
    );
  }
}

/// Goldene „Schreiben“-Schaltfläche mit weichem Schatten.
class _ComposeButton extends StatelessWidget {
  const _ComposeButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: k.accent.withValues(alpha: .30), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Material(
        color: k.accent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: 46,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.edit_outlined, color: k.onAccent, size: 19),
              const SizedBox(width: 8),
              Text(tr('Schreiben'), style: TextStyle(color: k.onAccent, fontWeight: FontWeight.w700, fontSize: 15)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Heller Hintergrund unter dem gewählten Reiter, gleitet beim Wechsel zum nächsten.
class _Glide extends StatelessWidget {
  const _Glide({required this.index, required this.count});

  /// Gewählter Reiter, -1 = keiner (z. B. Tresor) → ausgeblendet
  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final reduce = MediaQuery.of(context).disableAnimations;
    final i = index < 0 ? 0 : index;
    return AnimatedOpacity(
      opacity: index < 0 ? 0 : 1,
      duration: const Duration(milliseconds: 200),
      child: AnimatedAlign(
        alignment: Alignment(count < 2 ? 0 : -1 + 2 * i / (count - 1), 0),
        duration: reduce ? Duration.zero : const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        child: FractionallySizedBox(
          widthFactor: 1 / count,
          heightFactor: 1,
          // Neugestaltung: gewählter Bereich in der Primärfarbe
          child: DecoratedBox(
              decoration: BoxDecoration(
                  color: k.accent,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [BoxShadow(color: k.accent.withValues(alpha: .35), blurRadius: 10, offset: const Offset(0, 3))])),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.icon, required this.label, required this.on, required this.onTap, this.badge = false, this.count = 0});

  /// Zahl am Symbol (ungelesene Mails, wie im Webmailer)
  final int count;

  final IconData icon;
  final String label;
  final bool on;
  final bool badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Expanded(
      child: Material(
        // Hintergrund des gewählten Bereichs kommt vom gleitenden Feld dahinter (_Glide)
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(children: [
              Badge(
                  isLabelVisible: badge || count > 0,
                  smallSize: 8,
                  label: count > 0 ? Text(count > 99 ? '99+' : '$count', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)) : null,
                  backgroundColor: on ? k.onAccent : k.accent,
                  textColor: on ? k.accent : k.onAccent,
                  child: Icon(icon, size: 19, color: on ? k.onAccent : k.sideMuted)),
              const SizedBox(height: 3),
              Text(label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: on ? k.onAccent : k.sideMuted)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Download-Apps: neue Version auf angaro.io → Hinweis mit Schaltfläche „Herunterladen“.
class _UpdateNotice extends StatelessWidget {
  const _UpdateNotice();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: UpdateCheck.instance.available,
      builder: (context, version, _) {
        // iPhone/iPad/Android: Hinweis oben im Posteingang (message_list.dart)
        if (version == null || !(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return const SizedBox.shrink();
        final k = AngaroColors.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Material(
            color: k.accent.withValues(alpha: .16),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => unawaited(UpdateCheck.instance.open()),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(children: [
                  Icon(Icons.system_update_alt, size: 18, color: k.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('Neue Version {version} verfügbar', {'version': version}),
                          style: TextStyle(color: k.sideInk, fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(UpdateCheck.platform != null ? tr('Herunterladen') : tr('Aktualisieren'), style: TextStyle(color: k.accent, fontWeight: FontWeight.w600, fontSize: 12.5)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AddAccount extends StatelessWidget {
  const _AddAccount({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: k.sideMuted.withValues(alpha: .4)),
          ),
          child: Row(children: [
            Icon(Icons.add, size: 18, color: k.sideMuted),
            const SizedBox(width: 10),
            Text(tr('Mail-Konto hinzufügen'), style: TextStyle(color: k.sideMuted, fontSize: 14)),
          ]),
        ),
      ),
    );
  }
}

bool _isCollapsed(AppController c, Account a) => c.store.kvGet('ui.collapsed.${a.id}') == '1';

class _AccountHeader extends StatelessWidget {
  const _AccountHeader({required this.account, required this.collapsed, required this.onTap});

  final Account account;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: Color(account.colorValue), shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(account.email,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: k.sideInk.withValues(alpha: .92), fontSize: 14.5, fontWeight: FontWeight.w700)),
        ),
        AnimatedRotation(
          turns: collapsed ? -.25 : 0,
          duration: const Duration(milliseconds: 180),
          child: Icon(Icons.expand_more_rounded, size: 18, color: k.sideMuted),
        ),
      ]),
    ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count = 0,
    this.indent = 0,
    this.muted = false,
    this.dim = false,
    this.onRename,
    this.trailing,
  });

  /// Rechts statt Zähler (z. B. Pfeil zum Einklappen)
  final Widget? trailing;

  /// Rechtsklick / langes Drücken → „Umbenennen“
  final VoidCallback? onRename;

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int count;
  final int indent;

  /// Zähler grau statt farbig (z. B. Anzahl verschobener Mails).
  final bool muted;

  /// Untere Leiste: gedämpft wie im Webmailer
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final fg = selected ? (k.sideLight ? k.sideInk : Colors.white) : (dim ? k.sideMuted : k.sideInk.withValues(alpha: .92));
    final tile = Padding(
      padding: EdgeInsets.only(left: 14.0 * indent, bottom: 1),
      child: Material(
        color: selected ? Color.alphaBlend(k.accent.withValues(alpha: .28), k.side) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: k.sideTint.withValues(alpha: .06),
          onTap: onTap,
          onLongPress: onRename,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontSize: 14, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
              ),
              if (trailing != null) trailing!,
              // Zähler als getönte Pille (Neugestaltung)
              if (count > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                  decoration: BoxDecoration(
                      color: (muted ? k.sideMuted : k.accent).withValues(alpha: .2), borderRadius: BorderRadius.circular(999)),
                  child: Text('$count',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: muted ? k.sideMuted : Color.lerp(k.accent, k.sideLight ? Colors.black : Colors.white, .3))),
                ),
            ]),
          ),
        ),
      ),
    );
    if (onRename == null) return tile;
    return GestureDetector(
      onSecondaryTapUp: (d) async {
        final choice = await showMenu<String>(
          context: context,
          position: RelativeRect.fromLTRB(d.globalPosition.dx, d.globalPosition.dy, d.globalPosition.dx, 0),
          items: [PopupMenuItem(value: 'rename', child: Text(tr('Umbenennen')))],
        );
        if (choice == 'rename') onRename!();
      },
      child: tile,
    );
  }
}

/// Dialog zum Umbenennen eines Ordners.
Future<void> renameFolderDialog(BuildContext context, Account account, Folder f) async {
  final c = AppScope.read(context);
  final ctrl = TextEditingController(text: f.label);
  final standard = f.isSystem ? CoreText.current.folderRoleName(f.role) : null;
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Ordner umbenennen')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Name')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        const SizedBox(height: 12),
        Text(
          f.isSystem
              ? tr('Standardordner: Der Name ändert sich in Angaro auf all deinen Geräten. Am Server bleibt „{name}“, damit andere Mail-Programme den Ordner weiter finden.', {'name': f.name})
              : tr('Der Ordner wird am Server umbenannt – andere Mail-Programme sehen den neuen Namen auch.'),
          style: Theme.of(ctx).textTheme.bodySmall,
        ),
      ]),
      actions: [DialogActions(children: [
        if (standard != null && f.customName != null)
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: Text(tr('Standardname'))),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('Umbenennen'))),
      ])],
    ),
  );
  if (name == null) return;
  try {
    await c.renameFolder(account.id, f.path, name);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Umbenennen fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
    }
  }
}

class _Bottom extends StatefulWidget {
  const _Bottom({required this.close});

  final VoidCallback close;

  @override
  State<_Bottom> createState() => _BottomState();
}

class _BottomState extends State<_Bottom> {
  static const _key = 'ui.sideBottomOpen';
  late bool _open = AppScope.read(context).store.kvGet(_key) != 'false';

  void _toggle() {
    setState(() => _open = !_open);
    AppScope.read(context).store.kvSet(_key, _open ? 'true' : 'false');
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final lang = Tr.lang;
    if (k.modern) return _modern(context, c, k, lang);
    return DecoratedBox(
      // deutlich vom Mail-Bereich abgesetzt: eigene getönte Fläche mit kräftiger Linie
      decoration: BoxDecoration(
        color: k.sideTint.withValues(alpha: .045),
        border: Border(top: BorderSide(color: k.sideTint.withValues(alpha: .16))),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .05), blurRadius: 12, offset: const Offset(0, -4))],
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 8, 8, 10 + MediaQuery.paddingOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Item(
            icon: Icons.person_outline,
            label: tr('Konto & Einstellungen'),
            selected: false,
            trailing: AnimatedRotation(
              turns: _open ? 0 : -.25,
              duration: const Duration(milliseconds: 150),
              child: Icon(Icons.expand_more_rounded, size: 18, color: k.sideMuted),
            ),
            onTap: _toggle,
          ),
          if (_open) ...[
            _Item(
              icon: Icons.settings_outlined,
              label: tr('Einstellungen'),
              selected: false,
              dim: true,
              onTap: () {
                widget.close();
                SettingsScreen.open(context);
              },
            ),
            _Item(
              icon: Icons.person_outline,
              label: tr('Konto & Abo'),
              selected: false,
              dim: true,
              onTap: () {
                widget.close();
                // immer das Konto: dort anmelden, Plan sehen, Pro holen (nicht direkt die Pro-Seite)
                AccountScreen.open(context);
              },
            ),
            _Item(
              icon: Icons.help_outline_rounded,
              label: tr('Support'),
              selected: false,
              dim: true,
              onTap: () => launchUrl(Uri.parse('https://angaro.io/${Tr.lang}/support'), mode: LaunchMode.externalApplication),
            ),
            _Item(
              icon: Icons.bug_report_outlined,
              label: tr('Problem melden'),
              selected: false,
              dim: true,
              onTap: () {
                widget.close();
                ReportProblemScreen.open(context);
              },
            ),
            if (c.cloud.isSignedIn)
              _Item(
                icon: Icons.logout_rounded,
                label: tr('Abmelden'),
                selected: false,
                dim: true,
                onTap: () => signOut(context),
              ),
            Padding(
              padding: const EdgeInsets.only(left: 2, top: 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<String>(
                  tooltip: tr('Sprache'),
                  position: PopupMenuPosition.over,
                  onSelected: (v) => setLanguagePreference(c.store, v),
                  itemBuilder: (_) => [
                    for (final l in Tr.supported)
                      PopupMenuItem(
                        value: l,
                        child: Row(children: [
                          LanguageFlag(l),
                          const SizedBox(width: 10),
                          Text(languageNames[l] ?? l, style: TextStyle(fontWeight: l == lang ? FontWeight.w700 : FontWeight.w400)),
                        ]),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      LanguageFlag(lang, width: 18),
                      const SizedBox(width: 8),
                      Text(languageNames[lang] ?? lang, style: TextStyle(color: k.sideInk, fontSize: 14)),
                      const SizedBox(width: 4),
                      Icon(Icons.expand_less_rounded, size: 18, color: k.sideMuted),
                    ]),
                  ),
                ),
              ),
            ),
            // Version steht in den Einstellungen (unten in der Bereichsliste)
          ],
        ]),
      ),
    );
  }

  /// Sprache wählen (Modern: aus dem Konto-Menü)
  Future<void> _pickLanguage(BuildContext context, AppController c) async {
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(tr('Sprache')), children: [
        for (final l in Tr.supported)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, l),
            child: Row(children: [
              LanguageFlag(l),
              const SizedBox(width: 10),
              Text(languageNames[l] ?? l, style: TextStyle(fontWeight: l == Tr.lang ? FontWeight.w700 : FontWeight.w400)),
            ]),
          ),
      ]),
    );
    if (v != null) setLanguagePreference(c.store, v);
  }

  /// Oberfläche „Modern“: Konto-Karte (Menü mit Konto & Abo, Problem melden, Abmelden) und darunter
  /// zwei Schaltflächen Einstellungen / Hilfe plus Sprache
  Widget _modern(BuildContext context, AppController c, AngaroColors k, String lang) {
    final email = c.cloud.email ?? '';
    final initials = email.isEmpty ? 'A' : email.substring(0, email.length >= 2 ? 2 : 1).toUpperCase();
    Widget button(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: Material(
            color: k.sideTint.withValues(alpha: .07),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 17, color: k.sideInk),
                  const SizedBox(width: 7),
                  Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.sideInk, fontSize: 13.5, fontWeight: FontWeight.w600))),
                ]),
              ),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: k.sideTint.withValues(alpha: .10)))),
      padding: EdgeInsets.fromLTRB(12, 10, 12, 12 + MediaQuery.paddingOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PopupMenuButton<String>(
          tooltip: tr('Konto & Abo'),
          position: PopupMenuPosition.over,
          onSelected: (v) {
            switch (v) {
              case 'account':
                widget.close();
                AccountScreen.open(context);
              case 'problem':
                widget.close();
                ReportProblemScreen.open(context);
              case 'logout':
                signOut(context);
              case 'lang':
                _pickLanguage(context, c);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'account', child: Row(children: [const Icon(Icons.person_outline, size: 18), const SizedBox(width: 10), Text(tr('Konto & Abo'))])),
            PopupMenuItem(value: 'problem', child: Row(children: [const Icon(Icons.bug_report_outlined, size: 18), const SizedBox(width: 10), Text(tr('Problem melden'))])),
            PopupMenuItem(value: 'lang', child: Row(children: [LanguageFlag(lang, width: 18), const SizedBox(width: 10), Text(languageNames[lang] ?? lang)])),
            if (c.cloud.isSignedIn)
              PopupMenuItem(value: 'logout', child: Row(children: [const Icon(Icons.logout_rounded, size: 18), const SizedBox(width: 10), Text(tr('Abmelden'))])),
          ],
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
            decoration: BoxDecoration(color: k.sideTint.withValues(alpha: .06), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, gradient: LinearGradient(colors: [const Color(0xFF7C3AED), k.accent])),
                child: Text(initials, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(email.isEmpty ? tr('Konto & Abo') : email,
                    overflow: TextOverflow.ellipsis, style: TextStyle(color: k.sideInk, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 6),
              _PlanBadge(pro: c.entitlements.pro),
              Icon(Icons.unfold_more_rounded, size: 18, color: k.sideMuted),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          button(Icons.settings_outlined, tr('Einstellungen'), () {
            widget.close();
            SettingsScreen.open(context);
          }),
          const SizedBox(width: 8),
          button(Icons.help_outline_rounded, tr('Hilfe'),
              () => launchUrl(Uri.parse('https://angaro.io/${Tr.lang}/support'), mode: LaunchMode.externalApplication)),
        ]),
      ]),
    );
  }
}

/// Ausgegraut (Graustufen, blass) – für Postfächer, in die eine gezogene Mail nicht darf
Widget _grey(Widget child) => Opacity(
      opacity: .32,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0, //
          0, 0, 0, 1, 0,
        ]),
        child: child,
      ),
    );

/// Kontokopf beim Ziehen einer Mail aus einem anderen Konto ausgrauen (wie im Webmailer)
class _GreyWhenForeign extends StatelessWidget {
  const _GreyWhenForeign({required this.accountId, required this.child});

  final String accountId;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MessageSummary?>(
        valueListenable: draggingMail,
        builder: (context, dragged, _) => dragged != null && dragged.accountId != accountId
            ? MouseRegion(cursor: SystemMouseCursors.forbidden, child: _grey(child))
            : child,
      );
}

/// Ordner nimmt gezogene Mails an (Desktop) – leuchtet beim Darüberziehen golden auf.
class _FolderDrop extends StatelessWidget {
  const _FolderDrop({required this.accountId, required this.folder, required this.child});

  final String accountId;
  final Folder folder;
  final Widget child;

  // Nur innerhalb desselben Kontos und nicht in den eigenen Ordner
  bool _ok(MessageSummary m) => m.accountId == accountId && m.folderPath != folder.path;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final k = AngaroColors.of(context);
    return ValueListenableBuilder<MessageSummary?>(
      valueListenable: draggingMail,
      builder: (context, dragged, _) => DragTarget<MessageSummary>(
        onWillAcceptWithDetails: (d) => _ok(d.data),
        onAcceptWithDetails: (d) {
          c.move(d.data.ref, folder.path);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('Nach „{folder}“ verschoben', {'folder': folder.label})),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ));
        },
        builder: (context, candidates, rejected) {
          // Während des Ziehens: mögliche Ziele normal, nicht mögliche (fremdes Postfach,
          // eigener Ordner) abgeblendet mit Verbotszeichen am Mauszeiger
          final blocked = dragged != null && !_ok(dragged);
          Widget w = child;
          if (candidates.isNotEmpty) {
            w = DecoratedBox(
              decoration: BoxDecoration(
                color: k.accent.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Color.lerp(k.accent, Colors.white, .5)!, width: 2),
              ),
              child: child,
            );
          } else if (rejected.isNotEmpty) {
            w = DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFB4412B).withValues(alpha: .12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFB4412B).withValues(alpha: .6), width: 1.5),
              ),
              child: Stack(alignment: Alignment.centerRight, children: [
                Opacity(opacity: .5, child: child),
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: Icon(Icons.block_rounded, size: 16, color: Color(0xFFB4412B)),
                ),
              ]),
            );
          } else if (blocked) {
            // Fremdes Postfach: ganz ausgegraut · eigener Ordner (Herkunft): nur gedämpft
            w = dragged.accountId != accountId ? _grey(child) : Opacity(opacity: .45, child: child);
          }
          return MouseRegion(cursor: blocked ? SystemMouseCursors.forbidden : MouseCursor.defer, child: w);
        },
      ),
    );
  }
}


/// Eingeklappte Seitenleiste (Desktop): nur Symbole – Ausklappen, Schreiben, Mail,
/// Kalender, Zusagen, Kontakte und Einstellungen (wie im Webmailer).
class SidebarRail extends StatelessWidget {
  const SidebarRail({super.key, required this.onExpand});

  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    Widget item(IconData icon, String label, VoidCallback onTap, {bool on = false, int count = 0}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Tooltip(
            message: label,
            child: Material(
              color: on ? k.sideTint.withValues(alpha: .12) : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Stack(alignment: Alignment.center, children: [
                    Icon(icon, size: 21, color: on ? k.sideInk : k.sideMuted),
                    if (count > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(color: k.accent, shape: BoxShape.circle, border: Border.all(color: k.side, width: 1.5)),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Material(
      color: k.side,
      child: SafeArea(
        right: false,
        child: Column(children: [
          const SizedBox(height: 16),
          // Eingeklappt: das „A“ aus dem App-Symbol statt des ganzen Logos (wie im Webmailer)
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Image.asset('assets/brand/icon-a-160.png', width: 40, height: 40, semanticLabel: 'Angaro Mail'),
          ),
          const SizedBox(height: 10),
          item(Icons.keyboard_double_arrow_right_rounded, tr('Seitenleiste ausklappen'), onExpand),
          const SizedBox(height: 8),
          Tooltip(
            message: tr('Schreiben'),
            child: Material(
              color: k.accent,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => ComposerScreen.open(context),
                child: const SizedBox(width: 44, height: 44, child: Icon(Icons.edit_outlined, color: Colors.white, size: 20)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          item(Icons.inbox_outlined, tr('Mail'), () => c.select(const InboxSelection()), on: c.page == 'mail', count: c.unifiedUnread),
          item(Icons.calendar_today_outlined, tr('Kalender'), () => c.setPage('calendar'), on: c.page == 'calendar'),
          item(Icons.handshake_outlined, tr('Zusagen'), () => c.setPage('commitments'), on: c.page == 'commitments'),
          item(Icons.person_add_alt_outlined, tr('Kontakte'), () => ContactsScreen.open(context), on: c.page == 'contacts'),
          const Spacer(),
          item(Icons.settings_outlined, tr('Einstellungen'), () => SettingsScreen.open(context)),
          const SizedBox(height: 12),
        ]),
      ),
    );
  }
}


/// Kleine Überschrift in der Seitenleiste (z. B. „Gespeicherte Suchen“)
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Text(text.toUpperCase(),
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9, color: k.sideInk.withValues(alpha: .6))),
    );
  }
}
