import 'account_uses.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import '../services/errors.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../services/purchases.dart';
import 'add_account_screen.dart';
import 'kit.dart';
import 'pro_screen.dart';
import 'settings_panes.dart';
import '../calendar/calendar_view.dart';
import 'pin_dialog.dart';
import 'signature_preview.dart';
import 'style.dart';
import '../l10n/tr.dart';
import '../services/apple_reminders.dart';
import '../services/microsoft.dart';
import '../services/zoom.dart';
import '../services/google_meet.dart';
import '../services/todoist.dart';
import '../services/evernote.dart';
import '../services/notion.dart';
import '../services/dropbox.dart';
import '../services/google_drive.dart';
import '../services/box.dart';
import '../services/slack.dart';
import '../services/home_widgets.dart';
import '../state/app_controller.dart';
import 'format.dart';
import '../services/oauth_signin.dart';
import '../services/app_lock.dart';
import '../services/app_icon.dart';
import '../services/notifications.dart';
import '../services/tones.dart';
import '../services/push.dart';
import '../services/desktop_tray.dart';
import 'dialog_actions.dart';
import 'profile_photo.dart';
import 'leak_alert_pane.dart';
import 'report_problem.dart';
import 'wheel_picker.dart';

/// Einstellungen im Stil des Webmailers: Navigationsspalte links, Bereich rechts
/// (am Handy: Liste der Bereiche, jeder Bereich als eigene Seite).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.initial});

  final String? initial;

  static NavWindow window(BuildContext context, {String? initial}) => NavWindow(
        title: tr('Einstellungen'),
        initial: initial,
        // Gleiche Bereiche und Reihenfolge wie im Webmailer
        items: [
          // Gleiche Gruppen, Reihenfolge und Kachelfarben wie im Webmailer (TAB_GROUPS/TAB_COLORS in Settings.tsx);
          // „Umzug“ gibt es nur im Web, „Hilfe“ nur in den Apps
          NavItem('design', tr('Design'), Icons.image_outlined, group: tr('Allgemein'), color: const Color(0xFFB517E0)),
          NavItem('notify', tr('Benachrichtigungen'), Icons.notifications_none_rounded, group: tr('Allgemein'), color: const Color(0xFFE8693C)),
          NavItem('calendar', tr('Kalender'), Icons.calendar_today_outlined, group: tr('Allgemein'), color: const Color(0xFF3A7BD5)),
          NavItem('compose', tr('Schreiben'), Icons.send_outlined, group: tr('Senden & Antworten'), color: const Color(0xFF0099CA)),
          NavItem('signatures', tr('Signaturen'), Icons.draw_outlined, group: tr('Senden & Antworten'), color: const Color(0xFF7E57C2)),
          NavItem('templates', tr('Vorlagen'), Icons.drafts_outlined, group: tr('Senden & Antworten'), color: const Color(0xFF5F6B7A)),
          NavItem('replies', tr('Automatische Antworten'), Icons.reply_rounded, group: tr('Senden & Antworten'), color: const Color(0xFF1D9E75)),
          NavItem('receipts', tr('Lesebestätigung'), Icons.check_rounded, group: tr('Senden & Antworten'), color: const Color(0xFF1A8A66)),
          NavItem('rules', tr('Regeln'), Icons.sort_rounded, group: tr('Ordnung & Schutz'), color: const Color(0xFFB98535)),
          NavItem('senders', tr('Blockieren & Stumm'), Icons.block_rounded, group: tr('Ordnung & Schutz'), color: const Color(0xFFD4537E)),
          NavItem('chapar', 'Chapar', Icons.account_balance_outlined, group: tr('Ordnung & Schutz'), color: const Color(0xFF6247FF)),
          // Leak Alert: im Web unter Konto → Leak Alert, in den Apps hier (gleiche Daten, /v1/leak)
          NavItem('leak', 'Leak Alert', Icons.travel_explore_rounded, group: tr('Ordnung & Schutz'), color: const Color(0xFFE0533D)),
          NavItem('security', tr('Sicherheit'), Icons.verified_user_outlined, group: tr('Ordnung & Schutz'), color: const Color(0xFF1D9E75)),
          NavItem('integrations', tr('Erweiterungen'), Icons.cloud_upload_outlined, group: tr('Konto'), color: const Color(0xFF0099CA)),
          NavItem('accounts', tr('Konten'), Icons.person_outline_rounded, group: tr('Konto'), color: const Color(0xFF5F6B7A)),
          NavItem('help', tr('Hilfe'), Icons.help_outline_rounded, group: tr('Konto'), color: const Color(0xFFA8742A)),
        ],
        footer: Text('Angaro Mail ${AngaroVersion.label}'),
        builder: (ctx, id) => switch (id) {
          'design' => const _DesignPane(),
          'notify' => const _NotifyPane(),
          'compose' => const ComposePane(),
          'receipts' => const ReceiptsPane(),
          'replies' => const RepliesPane(),
          'rules' => const RulesPane(),
          'senders' => const SendersPane(),
          'security' => const _SecurityPane(),
          'signatures' => const _SignaturesScreen(),
          'templates' => const _TemplatesScreen(),
          'calendar' => const CalendarSettingsPane(),
          'chapar' => const _ChaparPane(),
          'leak' => const LeakAlertPane(),
          'integrations' => const _IntegrationsPane(),
          'help' => const _HelpPane(),
          _ => const _AccountsPane(),
        },
      );

  static Future<void> open(BuildContext context, {String? initial}) =>
      NavWindow.open(context, window(context, initial: initial));

  @override
  Widget build(BuildContext context) => window(context, initial: initial);
}

/// Hilfe: Problem melden und Supportportal
/// Sicherheit: zeigt, was quantensicher geschützt ist – nur Geschütztes, nach echtem Status des Push-Dienstes
class _SecurityPane extends StatefulWidget {
  const _SecurityPane();

  @override
  State<_SecurityPane> createState() => _SecurityPaneState();
}

class _SecurityPaneState extends State<_SecurityPane> {
  bool? _pq;

  @override
  void initState() {
    super.initState();
    final cloud = AppScope.read(context).cloud;
    if (!cloud.isSignedIn) {
      _pq = false;
    } else {
      cloud.pushWorkerKey().then((k) => k != null && cloud.pushQuantumSafe, onError: (_) => false).then((v) {
        if (mounted) setState(() => _pq = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final signedIn = AppScope.of(context).cloud.isSignedIn;
    const green = Color(0xFF1F9A66);
    final rows = <(IconData, String, String, String)>[
      if (signedIn) (Icons.sync_rounded, tr('Abgleich'), tr('Konten, Kontakte, Kalender und Einstellungen – Ende-zu-Ende verschlüsselt.'), 'AES-256'),
      if (_pq == true) ...[
        (Icons.notifications_none_rounded, tr('Zugangsdaten für Mitteilungen'), tr('Für den Push-Dienst versiegelt – nur er kann sie öffnen.'), 'ML-KEM-768 + P-256'),
        (Icons.schedule_rounded, tr('Geplante Mails'), tr('Bis zum Versand versiegelt.'), 'ML-KEM-768 + P-256'),
      ],
    ];
    Widget chip(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: green.withValues(alpha: .13), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_rounded, size: 13, color: green),
            const SizedBox(width: 4),
            Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: green)),
          ]),
        );
    return KitPane(children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: green.withValues(alpha: .25)),
          color: AngaroColors.of(context).calm ? AngaroColors.of(context).pane : null,
          gradient: AngaroColors.of(context).calm ? null : LinearGradient(colors: [green.withValues(alpha: .10), const Color(0xFF6B4DFF).withValues(alpha: .07)]),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: green),
            child: const Icon(Icons.verified_user_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(tr('Quantensicher geschützt'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: k.text)),
                if (signedIn)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                    decoration: BoxDecoration(color: green.withValues(alpha: .15), borderRadius: BorderRadius.circular(99)),
                    child: Text(tr('Aktiv'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: green)),
                  ),
              ]),
              const SizedBox(height: 4),
              Text(
                signedIn
                    ? tr('Diese Daten verschlüsselt Angaro mit Verfahren, die auch künftigen Quantencomputern standhalten.')
                    : tr('Melde dich bei Angaro Cloud an – dann sind Abgleich und Zugangsdaten quantensicher geschützt.'),
                style: TextStyle(fontSize: 13.5, height: 1.4, color: k.sub),
              ),
            ]),
          ),
        ]),
      ),
      if (signedIn && _pq == null)
        const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator.adaptive()))
      else
        for (final (icon, h, t, algo) in rows)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(border: Border.all(color: k.border), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Container(
                  width: 34, height: 34,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: const Color(0xFF6B4DFF).withValues(alpha: .10)),
                  child: Icon(icon, size: 18, color: const Color(0xFF6B4DFF)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(h, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: k.text)),
                    const SizedBox(height: 2),
                    Text(t, style: TextStyle(fontSize: 12.5, height: 1.35, color: k.sub)),
                    const SizedBox(height: 6),
                    chip(algo),
                  ]),
                ),
              ]),
            ),
          ),
    ]);
  }
}

class _HelpPane extends StatelessWidget {
  const _HelpPane();

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return ListView(padding: const EdgeInsets.all(16), children: [
      AngaroCard(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardTitle(tr('Problem melden')),
          const SizedBox(height: 6),
          Text(tr('Etwas funktioniert nicht? Schick uns eine kurze Beschreibung mit Diagnosedaten – so können wir den Fehler eingrenzen und beheben.'),
              style: TextStyle(color: k.sub, height: 1.4)),
          const SizedBox(height: 6),
          Text(tr('Es werden keine Mails, keine Passwörter und keine Kontakte übertragen.'),
              style: TextStyle(color: k.sub, fontSize: 13, height: 1.4)),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => ReportProblemScreen.open(context),
              icon: btnIcon(context, const Icon(Icons.bug_report_outlined, size: 18)),
              label: Text(tr('Problem melden')),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      AngaroCard(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CardTitle(tr('Support')),
          const SizedBox(height: 6),
          Text(tr('Fragen, Wünsche und Antworten zu deinen Tickets findest du im Supportportal.'), style: TextStyle(color: k.sub, height: 1.4)),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://angaro.io/${Tr.lang}/support'), mode: LaunchMode.externalApplication),
              icon: btnIcon(context, const Icon(Icons.open_in_new_rounded, size: 18)),
              label: Text(tr('Supportportal öffnen')),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      // Quellcode der Apps (AGPL-3.0) – Cloud, Website und Webmailer sind nicht enthalten
      AngaroCard(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const CardTitle('Open Source'),
          const SizedBox(height: 6),
          Text(tr('Der Quellcode der Angaro-Apps ist offen (AGPL-3.0). So kann jeder nachprüfen, was die App mit deinen Mails macht.'),
              style: TextStyle(color: k.sub, height: 1.4)),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://github.com/Angaro-Mail/angaro-mail'), mode: LaunchMode.externalApplication),
              icon: btnIcon(context, const Icon(Icons.code_rounded, size: 18)),
              label: Text(tr('Quellcode ansehen')),
            ),
          ),
        ]),
      ),
    ]);
  }
}

/// Hinweis „Mit Angaro Pro“ über gesperrten Einstellungen.
class _ProBanner extends StatelessWidget {
  const _ProBanner();

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(color: a.sel, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(Icons.star_outline_rounded, size: 18, color: a.accent),
        const SizedBox(width: 8),
        Expanded(child: Text(tr('Mit Angaro Pro'), style: TextStyle(color: a.accent, fontWeight: FontWeight.w600))),
        PillButton(label: tr(PurchaseService.proLabelKey), kind: PillKind.gold, small: true, onPressed: () => ProScreen.open(context)),
      ]),
    );
  }
}

/// Erweiterungen (Pro): Angaro mit anderen Apps verbinden – zuerst Apple Erinnerungen, weitere folgen
class _IntegrationsPane extends StatefulWidget {
  const _IntegrationsPane();

  @override
  State<_IntegrationsPane> createState() => _IntegrationsPaneState();
}

class _IntegrationsPaneState extends State<_IntegrationsPane> {
  String _status = 'unknown';
  bool _msBusy = false;
  bool _zoomBusy = false;
  bool _meetBusy = false;
  bool _todoistBusy = false;
  bool _evernoteBusy = false;
  bool _notionBusy = false;
  bool _dropboxBusy = false;
  bool _driveBusy = false;
  bool _boxBusy = false;
  bool _slackBusy = false;

