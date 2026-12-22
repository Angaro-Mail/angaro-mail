import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import 'kit.dart';
import 'style.dart';
import '../app.dart';
import '../l10n/tr.dart';
import '../services/home_widgets.dart';
import '../services/profiles.dart';
import '../services/runtime.dart';
import '../state/app_controller.dart';

// Pro Gerät ein Angaro-Konto: Anmelden mit einem anderen Konto entfernt vorher die Daten des bisherigen
// (mit Rückfrage). Abmelden lässt die Daten geschlossen liegen – derselbe Konto-Inhaber hat sie sofort wieder.

/// Nach erfolgreicher Anmeldung (Sitzung steht): ins Profil des Kontos wechseln.
/// Lief das Gerät bisher ohne Angaro-Konto und hat es Mail-Konten, wird gefragt, ob sie zum Konto gehören
/// sollen (beim Registrieren: ja). Die Oberfläche wird dabei neu aufgebaut – danach [context] nicht mehr nutzen.
/// [context] null (Bildschirm schon geschlossen): ohne Rückfrage, die Gerätedaten werden dann nicht übernommen.
Future<void> afterSignIn(BuildContext? context, {bool registered = false}) async {
  AppRuntime.userFlow++;
  try {
    await _afterSignIn(context, registered: registered);
  } finally {
    AppRuntime.userFlow--;
  }
}

Future<void> _afterSignIn(BuildContext? context, {bool registered = false}) async {
  final c = AppRuntime.controller;
  final user = c.cloud.userId;
  if (user == null) return;
  // Pro Gerät nur ein Angaro-Konto: Daten eines anderen Kontos vorher entfernen – oder abbrechen (abgemeldet)
  final others = AppRuntime.env.profiles.accountProfiles(except: user);
  if (others.isNotEmpty) {
    final profiles = AppRuntime.env.profiles;
    final named = others.firstWhere((p) => !p.startsWith('archiv-') && (profiles.emails[p] ?? '').isNotEmpty, orElse: () => '');
    final email = named.isEmpty ? '' : profiles.emails[named]!;
    final lost = [for (final p in others) ...profiles.offlineOnly(p)];
    final ok = context != null &&
        context.mounted &&
        await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
                icon: const Icon(Icons.shield_outlined),
                title: Text(textAlign: TextAlign.center, tr('Anderes Angaro-Konto')),
                content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Aus Sicherheitsgründen ist auf diesem Gerät nur ein Angaro-Konto möglich. Die Daten von {email} werden von diesem Gerät entfernt. Im Angaro-Konto bleibt alles erhalten.')
                        .replaceAll('{email}', email.isEmpty ? tr('dem bisherigen Angaro-Konto') : maskEmail(email))),
                    if (lost.isNotEmpty) ...[const SizedBox(height: 12), _LostList(lost)],
                  ]),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(tr('Entfernen und anmelden')),
                  ),
                ],
              ),
            ) ==
            true;
    if (!ok) {
      await c.logoutCloud();
      return;
    }
    // läuft noch das Profil des bisherigen Kontos (z. B. Abmelden unterbrochen): erst verlassen, dann entfernen
    if (others.contains(AppRuntime.env.profile)) {
      await AppRuntime.switchTo(Profiles.local);
      context = null; // Oberfläche wurde neu aufgebaut
    }
    for (final p in others) {
      await AppRuntime.env.profiles.wipe(p).catchError((Object e) => debugPrint('Profil entfernen: $e'));
    }
  }
  final env = AppRuntime.env;
  var adopt = false;
  if (env.profile == Profiles.local && !env.profiles.exists(user) && c.store.accounts().isNotEmpty) {
    adopt = registered ||
        (context != null && context.mounted) &&
        await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
                title: Text(textAlign: TextAlign.center, tr('Mail-Konten übernehmen?')),
                content: Text(tr('Auf diesem Gerät sind schon Mail-Konten eingerichtet. Sollen sie in dein Angaro-Konto {me} übernommen werden? Dann stehen sie auf allen deinen Geräten und im Webmailer zur Verfügung.')
                    .replaceAll('{me}', c.cloud.email ?? '')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Nicht übernehmen'))),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Übernehmen'))),
                ],
              ),
            ) ==
            true;
  }
  if (env.profile == user) {
    // schon im Profil dieses Kontos (z. B. nach „Alle Geräte abmelden“ wieder angemeldet)
    await c.cloud.startProfile().catchError((Object _) {});
    c.service.startWatching(); // nach „vom Server abgemeldet“ wieder neue Mails melden
    c.syncCloud();
    HomeWidgets.mailChanged(c, now: true);
    if (context != null && context.mounted) Navigator.of(context).maybePop();
    return;
  }
  await AppRuntime.switchTo(user, email: c.cloud.email, adopt: adopt);
}

