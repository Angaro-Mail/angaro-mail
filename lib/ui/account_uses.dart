// Kontokarte „Nutzen für“ (Kontoeinstellungen): E-Mail, Kalender und Kontakte je Konto – gleich wie der
// Webmailer (components/webmail/AccountUses.tsx). Kontaktabgleich: ContactSync (angaro_core), AppController.syncContacts.
import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../state/app_controller.dart';
import '../calendar/calendar_data.dart';
import '../calendar/calendar_view.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
import 'kit.dart';
import 'style.dart';

class AccountUsesCard extends StatefulWidget {
  const AccountUsesCard({super.key, required this.account});

  final Account account;

  @override
  State<AccountUsesCard> createState() => _AccountUsesCardState();
}

class _AccountUsesCardState extends State<AccountUsesCard> {
  String? _busy; // 'mail' | 'cal' | 'contacts'
  String? _calErr;
  String? _ctErr;

  Account get a => widget.account;

  Map<String, Object?> _sync(AppController c) => c.settingsDoc('contact_sync');

  Future<void> _mail(bool on) async {
    setState(() => _busy = 'mail');
    try {
      await AppScope.read(context).setMailUse(a, on);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _cal(bool on) async {
    final repo = CalendarRepo(AppScope.read(context));
    setState(() => _calErr = null);
    if (!on) {
      repo.disconnect(a.email);
      setState(() {});
      return;
    }
    setState(() => _busy = 'cal');
    try {
      await connectAccountCalendar(context, repo, a);
    } catch (e) {
      if (mounted) setState(() => _calErr = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _contacts(bool on) async {
    final c = AppScope.read(context);
    final cur = _sync(c);
    setState(() => _ctErr = null);
    if (!on) {
      c.setSettingsDoc('contact_sync', {...cur, 'on': false});
      setState(() {});
      return;
    }
    setState(() => _busy = 'contacts');
    try {
      // Adressbuch suchen, danach gleich abgleichen (CardDAV über angaro.io)
      final r = await c.cloud.webCal('books', a.email);
      final books = [for (final b in (r['books'] as List? ?? const [])) (b as Map).cast<String, Object?>()];
      if (books.isEmpty) {
        if (mounted) setState(() => _ctErr = tr('Bei diesem Konto wurde kein Adressbuch gefunden.'));
        return;
      }
      c.setSettingsDoc('contact_sync', {
        'on': true, 'account': a.email, 'book': books.first['href'], 'bookName': books.first['name'] ?? '', 'lastSync': 0,
      });
      await _syncNow(c);
    } catch (e) {
      if (mounted) setState(() => _ctErr = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  String? _ctDone;

  Future<void> _syncNow(AppController c) async {
    setState(() {
      _ctErr = null;
      _ctDone = null;
    });
    try {
      final r = await c.syncContacts(force: true);
      if (mounted && r != null) {
        setState(() => _ctDone = tr('{a} übernommen, {b} hochgeladen, {c} gelöscht', {'a': r.fromBook, 'b': r.toBook, 'c': r.removed}));
      }
    } catch (e) {
      if (mounted) setState(() => _ctErr = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final repo = CalendarRepo(c);
    final cfg = repo.settings();
    final conf = cfg.accounts[a.email];
    final calOn = conf?.enabled == true;
    final sync = _sync(c);
    final contactsOn = sync['on'] == true && '${sync['account']}'.toLowerCase() == a.email.toLowerCase();
    final pop = a.isPop;
    final signedIn = c.cloud.isSignedIn;

    Widget use(IconData icon, String label, bool on, ValueChanged<bool>? onChanged) => Material(
            color: on ? k.accent.withValues(alpha: .07) : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: on ? k.accent : k.border, width: 1.5),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onChanged == null ? null : () => onChanged(!on),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                child: Row(children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: on ? k.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: on ? k.accent : k.sub.withValues(alpha: .5), width: 2),
                    ),
                    child: on ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
                  ),
                  const SizedBox(width: 8),
                  Icon(icon, size: 18, color: onChanged == null ? k.sub : k.text),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: onChanged == null ? k.sub : k.text)),
                  ),
                ]),
              ),
            ),
        );

    Widget sub(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Container(
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: k.text)),
              const SizedBox(height: 6),
              ...children,
            ]),
          ),
        );

    final idle = _busy == null;
    return AngaroCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CardTitle(tr('Nutzen für')),
        const SizedBox(height: 4),
        Text(tr('Wähle, wofür Angaro dieses Konto verwendet. Gilt auf allen Geräten.'), style: TextStyle(color: k.sub, fontSize: 13.5)),
        const SizedBox(height: 12),
        // breit: drei nebeneinander, am Handy untereinander (sonst werden die Wörter abgeschnitten)
        LayoutBuilder(builder: (context, box) {
          final tiles = [
            use(Icons.mail_outline_rounded, tr('E-Mail'), !a.mailOff, idle ? _mail : null),
            use(Icons.calendar_month_outlined, tr('Kalender'), calOn, idle && !pop && signedIn ? _cal : null),
            use(Icons.person_outline_rounded, tr('Kontakte'), contactsOn, idle && !pop && signedIn ? _contacts : null),
          ];
          if (box.maxWidth >= 480) {
            return Row(children: [
              for (final (i, t) in tiles.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: t)],
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, t) in tiles.indexed) ...[if (i > 0) const SizedBox(height: 8), t],
          ]);
        }),
        if (a.mailOff) ...[
          const SizedBox(height: 8),
          Text(tr('Aus: nur Kalender und Kontakte – keine Mails, keine Mitteilungen, nicht als Absender.'), style: TextStyle(color: k.sub, fontSize: 13)),
        ],
        if (!signedIn) ...[
          const SizedBox(height: 8),
          Text(tr('Melde dich mit deinem Angaro-Konto an, um diese Einstellung zu nutzen.'), style: TextStyle(color: k.sub, fontSize: 13)),
        ],
        if (calOn || _calErr != null || _busy == 'cal')
          sub(tr('Kalender'), [
            if (_busy == 'cal') Text(tr('Suche Kalender …'), style: TextStyle(color: k.sub, fontSize: 13)),
            if (_calErr != null) Text(_calErr!, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13)),
            if (calOn && conf != null)
              for (final cal in conf.calendars)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.trailing,
                  value: cal.visible,
                  secondary: Container(width: 10, height: 10, decoration: BoxDecoration(color: hexColor(cal.color), shape: BoxShape.circle)),
                  title: Text(cal.readOnly ? '${cal.name} (${tr('nur lesen')})' : cal.name),
                  onChanged: (v) {
                    cal.visible = v ?? true;
                    repo.saveSettings(cfg);
                    setState(() {});
                  },
                ),
            if (calOn)
              Align(
                alignment: Alignment.centerLeft,
                child: PillButton(label: tr('Aktualisieren'), icon: Icons.refresh_rounded, small: true, onPressed: idle ? () => _cal(true) : null),
              ),
          ]),
        if (contactsOn || _ctErr != null || _busy == 'contacts')
          sub(tr('Kontakte'), [
            if (_busy == 'contacts') Text(tr('Suche Adressbuch …'), style: TextStyle(color: k.sub, fontSize: 13)),
            if (_ctErr != null) Text(_ctErr!, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13)),
            if (contactsOn) ...[
              Text('${tr('Adressbuch')}: ${sync['bookName'] ?? ''}', style: TextStyle(color: k.text, fontSize: 14)),
              const SizedBox(height: 4),
              Text(tr('Der Abgleich läuft, während Angaro geöffnet ist – im Browser oder in der App.'), style: TextStyle(color: k.sub, fontSize: 13)),
              if (sync['lastSync'] is num && (sync['lastSync'] as num) > 0)
                Text(tr('Zuletzt abgeglichen: {v}', {'v': _when(DateTime.fromMillisecondsSinceEpoch((sync['lastSync'] as num).toInt()))}),
                    style: TextStyle(color: k.sub, fontSize: 13)),
              if (_ctDone != null) Text(_ctDone!, style: TextStyle(color: k.text, fontSize: 13)),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: PillButton(
                  label: tr('Jetzt abgleichen'),
                  icon: Icons.sync_rounded,
                  small: true,
                  onPressed: idle && !c.contactSyncBusy ? () => _syncNow(c) : null,
                ),
              ),
            ],
          ]),
      ]),
    );
  }

  static String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final time = '${two(t.hour)}:${two(t.minute)}';
    return t.year == now.year && t.month == now.month && t.day == now.day ? time : '${t.day}.${t.month}. $time';
  }
}