  @override
  void initState() {
    super.initState();
    AppleReminders.status().then((s) {
      if (mounted) setState(() => _status = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final doc = c.settingsDoc('integrations');
    return IntegrationsView(
      pro: c.isPro,
      supported: AppleReminders.supported,
      remindersOn: c.isPro && AppleReminders.supported && doc['reminders'] != false,
      thingsOn: c.isPro && AppleReminders.supported && doc['things'] == true,
      denied: _status == 'denied',
      proBanner: const _ProBanner(),
      onReminders: (v) async {
        if (!c.isPro) {
          await ProScreen.open(context);
          return;
        }
        c.setSettingsDoc('integrations', {...doc, 'reminders': v});
      },
      msConnected: Microsoft.connected(c),
      msEmail: Microsoft.of(c).email,
      msBusy: _msBusy,
      onMsConnect: () async {
        setState(() => _msBusy = true);
        try {
          await Microsoft.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Verbindung mit Microsoft fehlgeschlagen: {v}', {'v': friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _msBusy = false);
        }
      },
      onMsDisconnect: () => Microsoft.disconnect(c),
      zoomConnected: Zoom.connected(c),
      zoomEmail: Zoom.of(c).email,
      zoomBusy: _zoomBusy,
      onZoomConnect: () async {
        setState(() => _zoomBusy = true);
        try {
          await Zoom.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Verbindung mit Zoom fehlgeschlagen: {v}', {'v': e is ZoomException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _zoomBusy = false);
        }
      },
      onZoomDisconnect: () => Zoom.disconnect(c),
      meetConnected: GoogleMeet.connected(c),
      meetBusy: _meetBusy,
      onMeetConnect: () async {
        setState(() => _meetBusy = true);
        try {
          await GoogleMeet.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Verbindung mit Google fehlgeschlagen: {v}', {'v': e is GoogleMeetException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _meetBusy = false);
        }
      },
      onMeetDisconnect: () => GoogleMeet.disconnect(c),
      todoistConnected: Todoist.connected(c),
      todoistBusy: _todoistBusy,
      onTodoistConnect: () async {
        setState(() => _todoistBusy = true);
        try {
          await Todoist.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Verbindung mit Todoist fehlgeschlagen: {v}', {'v': e is TodoistException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _todoistBusy = false);
        }
      },
      onTodoistDisconnect: () => Todoist.disconnect(c),
      evernoteConnected: Evernote.connected(c),
      evernoteBusy: _evernoteBusy,
      onEvernoteConnect: () async {
        setState(() => _evernoteBusy = true);
        try {
          await Evernote.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is EvernoteException && e.code == 'not_configured'
                    ? tr('Evernote ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Evernote fehlgeschlagen: {v}', {'v': e is EvernoteException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _evernoteBusy = false);
        }
      },
      onEvernoteDisconnect: () => Evernote.disconnect(c),
      notionConnected: Notion.connected(c),
      notionBusy: _notionBusy,
      onNotionConnect: () async {
        setState(() => _notionBusy = true);
        try {
          await Notion.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is NotionException && e.code == 'not_configured'
                    ? tr('Notion ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Notion fehlgeschlagen: {v}', {'v': e is NotionException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _notionBusy = false);
        }
      },
      onNotionDisconnect: () => Notion.disconnect(c),
      dropboxConnected: Dropbox.connected(c),
      dropboxBusy: _dropboxBusy,
      onDropboxConnect: () async {
        setState(() => _dropboxBusy = true);
        try {
          await Dropbox.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is DropboxException && e.code == 'not_configured'
                    ? tr('Dropbox ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Dropbox fehlgeschlagen: {v}', {'v': e is DropboxException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _dropboxBusy = false);
        }
      },
      onDropboxDisconnect: () => Dropbox.disconnect(c),
      driveConnected: GoogleDrive.connected(c),
      driveBusy: _driveBusy,
      onDriveConnect: () async {
        setState(() => _driveBusy = true);
        try {
          await GoogleDrive.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is GoogleMeetException && e.code == 'not_configured'
                    ? tr('Google Drive ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Google Drive fehlgeschlagen: {v}', {'v': e is GoogleMeetException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _driveBusy = false);
        }
      },
      onDriveDisconnect: () => GoogleDrive.disconnect(c),
      boxConnected: BoxCloud.connected(c),
      boxBusy: _boxBusy,
      onBoxConnect: () async {
        setState(() => _boxBusy = true);
        try {
          await BoxCloud.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is BoxException && e.code == 'not_configured'
                    ? tr('Box ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Box fehlgeschlagen: {v}', {'v': e is BoxException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _boxBusy = false);
        }
      },
      onBoxDisconnect: () => BoxCloud.disconnect(c),
      slackConnected: Slack.connected(c),
      slackTeam: Slack.of(c).team,
      slackBusy: _slackBusy,
      onSlackConnect: () async {
        setState(() => _slackBusy = true);
        try {
          await Slack.connect(c);
        } catch (e) {
          if (context.mounted && !'$e'.contains('CANCELED')) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(e is SlackException && e.code == 'not_configured'
                    ? tr('Slack ist noch nicht eingerichtet.')
                    : tr('Verbindung mit Slack fehlgeschlagen: {v}', {'v': e is SlackException ? e.code : friendlyError(e)}))));
          }
        } finally {
          if (mounted) setState(() => _slackBusy = false);
        }
      },
      onSlackDisconnect: () => Slack.disconnect(c),
      onThings: (v) async {
        if (!c.isPro) {
          await ProScreen.open(context);
          return;
        }
        c.setSettingsDoc('integrations', {...doc, 'things': v});
      },
    );
  }
}

/// Inhalt von „Erweiterungen“ (ohne Controller – auch für die Vorschau)
class IntegrationsView extends StatelessWidget {
  const IntegrationsView({super.key, required this.pro, required this.supported, required this.remindersOn, required this.denied, required this.onReminders, this.thingsOn = false, this.onThings, this.proBanner, this.msEmail, this.msConnected = false, this.msBusy = false, this.onMsConnect, this.onMsDisconnect, this.zoomEmail, this.zoomConnected = false, this.zoomBusy = false, this.onZoomConnect, this.onZoomDisconnect, this.meetConnected = false, this.meetBusy = false, this.onMeetConnect, this.onMeetDisconnect, this.todoistConnected = false, this.todoistBusy = false, this.onTodoistConnect, this.onTodoistDisconnect, this.evernoteConnected = false, this.evernoteBusy = false, this.onEvernoteConnect, this.onEvernoteDisconnect, this.notionConnected = false, this.notionBusy = false, this.onNotionConnect, this.onNotionDisconnect, this.dropboxConnected = false, this.dropboxBusy = false, this.onDropboxConnect, this.onDropboxDisconnect, this.driveConnected = false, this.driveBusy = false, this.onDriveConnect, this.onDriveDisconnect, this.boxConnected = false, this.boxBusy = false, this.onBoxConnect, this.onBoxDisconnect, this.slackConnected = false, this.slackBusy = false, this.slackTeam, this.onSlackConnect, this.onSlackDisconnect});

  final bool pro, supported, remindersOn, thingsOn, denied, msConnected, msBusy, zoomConnected, zoomBusy, meetConnected, meetBusy;
  final VoidCallback? onMeetConnect, onMeetDisconnect, onTodoistConnect, onTodoistDisconnect;
  final bool todoistConnected, todoistBusy, evernoteConnected, evernoteBusy;
  final VoidCallback? onEvernoteConnect, onEvernoteDisconnect, onNotionConnect, onNotionDisconnect;
  final bool notionConnected, notionBusy, dropboxConnected, dropboxBusy;
  final VoidCallback? onDropboxConnect, onDropboxDisconnect, onDriveConnect, onDriveDisconnect;
  final bool driveConnected, driveBusy, boxConnected, boxBusy;
  final VoidCallback? onBoxConnect, onBoxDisconnect, onSlackConnect, onSlackDisconnect;
  final bool slackConnected, slackBusy;
  final String? slackTeam;
  final String? msEmail, zoomEmail;
  final VoidCallback? onMsConnect, onMsDisconnect, onZoomConnect, onZoomDisconnect;
  final ValueChanged<bool> onReminders;
  final ValueChanged<bool>? onThings;
  final Widget? proBanner;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final soon = <(String, List<(String?, String, String)>)>[];
    // Erweiterung mit Schalter rechts – ohne Pro „Pro“, auf anderen Geräten „Nur Apple“
    Widget toggle(String brand, String title, String text, bool value, ValueChanged<bool>? onChanged, {bool last = false}) => KitRow(
          leading: BrandTile(brand),
          title: title,
          subtitle: supported ? text : '$text ${tr('Nur auf iPhone, iPad und Mac verfügbar.')}',
          subtitleLines: 4,
          divider: !last,
          onTap: !supported || onChanged == null ? null : () => onChanged(!value),
          trailing: !supported
              ? TagChip(tr('Nur Apple'))
              : !pro
                  ? const ProPill()
                  : Switch.adaptive(value: value, onChanged: onChanged),
        );
    return KitPane(children: [
      if (!pro && proBanner != null) proBanner!,
      Text(tr('Verbinde Angaro mit den Apps, die du täglich nutzt.'), style: TextStyle(color: a.sub, fontSize: 14, height: 1.4)),
      SectionLabel(tr('Verfügbar')),
      KitRow(
        leading: const IconTile(Icons.videocam_outlined, size: 34),
        title: tr('Besprechungen beitreten'),
        subtitle: tr('Teams-, Zoom-, Meet- und Webex-Links in Mails und Terminen werden erkannt – mit einem Tipp auf „Beitreten“ bist du dabei.'),
        subtitleLines: 6,
        trailing: TagChip(tr('Immer aktiv'), tone: TagTone.ok),
      ),
      toggle('reminders', tr('Erinnerungen'),
          tr('Mails direkt in der App in Erinnerungen verwandeln – mit Fälligkeitsdatum, Uhrzeit und Link zurück zur Mail.'), remindersOn, onReminders),
      if (remindersOn && denied)
        Padding(
          padding: const EdgeInsets.only(left: 48, bottom: 8),
          child: Text(tr('Kein Zugriff auf Erinnerungen – in den Systemeinstellungen bei Angaro erlauben'),
              style: const TextStyle(color: Color(0xFFB4412B), fontSize: 13.5)),
        ),
      toggle('things', 'Things',
          tr('Mails als Aufgabe an Things senden – mit Fälligkeit, Uhrzeit und Link zurück zur Mail. Things muss installiert sein.'), thingsOn, onThings,
          last: true),
      // Microsoft: eine Verbindung für OneDrive, OneNote, To Do und Teams – auf allen Geräten
      SectionLabel('Microsoft'),
      KitRow(
        leading: const BrandTile('microsoft'),
        title: 'Microsoft',
        subtitle: msConnected ? tr('Verbunden') : tr('Einmal verbinden – gilt auf allen deinen Geräten. Die Anmeldung bleibt verschlüsselt bei dir.'),
        subtitleLines: 3,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: msConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: msBusy,
                kind: msConnected ? PillKind.ghost : PillKind.primary,
                onPressed: msConnected ? onMsDisconnect : onMsConnect,
              ),
      ),
      for (final (i, (icon, name, text)) in <(String, String, String)>[
        ('onedrive', 'OneDrive', tr('Mails und Anhänge in OneDrive speichern – im Ordner „Angaro Mail“.')),
        ('onenote', 'OneNote', tr('Mails direkt in der App in Notizen verwandeln, um Ideen und Infos festzuhalten.')),
        ('todo', 'Microsoft To Do', tr('Mails als Aufgabe anlegen – mit Fälligkeit und Erinnerung.')),
        ('teams', 'Microsoft Teams', tr('Teams-Besprechung im Termin anlegen – nur mit Firmen- oder Schulkonten.')),
      ].indexed)
        KitRow(
          leading: BrandTile(icon, dim: !msConnected),
          title: name,
          // verbunden: nur Name und „Aktiv“, Beschreibung nur solange nicht verbunden
          subtitle: msConnected ? null : text,
          subtitleLines: 3,
          trailing: msConnected && pro ? TagChip(tr('Aktiv'), tone: TagTone.ok) : null,
          divider: i < 3,
        ),
      // Zoom: Besprechung im Termin anlegen – eine Verbindung für alle Geräte
      SectionLabel('Zoom'),
      KitRow(
        leading: BrandTile('zoom', dim: !zoomConnected),
        title: 'Zoom',
        subtitle: zoomConnected ? tr('Verbunden') : tr('Zoom-Besprechung im Termin anlegen – der Link landet direkt im Termin.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: zoomConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: zoomBusy,
                kind: zoomConnected ? PillKind.ghost : PillKind.primary,
                onPressed: zoomConnected ? onZoomDisconnect : onZoomConnect,
              ),
      ),
      // Google Meet: Meet-Link im Termin anlegen
      SectionLabel('Google'),
      KitRow(
        leading: BrandTile('meet', dim: !meetConnected),
        title: 'Google Meet',
        subtitle: meetConnected ? tr('Verbunden') : tr('Meet-Besprechung im Termin anlegen – der Link landet direkt im Termin.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: meetConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: meetBusy,
                kind: meetConnected ? PillKind.ghost : PillKind.primary,
                onPressed: meetConnected ? onMeetDisconnect : onMeetConnect,
              ),
      ),
      // Todoist: Mail als Aufgabe
      SectionLabel('Todoist'),
      KitRow(
        leading: BrandTile('todoist', dim: !todoistConnected),
        title: 'Todoist',
        subtitle: todoistConnected ? tr('Verbunden') : tr('Mails als Aufgabe in Todoist anlegen – mit Fälligkeit.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: todoistConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: todoistBusy,
                kind: todoistConnected ? PillKind.ghost : PillKind.primary,
                onPressed: todoistConnected ? onTodoistDisconnect : onTodoistConnect,
              ),
      ),
      // Evernote: Mail als Notiz
      SectionLabel('Evernote'),
      KitRow(
        leading: BrandTile('evernote', dim: !evernoteConnected),
        title: 'Evernote',
        subtitle: evernoteConnected ? tr('Verbunden') : tr('Mails direkt in der App in Notizen verwandeln – mit Notizbuch und Tags.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: evernoteConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: evernoteBusy,
                kind: evernoteConnected ? PillKind.ghost : PillKind.primary,
                onPressed: evernoteConnected ? onEvernoteDisconnect : onEvernoteConnect,
              ),
      ),
      // Notion: Mail als Seite in einer Datenbank
      SectionLabel('Notion'),
      KitRow(
        leading: BrandTile('notion', dim: !notionConnected),
        title: 'Notion',
        subtitle: notionConnected ? tr('Verbunden') : tr('Mails als Seite in einer Notion-Datenbank ablegen.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: notionConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: notionBusy,
                kind: notionConnected ? PillKind.ghost : PillKind.primary,
                onPressed: notionConnected ? onNotionDisconnect : onNotionConnect,
              ),
      ),
      // Dropbox: Mails und Anhänge speichern
      SectionLabel('Dropbox'),
      KitRow(
        leading: BrandTile('dropbox', dim: !dropboxConnected),
        title: 'Dropbox',
        subtitle: dropboxConnected ? tr('Verbunden') : tr('Mails und Anhänge in Dropbox speichern – im Ordner „Apps/Angaro Mail“.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: dropboxConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: dropboxBusy,
                kind: dropboxConnected ? PillKind.ghost : PillKind.primary,
                onPressed: dropboxConnected ? onDropboxDisconnect : onDropboxConnect,
              ),
      ),
      // Google Drive: Mails und Anhänge speichern
      SectionLabel('Google Drive'),
      KitRow(
        leading: BrandTile('gdrive', dim: !driveConnected),
        title: 'Google Drive',
        subtitle: driveConnected ? tr('Verbunden') : tr('Mails und Anhänge in Google Drive speichern – im Ordner „Angaro Mail“.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: driveConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: driveBusy,
                kind: driveConnected ? PillKind.ghost : PillKind.primary,
                onPressed: driveConnected ? onDriveDisconnect : onDriveConnect,
              ),
      ),
      // Box: Mails und Anhänge speichern
      SectionLabel('Box'),
      KitRow(
        leading: BrandTile('box', dim: !boxConnected),
        title: 'Box',
        subtitle: boxConnected ? tr('Verbunden') : tr('Mails und Anhänge in Box speichern – im Ordner „Angaro Mail“.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: boxConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: boxBusy,
                kind: boxConnected ? PillKind.ghost : PillKind.primary,
                onPressed: boxConnected ? onBoxDisconnect : onBoxConnect,
              ),
      ),
      // Slack: Mail in einen Kanal teilen
      SectionLabel('Slack'),
      KitRow(
        leading: BrandTile('slack', dim: !slackConnected),
        title: 'Slack',
        subtitle: slackConnected ? (slackTeam != null ? '${tr('Verbunden')} · $slackTeam' : tr('Verbunden')) : tr('Mails in einen Slack-Kanal teilen – mit einer Notiz dazu.'),
        subtitleLines: 3,
        divider: false,
        trailing: !pro
            ? const ProPill()
            : PillButton(
                label: slackConnected ? tr('Trennen') : tr('Verbinden'),
                small: true,
                busy: slackBusy,
                kind: slackConnected ? PillKind.ghost : PillKind.primary,
                onPressed: slackConnected ? onSlackDisconnect : onSlackConnect,
              ),
      ),
      // Bald verfügbar – nach Einsatz gruppiert
      for (final (group, items) in soon) ...[
        SectionLabel(group),
        for (final (i, (icon, name, text)) in items.indexed)
          KitRow(
            leading: icon == null ? IconTile(Icons.autorenew_rounded, size: 34, color: a.sub) : BrandTile(icon, dim: true),
            title: name,
            subtitle: text,
            trailing: TagChip(tr('Bald')),
            subtitleLines: 3,
            divider: i < items.length - 1,
          ),
      ],
    ]);
  }
}

/// Symbol eines Dienstes – bewusst neutral (keine fremden Logos ohne Erlaubnis der Markeninhaber)
class BrandTile extends StatelessWidget {
  const BrandTile(this.brand, {super.key, this.dim = false});

  final String brand;
  final bool dim;
  static const _icons = <String, IconData>{
    'reminders': Icons.checklist_rounded,
    'things': Icons.check_box_outlined,
    'microsoft': Icons.grid_view_rounded,
    'onedrive': Icons.cloud_upload_outlined,
    'onenote': Icons.edit_note_rounded,
    'todo': Icons.check_circle_outline_rounded,
    'teams': Icons.groups_outlined,
    'zoom': Icons.videocam_outlined,
    'meet': Icons.video_call_outlined,
    'todoist': Icons.task_alt_rounded,
    'evernote': Icons.sticky_note_2_outlined,
    'notion': Icons.article_outlined,
    'dropbox': Icons.cloud_outlined,
    'gdrive': Icons.add_to_drive_outlined,
    'box': Icons.archive_outlined,
    'slack': Icons.tag_rounded,
  };

  @override
  Widget build(BuildContext context) =>
      IconTile(_icons[brand] ?? Icons.extension_outlined, size: 34, color: dim ? AngaroColors.of(context).sub : null);
}

/// Chapar (Pro): Wegwerf-Adressen @chaparbox.com – eigener Bereich wie im Webmailer
class _ChaparPane extends StatelessWidget {
  const _ChaparPane();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    return KitPane(children: [
      ToggleRow(
        title: tr('Chapar – Wegwerf-Adressen'),
        subtitle: tr('Eigene Adressen @chaparbox.com für Gewinnspiele, Shops und Newsletter. Sie erscheinen als Ordner „Chapar“.'),
        locked: !c.isPro && !c.chaparOn,
        value: c.chaparOn,
        onChanged: (v) async {
          if (v && !c.isPro) {
            await ProScreen.open(context);
            if (!c.isPro) return;
          }
          c.setChaparOn(v);
        },
      ),
      const SizedBox(height: 10),
      Text(tr('Reine Empfangsadresse – antworten ist nicht möglich. Noch {n} von {max} Adressen frei.', {
        'n': (c.chapar?.max ?? 20) - (c.chapar?.aliases.length ?? 0),
        'max': c.chapar?.max ?? 20,
      }), style: TextStyle(color: a.sub, fontSize: 13.5)),
    ]);
  }
}

/// Windows: Verhalten beim Schließen und Start mit Windows
class _WindowsPane extends StatefulWidget {
  const _WindowsPane();

  @override
  State<_WindowsPane> createState() => _WindowsPaneState();
}

class _WindowsPaneState extends State<_WindowsPane> {
  bool _autostart = false;

  DesktopTray get _t => DesktopTray.instance;

  @override
  void initState() {
    super.initState();
    _t.autostartEnabled().then((v) {
      if (mounted) setState(() => _autostart = v ?? false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tray = _t.trayOnClose;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel(tr('Fenster')),
      ToggleRow(
        title: tr('Statt Schließen minimieren'),
        subtitle: tr('Das × schließt nur das Fenster – Angaro läuft im Infobereich neben der Uhr weiter und meldet neue Mails sofort. Beenden über das Symbol im Infobereich.'),
        value: tray,
        onChanged: (v) async {
          await _t.setTrayOnClose(v);
          final auto = await _t.autostartEnabled() ?? false;
          if (mounted) setState(() => _autostart = auto);
        },
      ),
      ToggleRow(
        title: tr('Mit Windows starten'),
        subtitle: tr('Startet Angaro beim Hochfahren im Infobereich, ohne Fenster.'),
        value: tray && _autostart,
        onChanged: tray
            ? (v) async {
                setState(() => _autostart = v);
                await _t.setAutostart(v);
              }
            : null,
      ),
    ]);
  }
}

class _IconChoice extends StatelessWidget {
  const _IconChoice({required this.asset, required this.label, required this.selected, required this.locked, required this.onTap});

  final String asset;
  final String label;
  final bool selected;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          decoration: BoxDecoration(
            color: a.chip,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? a.accent : a.border, width: selected ? 2 : 1),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.asset(asset, width: 64, height: 64)),
            const SizedBox(height: 2),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: TextStyle(color: a.text, height: 1.15, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              if (locked) ...[const SizedBox(width: 6), Icon(Icons.lock_outline, size: 15, color: a.sub)],
            ]),
          ]),
        ),
      ),
    );
  }
}