/// Abmelden: Die Daten dieses Kontos bleiben (geschlossen) auf dem Gerät und sind beim nächsten Anmelden
/// sofort wieder da. Optional: „Daten von diesem Gerät entfernen“ – dann warnt die App, was nur hier liegt.
/// Adresse verdeckt anzeigen: e****@****l.com
String maskEmail(String email) {
  final at = email.indexOf('@');
  if (at < 1) return '****';
  final name = email.substring(0, at), domain = email.substring(at + 1);
  final dot = domain.lastIndexOf('.');
  final host = dot > 0 ? domain.substring(0, dot) : domain;
  final tld = dot > 0 ? domain.substring(dot) : '';
  return '${name[0]}****@****${host.isEmpty ? '' : host[host.length - 1]}$tld';
}

/// Liste „was geht verloren“ – darf Abmelden und Löschen nie blockieren
Future<List<LocalOnlyItem>> _lostSafe(AppController c) async {
  try {
    return await c.cloud.localOnlyData().timeout(const Duration(seconds: 6));
  } catch (e) {
    debugPrint('Abmelden (lokale Daten): $e');
    return const [];
  }
}

Future<void> signOut(BuildContext context) async {
  AppRuntime.userFlow++;
  try {
    await _signOut(context);
  } finally {
    AppRuntime.userFlow--;
  }
}

/// Abmelden ohne Rückfrage – wenn auf dem Gerät noch nichts von diesem Konto liegt (z. B. Einrichtung ohne Mail-Konto)
Future<void> signOutQuiet(BuildContext context) async {
  AppRuntime.userFlow++;
  try {
    await _signOut(context, ask: false);
  } finally {
    AppRuntime.userFlow--;
  }
}

Future<void> _signOut(BuildContext context, {bool ask = true}) async {
  final c = AppScope.read(context);
  final user = c.cloud.userId;
  final email = c.cloud.email ?? '';
  bool? choice = false;
  if (ask) {
    final lost = await _lostSafe(c);
    if (!context.mounted) return;
    choice = await showDialog<bool>(
      context: context,
      builder: (ctx) => SignOutDialog(email: email, lost: lost),
    );
  }
  if (choice == null) return;
  final remove = choice;
  try {
    await c.logoutCloud().timeout(const Duration(seconds: 10));
  } catch (e) {
    debugPrint('Abmelden (Server): $e'); // Sitzung lokal trotzdem beenden
  }
  try {
    if (remove && user != null) {
      await AppRuntime.wipeProfile(user);
    } else {
      await AppRuntime.switchTo(Profiles.local);
    }
  } catch (e) {
    debugPrint('Abmelden (Profil): $e');
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// Angaro-Konto gelöscht: auch seine Daten auf diesem Gerät entfernen
Future<void> afterAccountDeleted(String? user) async {
  if (user != null) await AppRuntime.wipeProfile(user);
}

/// „Alle Daten vom Gerät löschen“: alle Profile, Mail-Konten samt Passwörtern, Mails, Kontakte, Einstellungen;
/// meldet ab. Im Angaro-Konto Gesichertes bleibt dort.
Future<void> wipeDevice(BuildContext context) async {
  final c = AppScope.read(context);
  final lost = c.cloud.isSignedIn ? await _lostSafe(c) : const <LocalOnlyItem>[];
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
      icon: const Icon(Icons.warning_amber_rounded),
      title: Text(textAlign: TextAlign.center, tr('Alle Daten vom Gerät löschen?')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Alle Mail-Konten samt Passwörtern, Mails, Kontakte und Einstellungen werden von diesem Gerät gelöscht – für alle Angaro-Konten, die hier angemeldet waren. Du wirst abgemeldet. Was in deinen Angaro-Konten gesichert ist, bleibt dort.')),
          if (lost.isNotEmpty) ...[const SizedBox(height: 12), _LostList(lost)],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Alles löschen')),
        ),
      ],
    ),
  );
  if (ok != true) return;
  if (c.cloud.isSignedIn) await c.logoutCloud();
  await AppRuntime.wipeEverything();
}

