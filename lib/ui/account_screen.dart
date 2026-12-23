import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../services/runtime.dart';
import '../services/passkey_client.dart';
import '../services/purchases.dart';
import 'composer_screen.dart';
import 'format.dart';
import 'kit.dart';
import 'pro_screen.dart';
import 'style.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'device_switch.dart';
import '../services/errors.dart';

/// Angaro-Konto: Anmelden/Registrieren bzw. Kontoübersicht.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, this.reason, this.locked = false, this.register = false});

  final String? reason;

  /// gleich „Konto erstellen“ statt „Anmelden“ zeigen
  final bool register;

  /// Pflicht-Anmeldung (nach „Alle Geräte abmelden“): ohne Zurück
  final bool locked;

  /// Liefert `true`, wenn danach angemeldet.
  static Future<bool?> open(BuildContext context, {String? reason, bool register = false}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AccountScreen(reason: reason, register: register)));
    return context.mounted ? AppScope.read(context).cloud.isSignedIn : null;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent,
      appBar: AppBar(shape: const Border(), title: const SizedBox.shrink(), automaticallyImplyLeading: !locked),
      body: c.cloud.isSignedIn
          ? const _SignedIn()
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: _SignIn(reason: reason, register: register),
              ),
            ),
    ));
  }
}

// ------------------------------------------------------------- Anmelden

enum _Mode { login, register, forgot }

class _SignIn extends StatefulWidget {
  const _SignIn({this.reason, this.register = false});

  final String? reason;
  final bool register;

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _password2 = TextEditingController();
  late _Mode _mode = widget.register ? _Mode.register : _Mode.login;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _password2.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final c = AppScope.read(context);
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = tr('Bitte gültige E-Mail-Adresse eingeben'));
      return;
    }
    if (_mode == _Mode.forgot) return _forgot(email);
    if (_mode == _Mode.register) {
      if (_password.text.length < 10) {
        setState(() => _error = tr('Das Passwort braucht mindestens 10 Zeichen'));
        return;
      }
      if (_password.text != _password2.text) {
        setState(() => _error = tr('Die Passwörter stimmen nicht überein'));
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    // Anmelden läuft: die Profil-Sicherung wartet auf afterSignIn (Rückfrage „anderes Konto“)
    AppRuntime.userFlow++;
    try {
      if (_mode == _Mode.register) {
        final recovery = await c.cloud.register(email, _password.text);
        if (!mounted) return;
        await RecoveryCodeDialog.show(context, recovery);
        // ins Profil des neuen Kontos (die Daten dieses Geräts gehören ab jetzt dazu)
        await afterSignIn(mounted ? context : null, registered: true);
        return;
      } else {
        // Zwei-Faktor-Anmeldung: Code abfragen, bis er stimmt oder abgebrochen wird
        String? totp;
        while (true) {
          try {
            await c.cloud.login(email, _password.text, totp: totp);
            break;
          } on CloudException catch (e) {
            if (!e.needsTotp || !mounted) rethrow;
            totp = await TotpDialog.ask(context, invalid: totp != null);
            if (totp == null) return;
          }
        }
      }
      // ins Profil dieses Kontos wechseln (nur seine Daten; Abgleich + Push startet dort)
      await afterSignIn(mounted ? context : null);
    } on CloudException catch (e) {
      // Bildschirm kann während der Anmeldung schon weg sein (z. B. Profilwechsel)
      if (mounted) setState(() => _error = e.message);
    } finally {
      AppRuntime.userFlow--;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _passkey() async {
    final c = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    // Anmelden läuft: die Profil-Sicherung wartet auf afterSignIn (Rückfrage „anderes Konto“)
    AppRuntime.userFlow++;
    try {
      await c.cloud.loginWithPasskey(AppPasskeyClient());
      await afterSignIn(mounted ? context : null);
    } catch (e) {
      final t = passkeyErrorText(e);
      if (mounted && t != null) setState(() => _error = t);
    } finally {
      AppRuntime.userFlow--;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot(String email) async {
    final c = AppScope.read(context);
    setState(() => _busy = true);
    try {
      await c.cloud.requestReset(email);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ResetScreen(email: email)));
    } on CloudException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = switch (_mode) {
      _Mode.login => tr('Anmelden'),
      _Mode.register => tr('Konto erstellen'),
      _Mode.forgot => tr('Passwort vergessen'),
    };
    final a = AngaroColors.of(context);
    return ListView(padding: const EdgeInsets.all(20), children: [
      Image.asset('assets/brand/angaro-bote.webp', height: 120),
      const SizedBox(height: 14),
      Text(title, textAlign: TextAlign.center, style: serif(32, color: a.text)),
      const SizedBox(height: 8),
      Text(
        widget.reason ??
            tr('Mit einem Angaro-Konto erscheinen Kontakte, Vorlagen und Einstellungen auf all deinen Geräten – Ende-zu-Ende verschlüsselt. Deine Mail-Passwörter bleiben auf dem Gerät.'),
        textAlign: TextAlign.center,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 24),
      TextField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autocorrect: false,
        autofillHints: const [AutofillHints.email],
        decoration: InputDecoration(labelText: tr('E-Mail-Adresse'), prefixIcon: Icon(Icons.alternate_email)),
      ),
      if (_mode != _Mode.forgot) ...[
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          obscureText: true,
          autofillHints: [_mode == _Mode.register ? AutofillHints.newPassword : AutofillHints.password],
          decoration: InputDecoration(labelText: tr('Passwort'), prefixIcon: Icon(Icons.lock_outline)),
          onSubmitted: (_) => _mode == _Mode.login ? _submit() : null,
        ),
      ],
      if (_mode == _Mode.register) ...[
        const SizedBox(height: 12),
        TextField(
          controller: _password2,
          obscureText: true,
          decoration: InputDecoration(labelText: tr('Passwort wiederholen'), prefixIcon: Icon(Icons.lock_outline)),
        ),
      ],
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(_error!, style: TextStyle(color: scheme.error)),
      ],
      const SizedBox(height: 20),
      SizedBox(
        height: 48,
        child: PillButton(
          kind: PillKind.primary,
          busy: _busy,
          onPressed: _submit,
          label: switch (_mode) {
            _Mode.login => tr('Anmelden'),
            _Mode.register => tr('Konto erstellen'),
            _Mode.forgot => tr('Code per Mail senden'),
          },
        ),
      ),
      if (_mode == _Mode.login && AppPasskeyClient.platformSupported) ...[
        const SizedBox(height: 10),
        Center(child: Text(tr('oder'), style: TextStyle(color: AngaroColors.of(context).sub, fontSize: 13))),
        const SizedBox(height: 10),
        SizedBox(
          height: 48,
          child: PillButton(
            icon: Icons.key_rounded,
            onPressed: _busy ? null : _passkey,
            label: tr('Mit Passkey anmelden'),
          ),
        ),
      ],
      const SizedBox(height: 8),
      if (_mode == _Mode.login) ...[
        TextButton(onPressed: () => setState(() => _mode = _Mode.register), child: Text(tr('Neu hier? Konto erstellen'))),
        TextButton(onPressed: () => setState(() => _mode = _Mode.forgot), child: Text(tr('Passwort vergessen'))),
      ] else
        TextButton(onPressed: () => setState(() => _mode = _Mode.login), child: Text(tr('Zurück zur Anmeldung'))),
      const SizedBox(height: 28),
      // Gerät aufräumen, auch ohne Anmeldung (z. B. vor dem Weitergeben)
      Center(
        child: TextButton.icon(
          icon: btnIcon(context, const Icon(Icons.phonelink_erase_rounded, size: 18)),
          label: Text(tr('Alle Daten vom Gerät löschen')),
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          onPressed: _busy ? null : () => wipeDevice(context),
        ),
      ),
    ]);
  }
}

