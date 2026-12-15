import 'models.dart';

/// Wie man sich bei einem Anbieter anmeldet.
enum ProviderLogin {
  /// Normales Passwort (ggf. IMAP/POP vorher in den Einstellungen des Anbieters erlauben)
  password,

  /// Mit Zwei-Faktor-Anmeldung nur mit App-Passwort
  appPassword,

  /// Nur „Mit … anmelden“ (Passwörter lehnt der Anbieter ab)
  oauthOnly,
}

/// Vorlage für bekannte Mail-Anbieter: Server, Hilfe und Anmeldeart.
class MailProvider {
  const MailProvider({
    required this.id,
    required this.name,
    required this.imap,
    required this.smtp,
    this.pop,
    this.domains = const [],
    this.login = ProviderLogin.password,
    this.oauth,
    this.appPasswordUrl,
    this.enableImapHintDe,
    this.enableImapHintEn,
    this.userNameIsLocalPart = false,
  });

  final String id;
  final String name;
  final ServerSettings imap;
  final ServerSettings smtp;
  final ServerSettings? pop;
  final List<String> domains;
  final ProviderLogin login;

  /// „Mit Google/Microsoft anmelden“ möglich
  final AuthMethod? oauth;

  /// Wo man ein App-Passwort erstellt
  final String? appPasswordUrl;

  /// Hinweis, falls IMAP/POP3 beim Anbieter erst eingeschaltet werden muss
  final String? enableImapHintDe;
  final String? enableImapHintEn;
  final bool userNameIsLocalPart;

  bool get supportsPop => pop != null;

  /// Eigene Domains (z. B. bei World4You, IONOS): Anbieter nicht an der Adresse erkennbar.
  bool get forOwnDomain => domains.isEmpty;

  String userNameFor(String email) => userNameIsLocalPart ? email.split('@').first : email;

  Account accountFor({
    required String id,
    required String email,
    required String displayName,
    IncomingProtocol protocol = IncomingProtocol.imap,
    AuthMethod auth = AuthMethod.password,
    int colorValue = 0xFF1B2F4B,
  }) =>
      Account(
        id: id,
        email: email,
        displayName: displayName,
        userName: userNameFor(email),
        imap: protocol == IncomingProtocol.pop3 ? pop! : imap,
        smtp: smtp,
        protocol: protocol,
        auth: auth,
        provider: this.id,
        colorValue: colorValue,
      );

  static const _ssl = SecurityMode.ssl;
  static const _tls = SecurityMode.starttls;

