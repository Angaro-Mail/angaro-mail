import 'dart:io';
import 'dart:math';

import '../services/errors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../services/oauth_signin.dart';
import 'account_screen.dart';
import 'kit.dart';
import 'style.dart';
import 'pro_screen.dart';
import '../l10n/tr.dart';
import 'device_switch.dart';

/// Konto einrichten: zuerst den Anbieter wählen (Gmail, Outlook, GMX …,
/// „Anderer Anbieter“ mit IMAP oder POP3), dann anmelden.
class AddAccountScreen extends StatefulWidget {
  const AddAccountScreen({super.key, this.isOnboarding = false});

  final bool isOnboarding;

  /// Öffnet die Einrichtung – mit Angaro Free höchstens zwei Konten.
  static Future<void> open(BuildContext context) async {
    final c = AppScope.read(context);
    if (!c.canAddAccount && !await requirePro(context, Extension.accountsPlus)) return;
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddAccountScreen()));
  }

  @override
  State<AddAccountScreen> createState() => _AddAccountScreenState();
}

/// Auswahl im ersten Schritt: ein bekannter Anbieter oder „Anderer“ (IMAP/POP3).
class _Choice {
  const _Choice.provider(MailProvider this.provider) : otherProtocol = null;
  const _Choice.other(IncomingProtocol this.otherProtocol) : provider = null;

  final MailProvider? provider;
  final IncomingProtocol? otherProtocol;

  String get title => provider?.name ??
      (otherProtocol == IncomingProtocol.pop3 ? tr('Anderer Anbieter (POP3)') : tr('Anderer Anbieter (IMAP)'));
}

class _AddAccountScreenState extends State<AddAccountScreen> {
  _Choice? _choice;

  @override
  Widget build(BuildContext context) {
    final choice = _choice;
    final body = choice == null
        ? _ProviderPicker(isOnboarding: widget.isOnboarding, onPick: (c) => setState(() => _choice = c))
        : _AccountForm(
            key: ValueKey(choice.title),
            choice: choice,
            isOnboarding: widget.isOnboarding,
            onBack: () => setState(() => _choice = null),
          );
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: widget.isOnboarding && choice == null
          ? null
          : AppBar(
              title: Text(choice?.title ?? tr('Konto hinzufügen')),
              leading: choice == null ? null : BackButton(onPressed: () => setState(() => _choice = null)),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: body),
        ),
      ),
    ));
  }
}

// ------------------------------------------------------------ Anbieter

class _ProviderPicker extends StatelessWidget {
  const _ProviderPicker({required this.isOnboarding, required this.onPick});

  final bool isOnboarding;
  final ValueChanged<_Choice> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(padding: const EdgeInsets.all(24), children: [
      if (isOnboarding) ...[
        // Logo: Reiter mit Brief
        Image.asset(
          theme.brightness == Brightness.dark ? 'assets/brand/mark-light.png' : 'assets/brand/mark.png',
          height: 110,
          semanticLabel: 'Angaro',
        ),
        const SizedBox(height: 16),
        Text(tr('Willkommen bei Angaro'), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text('Messages in Motion.',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary, fontStyle: FontStyle.italic)),
        const SizedBox(height: 24),
        // Schon ein Angaro-Konto (z. B. vom Webmailer)? Dann kommen die Mail-Konten von selbst.
          // Angemeldet, Konten werden gerade geholt
          if (AppScope.of(context).isCloudSyncing) ...[
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 10),
            Text(tr('Deine Mail-Konten werden geladen …'), textAlign: TextAlign.center),
            const SizedBox(height: 22),
          ] else ...[
            // Angemeldet, aber (noch) keine Mail-Konten in diesem Angaro-Konto: sagen, mit welchem Konto,
            // und ein anderes anbieten (sonst sieht man nur die Anbieterliste und weiß nicht, warum)
            Card(
              margin: EdgeInsets.zero,
              color: theme.colorScheme.primaryContainer.withValues(alpha: .45),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(tr('Angemeldet als {email}').replaceAll('{email}', AppScope.of(context).cloud.email ?? ''),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(tr('In diesem Angaro-Konto ist noch kein Mail-Konto gespeichert. Richte unten eines ein – oder verwende ein anderes Angaro-Konto.'),
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.swap_horiz_rounded),
                    label: Text(tr('Anderes Angaro-Konto verwenden')),
                    // auf dem Gerät liegt von diesem Konto noch nichts → ohne Rückfrage abmelden;
                    // danach stehen „Konto erstellen“ und „Einloggen“ zur Wahl
                    onPressed: () => signOutQuiet(context),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 22),
          ],
      ],
      Text(tr('Wo ist dein E-Mail-Konto?'), style: theme.textTheme.titleMedium),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth > 440 ? 3 : 2;
        final width = (box.maxWidth - (columns - 1) * 10) / columns;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final p in MailProvider.all)
            _ProviderTile(
              width: width,
              title: p.name,
              icon: _iconFor(p.id),
              badge: p.oauth != null && OAuthSignIn.isAvailable(p.oauth!)
                  ? (p.oauth == AuthMethod.google ? tr('Mit Google anmelden') : tr('Mit Microsoft anmelden'))
                  : null,
              onTap: () => onPick(_Choice.provider(p)),
            ),
        ]);
      }),
      const SizedBox(height: 18),
      Text(tr('Eigene Domain oder anderer Anbieter'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 8),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(tr('Anderer Anbieter (IMAP)')),
            subtitle: Text(tr('Empfohlen: Ordner und Gelesen-Status bleiben überall gleich')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onPick(const _Choice.other(IncomingProtocol.imap)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(tr('Anderer Anbieter (POP3)')),
            subtitle: Text(tr('Lädt Mails herunter – Ordner gibt es nur in Angaro')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onPick(const _Choice.other(IncomingProtocol.pop3)),
          ),
        ]),
      ),
    ]);
  }

  static IconData _iconFor(String id) => switch (id) {
        'gmail' => Icons.mark_email_unread_outlined,
        'outlook' || 'microsoft365' => Icons.window_outlined,
        'icloud' => Icons.cloud_outlined,
        'yahoo' => Icons.alternate_email,
        'world4you' || 'hostinger' || 'ionos' || 'strato' => Icons.language,
        _ => Icons.mail_outline,
      };
}