/// Code aus der Mail + neues Passwort (+ Wiederherstellungscode).
class _ResetScreen extends StatefulWidget {
  const _ResetScreen({required this.email});

  final String email;

  @override
  State<_ResetScreen> createState() => _ResetScreenState();
}

class _ResetScreenState extends State<_ResetScreen> {
  final _code = TextEditingController();
  final _recovery = TextEditingController();
  final _password = TextEditingController();
  ResetChallenge? _challenge;
  bool _noRecovery = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _recovery.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final c = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    // Anmelden läuft: die Profil-Sicherung wartet auf afterSignIn (Rückfrage „anderes Konto“)
    AppRuntime.userFlow++;
    try {
      if (_challenge == null) {
        _challenge = await c.cloud.verifyReset(widget.email, _code.text.trim());
        _noRecovery = !_challenge!.canRecover;
      } else {
        if (_password.text.length < 10) throw CloudException(400, 'weak', tr('Mindestens 10 Zeichen'));
        String? totp;
        late String code;
        while (true) {
          try {
            code = await c.cloud.finishReset(_challenge!, _password.text,
                recoveryCode: _noRecovery ? null : _recovery.text, totp: totp);
            break;
          } on CloudException catch (e) {
            if (!e.needsTotp || !mounted) rethrow;
            totp = await TotpDialog.ask(context, invalid: totp != null);
            if (totp == null) return;
          }
        }
        if (!mounted) return;
        await RecoveryCodeDialog.show(context, code);
        await afterSignIn(mounted ? context : null);
        return;
      }
    } on CloudException catch (e) {
      _error = tr(e.message); // Meldungen der Cloud sind deutsch – bekannte werden übersetzt
    } finally {
      AppRuntime.userFlow--;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final step2 = _challenge != null;
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(title: Text(tr('Passwort zurücksetzen'))),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Text(step2
            ? tr('Wähle ein neues Passwort.')
            : tr('Wir haben dir einen 6-stelligen Code an {email} geschickt.', {'email': widget.email})),
        const SizedBox(height: 16),
        if (!step2)
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tr('Code aus der Mail')),
          )
        else ...[
          TextField(
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(labelText: tr('Neues Passwort')),
          ),
          const SizedBox(height: 16),
          if (_challenge!.canRecover) ...[
            TextField(
              controller: _recovery,
              enabled: !_noRecovery,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr('Wiederherstellungscode'),
                helperText: tr('Damit bleiben deine abgeglichenen Daten erhalten.'),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _noRecovery,
              onChanged: (v) => setState(() => _noRecovery = v ?? false),
              title: Text(tr('Ich habe den Code nicht mehr')),
            ),
          ],
          if (_noRecovery)
            Text(
              tr('Ohne Wiederherstellungscode kann niemand – auch wir nicht – die verschlüsselten Daten lesen. Kontakte und Vorlagen in der Cloud werden gelöscht; was auf deinen Geräten liegt, wird danach neu hochgeladen.'),
              style: TextStyle(color: scheme.error),
            ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: scheme.error)),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: Text(step2 ? tr('Passwort speichern') : tr('Weiter')),
        ),
      ]),
    ));
  }
}