  /// Reihenfolge = Anzeige in „Konto hinzufügen“.
  static const all = <MailProvider>[
    MailProvider(
      id: 'gmail',
      name: 'Gmail',
      imap: ServerSettings(host: 'imap.gmail.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.gmail.com', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop.gmail.com', port: 995, security: _ssl),
      domains: ['gmail.com', 'googlemail.com'],
      login: ProviderLogin.appPassword,
      oauth: AuthMethod.google,
      appPasswordUrl: 'https://myaccount.google.com/apppasswords',
    ),
    MailProvider(
      id: 'outlook',
      name: 'Outlook.com / Hotmail',
      imap: ServerSettings(host: 'outlook.office365.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp-mail.outlook.com', port: 587, security: _tls),
      pop: ServerSettings(host: 'outlook.office365.com', port: 995, security: _ssl),
      domains: ['outlook.com', 'outlook.de', 'outlook.at', 'hotmail.com', 'hotmail.de', 'live.com', 'live.de', 'live.at', 'msn.com'],
      login: ProviderLogin.oauthOnly,
      oauth: AuthMethod.microsoft,
    ),
    MailProvider(
      id: 'microsoft365',
      name: 'Microsoft 365 (Firma)',
      imap: ServerSettings(host: 'outlook.office365.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.office365.com', port: 587, security: _tls),
      pop: ServerSettings(host: 'outlook.office365.com', port: 995, security: _ssl),
      login: ProviderLogin.oauthOnly,
      oauth: AuthMethod.microsoft,
    ),
    MailProvider(
      id: 'icloud',
      name: 'iCloud',
      imap: ServerSettings(host: 'imap.mail.me.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.mail.me.com', port: 587, security: _tls),
      domains: ['icloud.com', 'me.com', 'mac.com'],
      login: ProviderLogin.appPassword,
      appPasswordUrl: 'https://account.apple.com',
    ),
    MailProvider(
      id: 'yahoo',
      name: 'Yahoo Mail',
      imap: ServerSettings(host: 'imap.mail.yahoo.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.mail.yahoo.com', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop.mail.yahoo.com', port: 995, security: _ssl),
      domains: ['yahoo.com', 'yahoo.de', 'yahoo.at', 'ymail.com', 'rocketmail.com'],
      login: ProviderLogin.appPassword,
      appPasswordUrl: 'https://login.yahoo.com/account/security',
    ),
    MailProvider(
      id: 'gmx',
      name: 'GMX',
      imap: ServerSettings(host: 'imap.gmx.net', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'mail.gmx.net', port: 587, security: _tls),
      pop: ServerSettings(host: 'pop.gmx.net', port: 995, security: _ssl),
      domains: ['gmx.at', 'gmx.de', 'gmx.net', 'gmx.ch'],
      enableImapHintDe: 'Bei GMX zuerst unter Einstellungen → POP3/IMAP-Abruf den Zugriff erlauben.',
      enableImapHintEn: 'In GMX, first allow access under Settings → POP3/IMAP.',
    ),
    MailProvider(
      id: 'webde',
      name: 'WEB.DE',
      imap: ServerSettings(host: 'imap.web.de', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.web.de', port: 587, security: _tls),
      pop: ServerSettings(host: 'pop3.web.de', port: 995, security: _ssl),
      domains: ['web.de'],
      enableImapHintDe: 'Bei WEB.DE zuerst unter Einstellungen → POP3/IMAP-Abruf den Zugriff erlauben.',
      enableImapHintEn: 'In WEB.DE, first allow access under Settings → POP3/IMAP.',
    ),
    MailProvider(
      id: 'a1',
      name: 'A1',
      imap: ServerSettings(host: 'securemail.a1.net', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'securemail.a1.net', port: 587, security: _tls),
      pop: ServerSettings(host: 'securemail.a1.net', port: 995, security: _ssl),
      domains: ['a1.net', 'aon.at'],
    ),
    MailProvider(
      id: 'tonline',
      name: 'T-Online',
      imap: ServerSettings(host: 'secureimap.t-online.de', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'securesmtp.t-online.de', port: 465, security: _ssl),
      pop: ServerSettings(host: 'securepop.t-online.de', port: 995, security: _ssl),
      domains: ['t-online.de', 'magenta.de'],
      enableImapHintDe: 'T-Online verlangt ein eigenes E-Mail-Passwort (im Kundencenter unter E-Mail-Einstellungen).',
      enableImapHintEn: 'T-Online needs a separate email password (customer centre → email settings).',
    ),
    MailProvider(
      id: 'world4you',
      name: 'World4You',
      imap: ServerSettings(host: 'imap.world4you.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.world4you.com', port: 587, security: _tls),
      pop: ServerSettings(host: 'pop.world4you.com', port: 995, security: _ssl),
    ),
    MailProvider(
      id: 'hostinger',
      name: 'Hostinger',
      imap: ServerSettings(host: 'imap.hostinger.com', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.hostinger.com', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop.hostinger.com', port: 995, security: _ssl),
    ),
    MailProvider(
      id: 'ionos',
      name: 'IONOS',
      imap: ServerSettings(host: 'imap.ionos.de', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.ionos.de', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop.ionos.de', port: 995, security: _ssl),
    ),
    // Eigene Angaro-Adressen (Postfächer bei mailbox.org) und mailbox.org selbst – wie web/lib/providers.ts
    MailProvider(
      id: 'angaro',
      name: 'Angaro-Adresse',
      imap: ServerSettings(host: 'imap.mailbox.org', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.mailbox.org', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop3.mailbox.org', port: 995, security: _ssl),
      domains: ['angaro.me'],
    ),
    MailProvider(
      id: 'mailboxorg',
      name: 'mailbox.org',
      imap: ServerSettings(host: 'imap.mailbox.org', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.mailbox.org', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop3.mailbox.org', port: 995, security: _ssl),
      domains: ['mailbox.org'],
    ),
    MailProvider(
      id: 'strato',
      name: 'STRATO',
      imap: ServerSettings(host: 'imap.strato.de', port: 993, security: _ssl),
      smtp: ServerSettings(host: 'smtp.strato.de', port: 465, security: _ssl),
      pop: ServerSettings(host: 'pop3.strato.de', port: 995, security: _ssl),
    ),
  ];

  static MailProvider? byId(String? id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Anbieter an der Adresse erkennen (z. B. @gmx.at → GMX).
  static MailProvider? forEmail(String email) {
    final domain = email.split('@').last.trim().toLowerCase();
    for (final p in all) {
      if (p.domains.contains(domain)) return p;
    }
    return null;
  }
}
