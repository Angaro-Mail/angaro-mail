import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'connection.dart';
import 'credential_store.dart';
import 'mail_service.dart';
import 'mail_store.dart';
import 'models.dart';
import 'oauth.dart';

/// Abgleich mit dem Mailserver in einem eigenen Isolate (eigener Thread).
///
/// Warum: IMAP-Antworten zerlegen, Flags abgleichen, Mails vorab laden und speichern kostet
/// Rechenzeit. Im Oberflächen-Thread fielen dadurch beim Scrollen Bilder aus (40–900 ms Lücken).
/// Hier läuft das daneben – die Oberfläche bekommt nur Bescheid, was sich geändert hat.
///
/// Der Worker öffnet dieselbe Datenbank mit einer eigenen Verbindung (SQLite im WAL-Modus erlaubt
/// gleichzeitiges Lesen). Zugangsdaten bleiben im Haupt-Isolate: der Worker fragt sie dort an
/// (so erneuert nur eine Stelle OAuth-Token und der Schlüsselbund bleibt, wo er ist).
class SyncWorker {
  SyncWorker._(this._isolate, this._toWorker, this._fromWorker, this._main);

  final Isolate _isolate;
  final SendPort _toWorker;
  final ReceivePort _fromWorker;
  final MailService _main;
  final _pending = <int, Completer<Object?>>{};
  var _nextId = 0;
  var _closed = false;

  /// Startet den Worker für die Datenbank [dbPath]. [main] ist der Dienst im Haupt-Isolate:
  /// er liefert Zugangsdaten und gibt Änderungen, neue Mails usw. an die App weiter.
  static Future<SyncWorker> spawn({required String dbPath, required MailService main}) async {
    final port = ReceivePort();
    final ready = Completer<SendPort>();
    final isolate = await Isolate.spawn(_entry, (port.sendPort, dbPath), debugName: 'angaro-sync');
    late SyncWorker worker;
    port.listen((msg) {
      if (!ready.isCompleted) {
        ready.complete(msg as SendPort);
        return;
      }
      worker._onMessage(msg);
    });
    final to = await ready.future;
    worker = SyncWorker._(isolate, to, port, main);
    return worker;
  }

  // ---------------------------------------------------------------- Aufrufe

  Future<SyncReport> sync(String accountId) async => (await _call('sync', [accountId]))! as SyncReport;

  Future<void> syncFolder(String accountId, String path) => _call('syncFolder', [accountId, path]);

  Future<bool> fetchOne(MessageRef ref) async => (await _call('fetchOne', [ref.accountId, ref.folderPath, ref.uid]))! as bool;

  Future<int> loadOlder(String accountId, String path) async => (await _call('loadOlder', [accountId, path]))! as int;

  Future<void> startWatcher(String accountId) => _call('watchStart', [accountId]);
  Future<void> stopWatcher(String accountId) => _call('watchStop', [accountId]);

  /// Verbindung eines Kontos schließen (geänderte Zugangsdaten, Konto entfernt)
  Future<void> resetSession(String accountId) => _call('reset', [accountId]);