class _DesignPane extends StatelessWidget {
  const _DesignPane();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final current = c.data.appearance();
    final unlocked = c.has(Extension.themes);
    final privacy = c.settingsDoc('privacy');
    return KitPane(children: [
      if (DesktopTray.supported) const _WindowsPane(),
      // Stil – für alle (auch ohne Pro), gilt auf allen Geräten
      SectionLabel(tr('Stil')),
      Align(
        alignment: Alignment.centerLeft,
        child: Segmented<bool>(
          items: [(false, tr('Verspielt')), (true, tr('Ruhig'))],
          value: current.calm,
          onChanged: (v) => c.setDesign(current.copyWith(calm: v)),
        ),
      ),
      const SizedBox(height: 6),
      Text(tr('Ruhig: schlichte, neutrale Flächen ohne Verläufe, Effekte und Symbole in den Einstellungen. Gilt auf allen Geräten.'),
          style: TextStyle(color: a.sub, fontSize: 13)),
      SectionLabel(tr('Darstellung')),
      Align(
        alignment: Alignment.centerLeft,
        child: Segmented<String>(
          items: [('system', tr('Wie das System')), ('light', tr('Hell')), ('dark', tr('Dunkel'))],
          value: c.themeChoice,
          onChanged: c.setThemeChoice,
        ),
      ),
      const SizedBox(height: 6),
      Text(tr('Gilt für dieses Gerät.'), style: TextStyle(color: a.sub, fontSize: 13)),
      // Kompakte Mail-Liste (für alle, auch ohne Pro): aus = Vorschauzeile unter dem Betreff
      SectionLabel(tr('Mail-Liste')),
      ToggleRow(
        title: tr('Kompakte Mail-Liste'),
        subtitle: tr('Nur Name und Betreff. Ausgeschaltet zeigt Angaro darunter auch den Anfang der Mail.'),
        value: current.compact,
        onChanged: (v) => c.setDesign(current.copyWith(compact: v)),
      ),
      ToggleRow(
        title: tr('Unterhaltungen zusammenfassen'),
        subtitle: tr('Antworten mit demselben Betreff erscheinen als eine Zeile mit Anzahl – ein Tipp klappt sie auf.'),
        value: current.threads,
        onChanged: (v) => c.setDesign(current.copyWith(threads: v)),
      ),
      SectionLabel(tr('Farbwelt')),
      if (!unlocked) const _ProBanner(),
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth > 520 ? 3 : 2;
        final w = (box.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final e in AppearanceSettings.palettes.entries)
            Opacity(
              opacity: unlocked || e.key == 'angaro' ? 1 : .5,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  if (e.key != 'angaro' && !await requirePro(context, Extension.themes)) return;
                  c.setDesign(current.copyWith(palette: e.key));
                },
                child: Container(
                  width: w,
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: a.chip,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: current.palette == e.key ? a.accent : a.border, width: current.palette == e.key ? 2 : 1),
                  ),
                  child: Row(children: [
                    // Vorschau wie im Webmailer: linke Spalte + Schaltflächenfarbe
                    Container(
                      width: 20,
                      height: 20,
                      clipBehavior: Clip.antiAlias,
                      decoration: const BoxDecoration(shape: BoxShape.circle),
                      child: CustomPaint(painter: _Swatch(
                        AngaroColors.sides[e.key] ?? AngaroColors.sides['angaro']!,
                        AngaroColors.accents[e.key] ?? AngaroColors.accents['angaro']!,
                      )),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e.value.$1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: a.text, fontWeight: current.palette == e.key ? FontWeight.w700 : FontWeight.w500))),
                  ]),
                ),
              ),
            ),
          _CustomColors(current: current, unlocked: unlocked, tileWidth: w),
        ]);
      }),
      _CustomColors(current: current, unlocked: unlocked),
      // Zweite Farbe des Seitenhintergrunds (Verlauf) – unabhängig von der Farbwelt wählbar; bei Ruhig ausgeblendet
      if (!current.calm) ...[
        SectionLabel(tr('Hintergrund')),
        Text(tr('Zweite Farbe des Verlaufs im Hintergrund der Seiten.'), style: TextStyle(color: a.sub, fontSize: 13)),
        const SizedBox(height: 10),
        _GlowPicker(current: current, unlocked: unlocked),
      ],
      const SizedBox(height: 12),
      ToggleRow(
        title: tr('Tiefschwarzer Dunkelmodus'),
        subtitle: tr('Spart Akku auf OLED-Bildschirmen'),
        locked: !unlocked,
        value: current.pureBlack,
        onChanged: (v) async {
          if (!await requirePro(context, Extension.themes)) return;
          c.setDesign(current.copyWith(pureBlack: v));
        },
      ),
      _ScopeCheck(
        value: c.data.colorsLocal,
        locked: !unlocked,
        onChanged: (v) => c.setDesignScope(colorsLocal: v),
      ),
      Text(c.data.colorsLocal ? tr('Farbwelt und Tiefschwarz gelten nur auf diesem Gerät.') : tr('Farbwelt und Tiefschwarz gelten auf allen deinen Geräten und im Webmailer.'),
          style: TextStyle(color: a.sub, fontSize: 13.5)),
      SectionLabel(tr('Schriftart der Überschriften')),
      _FontPicker(current: current, unlocked: unlocked),
      _ScopeCheck(
        value: c.data.fontLocal,
        locked: !unlocked,
        onChanged: (v) => c.setDesignScope(fontLocal: v),
      ),
      Text(c.data.fontLocal ? tr('Die Schriftart gilt nur auf diesem Gerät.') : tr('Die Schriftart gilt auf allen deinen Geräten und im Webmailer. PEYK und Safety Check behalten ihre Schrift.'),
          style: TextStyle(color: a.sub, fontSize: 13.5)),
      if (AppIcon.supported) ...[
        SectionLabel(tr('App-Symbol')),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final v in AppIcon.variants)
            _IconChoice(
              asset: AppIcon.preview[v]!,
              label: switch (v) { 'violet' => tr('Violett'), 'blue' => tr('Blau'), 'turquoise' => tr('Türkis'), 'green' => tr('Grün'), 'orange' => tr('Orange'), _ => tr('Standard') },
              selected: c.appIcon == v,
              locked: v != 'standard' && !c.isPro,
              onTap: () async {
                if (v != 'standard' && !await requirePro(context, Extension.themes)) return;
                final err = await c.setAppIcon(v);
                if (err != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('App-Symbol konnte nicht geändert werden: {v}', {'v': err}))));
                }
              },
            ),
        ]),
        const SizedBox(height: 6),
        Text(Platform.isMacOS ? tr('Gilt für dieses Gerät. Am Mac im Dock, solange Angaro läuft.') : tr('Gilt für dieses Gerät.'),
            style: TextStyle(color: a.sub, fontSize: 13)),
      ],
      SectionLabel(tr('Datenschutz')),
      ToggleRow(
        title: tr('Externe Bilder blockieren (Tracking-Schutz)'),
        subtitle: tr('Bilder von fremden Servern lädt Angaro erst auf Wunsch – so erfahren Absender nicht, wann du eine Mail geöffnet hast. Ausgeschaltet werden alle Bilder sofort angezeigt.'),
        value: privacy['loadRemoteImages'] != true,
        onChanged: (v) => c.setSettingsDoc('privacy', {...privacy, 'loadRemoteImages': !v}),
      ),
      // Absender mit „Bilder immer anzeigen“ (aus der Hinweisleiste in der Mail)
      if (privacy['loadRemoteImages'] != true && c.imageSenders.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(tr('Bilder immer anzeigen von'), style: TextStyle(color: a.sub, fontSize: 13.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in c.imageSenders)
            InputChip(
              label: Text(e, style: const TextStyle(fontSize: 13)),
              onDeleted: () => c.setImageSender(e, false),
              deleteButtonTooltipMessage: tr('Entfernen'),
            ),
        ]),
        const SizedBox(height: 8),
      ],
      // Safety Check mit Peyk (Pro, Standard: aus)
      if (c.isPro)
        ToggleRow(
          title: tr('Safety Check mit Peyk (KI)'),
          subtitle: tr('Unsichere Mails prüft zusätzlich die KI Peyk. Sie bekommt nur Absender, Betreff, Linkziele und einen gekürzten Text ohne Adressen – und kann eine Mail nur strenger einstufen, nie entwarnen.'),
          value: privacy['safetyAi'] == true,
          onChanged: (v) => c.setSettingsDoc('privacy', {...privacy, 'safetyAi': v}),
        ),
      // Schutz-Datenbank (Pro, Standard: an)
      if (c.isPro)
        ToggleRow(
          title: tr('Schutz-Datenbank unterstützen'),
          subtitle: tr('Stuft der Safety Check eine Mail wegen einer gefälschten Absender-Domain rot ein, meldet Angaro nur diese Domain – nie Adressen, Inhalte oder Gratis-Anbieter. Sehen mehrere Personen dieselbe Domain rot, wird sie für alle markiert.'),
          value: privacy['safetyShare'] != false,
          onChanged: (v) => c.setSettingsDoc('privacy', {...privacy, 'safetyShare': v}),
        ),
      // App-Sperre (dieses Gerät)
      ToggleRow(
        title: tr('App sperren'),
        subtitle: tr('Beim Öffnen und nach 30 Sekunden im Hintergrund fragt Angaro nach PIN oder Face ID. Gilt für dieses Gerät.'),
        value: c.lock.enabled,
        onChanged: (v) async {
          if (!v) {
            c.lock.disable();
            c.dataChanged();
            return;
          }
          final pin = await _askNewPin(context);
          if (pin != null) c.lock.enable(pin);
          c.dataChanged();
        },
      ),
      if (c.lock.enabled && AppLock.biometricsAvailable)
        ToggleRow(
          title: tr('Mit Face ID / Touch ID entsperren'),
          value: c.lock.useBiometrics,
          onChanged: (v) {
            c.lock.setBiometrics(v);
            c.dataChanged();
          },
        ),
      if (HomeWidgets.supported && Platform.isAndroid) ...[
        const SizedBox(height: 6),
        Text(tr('Widget-Design'), style: TextStyle(color: a.text, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Segmented<String>(
            items: [('standard', tr('Standard')), ('light', tr('Hell')), ('dark', tr('Dunkel')), ('system', tr('Wie das System'))],
            value: HomeWidgets.theme(c),
            onChanged: (v) {
              HomeWidgets.setTheme(c, v);
              c.dataChanged();
            },
          ),
        ),
        const SizedBox(height: 10),
      ],
      if (HomeWidgets.supported)
        ToggleRow(
          title: tr('Inhalte in Widgets ausblenden'),
          subtitle: tr('Widgets am Home- und Sperrbildschirm zeigen dann nur die Zahl neuer Mails und Termine – keine Absender, Betreffe oder Termintitel. Gilt für dieses Gerät.'),
          value: HomeWidgets.hidden(c),
          onChanged: (v) {
            HomeWidgets.setHidden(c, v);
            c.dataChanged();
          },
        ),
      ToggleRow(
        title: tr('Kontaktbilder anzeigen'),
        subtitle: tr('Eigene Bilder aus den Kontakten erscheinen in der Kontaktliste und neben Absendern.'),
        value: privacy['showPhotos'] != false,
        onChanged: (v) => c.setSettingsDoc('privacy', {...privacy, 'showPhotos': v}),
      ),
      ToggleRow(
        title: tr('Firmenlogos neben Absendern anzeigen'),
        subtitle: tr('Statt der Initialen erscheint bei Firmen deren Logo. Ausgeschaltet zeigt Angaro immer die Initialen.'),
        value: privacy['showLogos'] != false,
        onChanged: (v) => c.setSettingsDoc('privacy', {...privacy, 'showLogos': v}),
      ),
    ]);
  }
}

