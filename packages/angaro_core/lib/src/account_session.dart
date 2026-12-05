import 'dart:async';

import 'package:enough_mail/enough_mail.dart';
import 'package:synchronized/synchronized.dart';

import 'connection.dart';
import 'credential_store.dart';
import 'models.dart';
import 'l10n.dart';

/// Hält genau eine IMAP-Verbindung pro Konto für Befehle (Sync, Aktionen).
/// Alle Zugriffe laufen seriell über einen Lock; bei Verbindungsabbruch wird
/// einmal automatisch neu verbunden.
class AccountSession {
  AccountSession(this.account, this._secret, this._connector);

  Account account;
  final SecretProvider _secret;
  final Connector _connector;
  final _lock = Lock();

  ImapClient? _client;
  String? _selectedPath;
  Mailbox? _selected;
  List<Mailbox>? _mailboxes;

  Future<String> _password() async {
    final pw = await _secret(account);
    if (pw == null) {
      throw MailConnectionException(MailErrorKind.authentication,
          CoreText.current.noPassword(account.email));
    }
    return pw;
  }

  Future<ImapClient> _ensureClient() async {
    final c = _client;
    if (c != null && c.isConnected && c.isLoggedIn) return c;
    _selectedPath = null;
    _selected = null;
    _client = await _connector.imap(account, await _password());
    return _client!;
  }

  /// Führt [action] mit einer verbundenen Sitzung aus.
  Future<T> run<T>(Future<T> Function(ImapClient client) action) =>
      _lock.synchronized(() async {
        try {
          return await action(await _ensureClient());
        } on MailConnectionException {
          rethrow;
        } catch (e) {
          if (!_isConnectionProblem(e)) rethrow;
          // Einmal neu verbinden und wiederholen.
          await _drop();
          return action(await _ensureClient());
        }
      });

  bool _isConnectionProblem(Object e) {
    final s = e.toString().toLowerCase();
    return e is TimeoutException ||
        s.contains('socket') ||
        s.contains('connection') ||
        s.contains('not connected') ||
        s.contains('closed');
  }

  /// Wählt einen Ordner aus (nur wenn nicht schon ausgewählt).
  Future<Mailbox> select(ImapClient client, String path, {bool force = false}) async {
    if (!force && _selectedPath == path && _selected != null) {
      // NOOP aktualisiert EXISTS/UIDNEXT des ausgewählten Ordners.
      final updated = await client.noop();
      return updated ?? _selected!;
    }
    final box = await client.selectMailboxByPath(path);
    _selectedPath = path;
    _selected = box;
    return box;
  }

  Future<List<Mailbox>> mailboxes(ImapClient client, {bool refresh = false}) async {
    if (!refresh && _mailboxes != null) return _mailboxes!;
    _mailboxes = await client.listMailboxes(recursive: true);
    return _mailboxes!;
  }

  /// Nach Änderungen an der Ordnerstruktur (Umbenennen): Listen neu laden.
  void forgetMailboxes() {
    _mailboxes = null;
    _selectedPath = null;
    _selected = null;
  }

  bool supportsMove() => _client?.serverInfo.supportsMove ?? false;

  Future<void> _drop() async {
    final c = _client;
    _client = null;
    _selectedPath = null;
    _selected = null;
    if (c != null) {
      try {
        await c.disconnect();
      } catch (_) {}
    }
  }

  Future<void> close() => _lock.synchronized(() async {
        final c = _client;
        _client = null;
        if (c != null && c.isConnected) {
          try {
            await c.logout().timeout(const Duration(seconds: 5));
          } catch (_) {
            await c.disconnect().catchError((_) {});
          }
        }
      });
}