/// Zeigt den Wiederherstellungscode – nur ein einziges Mal.
class RecoveryCodeDialog {
  static Future<void> show(BuildContext context, String code) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          var confirmed = false;
          return StatefulBuilder(
            builder: (ctx, set) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
              icon: const Icon(Icons.key_rounded),
              title: Text(textAlign: TextAlign.center, tr('Dein Wiederherstellungscode')),
              content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Bewahre ihn sicher auf (z. B. im Passwort-Manager). Nur damit kommst du an deine verschlüsselten Daten, falls du dein Passwort vergisst.')),
                const SizedBox(height: 16),
                SelectableText(code,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 1)),
                TextButton.icon(
                  icon: btnIcon(context, const Icon(Icons.copy_rounded)),
                  label: Text(tr('Kopieren')),
                  onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: confirmed,
                  onChanged: (v) => set(() => confirmed = v ?? false),
                  title: Text(tr('Ich habe den Code gespeichert')),
                ),
              ]),
              actions: [DialogActions(children: [
                FilledButton(onPressed: confirmed ? () => Navigator.pop(ctx) : null, child: Text(tr('Fertig'))),
              ])],
            ),
          );
        },
      );
}

// ---------------------------------------------------------- Angemeldet

class _SignedIn extends StatefulWidget {
  const _SignedIn();

  @override
  State<_SignedIn> createState() => _SignedInState();
}

class _SignedInState extends State<_SignedIn> {
  Future<Map<String, Object?>>? _me;
  String? _thisDevice;

  @override
  void initState() {
    super.initState();
    final cloud = AppScope.read(context).cloud;
    _me = cloud.me();
    cloud.deviceId().then((id) {
      if (mounted) setState(() => _thisDevice = id);
    });
  }