/// „Push-Status“: zeigt, ob neue Mails auch bei geschlossener App ankommen.
class _PushStatus extends StatefulWidget {
  const _PushStatus();

  @override
  State<_PushStatus> createState() => _PushStatusState();
}

class _PushStatusState extends State<_PushStatus> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await PushNotifications.instance.retry();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final p = PushNotifications.instance;
    return ValueListenableBuilder<PushState>(
      valueListenable: p.status,
      builder: (context, s, _) {
        // Gleiches Aussehen wie im Webmailer: Kärtchen mit Symbol, Überschrift, Erklärung
        final ok = s == PushState.active;
        final local = s == PushState.unknown || s == PushState.unsupported || s == PushState.noFirebase || s == PushState.signedOut || s == PushState.unverified;
        final tone = ok ? const Color(0xFF2F7D5B) : local ? a.accent : const Color(0xFFB3412E);
        final head = ok
            ? tr('Push aktiv')
            : local
                ? tr('Nur solange Angaro offen ist')
                : tr('Push funktioniert gerade nicht');
        final text = switch (s) {
          PushState.active => tr('Push ist aktiv – neue Mails kommen auch, wenn Angaro geschlossen ist.'),
          PushState.unsupported => tr('Auf diesem Gerät gibt es keinen Push – neue Mails kommen, solange Angaro läuft.'),
          PushState.signedOut => tr('Für Push mit deinem Angaro-Konto anmelden.'),
          PushState.unverified => tr('Bitte bestätige zuerst deine E-Mail-Adresse – den Link haben wir dir geschickt.'),
          PushState.noFirebase => tr('Push ist in dieser App-Version nicht eingerichtet. Neue Mails kommen nur, solange Angaro geöffnet ist.'),
          PushState.serviceOff => tr('Der Push-Dienst ist gerade nicht erreichbar.'),
          PushState.denied => tr('Mitteilungen sind in den Systemeinstellungen für Angaro ausgeschaltet.'),
          PushState.noToken => tr('Das Gerät hat keine Push-Kennung von Apple bzw. Google bekommen.'),
          PushState.failed => tr('Push konnte nicht eingerichtet werden.'),
          PushState.unknown => '…',
        };
        final canRetry = !ok && !local;
        final icon = ok
            ? Icons.notifications_active_outlined
            : canRetry
                ? Icons.warning_amber_rounded
                : Icons.notifications_none_outlined;
        final retry = PillButton(label: tr('Erneut versuchen'), small: true, busy: _busy, onPressed: _retry);
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: a.pane,
            border: Border.all(color: a.border),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              color: tone.withValues(alpha: .07),
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(builder: (context, box) {
                final narrow = box.maxWidth < 460;
                final body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: tone.withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
                    child: Icon(icon, size: 20, color: tone),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('Push-Status').toUpperCase(),
                          style: TextStyle(color: tone, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .9)),
                      const SizedBox(height: 2),
                      Text(head, style: TextStyle(color: a.text, fontSize: 15.5, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(text, style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.45)),
                    ]),
                  ),
                  if (canRetry && !narrow) ...[const SizedBox(width: 12), retry],
                ]);
                return canRetry && narrow
                    ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [body, const SizedBox(height: 12), retry])
                    : body;
              }),
            ),
            // Grüße und Neuigkeiten: nur wo es Push gibt (nicht unter Windows)
            if (PushNotifications.platformSupported)
              DecoratedBox(
                decoration: BoxDecoration(border: Border(top: BorderSide(color: a.border))),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: ToggleRow(
                    title: tr('Grüße und Neuigkeiten von Angaro'),
                    subtitle: tr('Selten: z. B. Weihnachtsgrüße oder Hinweise auf neue Versionen.'),
                    value: p.news,
                    onChanged: (v) async {
                      await p.setNews(v);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }
}

class _NotifyPane extends StatefulWidget {
  const _NotifyPane();

  @override
  State<_NotifyPane> createState() => _NotifyPaneState();
}

class _NotifyPaneState extends State<_NotifyPane> {
  final _busy = <String>{};
  String? _testResult;
  bool _testing = false;

  MailNotifications get _n => MailNotifications.instance;

  void _set(String key, String value) => setState(() => _n.setPref(key, value));

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final r = await _n.test();
    if (mounted) {
      setState(() {
        _testing = false;
        _testResult = r ?? '';
      });
    }
  }

  /// „An Fristen erinnern“ und „Ruhezeiten & VIP“ (beides Angaro Pro, je Gerät)
  List<Widget> _focusSection(BuildContext context, AppController c, AngaroColors a) {
    final remindPro = c.has(Extension.reminders);
    final pro = c.has(Extension.focus);
    final f = c.focusPrefs;
    final q = f.quiet;
    Widget proTag() => const Padding(padding: EdgeInsets.only(left: 8), child: const ProPill());
    Future<void> pickTime(bool from) async {
      final parts = (from ? q.from : q.to).split(':');
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: int.tryParse(parts.first) ?? 20, minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0),
      );
      if (t == null) return;
      final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      c.setFocusPrefs(f.copyWith(quiet: from ? q.copyWith(from: hm) : q.copyWith(to: hm)));
    }

    // Montag zuerst; Werte wie in JavaScript (0 = Sonntag)
    const order = [1, 2, 3, 4, 5, 6, 0];
    return [
      ToggleRow(
        title: tr('An Fristen erinnern (am Vortag und am Tag selbst)'),
        subtitle: remindPro ? null : tr('Erinnerungen gehören zu Angaro Pro.'),
        locked: !remindPro,
        value: remindPro && f.reminders,
        onChanged: remindPro ? (v) => c.setFocusPrefs(f.copyWith(reminders: v)) : null,
      ),
      const SizedBox(height: 14),
      Row(children: [SectionLabel(tr('Ruhezeiten & VIP')), proTag()]),
      Text(tr('Wichtige Menschen (Favoriten in deinen Kontakten, ★) kommen immer durch – alles andere wartet bis morgen.'),
          style: TextStyle(color: a.sub, fontSize: 13, height: 1.45)),
      ToggleRow(
        title: tr('Nur Mails von Favoriten (★) melden'),
        value: pro && f.vipOnly,
        onChanged: pro ? (v) => c.setFocusPrefs(f.copyWith(vipOnly: v)) : null,
      ),
      ToggleRow(
        title: tr('Ruhezeiten einschalten'),
        subtitle: pro && q.active() ? tr('Gerade ist Ruhezeit.') : null,
        value: pro && q.enabled,
        onChanged: pro ? (v) => c.setFocusPrefs(f.copyWith(quiet: q.copyWith(enabled: v))) : null,
      ),
      if (pro && q.enabled) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(tr('Von'), style: TextStyle(color: a.sub)),
          PillButton(label: q.from, small: true, icon: Icons.schedule_rounded, onPressed: () => pickTime(true)),
          Text(tr('Bis'), style: TextStyle(color: a.sub)),
          PillButton(label: q.to, small: true, icon: Icons.schedule_rounded, onPressed: () => pickTime(false)),
        ]),
        const SizedBox(height: 10),
        Text(tr('An diesen Tagen'), style: TextStyle(color: a.sub, fontSize: 13)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final d in order)
            FilterChip(
              label: Text(weekdayShort(d == 0 ? 6 : d - 1)),
              selected: q.days.contains(d),
              showCheckmark: false,
              onSelected: (on) => c.setFocusPrefs(f.copyWith(
                  quiet: q.copyWith(days: on ? [...q.days, d] : q.days.where((x) => x != d).toList()))),
            ),
        ]),
        ToggleRow(
          title: tr('Favoriten (★) auch in der Ruhezeit melden'),
          value: q.allowVip,
          onChanged: (v) => c.setFocusPrefs(f.copyWith(quiet: q.copyWith(allowVip: v))),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    return KitPane(children: [
      const SizedBox(height: 4),
      Text(tr('Bei neuen Mails meldet sich Angaro mit Absender und Betreff – auch wenn die App im Hintergrund ist.'),
          style: TextStyle(color: a.sub, fontSize: 13, height: 1.45)),
      const SizedBox(height: 8),
      ToggleRow(title: tr('Benachrichtigungen einschalten'), value: _n.enabled, onChanged: (v) => _set('enabled', v ? 'true' : 'false')),
      if (DesktopTray.supported && !DesktopTray.instance.trayOnClose) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(12), border: Border.all(color: a.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Unter Windows meldet Angaro neue Mails nur, solange die App läuft. Mit „Statt Schließen minimieren“ (Einstellungen → Design → Fenster) läuft Angaro nach dem Schließen im Infobereich neben der Uhr weiter.'),
                style: TextStyle(color: a.text, fontSize: 13, height: 1.45)),
            const SizedBox(height: 8),
            PillButton(
              label: tr('Statt Schließen minimieren'),
              icon: Icons.check_rounded,
              small: true,
              onPressed: () async {
                await DesktopTray.instance.setTrayOnClose(true);
                if (mounted) setState(() {});
              },
            ),
          ]),
        ),
      ],
      const SizedBox(height: 8),
      const _PushStatus(),
      const SizedBox(height: 8),
      // Wie im Webmailer: „Ton“ · Auswahlliste · „Ton testen“ in einer Zeile
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tr('Ton'), style: TextStyle(color: a.text, fontSize: 15)),
        SizedBox(
          width: 220,
          child: AngaroSelect<String>(
            dense: true,
            value: _n.tone,
            items: [
              for (final id in NotifyTones.choices)
                SelectItem(id, NotifyTones.label(id),
                    leading: Icon(id == NotifyTones.off ? Icons.notifications_off_outlined : Icons.music_note_rounded, size: 18, color: a.sub)),
            ],
            onChanged: (id) async {
              await _n.setTone(id);
              if (mounted) setState(() {});
              await _n.preview(id);
            },
          ),
        ),
        PillButton(label: tr('Ton testen'), small: true, busy: _testing, onPressed: _test),
      ]),
      if (_testResult != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_testResult!.isEmpty ? tr('Benachrichtigungen sind eingeschaltet.') : _testResult!,
              style: TextStyle(color: _testResult!.isEmpty ? const Color(0xFF1D7F5F) : const Color(0xFFB4412B), fontWeight: FontWeight.w600)),
        ),
      SectionLabel(tr('Benachrichtigungen je Konto')),
      Text(tr('Gilt auf allen Geräten – Handy, Mac und Browser.'), style: TextStyle(color: a.sub, fontSize: 13)),
      const SizedBox(height: 4),
      for (final acc in c.accounts)
        ToggleRow(
          title: acc.displayName,
          subtitle: acc.email,
          value: !PushNotifications.instance.muted.contains(acc.id),
          onChanged: _busy.contains(acc.id)
              ? null
              : (v) async {
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _busy.add(acc.id));
                  try {
                    await PushNotifications.instance.setMuted(acc, !v);
                  } catch (e) {
                    messenger.showSnackBar(SnackBar(content: Text('$e')));
                  } finally {
                    if (mounted) setState(() => _busy.remove(acc.id));
                  }
                },
        ),
      SectionLabel(tr('Melden bei')),
      RadioGroup<bool>(
        groupValue: _n.allMail,
        onChanged: (v) => _set('scope', v == true ? 'all' : 'people'),
        child: Column(children: [
          RadioListTile<bool>(value: false, contentPadding: EdgeInsets.zero, dense: true, title: Text(tr('Nur Mails von Personen (empfohlen)'))),
          RadioListTile<bool>(value: true, contentPadding: EdgeInsets.zero, dense: true, title: Text(tr('Allen neuen Mails'))),
        ]),
      ),
      const SizedBox(height: 6),
      Text(tr('Gilt für dieses Gerät.'), style: TextStyle(color: a.sub, fontSize: 13)),
      const SizedBox(height: 10),
      // An Fristen erinnern (Angaro Pro) – wie im Webmailer
      ..._focusSection(context, c, a),
      const SizedBox(height: 18),
      // Wöchentlicher Schutz-Bericht (je Gerät)
      SectionLabel(tr('Schutz-Bericht')),
      Text(tr('Jeden Sonntag um 18 Uhr: wie viele Zählpixel, Skripte und verdächtige Mails Angaro diese Woche abgefangen hat. Bleibt auf diesem Gerät.'),
          style: TextStyle(color: a.sub, fontSize: 13, height: 1.45)),
      ToggleRow(title: tr('Wöchentlichen Schutz-Bericht zeigen'), value: c.weeklyReportOn, onChanged: c.setWeeklyReport),
      const SizedBox(height: 18),
      // Geburtstage: ein/aus, am Tag oder am Vortag, Uhrzeit (gilt auf allen Geräten, wie im Webmailer)
      SectionLabel(tr('Geburtstags-Erinnerung')),
      Text(tr('Für Kontakte mit Geburtstag – auf deinen Geräten, auch wenn Angaro geschlossen ist.'),
          style: TextStyle(color: a.sub, fontSize: 13, height: 1.45)),
      ToggleRow(
        title: tr('An Geburtstage erinnern'),
        value: c.birthdayPrefs.enabled,
        onChanged: (v) => c.setBirthdayPrefs(c.birthdayPrefs.copyWith(enabled: v)),
      ),
      if (c.birthdayPrefs.enabled) ...[
        const SizedBox(height: 6),
        Segmented<bool>(
          value: c.birthdayPrefs.dayBefore,
          items: [(false, tr('Am Tag des Geburtstags')), (true, tr('Am Vortag'))],
          onChanged: (v) => c.setBirthdayPrefs(c.birthdayPrefs.copyWith(dayBefore: v)),
        ),
        const SizedBox(height: 8),
        KitRow(
          leading: Icon(Icons.schedule_rounded, size: 20, color: a.sub),
          title: tr('Uhrzeit'),
          divider: false,
          trailing: TextButton(
            onPressed: () async {
              final p = c.birthdayPrefs;
              final t = await showWheelTimePicker(context, initial: TimeOfDay(hour: p.hour, minute: p.minute));
              if (t != null) c.setBirthdayPrefs(p.copyWith(hour: t.hour, minute: t.minute));
            },
            child: Text('${c.birthdayPrefs.hour.toString().padLeft(2, '0')}:${c.birthdayPrefs.minute.toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ),
        // eigener Ton für Geburtstage – so hört man den Unterschied zu neuen Mails
        const SizedBox(height: 4),
        AngaroSelect<String>(
          label: tr('Ton für Geburtstage'),
          value: NotifyTones.normalize(c.birthdayPrefs.tone),
          items: [
            for (final id in NotifyTones.choices)
              SelectItem(id, NotifyTones.label(id),
                  leading: Icon(id == NotifyTones.off ? Icons.notifications_off_outlined : Icons.music_note_rounded, size: 18, color: a.sub)),
          ],
          onChanged: (id) async {
            c.setBirthdayPrefs(c.birthdayPrefs.copyWith(tone: id));
            await _n.preview(id);
          },
        ),
        // Probe: kommt eine geplante Mitteilung auf diesem Gerät an? (z. B. Fokus oder Mitteilungs-Einstellungen)
        if (c.birthdays != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: PillButton(
              label: tr('Probe-Erinnerung in 1 Minute'),
              icon: Icons.notifications_active_outlined,
              small: true,
              onPressed: () async {
                await c.birthdays!.test(prefs: c.birthdayPrefs);
                final n = await c.birthdays!.pending();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Kommt in einer Minute – geplant sind {n} Mitteilungen.', {'n': n}))));
                }
              },
            ),
          ),
        ],
      ],
      // Monatsrückblick: Karte am Monatsanfang und Mail, gilt auf allen Geräten (wie im Webmailer)
      if (c.cloud.isSignedIn) ...[
        const SizedBox(height: 18),
        SectionLabel(tr('Monatsrückblick')),
        Text(tr('Am Monatsanfang eine Karte mit deinen Schutz-Zahlen des Vormonats und dieselben Zahlen per Mail – nur Zahlen, nichts aus deinen Mails.'),
            style: TextStyle(color: a.sub, fontSize: 13, height: 1.45)),
        Builder(builder: (_) {
          if (c.recapOn == null) WidgetsBinding.instance.addPostFrameCallback((_) => c.loadRecapPref());
          return ToggleRow(
            title: tr('Monatsrückblick zeigen und per Mail schicken'),
            value: c.recapOn ?? true,
            onChanged: c.recapOn == null ? null : c.setRecapOn,
          );
        }),
      ],
    ]);
  }
}

