import 'dart:async';

import 'package:enough_mail/enough_mail.dart';

import 'models.dart';
import 'l10n.dart';

/// Verständliche Fehlermeldung für die UI.
class MailConnectionException implements Exception {
  MailConnectionException(this.kind, this.message, [this.cause]);

  final MailErrorKind kind;
  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

enum MailErrorKind { network, authentication, tls, server }

MailConnectionException describeError(Object error, String server) {
  final text = error.toString();
  final lower = text.toLowerCase();
  if (error is MailConnectionException) return error;
  if (lower.contains('authenticat') ||
      lower.contains('login') ||
      lower.contains('credentials') ||
      lower.contains('535') ||
      lower.contains('password')) {
    return MailConnectionException(MailErrorKind.authentication, CoreText.current.authFailed(server), error);
  }
  if (lower.contains('handshake') || lower.contains('certificate')) {
    return MailConnectionException(MailErrorKind.tls, CoreText.current.tlsFailed(server), error);
  }
  if (error is TimeoutException ||
      lower.contains('timeout') || // z. B. ImapException „timeout“ bei schwachem Netz
      lower.contains('timed out') ||
      lower.contains('socket') ||
      lower.contains('host lookup') ||
      lower.contains('connection')) {
    return MailConnectionException(MailErrorKind.network, CoreText.current.unreachable(server), error);
  }
  return MailConnectionException(
      MailErrorKind.server, CoreText.current.serverError(server, text), error);
}

/// Baut authentifizierte IMAP-/SMTP-Verbindungen auf.
class Connector {
  const Connector({this.isLogEnabled = false, this.timeout = const Duration(seconds: 25)});

  final bool isLogEnabled;
  final Duration timeout;

  Future<ImapClient> imap(Account account, String password) async {
    final s = account.imap;
    final client = ImapClient(
      isLogEnabled: isLogEnabled,
      logName: 'imap:${account.email}',
      defaultResponseTimeout: const Duration(seconds: 60),
    );
    try {
      await client.connectToServer(s.host, s.port,
          isSecure: s.security == SecurityMode.ssl, timeout: timeout);
      if (s.security == SecurityMode.starttls) {
        await client.startTls();
      }
      if (account.auth.isOAuth) {
        await client.authenticateWithOAuth2(account.userName, password);
      } else {
        await client.login(account.userName, password);
      }
      return client;
    } catch (e) {
      unawaited(client.disconnect().catchError((_) {}));
      throw describeError(e, s.host);
    }
  }

  static bool _outlookConsumer(String email) => const {'outlook.com', 'outlook.de', 'outlook.at', 'hotmail.com', 'hotmail.de', 'live.com', 'live.de', 'live.at', 'msn.com'}
      .contains(email.split('@').last.toLowerCase());

  /// [smtpPassword]: eigenes Passwort des Ausgangsservers (bei [ServerSettings.user]), sonst [password].
  Future<SmtpClient> smtp(Account account, String password, {String? smtpPassword}) async {
    var s = account.smtp;
    // Privates Outlook.com-Postfach, aber als „Microsoft 365“ angelegt: smtp.office365.com lehnt die
    // Microsoft-Anmeldung privater Konten ab – dafür gibt es smtp-mail.outlook.com
    if (account.auth.isOAuth && s.host.toLowerCase() == 'smtp.office365.com' && _outlookConsumer(account.email)) {
      s = ServerSettings(host: 'smtp-mail.outlook.com', port: 587, security: SecurityMode.starttls);
    }
    final domain = account.email.contains('@')
        ? account.email.split('@').last
        : 'localhost';
    final client = SmtpClient(domain,
        isLogEnabled: isLogEnabled, logName: 'smtp:${account.email}');
    try {
      await client.connectToServer(s.host, s.port,
          isSecure: s.security == SecurityMode.ssl, timeout: timeout);
      await client.ehlo();
      if (s.security == SecurityMode.starttls) {
        await client.startTls();
      }
      final info = client.serverInfo;
      final mechanism = account.auth.isOAuth
          ? AuthMechanism.xoauth2
          : info.supportsAuth(AuthMechanism.plain)
          ? AuthMechanism.plain
          : info.supportsAuth(AuthMechanism.login)
              ? AuthMechanism.login
              : AuthMechanism.plain;
      final ownLogin = !account.auth.isOAuth && account.smtp.user != null && smtpPassword != null;
      await client.authenticate(ownLogin ? account.smtp.user! : account.userName, ownLogin ? smtpPassword : password, mechanism);
      return client;
    } catch (e) {
      unawaited(client.disconnect().catchError((_) {}));
      throw describeError(e, s.host);
    }
  }

  /// POP3 (Eingangsserver in [Account.imap]).
  Future<PopClient> pop(Account account, String password) async {
    final s = account.incoming;
    final client = PopClient(isLogEnabled: isLogEnabled, logName: 'pop:${account.email}');
    try {
      await client.connectToServer(s.host, s.port, isSecure: s.security == SecurityMode.ssl, timeout: timeout);
      if (s.security == SecurityMode.starttls) await client.startTls();
      await client.login(account.userName, password);
      return client;
    } catch (e) {
      unawaited(client.disconnect().catchError((_) {}));
      throw describeError(e, s.host);
    }
  }

  /// Prüft beim Einrichten Eingangs- und Ausgangsserver.
  Future<void> verify(Account account, String password, {String? smtpPassword}) async {
    if (account.isPop) {
      final pop = await this.pop(account, password);
      await pop.quit().catchError((_) {});
    } else {
      final imap = await this.imap(account, password);
      await imap.logout().catchError((_) {});
    }
    final smtp = await this.smtp(account, password, smtpPassword: smtpPassword);
    await smtp.quit().catchError((_) => SmtpResponse(const []));
  }
}

/// Automatische Erkennung der Servereinstellungen (Autoconfig, MX, Muster).
class AccountDiscovery {
  static Future<({ServerSettings imap, ServerSettings smtp, String userName})?>
      discover(String email) async {
    ClientConfig? config;
    try {
      config = await Discover.discover(email)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      config = null;
    }
    final imap = config?.preferredIncomingImapServer;
    final smtp = config?.preferredOutgoingSmtpServer;
    if (imap == null || smtp == null) return null;
    final user = imap.usernameType == UsernameType.emailLocalPart
        ? email.split('@').first
        : email;
    return (
      imap: ServerSettings(
          host: imap.hostname,
          port: imap.port,
          security: _security(imap.socketType)),
      smtp: ServerSettings(
          host: smtp.hostname,
          port: smtp.port,
          security: _security(smtp.socketType)),
      userName: user,
    );
  }

  static SecurityMode _security(SocketType t) => switch (t) {
        SocketType.ssl => SecurityMode.ssl,
        SocketType.starttls => SecurityMode.starttls,
        SocketType.plain => SecurityMode.starttls,
        SocketType.plainNoStartTls => SecurityMode.none,
        SocketType.unknown => SecurityMode.ssl,
      };

  /// Fallback-Vorschlag, wenn nichts gefunden wurde.
  static ({ServerSettings imap, ServerSettings smtp}) guess(String email) {
    final domain = email.split('@').last;
    return (
      imap: ServerSettings(host: 'imap.$domain', port: 993),
      smtp: ServerSettings(
          host: 'smtp.$domain', port: 587, security: SecurityMode.starttls),
    );
  }
}