  Future<void> _changePassword() async {
    final oldPw = TextEditingController();
    final newPw = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Passwort ändern')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: oldPw, obscureText: true, decoration: InputDecoration(labelText: tr('Aktuelles Passwort'))),
          const SizedBox(height: 12),
          TextField(controller: newPw, obscureText: true, decoration: InputDecoration(labelText: tr('Neues Passwort (min. 10 Zeichen)'))),
        ]),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Ändern'))),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (newPw.text.length < 10) throw CloudException(400, 'weak', tr('Das Passwort braucht mindestens 10 Zeichen'));
      await AppScope.read(context).cloud.changePassword(oldPw.text, newPw.text);
      messenger.showSnackBar(SnackBar(content: Text(tr('Passwort geändert. Andere Geräte wurden abgemeldet.'))));
    } on CloudException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _delete() async {
    final pw = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: const Icon(Icons.warning_amber_rounded),
        title: Text(textAlign: TextAlign.center, tr('Angaro-Konto löschen?')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Alle Daten werden endgültig gelöscht – in deinem Angaro-Konto und auf diesem Gerät: Mail-Konten samt Passwörtern, Mails, Kontakte und Einstellungen. Deine Postfächer beim Mailanbieter bleiben unverändert.')),
          const SizedBox(height: 12),
          TextField(controller: pw, obscureText: true, decoration: InputDecoration(labelText: tr('Passwort zur Bestätigung'))),
        ]),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Endgültig löschen')),
          ),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final user = AppScope.read(context).cloud.userId;
      await AppScope.read(context).cloud.deleteAccount(pw.text);
      messenger.showSnackBar(SnackBar(content: Text(tr('Angaro-Konto gelöscht'))));
      await afterAccountDeleted(user);
    } on CloudException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final last = c.cloud.lastSync;
    final email = c.cloud.email ?? '';
    final pro = c.entitlements.pro;
    final syncText = last == null
        ? tr('Noch nicht abgeglichen')
        : tr('Abgeglichen um {time}', {'time': '${last.hour.toString().padLeft(2, '0')}:${last.minute.toString().padLeft(2, '0')}'}) +
            (c.cloud.lastError == null ? '' : ' · ${c.cloud.lastError}');

    return FutureBuilder<Map<String, Object?>>(
      future: _me,
      builder: (context, snap) {
        final user = (snap.data?['user'] as Map?)?.cast<String, Object?>();
        final verified = user?['emailVerified'] == true;
        final devices = (snap.data?['devices'] as List?)?.cast<Map<String, Object?>>() ?? const [];
        final width = MediaQuery.sizeOf(context).width;
        final twoCols = width >= 900;

        // Kopf: wer ist angemeldet
        final head = AngaroCard(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
          child: Wrap(
            spacing: 16,
            runSpacing: 16,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 58,
                  height: 58,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFFC7964A), Color(0xFF9C6B24)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                  ),
                  child: Text(String.fromCharCode(email.runes.first).toUpperCase(), style: serif(26, color: Colors.white)),
                ),
                const SizedBox(width: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: (width - 140).clamp(160, 560)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Eyebrow(tr('Angemeldet als')),
                    const SizedBox(height: 4),
                    Text(email, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: a.text)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      TagChip(pro ? tr('Angaro Pro') : tr('Angaro Free'), tone: pro ? TagTone.gold : TagTone.neutral),
                      if (verified) TagChip(tr('E-Mail bestätigt'), icon: Icons.check_rounded, tone: TagTone.ok),
                      Text(syncText, style: TextStyle(color: a.sub, fontSize: 13)),
                    ]),
                  ]),
                ),
              ]),
              Wrap(spacing: 10, runSpacing: 10, children: [
                PillButton(label: tr('Jetzt abgleichen'), icon: Icons.sync_rounded, onPressed: c.syncCloud),
                PillButton(label: tr('Abmelden'), icon: Icons.logout_rounded, onPressed: () => signOut(context)),
              ]),
            ],
          ),
        );

        final plan = AngaroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Eyebrow(tr('Dein Plan')),
            const SizedBox(height: 10),
            CardTitle(pro ? tr('Angaro Pro') : tr('Angaro Free'), big: true),
            const SizedBox(height: 12),
            Text(
              pro
                  ? tr('Alle Erweiterungen freigeschaltet')
                  : tr('Unbegrenzt viele Mail-Konten, Kalender und Kontakte. Mit Pro: alle Erweiterungen auf allen Geräten.'),
              style: TextStyle(color: a.sub, fontSize: 15.5, height: 1.5),
            ),
            const SizedBox(height: 18),
            PillButton(
              label: pro ? tr(PurchaseService.noSales ? 'Angaro Pro' : 'Abo verwalten') : tr(PurchaseService.proLabelKey),
              kind: pro ? PillKind.ghost : PillKind.gold,
              icon: pro ? null : Icons.star_rounded,
              onPressed: () => ProScreen.open(context),
            ),
          ]),
        );

        final deviceCard = AngaroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardTitle(tr('Angemeldete Geräte')),
            const SizedBox(height: 8),
            if (snap.connectionState == ConnectionState.waiting)
              const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
            else
              for (final (i, d) in devices.indexed)
                KitRow(
                  divider: i < devices.length - 1,
                  leading: Icon(_deviceIcon(d['name'] as String? ?? ''), color: a.text, size: 20),
                  title: d['name'] as String? ?? tr('Gerät'),
                  subtitle: _lastUsed(d['lastUsedAt']),
                  trailing: d['id'] == _thisDevice
                      ? TagChip(tr('dieses Gerät'), tone: TagTone.gold)
                      : PillButton(
                          label: tr('Abmelden'),
                          small: true,
                          onPressed: () async {
                            await c.cloud.removeDevice(d['id']! as String);
                            setState(() => _me = c.cloud.me());
                          },
                        ),
                ),
          ]),
        );

        final syncCard = AngaroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardTitle(tr('Abgleich')),
            const SizedBox(height: 8),
            ToggleRow(
              title: tr('Mail-Konten abgleichen'),
              subtitle: tr('Inklusive Passwörter, Ende-zu-Ende verschlüsselt – für angaro.io/mail und deine anderen Geräte.'),
              value: c.store.accountSyncEnabled,
              onChanged: (on) {
                setState(() => c.store.accountSyncEnabled = on);
                c.syncCloud();
              },
            ),
          ]),
        );

        final security = AngaroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardTitle(tr('Sicherheit')),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              PillButton(label: tr('Passwort ändern'), icon: Icons.password_rounded, onPressed: _changePassword),
              PillButton(label: tr('Alle Daten vom Gerät löschen'), icon: Icons.phonelink_erase_rounded, kind: PillKind.danger, onPressed: () => wipeDevice(context)),
            ]),
          ]),
        );

        final delete = AngaroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CardTitle(tr('Angaro-Konto löschen')),
            const SizedBox(height: 10),
            Text(
                tr('Alle Daten werden endgültig gelöscht – in deinem Angaro-Konto und auf diesem Gerät: Mail-Konten samt Passwörtern, Mails, Kontakte und Einstellungen. Deine Postfächer beim Mailanbieter bleiben unverändert.'),
                style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.5)),
            const SizedBox(height: 14),
            PillButton(label: tr('Angaro-Konto löschen'), kind: PillKind.danger, small: true, onPressed: _delete),
          ]),
        );

        const gap = SizedBox(height: 20);
        final left = [plan, gap, const _FamilyCard(), if (verified) ...[const _InviteCard(), gap], deviceCard, gap, const _HistoryCard()];
        final right = [syncCard, gap, security, gap, const _PasskeysCard(), gap, delete];
        return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr('Angaro-Konto'), style: serif(width < 600 ? 34 : 44, color: a.text)),
                const SizedBox(height: 22),
                if (c.cloud.lastErrorCode == 'email_unverified') ...[_VerifyEmailCard(email: email), gap],
                head,
                gap,
                if (twoCols)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 11, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
                    const SizedBox(width: 22),
                    Expanded(flex: 9, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
                  ])
                else
                  ...[...left, gap, ...right],
              ]),
            ),
          ),
        ]);
      },
    );
  }

  static IconData _deviceIcon(String name) {
    final n = name.toLowerCase();
    if (n.startsWith('web')) return Icons.language_rounded;
    if (n.contains('iphone') || n.contains('android') || n.contains('ipad')) return Icons.smartphone_rounded;
    return Icons.laptop_mac_rounded;
  }

  static String _lastUsed(Object? ms) {
    if (ms is! num) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    return tr('zuletzt {date}', {'date': numericDate(d)});
  }
}