class _AccountsPane extends StatefulWidget {
  const _AccountsPane();

  @override
  State<_AccountsPane> createState() => _AccountsPaneState();
}

class _AccountsPaneState extends State<_AccountsPane> {
  /// Im Einstellungsfenster (breit): Konto direkt hier bearbeiten statt in einem neuen Fenster
  String? _editing;

  /// Speicher je Konto (IMAP QUOTA), sobald geladen
  final Map<String, (int, int)?> _quota = {};

  @override
  void initState() {
    super.initState();
    final c = AppScope.read(context);
    for (final acc in c.accounts) {
      if (acc.isPop) continue;
      c.service.quota(acc.id).then((q) {
        if (mounted) setState(() => _quota[acc.id] = q);
      });
    }
  }

  /// „8.412 Mails · 2,1 GB von 15,0 GB belegt“
  String _stats(AppController c, Account acc) {
    final total = (c.folders[acc.id] ?? const <Folder>[]).fold<int>(0, (n, f) => n + f.totalCount);
    final q = _quota[acc.id];
    return [
      acc.email,
      if (acc.mailOff) tr('Nur Kalender und Kontakte'),
      if (total > 0) tr('{n} Mails', {'n': groupDigits(total)}),
      if (q != null) tr('{used} von {total} belegt', {'used': fileSize(q.$1), 'total': fileSize(q.$2)}),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final inWindow = MediaQuery.sizeOf(context).width >= 760;
    final editing = _editing;
    if (inWindow && editing != null && c.anyAccount(editing) != null) {
      return AccountSettingsScreen(accountId: editing, onBack: () => setState(() => _editing = null));
    }
    return KitPane(children: [
      SectionLabel(tr('Mail-Konten')),
      if (c.allAccounts.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(tr('Ziehen, um die Reihenfolge zu ändern'), style: TextStyle(color: a.sub, fontSize: 13)),
        ),
      // Frei anordnen (Griff rechts ziehen) – gilt auf allen Geräten und im Webmailer
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        // Gezogene Karte: abgerundet, mit Schatten und Abstand links zum Farbpunkt
        proxyDecorator: (child, index, anim) => AnimatedBuilder(
          animation: anim,
          builder: (context, child) => Material(
            color: a.pane,
            elevation: 6 * Curves.easeOut.transform(anim.value),
            shadowColor: Colors.black38,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Padding(padding: const EdgeInsets.only(left: 14, right: 4), child: child),
          ),
          child: child,
        ),
        onReorder: (from, to) {
          final list = [...c.allAccounts];
          final moved = list.removeAt(from);
          list.insert(to > from ? to - 1 : to, moved);
          c.setAccountOrder(list);
        },
        children: [
          for (final (i, acc) in c.allAccounts.indexed)
            KitRow(
              key: ValueKey(acc.id),
              leading: CircleAvatar(backgroundColor: Color(acc.colorValue), radius: 6),
              title: acc.displayName,
              subtitle: _stats(c, acc),
              divider: i < c.allAccounts.length - 1,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (c.allAccounts.length > 1)
                  ReorderableDragStartListener(
                    index: i,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        child: Icon(Icons.drag_indicator_rounded, color: a.sub),
                      ),
                    ),
                  ),
                Icon(Icons.chevron_right_rounded, color: a.sub),
              ]),
              onTap: () => inWindow
                  ? setState(() => _editing = acc.id)
                  : Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AccountSettingsScreen(accountId: acc.id))),
            ),
        ],
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: PillButton(label: tr('Mail-Konto hinzufügen'), icon: Icons.add_rounded, onPressed: () => AddAccountScreen.open(context)),
      ),
      if (c.entitlements.accountLimit != null) ...[
        const SizedBox(height: 10),
        Text(tr('Angaro Free: bis zu {accountLimit} Konten', {'accountLimit': c.entitlements.accountLimit}),
            style: TextStyle(color: a.sub, fontSize: 13.5)),
      ],
    ]);
  }
}