/// Was nur auf dem Gerät liegt und beim Entfernen verloren ginge
class _LostList extends StatelessWidget {
  const _LostList(this.items);
  final List<LocalOnlyItem> items;

  String _line(LocalOnlyItem i) => switch (i.kind) {
        'unverified' => tr('Deine E-Mail-Adresse ist noch nicht bestätigt – deine Daten wurden noch nicht gesichert.'),
        'pop3' => tr('{count} Mails von {email} (POP3) sind nur auf diesem Gerät gespeichert.')
            .replaceAll('{count}', '${i.count}')
            .replaceAll('{email}', i.label ?? ''),
        'account' => tr('Das Mail-Konto {email} ist nicht in deinem Angaro-Konto gesichert.').replaceAll('{email}', i.label ?? ''),
        'changes' => tr('{count} Änderungen konnten noch nicht gesichert werden.').replaceAll('{count}', '${i.count}'),
        'outbox' => tr('{count} Mails im Postausgang wurden noch nicht gesendet.').replaceAll('{count}', '${i.count}'),
        _ => i.kind,
      };

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFB4412B);
    final a = AngaroColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(red.withValues(alpha: .07), a.pane),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF0C9BF)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Achtung – das geht verloren:'), style: const TextStyle(fontWeight: FontWeight.w800, color: red, fontSize: 13.5)),
        const SizedBox(height: 6),
        for (final i in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.warning_amber_rounded, size: 17, color: red)),
              const SizedBox(width: 6),
              Expanded(child: Text(_line(i), style: TextStyle(color: a.text, fontSize: 13.5, height: 1.4))),
            ]),
          ),
      ]),
    );
  }
}


/// Abmelden: Konto oben, Erklärung, Schalter „Daten entfernen“ (mit Warnliste), Pillen. Ergebnis: null =
/// abgebrochen, false = abmelden, true = Daten entfernen und abmelden.
class SignOutDialog extends StatefulWidget {
  const SignOutDialog({super.key, required this.email, this.lost = const []});

  final String email;
  final List<LocalOnlyItem> lost;

  @override
  State<SignOutDialog> createState() => _SignOutDialogState();
}

class _SignOutDialogState extends State<SignOutDialog> {
  bool _remove = false;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final initial = widget.email.isEmpty ? '?' : widget.email[0].toUpperCase();
    return AngaroDialog(
      icon: Icons.logout_rounded,
      title: tr('Abmelden'),
      danger: _remove,
      actions: [
        PillButton(label: tr('Abbrechen'), expand: true, onPressed: () => Navigator.pop(context)),
        PillButton(
          expand: true,
          label: _remove ? tr('Entfernen und abmelden') : tr('Abmelden'),
          icon: _remove ? Icons.phonelink_erase_rounded : Icons.logout_rounded,
          kind: _remove ? PillKind.alert : PillKind.primary,
          onPressed: () => Navigator.pop(context, _remove),
        ),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // angemeldetes Konto
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: a.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: a.border)),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: a.calm ? a.accent : null,
                gradient: a.calm ? null : LinearGradient(colors: [a.accent, Color.lerp(a.accent, Colors.black, .25)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
              ),
              child: Text(initial, style: serif(18, color: Colors.white)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Eyebrow(tr('Angemeldet als')),
                const SizedBox(height: 2),
                Text(widget.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.text, fontWeight: FontWeight.w700, fontSize: 15)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        Text(tr('Deine Daten von {email} bleiben auf diesem Gerät, sind aber nur nach dem Anmelden mit diesem Konto sichtbar.')
            .replaceAll('{email}', widget.email)),
        const SizedBox(height: 14),
        OptionCard(
          title: tr('Daten dieses Kontos von diesem Gerät entfernen'),
          subtitle: tr('Zum Beispiel, wenn du das Gerät weitergibst. Was in deinem Angaro-Konto gesichert ist, bleibt dort.'),
          value: _remove,
          danger: true,
          onChanged: (v) => setState(() => _remove = v),
          child: _remove && widget.lost.isNotEmpty ? _LostList(widget.lost) : null,
        ),
      ]),
    );
  }
}