/// Abgleich ist gesperrt, bis die E-Mail-Adresse über den Link bestätigt ist.
class _VerifyEmailCard extends StatefulWidget {
  const _VerifyEmailCard({required this.email});
  final String email;

  @override
  State<_VerifyEmailCard> createState() => _VerifyEmailCardState();
}

class _VerifyEmailCardState extends State<_VerifyEmailCard> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() fn, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await fn();
      if (done.isNotEmpty) messenger.showSnackBar(SnackBar(content: Text(done)));
    } on CloudException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      // Abgleich meldet den Fehler selbst
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.read(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.mark_email_unread_outlined, color: scheme.onTertiaryContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(tr('Bitte bestätige deine E-Mail-Adresse'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(color: scheme.onTertiaryContainer)),
            ),
          ]),
          const SizedBox(height: 8),
          Text(tr('Wir haben dir einen Link an {email} geschickt. Öffne ihn, um den Abgleich und Angaro Pro freizuschalten.',
              {'email': widget.email}), style: TextStyle(color: scheme.onTertiaryContainer)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(
              onPressed: _busy ? null : () => _run(() => c.syncCloud(), ''),
              child: Text(tr('Ich habe bestätigt')),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _run(c.cloud.resendVerification, tr('Neuer Link ist unterwegs.')),
              child: Text(tr('Link erneut senden')),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Freunde einladen: beide bekommen 1 Monat Pro, sobald das neue Konto bestätigt ist
class _InviteCard extends StatefulWidget {
  const _InviteCard();

  @override
  State<_InviteCard> createState() => _InviteCardState();
}

class _InviteCardState extends State<_InviteCard> {
  Map<String, Object?>? _r;

  @override
  void initState() {
    super.initState();
    AppScope.read(context).cloud.referral().then((r) {
      if (mounted) setState(() => _r = r);
    }).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final r = _r;
    if (r == null) return const SizedBox.shrink();
    final url = r['url'] as String? ?? '';
    final text = '${tr('Ich nutze Angaro Mail – mit Safety Check gegen Phishing. Über meinen Link bekommst du 1 Monat Pro geschenkt:')} $url';
    return AngaroCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardTitle(tr('Freunde einladen')),
        const SizedBox(height: 8),
        Text(tr('Teile deinen Link: Du und deine Freunde bekommen je 1 Monat Angaro Pro geschenkt.'),
            style: TextStyle(color: a.text, fontSize: 15, height: 1.45)),
        const SizedBox(height: 12),
        SelectableText(url, style: TextStyle(color: a.text, fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          PillButton(
            label: tr('Link kopieren'),
            icon: Icons.copy_rounded,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Link kopiert'))));
            },
          ),
          // Freunde einladen: per Mail (eigener Editor, Text schon drin) und per WhatsApp (nur am Handy)
          PillButton(
            label: tr('Per Mail'),
            icon: Icons.mail_outline_rounded,
            onPressed: AppScope.read(context).accounts.isEmpty
                ? null
                : () => ComposerScreen.open(context, prefillSubject: tr('Angaro Mail – 1 Monat Pro geschenkt'), prefillBody: '$text\n'),
          ),
          if (Platform.isIOS || Platform.isAndroid)
            PillButton(
              label: tr('Per WhatsApp'),
              icon: Icons.chat_bubble_outline_rounded,
              onPressed: () => launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), mode: LaunchMode.externalApplication),
            ),
        ]),
        const SizedBox(height: 10),
        Text(tr('{rewarded} Einladungen belohnt · {pending} warten auf Bestätigung', {'rewarded': r['rewarded'] ?? 0, 'pending': r['pending'] ?? 0}),
            style: TextStyle(color: a.sub, fontSize: 13)),
        const SizedBox(height: 4),
        Text(tr('Beide Monate werden gutgeschrieben, sobald dein Freund ein neues Konto anlegt und seine E-Mail-Adresse bestätigt. Du selbst bekommst so bis zu 3 Gratis-Monate pro Jahr – dein Freund seinen Monat in jedem Fall.'),
            style: TextStyle(color: a.sub, fontSize: 13, height: 1.4)),
      ]),
    );
  }
}