class _TemplatesScreen extends StatelessWidget {
  const _TemplatesScreen();

  Future<void> _edit(BuildContext context, [MailTemplate? t]) async {
    final title = TextEditingController(text: t?.title ?? '');
    final subject = TextEditingController(text: t?.subject ?? '');
    final body = TextEditingController(text: t?.body ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, t == null ? tr('Neue Vorlage') : tr('Vorlage bearbeiten')),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: InputDecoration(labelText: tr('Name, z. B. „Preise Hochzeit“'))),
            const SizedBox(height: 12),
            TextField(controller: subject, decoration: InputDecoration(labelText: tr('Betreff (optional)'))),
            const SizedBox(height: 12),
            TextField(controller: body, minLines: 5, maxLines: 12, decoration: InputDecoration(labelText: tr('Text'))),
          ]),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Sichern'))),
        ])],
      ),
    );
    if (ok == true && title.text.trim().isNotEmpty && context.mounted) {
      AppScope.read(context).data.saveTemplate(
          MailTemplate(id: t?.id, title: title.text.trim(), subject: subject.text.trim(), body: body.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final unlocked = c.has(Extension.templates);
    return KitPane(children: [
      const SizedBox(height: 14),
      if (!unlocked) const _ProBanner(),
      Text(tr('Vorlagen fügst du beim Schreiben mit einem Tipp ein.'), style: TextStyle(color: a.sub, fontSize: 13.5)),
      const SizedBox(height: 8),
      for (final (i, t) in c.templates.indexed)
        KitRow(
          leading: Icon(Icons.text_snippet_outlined, color: a.sub, size: 20),
          title: t.title,
          subtitle: t.body.replaceAll('\n', ' '),
          divider: i < c.templates.length - 1,
          onTap: () => _edit(context, t),
          trailing: IconButton(
              tooltip: tr('Löschen'), icon: Icon(Icons.delete_outline_rounded, color: a.sub), onPressed: () => c.data.deleteTemplate(t.id)),
        ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: PillButton(
          label: tr('Neue Vorlage'),
          icon: Icons.add_rounded,
          onPressed: () async {
            if (await requirePro(context, Extension.templates) && context.mounted) await _edit(context);
          },
        ),
      ),
    ]);
  }
}

Future<bool> _confirmRemoveHtml(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Gestaltete Signatur entfernen?')),
        content: Text(tr('Danach gilt überall wieder die einfache Textsignatur – auf allen Geräten und im Webmailer.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Entfernen'))),
        ])],
      ),
    ) ==
    true;

class _SignaturesScreen extends StatelessWidget {
  const _SignaturesScreen();

  Future<void> _edit(BuildContext context, [Signature? sig]) async {
    final name = TextEditingController(text: sig?.name ?? '');
    final text = TextEditingController(text: sig?.text ?? '');
    final html = sig == null ? null : AppScope.read(context).htmlSignature('extras', sig.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, sig == null ? tr('Neue Signatur') : tr('Signatur bearbeiten')),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: tr('Name, z. B. „Kurz“'))),
            const SizedBox(height: 12),
            if (html != null) ...[
              SignaturePreview(html: html, maxHeight: 240),
              const SizedBox(height: 6),
              Text(tr('Gestaltete Signatur aus dem Webmailer – bearbeiten unter angaro.io → Einstellungen → Signaturen.'),
                  style: TextStyle(fontSize: 12.5, color: AngaroColors.of(ctx).sub)),
            ] else
              TextField(controller: text, minLines: 3, maxLines: 8, decoration: InputDecoration(labelText: tr('Signatur'))),
          ]),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Sichern'))),
        ])],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty && context.mounted) {
      AppScope.read(context).data.saveSignature(Signature(id: sig?.id, name: name.text.trim(), text: text.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final sigs = c.data.signatures();
    final unlocked = c.has(Extension.accountsPlus);
    return KitPane(children: [
      const SizedBox(height: 8),
      Text(tr('Wird beim Schreiben automatisch eingefügt – auf allen Geräten und im Webmailer.'),
          style: TextStyle(color: a.sub, fontSize: 13.5)),
      // Standard-Signatur je Mail-Konto – direkt hier (wie im Webmailer), nicht mehr nur unter „Konten“
      for (final acc in c.accounts) _AccountSignature(key: ValueKey(acc.id), account: acc),
      const SizedBox(height: 18),
      Row(children: [SectionLabel(tr('Weitere Signaturen')), const SizedBox(width: 8), const ProPill()]),
      if (!unlocked) const _ProBanner(),
      Text(tr('Wählst du beim Schreiben über „Signatur“ aus.'), style: TextStyle(color: a.sub, fontSize: 13.5)),
      const SizedBox(height: 8),
      for (final (i, sg) in sigs.indexed)
        KitRow(
          leading: Icon(c.htmlSignature('extras', sg.id) != null ? Icons.brush_outlined : Icons.draw_outlined, color: a.sub, size: 20),
          title: sg.name,
          subtitle: c.htmlSignature('extras', sg.id) != null ? tr('Gestaltete Signatur') : sg.text.replaceAll('\n', ' '),
          divider: i < sigs.length - 1,
          onTap: () => _edit(context, sg),
          trailing: IconButton(
              tooltip: tr('Löschen'), icon: Icon(Icons.delete_outline_rounded, color: a.sub), onPressed: () => c.data.deleteSignature(sg.id)),
        ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: PillButton(
          label: tr('Neue Signatur'),
          icon: Icons.add_rounded,
          onPressed: () async {
            if (await requirePro(context, Extension.accountsPlus) && context.mounted) await _edit(context);
          },
        ),
      ),
    ]);
  }
}

/// Standard-Signatur eines Mail-Kontos: Textfeld mit „Sichern“ oder Vorschau der gestalteten Signatur
class _AccountSignature extends StatefulWidget {
  const _AccountSignature({super.key, required this.account});

  final Account account;

  @override
  State<_AccountSignature> createState() => _AccountSignatureState();
}

class _AccountSignatureState extends State<_AccountSignature> {
  late final _text = TextEditingController(text: widget.account.signature ?? '');
  bool _saving = false;
  bool _saved = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final a = c.service.store.account(widget.account.id) ?? widget.account;
      await c.service.updateAccount(a.copyWith(signature: _text.text));
      if (mounted) setState(() => _saved = true);
      Future.delayed(const Duration(seconds: 2), () { if (mounted) setState(() => _saved = false); });
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final c = AppScope.of(context);
    final html = c.htmlSignature('accounts', widget.account.email);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${tr('Standard-Signatur')} · ${widget.account.email}',
            style: TextStyle(fontWeight: FontWeight.w700, color: k.text, fontSize: 14)),
        const SizedBox(height: 8),
        if (html != null) ...[
          SignaturePreview(
            html: html,
            removeLabel: tr('Gestaltete Signatur entfernen'),
            onRemove: () async {
              final ok = await _confirmRemoveHtml(context);
              if (ok && context.mounted) AppScope.read(context).removeHtmlSignature('accounts', widget.account.email);
            },
          ),
          const SizedBox(height: 6),
          Text(tr('Gestaltete Signatur aus dem Webmailer – bearbeiten unter angaro.io → Einstellungen → Signaturen.'),
              style: TextStyle(fontSize: 12.5, color: k.sub)),
        ] else ...[
          TextField(controller: _text, minLines: 3, maxLines: 8, onChanged: (_) { if (_saved) setState(() => _saved = false); }),
          const SizedBox(height: 8),
          PillButton(
            label: _saved ? tr('Gespeichert') : tr('Sichern'),
            icon: _saved ? Icons.check_rounded : null,
            small: true,
            busy: _saving,
            onPressed: _save,
          ),
        ],
      ]),
    );
  }
}