class _ProviderTile extends StatelessWidget {
  const _ProviderTile({required this.width, required this.title, required this.icon, required this.onTap, this.badge});

  final double width;
  final String title;
  final IconData icon;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            child: Row(children: [
              Icon(icon, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                  if (badge != null)
                    Text(badge!, style: TextStyle(fontSize: 11, color: scheme.tertiary), overflow: TextOverflow.ellipsis),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ Formular

class _AccountForm extends StatefulWidget {
  const _AccountForm({super.key, required this.choice, required this.isOnboarding, required this.onBack});

  final _Choice choice;
  final bool isOnboarding;
  final VoidCallback onBack;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _user = TextEditingController();
  final _inHost = TextEditingController();
  final _inPort = TextEditingController();
  final _smtpHost = TextEditingController();
  final _smtpPort = TextEditingController();
  SecurityMode _inSec = SecurityMode.ssl;
  SecurityMode _smtpSec = SecurityMode.starttls;
  late IncomingProtocol _protocol;
  bool _keepOnServer = true;

  bool _manual = false;
  bool _busy = false;
  bool _obscure = true;
  bool _usePassword = false; // bei Gmail: App-Passwort statt „Mit Google anmelden“
  String? _status;
  String? _error;

  static const _colors = [0xFF1B2F4B, 0xFFB98535, 0xFF26A69A, 0xFFEF6C00, 0xFF8E24AA, 0xFFD81B60, 0xFF43A047];

  MailProvider? get _provider => widget.choice.provider;
  AuthMethod? get _oauth {
    final m = _provider?.oauth;
    return m != null && OAuthSignIn.isAvailable(m) ? m : null;
  }

  bool get _oauthOnly => _provider?.login == ProviderLogin.oauthOnly;

  @override
  void initState() {
    super.initState();
    _protocol = widget.choice.otherProtocol ?? IncomingProtocol.imap;
    _applyPreset();
  }

  void _applyPreset() {
    final p = _provider;
    if (p != null) {
      final inc = _protocol == IncomingProtocol.pop3 ? p.pop! : p.imap;
      _setServer(inc, p.smtp);
    } else {
      _inPort.text = _protocol == IncomingProtocol.pop3 ? '995' : '993';
      _smtpPort.text = '587';
      _inSec = SecurityMode.ssl;
      _smtpSec = SecurityMode.starttls;
    }
  }

  void _setServer(ServerSettings inc, ServerSettings smtp) {
    _inHost.text = inc.host;
    _inPort.text = '${inc.port}';
    _inSec = inc.security;
    _smtpHost.text = smtp.host;
    _smtpPort.text = '${smtp.port}';
    _smtpSec = smtp.security;
  }

  @override
  void dispose() {
    for (final c in [_email, _password, _name, _user, _inHost, _inPort, _smtpHost, _smtpPort]) {
      c.dispose();
    }
    super.dispose();
  }

  String _newId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  int _color() {
    final c = AppScope.read(context);
    return _colors[c.accounts.length % _colors.length];
  }

  String _displayName(String email) => _name.text.trim().isEmpty ? email.split('@').first : _name.text.trim();

  Account _account(String email, {AuthMethod auth = AuthMethod.password}) => Account(
        id: _newId(),
        email: email,
        displayName: _displayName(email),
        userName: _user.text.trim().isEmpty ? (_provider?.userNameFor(email) ?? email) : _user.text.trim(),
        imap: ServerSettings(host: _inHost.text.trim(), port: int.parse(_inPort.text), security: _inSec),
        smtp: ServerSettings(host: _smtpHost.text.trim(), port: int.parse(_smtpPort.text), security: _smtpSec),
        colorValue: _color(),
        protocol: _protocol,
        auth: auth,
        popKeepOnServer: _keepOnServer,
        provider: _provider?.id,
      );

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!widget.isOnboarding && mounted) Navigator.of(context).pop();
    } on MailConnectionException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _manual = true; // Einstellungen zum Korrigieren einblenden
      });
    } on OAuthException catch (e) {
      if (!mounted) return;
      setState(() => _error = tr('Anmeldung abgebrochen oder fehlgeschlagen: {e}', {'e': e.message}));
    } catch (e) {
      if (!mounted) return;
      final text = '$e';
      setState(() => _error = text.contains('CANCELED') || text.contains('canceled')
          ? tr('Anmeldung abgebrochen')
          : friendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  /// „Mit Google/Microsoft anmelden“
  Future<void> _signInWithProvider(AuthMethod method) => _run(() async {
        setState(() => _status = tr('Anmeldung im Browser …'));
        final hint = _email.text.trim();
        final r = await OAuthSignIn.signIn(method, loginHint: hint.isEmpty ? null : hint);
        final email = (r.email ?? hint).trim();
        if (email.isEmpty) throw OAuthException(tr('Keine E-Mail-Adresse erhalten'));
        setState(() => _status = tr('Verbindung wird geprüft …'));
        final p = _provider!;
        final account = p.accountFor(
          id: _newId(),
          email: email,
          displayName: _displayName(email),
          auth: method,
          colorValue: _color(),
        );
        if (!mounted) return; // Fenster während der Anmeldung geschlossen
        await AppScope.read(context).addAccount(account, r.token.encode());
      });

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final email = _email.text.trim();
    await _run(() async {
      final known = MailProvider.forEmail(email);
      if (_provider == null && !_manual && known != null && (_protocol == IncomingProtocol.imap || known.supportsPop)) {
        // Bekannte Adresse (z. B. @gmx.at) → Vorlage statt Suche
        _setServer(_protocol == IncomingProtocol.pop3 ? known.pop! : known.imap, known.smtp);
        if (_user.text.isEmpty) _user.text = known.userNameFor(email);
      } else if (_provider == null && !_manual) {
        setState(() => _status = tr('Servereinstellungen werden gesucht …'));
        if (_protocol == IncomingProtocol.imap) {
          final found = await AccountDiscovery.discover(email);
          final guess = AccountDiscovery.guess(email);
          _setServer(found?.imap ?? guess.imap, found?.smtp ?? guess.smtp);
          if (_user.text.isEmpty) _user.text = found?.userName ?? email;
        } else {
          final domain = email.split('@').last;
          _setServer(ServerSettings(host: 'pop.$domain', port: 995),
              ServerSettings(host: 'smtp.$domain', port: 587, security: SecurityMode.starttls));
        }
      }
      if (!mounted) return;
      setState(() => _status = tr('Verbindung wird geprüft …'));
      final c = AppScope.read(context);
      await c.addAccount(_account(email), _password.text);
    });
  }

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? tr('Pflichtfeld') : null;

  String? _port(String? v) {
    final p = int.tryParse(v ?? '');
    return (p == null || p <= 0 || p > 65535) ? tr('Ungültiger Port') : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _provider;
    final oauth = _oauth;
    final showPassword = oauth == null || _usePassword;
    final hint = p == null ? null : (Tr.isGerman ? p.enableImapHintDe : p.enableImapHintEn);
    return Form(
      key: _form,
      child: ListView(padding: const EdgeInsets.all(24), children: [
        if (oauth != null) ...[
          FilledButton.icon(
            onPressed: _busy ? null : () => _signInWithProvider(oauth),
            icon: Icon(oauth == AuthMethod.google ? Icons.g_mobiledata_rounded : Icons.window_rounded, size: 28),
            label: Text(oauth == AuthMethod.google ? tr('Mit Google anmelden') : tr('Mit Microsoft anmelden')),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          ),
          const SizedBox(height: 8),
          Text(
            tr('Du meldest dich im Browser direkt beim Anbieter an. Angaro bekommt dein Passwort nie zu sehen.'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (!_oauthOnly) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: () => setState(() => _usePassword = !_usePassword),
                child: Text(_usePassword ? tr('Doch mit Google anmelden') : tr('Stattdessen mit App-Passwort')),
              ),
            ),
          ],
          const SizedBox(height: 8),
        ],
        if (_oauthOnly && oauth == null)
          _Note(
            icon: Icons.info_outline,
            text: tr('{provider} erlaubt nur noch die Anmeldung über Microsoft. Diese Version von Angaro ist dafür noch nicht freigeschaltet.',
                {'provider': p!.name}),
          ),
        if (showPassword && !(_oauthOnly && oauth == null)) ...[
          if (hint != null) _Note(icon: Icons.tips_and_updates_outlined, text: hint),
          if (p?.login == ProviderLogin.appPassword)
            _Note(
              icon: Icons.key_outlined,
              text: tr('{provider} braucht ein App-Passwort (nicht dein normales Passwort). Erstelle es in den Sicherheits-Einstellungen deines Kontos.',
                  {'provider': p!.name}),
              action: p.appPasswordUrl == null
                  ? null
                  : TextButton(
                      onPressed: () => launchUrl(Uri.parse(p.appPasswordUrl!), mode: LaunchMode.externalApplication),
                      child: Text(tr('App-Passwort erstellen')),
                    ),
            ),
          TextFormField(
            controller: _name,
            decoration: InputDecoration(labelText: tr('Dein Name (Absender)'), prefixIcon: const Icon(Icons.person_outline)),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(labelText: tr('E-Mail-Adresse'), prefixIcon: const Icon(Icons.alternate_email)),
            validator: (v) => (v != null && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim()))
                ? null
                : tr('Bitte gültige E-Mail-Adresse eingeben'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _password,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: p?.login == ProviderLogin.appPassword ? tr('App-Passwort') : tr('Passwort'),
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            validator: _required,
            onFieldSubmitted: (_) => _submit(),
          ),
          if (p?.supportsPop ?? false) ...[
            const SizedBox(height: 16),
            SegmentedButton<IncomingProtocol>(
              segments: [
                ButtonSegment(value: IncomingProtocol.imap, label: Text(tr('IMAP (empfohlen)'))),
                ButtonSegment(value: IncomingProtocol.pop3, label: Text(tr('POP3'))),
              ],
              selected: {_protocol},
              onSelectionChanged: (s) => setState(() {
                _protocol = s.first;
                _applyPreset();
              }),
            ),
          ],
          if (_protocol == IncomingProtocol.pop3) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Nachrichten am Server lassen')),
              subtitle: Text(_keepOnServer
                  ? tr('Andere Geräte können sie weiter abrufen. In Angaro endgültig gelöschte Mails werden auch am Server gelöscht.')
                  : tr('Nach dem Abholen vom Server löschen – die Mails liegen dann nur noch in Angaro.')),
              value: _keepOnServer,
              onChanged: (v) => setState(() => _keepOnServer = v),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _manual = !_manual),
              icon: Icon(_manual ? Icons.expand_less : Icons.tune),
              label: Text(_manual ? tr('Weniger anzeigen') : tr('Manuelle Einstellungen')),
            ),
          ),
          if (_manual) ..._manualFields(theme),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
            ),
          ),
        ],
        if (showPassword && !(_oauthOnly && oauth == null)) ...[
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _busy ? _Busy(_status) : Text(tr('Konto hinzufügen')),
          ),
        ] else if (_busy) ...[
          const SizedBox(height: 16),
          Center(child: _Busy(_status)),
        ],
        const SizedBox(height: 8),
        Center(child: TextButton(onPressed: widget.onBack, child: Text(tr('Anderen Anbieter wählen')))),
      ]),
    );
  }

  List<Widget> _manualFields(ThemeData theme) => [
        const SizedBox(height: 8),
        TextFormField(
          controller: _user,
          autocorrect: false,
          decoration: InputDecoration(labelText: tr('Benutzername (meist die E-Mail-Adresse)')),
        ),
        const SizedBox(height: 16),
        Text(_protocol == IncomingProtocol.pop3 ? tr('Eingehend (POP3)') : tr('Eingehend (IMAP)'),
            style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        _serverRow(_inHost, _inPort, _inSec, (v) => setState(() => _inSec = v)),
        const SizedBox(height: 16),
        Text(tr('Ausgehend (SMTP)'), style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        _serverRow(_smtpHost, _smtpPort, _smtpSec, (v) => setState(() => _smtpSec = v)),
      ];

  Widget _serverRow(TextEditingController host, TextEditingController port, SecurityMode sec,
          ValueChanged<SecurityMode> onSec) =>
      Column(children: [
        Row(children: [
          Expanded(
            flex: 3,
            child: TextFormField(
              controller: host,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: tr('Server')),
              validator: _manual ? _required : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              controller: port,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('Port')),
              validator: _port,
            ),
          ),
        ]),
        const SizedBox(height: 8),
        SegmentedButton<SecurityMode>(
          segments: [
            ButtonSegment(value: SecurityMode.ssl, label: Text(tr('SSL/TLS'))),
            ButtonSegment(value: SecurityMode.starttls, label: Text(tr('STARTTLS'))),
            ButtonSegment(value: SecurityMode.none, label: Text(tr('Keine'))),
          ],
          selected: {sec},
          onSelectionChanged: (s) => onSec(s.first),
        ),
      ]);
}