/// Business (intern „family“): Mitglieder einladen und entfernen (Besitzer), Einladung annehmen, verlassen.
/// Gekauft wird das Business-Abo auf angaro.io – die App zeigt die Karte nur, wenn es etwas zu verwalten gibt.
/// Fehlertext für Passkey-Abläufe; null = still abgebrochen
String? passkeyErrorText(Object e) {
  if (e is PasskeyException) {
    return switch (e.code) {
      'cancelled' => null,
      'no_prf' => tr('Dieser Passkey kann deine Daten nicht entschlüsseln (die PRF-Erweiterung fehlt). Nimm einen aktuellen Browser oder Passwortmanager, z. B. iCloud-Schlüsselbund, Google Passwortmanager oder 1Password.'),
      'unsupported' => tr('Passkeys gehen auf diesem Gerät nicht. Nötig ist iOS 18, macOS 15 oder Android.'),
      'none' => tr('Auf diesem Gerät ist kein Passkey für Angaro gespeichert.'),
      _ => tr('Der Passkey konnte nicht verwendet werden.'),
    };
  }
  if (e is CloudException) return e.code == 'wrong_password' ? tr('Passwort falsch.') : e.message;
  return friendlyError(e);
}

class _PasskeysCard extends StatefulWidget {
  const _PasskeysCard();

  @override
  State<_PasskeysCard> createState() => _PasskeysCardState();
}

class _PasskeysCardState extends State<_PasskeysCard> {
  List<PasskeyInfo>? _list;
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => AppScope.read(context).cloud.passkeys().then((l) {
        if (mounted) setState(() => _list = l);
      }).catchError((Object _) {
        if (mounted) setState(() => _list = const []);
      });

  Future<void> _add() async {
    final c = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final pw = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Passkey hinzufügen')),
        content: TextField(
          controller: pw,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Zum Bestätigen dein Angaro-Passwort')),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Weiter'))),
        ])],
      ),
    );
    if (ok != true || pw.text.isEmpty) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await c.cloud.addPasskey(pw.text, AppPasskeyClient(), name: AppPasskeyClient.deviceLabel);
      messenger.showSnackBar(SnackBar(content: Text(tr('Passkey hinzugefügt – ab jetzt kannst du dich damit anmelden.'))));
      _load();
    } catch (e) {
      final t = passkeyErrorText(e);
      if (mounted) setState(() => _err = t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(PasskeyInfo p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        content: Text(tr('Passkey „{name}“ entfernen?', {'name': p.name})),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Entfernen'))),
        ])],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await AppScope.read(context).cloud.deletePasskey(p.id);
      _load();
    } catch (e) {
      if (mounted) setState(() => _err = passkeyErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final list = _list;
    final supported = AppPasskeyClient.platformSupported;
    if (list == null || (!supported && list.isEmpty)) return const SizedBox.shrink();
    return AngaroCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardTitle(tr('Passkeys')),
        const SizedBox(height: 8),
        Text(tr('Melde dich ohne Passwort an – mit Face ID, Touch ID, der Displaysperre oder deinem Passwortmanager. Deine Daten bleiben Ende-zu-Ende-verschlüsselt: Der Passkey entsperrt deinen Schlüssel auf deinem Gerät.'),
            style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.5)),
        const SizedBox(height: 10),
        if (_err != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_err!, style: const TextStyle(color: Color(0xFFB3261E)))),
        if (list.isEmpty) Text(tr('Noch kein Passkey.'), style: TextStyle(color: a.sub, fontSize: 13.5)),
        for (final p in list)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Icon(Icons.key_rounded, size: 18, color: a.sub),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name, style: TextStyle(color: a.text, fontWeight: FontWeight.w700)),
                  Text(
                      p.lastUsedAt == null
                          ? tr('noch nicht benutzt')
                          : tr('Zuletzt benutzt: {date}', {'date': numericDate(p.lastUsedAt!)}),
                      style: TextStyle(color: a.sub, fontSize: 13)),
                ]),
              ),
              PillButton(label: tr('Entfernen'), small: true, onPressed: _busy ? null : () => _remove(p)),
            ]),
          ),
        const SizedBox(height: 10),
        if (supported)
          PillButton(label: tr('Passkey hinzufügen'), icon: Icons.add_rounded, busy: _busy, onPressed: _busy ? null : _add)
        else
          Text(tr('Passkeys gehen auf diesem Gerät nicht. Nötig ist iOS 18, macOS 15 oder Android.'), style: TextStyle(color: a.sub, fontSize: 13)),
      ]),
    );
  }
}

