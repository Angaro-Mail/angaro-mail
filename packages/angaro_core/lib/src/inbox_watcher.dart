import 'dart:async';
import 'dart:math' as math;

import 'package:enough_mail/enough_mail.dart';

import 'connection.dart';
import 'credential_store.dart';
import 'models.dart';

/// Überwacht den Posteingang eines Kontos per IMAP IDLE (Push vom Server),
/// solange die App läuft. Fällt bei Servern ohne IDLE auf Polling zurück.
///
/// Nutzt eine eigene Verbindung, damit Sync/Aktionen nicht blockiert werden.
/// Hält ein Postfach aktuell, solange die App läuft (IMAP IDLE bzw. POP3-Abfrage).
abstract interface class MailWatcher {
  void start();
  Future<void> stop();
}

class InboxWatcher implements MailWatcher {
  InboxWatcher(this.account, this._secret, this._connector,
      {required this.onChange, this.onError, this.pollInterval = const Duration(minutes: 3)});

  /// Verbindungsfehler melden (Fehlerbericht), damit stille Ausfälle auffallen
  final void Function(Object error, StackTrace stack)? onError;

  final Account account;
  final SecretProvider _secret;
  final Connector _connector;

  /// Wird aufgerufen, wenn sich im Posteingang etwas getan hat.
  final Future<void> Function(String accountId) onChange;
  final Duration pollInterval;

  /// IDLE regelmäßig erneuern (RFC 2177: spätestens nach 29 Minuten). Kurz gehalten, damit eine still
  /// abgerissene Verbindung (Schlaf, WLAN-Wechsel) nach wenigen Minuten auffällt und neu aufgebaut wird.
  static const idleRefresh = Duration(minutes: 4);

  /// Antwortet der Server beim Beenden von IDLE nicht, gilt die Verbindung als tot.
  static const idleDoneTimeout = Duration(seconds: 15);

  ImapClient? _client;
  StreamSubscription<ImapEvent>? _events;
  Timer? _timer;
  bool _running = false;
  bool _idling = false;
  int _failures = 0;
  Completer<void>? _wake;
  bool _changed = false;

  bool get isRunning => _running;

  void _signal() {
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  @override
  void start() {
    if (_running) return;
    _running = true;
    unawaited(_loop());
  }

  @override
  Future<void> stop() async {
    _running = false;
    _timer?.cancel();
    _signal();
    await _disconnect();
  }

  Future<void> _loop() async {
    while (_running) {
      try {
        await _connect();
        _failures = 0;
        await _watch();
      } catch (e, st) {
        _failures++;
        // erst ab dem zweiten Fehlschlag in Folge – ein einzelner Abbruch (Schlaf, WLAN) ist normal
        if (_failures == 2) onError?.call(e, st);
      }
      await _disconnect();
      if (!_running) break;
      // Exponentielles Backoff: 5 s, 10 s, 20 s … max. 5 min
      final delay = Duration(seconds: math.min(300, 5 * math.pow(2, _failures - 1).toInt()));
      await Future<void>.delayed(_failures == 0 ? const Duration(seconds: 2) : delay);
    }
  }

  Future<void> _connect() async {
    final pw = await _secret(account);
    if (pw == null) throw StateError('no password');
    final client = await _connector.imap(account, pw);
    await client.selectInbox();
    _client = client;
  }

  /// Läuft, bis die Verbindung abbricht oder [stop] aufgerufen wird.
  Future<void> _watch() async {
    final client = _client!;
    final lost = Completer<void>();
    _events = client.eventStream.listen((event) {
      if (event is ImapMessagesExistEvent &&
          event.newMessagesExists != event.oldMessagesExists) {
        _changed = true;
        _signal();
      } else if (event is ImapExpungeEvent || event is ImapVanishedEvent ||
          event is ImapFetchEvent) {
        // gelöscht/verschoben oder Markierungen geändert (z. B. im Webmailer gelesen)
        _changed = true;
        _signal();
      } else if (event is ImapConnectionLostEvent) {
        if (!lost.isCompleted) lost.complete();
        _signal();
      }
    });

    final useIdle = client.serverInfo.supportsIdle;
    while (_running && !lost.isCompleted) {
      _wake = Completer<void>();
      if (useIdle) {
        await client.idleStart();
        _idling = true;
        _timer = Timer(idleRefresh, () => _signal());
      } else {
        _timer = Timer(pollInterval, () => _signal());
      }
      await _wake!.future;
      _timer?.cancel();
      _wake = null;
      if (lost.isCompleted || !_running) break;
      if (useIdle) {
        await client.idleDone().timeout(idleDoneTimeout);
        _idling = false;
      } else {
        await client.noop().timeout(idleDoneTimeout);
        _changed = true; // ohne IDLE: bei jedem Takt abgleichen
      }
      // Nur abgleichen, wenn sich etwas getan hat – das regelmäßige Erneuern prüft bloß die Verbindung
      if (_changed) {
        _changed = false;
        await onChange(account.id);
      }
    }
    if (lost.isCompleted) throw StateError('connection lost');
  }

  Future<void> _disconnect() async {
    await _events?.cancel();
    _events = null;
    final c = _client;
    _client = null;
    if (c == null) return;
    try {
      if (_idling) await c.idleDone().timeout(const Duration(seconds: 3));
    } catch (_) {}
    _idling = false;
    try {
      await c.disconnect();
    } catch (_) {}
  }
}