class _Busy extends StatelessWidget {
  const _Busy(this.status);

  final String? status;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 12),
        Flexible(child: Text(status ?? tr('Bitte warten …'))),
      ]);
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer.withValues(alpha: 0.55),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: scheme.onTertiaryContainer),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: TextStyle(color: scheme.onTertiaryContainer))),
          ]),
          if (action != null) Align(alignment: Alignment.centerRight, child: action),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------ Willkommen (ohne Angaro-Konto)

/// Erster Bildschirm: Angaro braucht ein Angaro-Konto – neu erstellen oder einloggen.
/// Mail-Konten, die schon auf dem Gerät eingerichtet sind (ältere Versionen), werden danach übernommen.
class AngaroWelcome extends StatelessWidget {
  const AngaroWelcome({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final k = AngaroColors.of(context);
    return AngaroBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(28), children: [
                Image.asset(
                  theme.brightness == Brightness.dark ? 'assets/brand/mark-light.png' : 'assets/brand/mark.png',
                  height: 110,
                  semanticLabel: 'Angaro',
                ),
                const SizedBox(height: 18),
                Text(tr('Willkommen bei Angaro'), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Text(
                  tr('Mit deinem Angaro-Konto sind deine Mail-Konten, Kontakte und Einstellungen auf all deinen Geräten gleich – sicher verschlüsselt.'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: k.sub, height: 1.4),
                ),
                const SizedBox(height: 20),
                // Warum ein Konto nötig ist – offen gesagt, bevor man eines anlegt
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  decoration: BoxDecoration(
                    color: k.pane.withValues(alpha: .7),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: k.border),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Warum ein Angaro-Konto?'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    for (final (icon, text) in [
                      (Icons.sync_lock_rounded, tr('Ende-zu-Ende verschlüsselter Abgleich deiner Mail-Konten, Kontakte und Einstellungen')),
                      // Linux: kein Push (Firebase gibt es dort nicht)
                      if (!Platform.isLinux)
                        (Icons.notifications_active_outlined, tr('Push-Benachrichtigungen für neue Mails, auch wenn die App geschlossen ist')),
                      (Icons.verified_user_outlined, tr('Safety Check: Schutz vor Betrugs- und Phishing-Mails')),
                      (Icons.language_rounded, tr('Webmailer auf angaro.io und alle deine Geräte mit einem Login')),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Icon(icon, size: 19, color: k.accent),
                          const SizedBox(width: 10),
                          Expanded(child: Text(text, style: TextStyle(color: k.text, fontSize: 14, height: 1.35))),
                        ]),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                Text(tr('Dein Konto kannst du jederzeit in der App löschen.'), textAlign: TextAlign.center, style: TextStyle(color: k.sub, fontSize: 12.5)),
                const SizedBox(height: 22),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: Text(tr('Konto erstellen')),
                  onPressed: () => AccountScreen.open(context, register: true),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(tr('Einloggen')),
                  onPressed: () => AccountScreen.open(context),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