class AccountSettingsScreen extends StatefulWidget {
  const AccountSettingsScreen({super.key, required this.accountId, this.onBack});

  final String accountId;

  /// Eingebettet im Einstellungsfenster (wie im Webmailer): „Zurück“ zur Kontenliste statt Seite schließen
  final VoidCallback? onBack;

  @override
  State<AccountSettingsScreen> createState() => _AccountSettingsScreenState();
}

class _AccountSettingsScreenState extends State<AccountSettingsScreen> {
  late final TextEditingController _name;
  late final TextEditingController _signature;
  final _password = TextEditingController();
  bool _saving = false;
  bool? _keepOnServer;

  // Ausgangsserver (z. B. eigener Versanddienst wie Brevo)
  bool _smtpOpen = false;
  late final TextEditingController _smtpHost, _smtpPort, _smtpUser;
  final _smtpPassword = TextEditingController();
  late SecurityMode _smtpSec;
  late bool _ownLogin;
  bool _pushBusy = false;
  String? _newToken; // nach „Erneut anmelden“

  @override
  void initState() {
    super.initState();
    final a = AppScope.read(context).anyAccount(widget.accountId)!;
    _name = TextEditingController(text: a.displayName);
    _signature = TextEditingController(text: a.signature ?? '');
    _smtpHost = TextEditingController(text: a.smtp.host);
    _smtpPort = TextEditingController(text: '${a.smtp.port}');
    _smtpUser = TextEditingController(text: a.smtp.user ?? '');
    _smtpSec = a.smtp.security;
    _ownLogin = a.smtp.user != null;
  }

  @override
  void dispose() {
    _name.dispose();
    _signature.dispose();
    _password.dispose();
    _smtpHost.dispose();
    _smtpPort.dispose();
    _smtpUser.dispose();
    _smtpPassword.dispose();
    super.dispose();
  }

  Future<void> _save(Account a) async {
    setState(() => _saving = true);
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      var smtp = a.smtp;
      String? newSmtpPassword;
      if (_smtpOpen && !a.auth.isOAuth) {
        final port = int.tryParse(_smtpPort.text.trim());
        final host = _smtpHost.text.trim();
        if (host.isEmpty || port == null) throw tr('Server und Port des Ausgangsservers prüfen.');
        final user = _smtpUser.text.trim();
        if (_ownLogin && user.isEmpty) throw tr('Benutzer für den Ausgangsserver fehlt.');
        newSmtpPassword = _ownLogin && _smtpPassword.text.isNotEmpty ? _smtpPassword.text : null;
        if (_ownLogin && newSmtpPassword == null && await c.service.smtpSecretFor(a) == null) {
          throw tr('Passwort für den Ausgangsserver fehlt.');
        }
        smtp = ServerSettings(host: host, port: port, security: _smtpSec, user: _ownLogin ? user : null);
      }
      await c.service.updateAccount(
        a.copyWith(displayName: _name.text.trim(), signature: _signature.text, popKeepOnServer: _keepOnServer, smtp: smtp),
        newPassword: _newToken ?? (_password.text.isEmpty ? null : _password.text),
        newSmtpPassword: newSmtpPassword,
      );
      if (widget.onBack != null) {
        widget.onBack!();
      } else {
        navigator.pop();
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is String ? e : friendlyError(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Ausgangsserver: Server, Port, Verschlüsselung und auf Wunsch eigene Anmeldung (z. B. Brevo)
  Widget _smtpSection(Account a, AngaroColors k) {
    if (a.auth.isOAuth) return const SizedBox.shrink();
    if (!_smtpOpen) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: btnIcon(context, const Icon(Icons.outbox_outlined, size: 18)),
          label: Text(tr('Ausgangsserver bearbeiten')),
          onPressed: () => setState(() => _smtpOpen = true),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 14),
      Text(tr('Ausgangsserver (SMTP)'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: k.text)),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(flex: 3, child: TextField(controller: _smtpHost, decoration: InputDecoration(labelText: tr('Server')), keyboardType: TextInputType.url, autocorrect: false)),
        const SizedBox(width: 10),
        Expanded(child: TextField(controller: _smtpPort, decoration: InputDecoration(labelText: tr('Port')), keyboardType: TextInputType.number)),
      ]),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: Segmented<SecurityMode>(
          items: [(SecurityMode.ssl, 'SSL/TLS'), (SecurityMode.starttls, 'STARTTLS')],
          value: _smtpSec == SecurityMode.none ? SecurityMode.starttls : _smtpSec,
          onChanged: (v) => setState(() => _smtpSec = v),
        ),
      ),
      ToggleRow(
        title: tr('Eigene Anmeldung am Ausgangsserver'),
        subtitle: tr('Für Versanddienste wie Brevo: anderer Benutzer und anderes Passwort als beim Empfang.'),
        value: _ownLogin,
        onChanged: (v) => setState(() => _ownLogin = v),
      ),
      if (_ownLogin) ...[
        TextField(controller: _smtpUser, decoration: InputDecoration(labelText: tr('Benutzer')), autocorrect: false),
        const SizedBox(height: 8),
        TextField(
          controller: _smtpPassword,
          obscureText: true,
          decoration: InputDecoration(labelText: tr('Passwort'), hintText: a.smtp.user != null ? tr('Leer lassen = unverändert') : null),
        ),
      ],
    ]);
  }

  Future<void> _remove(Account a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Konto entfernen?')),
        content: Text(tr('{email} und alle lokal gespeicherten Nachrichten werden von diesem Gerät entfernt. Auf dem Server bleibt alles erhalten.', {'email': a.email})),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Entfernen'))),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    final c = AppScope.read(context);
    final navigator = Navigator.of(context);
    await c.removeAccount(a.id);
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      navigator.popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AppScope.of(context).anyAccount(widget.accountId);
    if (a == null) return const Scaffold();
    final k = AngaroColors.of(context);
    Widget label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6, top: 14),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: k.text)));
    // Eingebettet im Einstellungsfenster: ohne farbigen Hintergrund (wie die übrigen Bereiche dort)
    final embedded = widget.onBack != null;
    Widget frame(Widget child) => embedded ? child : AngaroBackdrop(child: child);
    return frame(Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(
        title: Text(a.email),
        backgroundColor: embedded ? Colors.transparent : null,
        surfaceTintColor: embedded ? Colors.transparent : null,
        scrolledUnderElevation: embedded ? 0 : null,
        automaticallyImplyLeading: widget.onBack == null,
        leading: widget.onBack == null ? null : Center(child: RoundIconButton(icon: Icons.chevron_left_rounded, tooltip: tr('Zurück'), onPressed: widget.onBack)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            AccountUsesCard(account: a),
            const SizedBox(height: 14),
            AngaroCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Eyebrow(a.isPop ? 'POP3' : 'IMAP'),
                const SizedBox(height: 6),
                CardTitle(a.displayName),
                label(tr('Absendername')),
                TextField(controller: _name),
                label(tr('Signatur')),
                // Gestaltete Signatur aus dem Webmailer hat Vorrang – Vorschau statt Textfeld
                if (AppScope.of(context).htmlSignature('accounts', a.email) case final html?) ...[
                  SignaturePreview(
                    html: html,
                    removeLabel: tr('Gestaltete Signatur entfernen'),
                    onRemove: () async {
                      final ok = await _confirmRemoveHtml(context);
                      if (ok && context.mounted) AppScope.read(context).removeHtmlSignature('accounts', a.email);
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(tr('Gestaltete Signatur aus dem Webmailer – bearbeiten unter angaro.io → Einstellungen → Signaturen.'),
                      style: TextStyle(fontSize: 12.5, color: k.sub)),
                ] else
                  TextField(controller: _signature, minLines: 3, maxLines: 8),
                const SizedBox(height: 14),
                if (a.auth.isOAuth)
                  OutlinedButton.icon(
                    icon: btnIcon(context, Icon(_newToken == null ? Icons.login_rounded : Icons.check_rounded)),
                    label: Text(_newToken != null
                        ? tr('Neu angemeldet – zum Übernehmen speichern')
                        : a.auth == AuthMethod.google
                            ? tr('Erneut mit Google anmelden')
                            : tr('Erneut mit Microsoft anmelden')),
                    onPressed: !OAuthSignIn.isAvailable(a.auth)
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              final r = await OAuthSignIn.signIn(a.auth, loginHint: a.email);
                              setState(() => _newToken = r.token.encode());
                            } catch (e) {
                              messenger.showSnackBar(SnackBar(content: Text(tr('Anmeldung abgebrochen oder fehlgeschlagen: {e}', {'e': friendlyError(e)}))));
                            }
                          },
                  )
                else
                  TextField(
                    controller: _password,
                    obscureText: true,
                    decoration: InputDecoration(hintText: tr('Neues Passwort (leer lassen = unverändert)')),
                  ),
                const SizedBox(height: 8),
                if (!a.mailOff)
                ToggleRow(
                  title: tr('Benachrichtigungen für dieses Konto'),
                  subtitle: tr('Gilt auf allen Geräten – Handy, Mac und Browser.'),
                  value: !PushNotifications.instance.muted.contains(a.id),
                  onChanged: _pushBusy
                      ? null
                      : (v) async {
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => _pushBusy = true);
                          try {
                            await PushNotifications.instance.setMuted(a, !v);
                          } catch (e) {
                            messenger.showSnackBar(SnackBar(content: Text('$e')));
                          } finally {
                            if (mounted) setState(() => _pushBusy = false);
                          }
                        },
                ),
                _smtpSection(a, k),
                // Profilbild je Konto, freiwillig für andere Angaro-Nutzer freigeben
                ProfilePhotoSection(account: a),
                if (a.isPop)
                  ToggleRow(
                    title: tr('Nachrichten am Server lassen'),
                    value: _keepOnServer ?? a.popKeepOnServer,
                    onChanged: (v) => setState(() => _keepOnServer = v),
                  ),
                const SizedBox(height: 10),
                Text(
                    tr('Eingang ({protocol}): {incoming}\nAusgang (SMTP): {smtp}\nBenutzer: {userName}', {
                      'protocol': a.isPop ? 'POP3' : 'IMAP',
                      'incoming': a.incoming,
                      'smtp': a.smtp,
                      'userName': a.userName,
                    }),
                    style: TextStyle(color: k.sub, fontSize: 13, height: 1.5)),
                const SizedBox(height: 20),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  PillButton(
                    label: _saving ? tr('Wird gespeichert …') : tr('Speichern'),
                    kind: PillKind.primary,
                    busy: _saving,
                    onPressed: () => _save(a),
                  ),
                  PillButton(label: tr('Konto entfernen'), kind: PillKind.danger, icon: Icons.delete_outline_rounded, onPressed: () => _remove(a)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    ));
  }
}

/// Neue PIN mit Wiederholung abfragen (App-Sperre)
Future<String?> _askNewPin(BuildContext context) => showPinDialog(
      context,
      title: tr('App sperren'),
      text: tr('Beim Öffnen und nach 30 Sekunden im Hintergrund fragt Angaro nach PIN oder Face ID. Gilt für dieses Gerät.'),
      hint: tr('PIN festlegen (4–8 Ziffern)'),
      button: tr('Speichern'),
      create: true,
      icon: Icons.phonelink_lock_rounded,
    );