class _FamilyCard extends StatefulWidget {
  const _FamilyCard();

  @override
  State<_FamilyCard> createState() => _FamilyCardState();
}

class _FamilyCardState extends State<_FamilyCard> {
  Map<String, Object?>? _f;
  final _email = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _load() => AppScope.read(context).cloud.family().then((f) {
        if (mounted) setState(() => _f = f);
      }).catchError((Object _) {});

  Future<void> _run(Future<void> Function() fn, {String? done}) async {
    setState(() { _busy = true; _err = null; });
    try {
      await fn();
      _load();
      if (done != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } on CloudException catch (e) {
      if (mounted) setState(() => _err = switch (e.code) {
            'family_full' => tr('Alle Plätze sind vergeben.'),
            'family_already' => tr('Du bist schon in einem anderen Business-Abo – verlasse es zuerst.'),
            'family_owner' => tr('Du hast selbst ein Business-Abo.'),
            _ => e.message,
          });
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String text, String ok) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
          content: Text(text),
          actions: [DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
          ])],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final f = _f;
    if (f == null) return const SizedBox.shrink();
    final cloud = AppScope.read(context).cloud;
    final owner = f['owner'] == true;
    final memberOf = (f['memberOf'] as Map?)?.cast<String, Object?>();
    final invites = ((f['invites'] as List?) ?? const []).cast<Map>().map((m) => m.cast<String, Object?>()).toList();
    final members = ((f['members'] as List?) ?? const []).cast<Map>().map((m) => m.cast<String, Object?>()).toList();
    final seats = (f['seats'] as num?)?.toInt() ?? 5;
    if (!owner && memberOf == null && invites.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: AngaroCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: CardTitle(tr('Business'))),
            if (owner) TagChip(tr('{n} von {m} Plätzen frei', {'n': seats - members.length, 'm': seats}), tone: TagTone.ok),
          ]),
          const SizedBox(height: 10),
          if (_err != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_err!, style: const TextStyle(color: Color(0xFFB3261E)))),
          for (final i in invites) ...[
            Text(tr('{owner} lädt dich zu Angaro Pro ein – kostenlos für dich, solange das Abo läuft.', {'owner': i['ownerEmail'] ?? ''}),
                style: TextStyle(color: a.text, fontSize: 15, height: 1.45)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              PillButton(label: tr('Annehmen'), kind: PillKind.gold, small: true,
                  onPressed: _busy ? null : () => _run(() => cloud.familyAccept(i['ownerId']! as String))),
              PillButton(label: tr('Ablehnen'), small: true, onPressed: _busy ? null : () => _run(() => cloud.familyDecline(i['ownerId']! as String))),
            ]),
            const SizedBox(height: 12),
          ],
          if (memberOf != null) ...[
            Text(
                tr(memberOf['active'] == true ? 'Du nutzt Angaro Pro über {owner}.' : 'Das Business-Abo von {owner} ist beendet.',
                    {'owner': memberOf['ownerEmail'] ?? ''}),
                style: TextStyle(color: a.text, fontSize: 15, height: 1.45)),
            const SizedBox(height: 10),
            PillButton(
              label: tr('Verlassen'),
              small: true,
              onPressed: _busy
                  ? null
                  : () async {
                      if (await _confirm(tr('Business-Abo verlassen? Angaro Pro endet dann für dich.'), tr('Verlassen'))) {
                        await _run(cloud.familyLeave);
                      }
                    },
            ),
          ],
          if (owner) ...[
            Text(tr('Ein Abo, Angaro Pro für bis zu {n} Personen. Jede Person nutzt ihr eigenes Angaro-Konto – Mails und Daten bleiben privat.', {'n': seats + 1}),
                style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.45)),
            const SizedBox(height: 10),
            for (final m in members)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(m['email'] as String? ?? '', style: TextStyle(color: a.text, fontWeight: FontWeight.w700)),
                      Text(m['status'] == 'active' ? tr('dabei') : tr('eingeladen'), style: TextStyle(color: a.sub, fontSize: 13)),
                    ]),
                  ),
                  PillButton(
                    label: tr('Entfernen'),
                    small: true,
                    onPressed: _busy
                        ? null
                        : () async {
                            final email = m['email'] as String? ?? '';
                            if (await _confirm(tr('{email} aus dem Business-Abo entfernen?', {'email': email}), tr('Entfernen'))) {
                              await _run(() => cloud.familyRemove(email));
                            }
                          },
                  ),
                ]),
              ),
            if (members.length < seats) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: InputDecoration(hintText: tr('E-Mail-Adresse'), isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                PillButton(
                  label: tr('Einladen'),
                  kind: PillKind.gold,
                  small: true,
                  onPressed: _busy || !_email.text.contains('@')
                      ? null
                      : () {
                          final email = _email.text.trim();
                          _run(() async {
                            await cloud.familyInvite(email);
                            _email.clear();
                          }, done: tr('Einladung an {email} gesendet.', {'email': email}));
                        },
                ),
              ]),
            ],
          ],
        ]),
      ),
    );
  }
}