  Future<void> dispose() async {
    if (_closed) return;
    try {
      await _call('dispose', const []).timeout(const Duration(seconds: 5));
    } catch (_) {}
    _closed = true;
    _fromWorker.close();
    _isolate.kill(priority: Isolate.immediate);
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('Abgleich beendet'));
    }
    _pending.clear();
  }

  Future<Object?> _call(String op, List<Object?> args) {
    if (_closed) return Future.error(StateError('Abgleich beendet'));
    final id = _nextId++;
    final c = Completer<Object?>();
    _pending[id] = c;
    _toWorker.send(('call', id, op, args));
    return c.future;
  }

  // ------------------------------------------------- Nachrichten vom Worker

  void _onMessage(Object? msg) {
    if (msg is! (String, Object?, Object?)) return;
    final (kind, a, b) = msg;
    switch (kind) {
      case 'ok':
        _pending.remove(a)?.complete(b);
      case 'err':
        _pending.remove(a)?.completeError(b is Object ? b : StateError('Fehler beim Abgleich'));
      case 'change':
        _main.store.applyExternalChange(a! as StoreChange);
      case 'retract':
        _main.store.applyExternalRetract((a! as List).cast<MessageRef>());
      case 'local':
        final (collection, key) = a! as (String, String);
        _main.store.applyExternalLocalChange(collection, key);
      case 'newMail':
        _main.emitNewMail(a! as SyncReport);
      case 'watchError':
        _main.onWatchError?.call(StateError(a! as String), StackTrace.fromString(b as String? ?? ''));
      case 'secret':
        // Worker braucht Passwort bzw. Token eines Kontos
        final (reqId, account) = (a! as int, b! as Account);
        _main.secrets.secretFor(account).then(
              (v) => _toWorker.send(('secret', reqId, v)),
              onError: (Object e) => _toWorker.send(('secretErr', reqId, e.toString())),
            );
      case 'cred':
        final (reqId, req) = (a! as int, b! as (String, String, String?));
        final (op, key, value) = req;
        final Future<Object?> f = switch (op) {
          'read' => _main.credentials.readPassword(key),
          'write' => _main.credentials.writePassword(key, value ?? '').then((_) => null),
          _ => _main.credentials.deletePassword(key).then((_) => null),
        };
        f.then((v) => _toWorker.send(('cred', reqId, v)), onError: (Object e) => _toWorker.send(('credErr', reqId, e.toString())));
    }
  }

  // ------------------------------------------------------------ Im Worker

  static Future<void> _entry((SendPort, String) init) async {
    final (toMain, dbPath) = init;
    final inbox = ReceivePort();
    toMain.send(inbox.sendPort);

    final asks = <int, Completer<Object?>>{};
    var askId = 0;
    Future<Object?> ask(String kind, Object? payload) {
      final id = askId++;
      final c = Completer<Object?>();
      asks[id] = c;
      toMain.send((kind, id, payload));
      return c.future;
    }

    final store = MailStore.open(dbPath);
    final creds = _RemoteCredentials(ask);
    final service = MailService(store: store, credentials: creds, secrets: _RemoteSecrets(creds, ask));
    // Netzwerk-Aussetzer (Server kurz nicht erreichbar, Zeitüberschreitung) sind kein Fehler – nicht weiterreichen
    // (über die Isolat-Grenze ginge die Art des Fehlers verloren, die App könnte sie nicht mehr herausfiltern)
    service.onWatchError = (e, s) {
      final net = (e is MailConnectionException && e.kind == MailErrorKind.network) || e is SocketException || e is TimeoutException || e is HandshakeException;
      if (!net) toMain.send(('watchError', e.toString(), s.toString()));
    };

    // Änderungen an die App weitergeben
    store.changes.listen((c) => toMain.send(('change', c, null)));
    store.retracted.listen((r) => toMain.send(('retract', r, null)));
    store.localChanges.listen((l) => toMain.send(('local', l, null)));
    service.newMail.listen((r) => toMain.send(('newMail', r, null)));

    void reply(int id, Object? value) {
      try {
        toMain.send(('ok', id, value));
      } catch (_) {
        toMain.send(('ok', id, null));
      }
    }

    void fail(int id, Object e) {
      try {
        toMain.send(('err', id, e)); // möglichst den Fehler selbst (Typ bleibt erhalten)
      } catch (_) {
        toMain.send(('err', id, StateError(e.toString())));
      }
    }

    inbox.listen((msg) async {
      if (msg case ('secret' || 'cred', final int id, final Object? value)) {
        asks.remove(id)?.complete(value);
        return;
      }
      if (msg case ('secretErr' || 'credErr', final int id, final Object? error)) {
        asks.remove(id)?.completeError(StateError('$error'));
        return;
      }
      if (msg case ('call', final int id, final String op, final List<Object?> args)) {
        try {
          switch (op) {
            case 'sync':
              reply(id, await service.sync(args[0]! as String));
            case 'syncFolder':
              await service.syncFolder(args[0]! as String, args[1]! as String);
              reply(id, null);
            case 'fetchOne':
              reply(id, await service.fetchOne(MessageRef(args[0]! as String, args[1]! as String, args[2]! as int)));
            case 'loadOlder':
              reply(id, await service.loadOlder(args[0]! as String, args[1]! as String));
            case 'watchStart':
              service.startWatcherFor(args[0]! as String);
              reply(id, null);
            case 'watchStop':
              await service.stopWatcherFor(args[0]! as String);
              reply(id, null);
            case 'reset':
              await service.resetSession(args[0]! as String);
              reply(id, null);
            case 'dispose':
              await service.dispose();
              store.close();
              reply(id, null);
              inbox.close();
          }
        } catch (e) {
          fail(id, e);
        }
      }
    });
  }
}

/// Schlüsselbund im Worker: fragt beim Haupt-Isolate nach
class _RemoteCredentials implements CredentialStore {
  _RemoteCredentials(this._ask);
  final Future<Object?> Function(String kind, Object? payload) _ask;

  @override
  Future<String?> readPassword(String accountId) async => (await _ask('cred', ('read', accountId, null))) as String?;

  @override
  Future<void> writePassword(String accountId, String password) => _ask('cred', ('write', accountId, password));

  @override
  Future<void> deletePassword(String accountId) => _ask('cred', ('delete', accountId, null));
}

/// Passwort/Token im Worker: erneuert wird nur im Haupt-Isolate (eine Stelle, ein Schloss)
class _RemoteSecrets extends MailSecrets {
  _RemoteSecrets(super.store, this._ask);
  final Future<Object?> Function(String kind, Object? payload) _ask;

  @override
  Future<String?> secretFor(Account a) async => (await _ask('secret', a)) as String?;
}