/// Farbwelt-Vorschau: diagonal geteilt – links oben die linke Spalte, rechts unten die Schaltflächen
class _Swatch extends CustomPainter {
  const _Swatch(this.side, this.accent);

  final Color side, accent;

  @override
  void paint(Canvas canvas, Size size) {
    // Selbst rund zuschneiden (der Zuschnitt des Containers griff im Dunkelmodus nicht zuverlässig)
    final r = Offset.zero & size;
    canvas.clipPath(Path()..addOval(r.deflate(.5)));
    canvas.drawRect(r, Paint()..color = accent);
    canvas.drawPath(Path()..moveTo(0, 0)..lineTo(size.width, 0)..lineTo(0, size.height)..close(), Paint()..color = side);
    // feiner Rand wie im Webmailer – hebt dunkle Farben vom dunklen Hintergrund ab
    canvas.drawOval(r.deflate(.5), Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x33FFFFFF));
  }

  @override
  bool shouldRepaint(_Swatch old) => old.side != side || old.accent != accent;
}

/// Eigene Farben (Pro): Schaltflächen und linke Spalte frei wählen – wie im Webmailer.
/// Helle Spaltenfarben → dunkle Schrift und dunkles Logo; nur zu helle Schaltflächenfarben werden abgedunkelt.
/// Als Kachel im Farbwelt-Raster ([tileWidth] gesetzt, gleich breit wie die anderen)
/// oder als Bearbeitungsfeld darunter (nur wenn „Eigene Farben“ gewählt ist).
class _CustomColors extends StatelessWidget {
  const _CustomColors({required this.current, required this.unlocked, this.tileWidth});

  final AppearanceSettings current;
  final bool unlocked;
  final double? tileWidth;

  static const _defAccent = '#b517e0', _defSide = '#1c0d33';

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final on = current.palette == 'custom';
    final accent = current.accent ?? _defAccent, side = current.side ?? _defSide;
    Future<void> select() async {
      if (!await requirePro(context, Extension.themes)) return;
      c.setDesign(current.copyWith(palette: 'custom', accent: accent, side: side));
    }

    Future<void> pick(bool isAccent) async {
      final picked = await showDialog<String>(
        context: context,
        builder: (_) => _ColorDialog(title: isAccent ? tr('Schaltflächen') : tr('Linke Spalte'), initial: isAccent ? accent : side),
      );
      if (picked == null) return;
      c.setDesign(current.copyWith(palette: 'custom', accent: isAccent ? picked : accent, side: isAccent ? side : picked));
    }

    Widget row(String label, String hex, String shown, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: Color(hexToArgb(shown.startsWith('#') ? shown : hex)), borderRadius: BorderRadius.circular(10), border: Border.all(color: a.border)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: TextStyle(color: a.text, fontWeight: FontWeight.w600))),
              Text(shown, style: TextStyle(color: a.sub, fontSize: 12, fontFamily: 'monospace')),
              const SizedBox(width: 6),
              Icon(Icons.edit_outlined, size: 16, color: a.sub),
            ]),
          ),
        );

    // Mittlere/rechte Spalte: eigene Farbe oder automatisch (aus der Farbwelt)
    Future<void> pickCol(bool mid) async {
      final picked = await showDialog<String>(
        context: context,
        builder: (_) => _ColorDialog(title: mid ? tr('Mittlere Spalte') : tr('Rechte Spalte'), initial: (mid ? current.mid : current.right) ?? '#fffdf9'),
      );
      if (picked == null) return;
      c.setDesign(current.copyWith(palette: 'custom', accent: accent, side: side, mid: mid ? picked : null, right: mid ? null : picked));
    }

    Widget colRow(String label, String? hex, bool mid) => Row(children: [
          Expanded(child: row(label, hex ?? '#fffdf9', hex ?? tr('Automatisch'), () => pickCol(mid))),
          if (hex != null)
            IconButton(
              tooltip: tr('Automatisch'),
              icon: Icon(Icons.restart_alt_rounded, size: 18, color: a.sub),
              onPressed: () => c.setDesign(current.copyWith(clearMid: mid, clearRight: !mid)),
            ),
        ]);

    final width = tileWidth;
    if (width != null) {
      return Opacity(
        opacity: unlocked ? 1 : .5,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: select,
          child: Container(
            width: width,
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: a.chip,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: on ? a.accent : a.border, width: on ? 2 : 1),
            ),
            child: Row(children: [
              Container(
                width: 20,
                height: 20,
                clipBehavior: Clip.antiAlias,
                decoration: const BoxDecoration(shape: BoxShape.circle),
                child: CustomPaint(painter: _Swatch(Color(hexToArgb(readableSide(side))), Color(hexToArgb(readableAccent(accent))))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(tr('Eigene Farben'), overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: a.text, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
              ),
            ]),
          ),
        ),
      );
    }
    if (!on || !unlocked) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      decoration: BoxDecoration(color: a.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: a.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(tr('Schaltflächen'), accent, readableAccent(accent), () => pick(true)),
        row(tr('Linke Spalte'), side, readableSide(side), () => pick(false)),
        colRow(tr('Mittlere Spalte'), current.mid, true),
        colRow(tr('Rechte Spalte'), current.right, false),
        Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('Helle Spaltenfarben (auch Weiß) bekommen dunkle Schrift und ein dunkles Logo. Nur zu helle Schaltflächenfarben werden etwas abgedunkelt.'),
                style: TextStyle(color: a.sub, fontSize: 12.5)),
          ),
      ]),
    );
  }
}

/// Farbwähler: Farbton, Sättigung, Helligkeit und Hex-Eingabe
class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late HSVColor _hsv = HSVColor.fromColor(Color(hexToArgb(widget.initial)));
  late final _hex = TextEditingController(text: widget.initial);

  String get _value {
    final c = _hsv.toColor();
    String h(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return '#${h(c.r)}${h(c.g)}${h(c.b)}';
  }

  void _set(HSVColor v) => setState(() {
        _hsv = v;
        _hex.text = _value;
      });

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    Widget slider(String label, double value, double max, ValueChanged<double> onChanged, List<Color> track) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: a.sub, fontSize: 12.5)),
            Container(
              height: 10,
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), gradient: LinearGradient(colors: track)),
            ),
            Slider(value: value, max: max, onChanged: onChanged),
          ],
        );
    return AlertDialog(actionsAlignment: MainAxisAlignment.center,
      title: Text(textAlign: TextAlign.center, widget.title),
      content: SizedBox(
        width: 340,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(height: 56, decoration: BoxDecoration(color: _hsv.toColor(), borderRadius: BorderRadius.circular(12))),
          const SizedBox(height: 12),
          slider(tr('Farbton'), _hsv.hue, 360, (v) => _set(_hsv.withHue(v)),
              [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor()]),
          slider(tr('Sättigung'), _hsv.saturation, 1, (v) => _set(_hsv.withSaturation(v)),
              [_hsv.withSaturation(0).toColor(), _hsv.withSaturation(1).toColor()]),
          slider(tr('Helligkeit'), _hsv.value, 1, (v) => _set(_hsv.withValue(v)),
              [Colors.black, _hsv.withValue(1).toColor()]),
          TextField(
            controller: _hex,
            decoration: const InputDecoration(labelText: 'Hex', hintText: '#13233a'),
            onSubmitted: (v) {
              final ok = RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(v.trim());
              if (ok) _set(HSVColor.fromColor(Color(hexToArgb(v.trim().startsWith('#') ? v.trim() : '#${v.trim()}'))));
            },
          ),
        ]),
      ),
      actions: [DialogActions(children: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton(onPressed: () => Navigator.pop(context, _value), child: Text(tr('Übernehmen'))),
      ])],
    );
  }
}

/// „Nur auf diesem Gerät“ für Farbwelt bzw. Schriftart
class _ScopeCheck extends StatelessWidget {
  const _ScopeCheck({required this.value, required this.locked, required this.onChanged});

  final bool value;
  final bool locked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return InkWell(
      onTap: locked ? null : () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Checkbox(value: value, onChanged: locked ? null : (v) => onChanged(v ?? false)),
          Flexible(child: Text(tr('Nur auf diesem Gerät'), style: TextStyle(color: a.text, fontWeight: FontWeight.w600))),
        ]),
      ),
    );
  }
}

/// Schriftart der Überschriften als Auswahlliste – jede Schrift in sich selbst gezeigt
class _FontPicker extends StatelessWidget {
  const _FontPicker({required this.current, required this.unlocked});

  final AppearanceSettings current;
  final bool unlocked;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    String label(String id) => id == 'fraunces' ? '${AppearanceSettings.fonts[id]} (${tr('Standard')})' : AppearanceSettings.fonts[id]!;
    // gleiche Auswahl wie überall in der App; jeder Eintrag in seiner eigenen Schrift
    return Opacity(
      opacity: unlocked ? 1 : .6,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: 260,
          child: AngaroSelect<String>(
            dense: true,
            value: current.font,
            items: [
              for (final id in AppearanceSettings.fonts.keys) SelectItem(id, label(id), fontFamily: headingFamilyOf(id)),
            ],
            onChanged: (v) async {
              if (v != 'fraunces' && !await requirePro(context, Extension.themes)) return;
              c.setDesign(current.copyWith(font: v));
            },
          ),
        ),
      ),
    );
  }
}


/// Hintergrund: wie die Schaltflächen, einfarbig, eine der Farben oder eine eigene
class _GlowPicker extends StatelessWidget {
  const _GlowPicker({required this.current, required this.unlocked});

  final AppearanceSettings current;
  final bool unlocked;

  static const _colors = ['#b98535', '#1d9e75', '#e8693c', '#7e57c2', '#d4537e', '#3a7bd5', '#0099ca', '#5f6b7a'];

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final a = AngaroColors.of(context);
    final g = current.glow;
    Future<void> set(String? v) async {
      if (!await requirePro(context, Extension.themes)) return;
      c.setDesign(v == null ? current.copyWith(clearGlow: true) : current.copyWith(glow: v));
    }

    Widget dot({required bool on, required String tip, required VoidCallback onTap, Color? color, Widget? child, Gradient? gradient}) => Tooltip(
          message: tip,
          child: Semantics(
            button: true,
            selected: on,
            label: tip,
            child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
              onTap: onTap,
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  gradient: gradient,
                  shape: BoxShape.circle,
                  border: Border.all(color: on ? a.text : a.border, width: on ? 2.5 : 1),
                ),
                child: child ?? (on ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null),
              ),
            )),
          ),
        );
    final custom = g != null && g != 'none' && !_colors.contains(g.toLowerCase());
    return Opacity(
      opacity: unlocked ? 1 : .5,
      child: Wrap(spacing: 10, runSpacing: 10, children: [
        dot(
          on: g == null,
          tip: tr('Wie die Schaltflächen'),
          onTap: () => set(null),
          gradient: LinearGradient(colors: [a.bg, a.accent]),
          child: g == null ? Icon(Icons.check_rounded, size: 18, color: a.onAccent) : Icon(Icons.auto_awesome_rounded, size: 16, color: a.onAccent),
        ),
        dot(
          on: g == 'none',
          tip: tr('Einfarbig'),
          onTap: () => set('none'),
          color: a.bg,
          child: Icon(g == 'none' ? Icons.check_rounded : Icons.block_rounded, size: 18, color: a.sub),
        ),
        for (final hex in _colors)
          dot(on: g?.toLowerCase() == hex, tip: hex, onTap: () => set(hex), color: Color(hexToArgb(hex))),
        dot(
          on: custom,
          tip: tr('Eigene Farbe'),
          onTap: () async {
            if (!await requirePro(context, Extension.themes) || !context.mounted) return;
            final picked = await showDialog<String>(
              context: context,
              builder: (_) => _ColorDialog(title: tr('Hintergrund'), initial: custom ? g : '#7e57c2'),
            );
            if (picked != null) c.setDesign(current.copyWith(glow: picked));
          },
          color: custom ? Color(hexToArgb(g)) : a.pane,
          child: custom ? null : Icon(Icons.add_rounded, size: 20, color: a.text),
        ),
      ]),
    );
  }
}