/// Zwei-Faktor-Anmeldung: Code aus der Authenticator-App (oder Wiederherstellungscode) abfragen.
/// Einschalten und Ausschalten geht im Konto auf angaro.io.
class TotpDialog {
  static Future<String?> ask(BuildContext context, {bool invalid = false}) {
    final ctl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Code aus der Authenticator-App')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (invalid)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(tr('Code falsch oder abgelaufen.'), style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ),
          TextField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            decoration: const InputDecoration(hintText: '123456'),
            onSubmitted: (v) => Navigator.of(ctx).pop(v.trim().isEmpty ? null : v.trim()),
          ),
          const SizedBox(height: 8),
          Text(tr('6 Ziffern – oder einer deiner Wiederherstellungscodes.'), style: Theme.of(ctx).textTheme.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctl.text.trim().isEmpty ? null : ctl.text.trim()), child: Text(tr('Anmelden'))),
        ],
      ),
    );
  }
}

/// Verlauf: Konto erstellt, Pro aktiviert/gekündigt/abgelaufen, Anmeldungen – mit Datum und Uhrzeit
class _HistoryCard extends StatefulWidget {
  const _HistoryCard();

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> {
  late final Future<List<Map<String, Object?>>> _events = AppScope.read(context).cloud.history();
  bool _all = false;

  static String _product(Map<String, Object?> e) => e['product'] == 'family' ? tr('Angaro Pro Business') : tr('Angaro Pro');

  static String _source(Map<String, Object?> e) => switch (e['source']) {
        'revenuecat' => tr('über den App Store / Google Play'),
        'stripe' => tr('über angaro.io'),
        'referral' => tr('als Dankeschön für eine Einladung'),
        'admin' => tr('vom Angaro-Team'),
        _ => '',
      };

  (IconData, String, String?) _row(Map<String, Object?> e) {
    final until = e['until'] is num ? DateTime.fromMillisecondsSinceEpoch((e['until'] as num).toInt()) : null;
    return switch (e['kind']) {
      'created' => (Icons.person_add_alt_1_rounded, tr('Angaro-Konto erstellt'), null),
      'pro_start' => (
          Icons.star_rounded,
          tr('{plan} aktiviert', {'plan': _product(e)}),
          [_source(e), if (until != null) tr('bis {date}', {'date': dateLong(until)}) else tr('unbegrenzt')].where((x) => x.isNotEmpty).join(' · ')
        ),
      'pro_canceled' => (Icons.event_busy_rounded, tr('{plan} gekündigt', {'plan': _product(e)}), until == null ? null : tr('läuft bis {date}', {'date': dateLong(until)})),
      'pro_ended' => (Icons.history_toggle_off_rounded, tr('{plan} abgelaufen', {'plan': _product(e)}), null),
      'pro_revoked' => (Icons.block_rounded, tr('{plan} beendet', {'plan': _product(e)}), null),
      'signin' => (Icons.login_rounded, tr('Angemeldet auf {device}', {'device': e['device'] as String? ?? tr('Gerät')}), null),
      _ => (Icons.circle_outlined, '${e['kind']}', null),
    };
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return AngaroCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CardTitle(tr('Verlauf')),
        const SizedBox(height: 8),
        FutureBuilder<List<Map<String, Object?>>>(
          future: _events,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
            }
            final list = snap.data ?? const [];
            if (list.isEmpty) return Text(tr('Noch keine Einträge.'), style: TextStyle(color: a.sub));
            final shown = _all ? list : list.take(6).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, e) in shown.indexed)
                Builder(builder: (context) {
                  final (icon, title, sub) = _row(e);
                  final at = DateTime.fromMillisecondsSinceEpoch((e['at'] as num).toInt());
                  return KitRow(
                    divider: i < shown.length - 1,
                    leading: Icon(icon, color: a.text, size: 20),
                    title: title,
                    subtitle: [dateTimeLong(at), if (sub != null && sub.isNotEmpty) sub].join(' · '),
                  );
                }),
              if (!_all && list.length > 6)
                TextButton(onPressed: () => setState(() => _all = true), child: Text(tr('Alle anzeigen'))),
            ]);
          },
        ),
      ]),
    );
  }
}
