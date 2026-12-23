import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import 'account_session.dart';
import 'connection.dart';
import 'credential_store.dart';
import 'inbox_watcher.dart';
import 'mail_store.dart';
import 'message_composer.dart';
import 'mime_utils.dart';
import 'oauth.dart';
import 'pop_engine.dart';
import 'models.dart';
import 'sender_guard.dart';
import 'smart.dart';
import 'sync_engine.dart';
import 'sync_worker.dart';
import 'trust.dart';
import 'l10n.dart';

/// Zentrale Schnittstelle für die App. Alles, was die UI braucht, läuft hier
/// durch: Konten verwalten, synchronisieren, lesen, Aktionen, senden.
///
/// Lesen erfolgt immer aus dem lokalen Cache ([store]); Aktionen werden
/// sofort lokal angewendet (optimistisch) und dann zum Server geschickt.
class MailService {
  /// Angaro Free: wird unter jede gesendete Mail gesetzt (null = Pro, kein Hinweis).
  String? sendFooter;


  MailService({
    required this.store,
    required this.credentials,
    this.connector = const Connector(),
    SyncEngine? engine,
    MailSecrets? secrets,
  })  : engine = engine ?? SyncEngine(store),
        secrets = secrets ?? MailSecrets(credentials);

  final MailStore store;
  final CredentialStore credentials;
  final Connector connector;
  final SyncEngine engine;

  /// Passwort bzw. (erneuerter) OAuth-Zugriffs-Token je Konto.
  final MailSecrets secrets;

  final _sessions = <String, AccountSession>{};

  /// Abgleich im eigenen Isolate (App): sync, syncFolder, loadOlder und die Postfach-Überwachung
  /// laufen dann dort. Ohne Worker (Tests, Hintergrund-Abruf) wie bisher hier.
  SyncWorker? worker;

  /// Vom Worker gemeldete neue Mails an die App weitergeben
  void emitNewMail(SyncReport report) {
    if (!_newMail.isClosed) _newMail.add(report);
  }

  /// Im Worker: Überwachung eines Kontos starten/stoppen, Verbindung schließen
  void startWatcherFor(String accountId) {
    final a = store.account(accountId);
    if (a != null) _startWatcher(a);
  }

  Future<void> stopWatcherFor(String accountId) async => _watchers.remove(accountId)?.stop();

  Future<void> resetSession(String accountId) async => _sessions.remove(accountId)?.close();

  Future<void> _closeSession(String accountId) async {
    await _sessions.remove(accountId)?.close();
    await worker?.resetSession(accountId).catchError((_) {});
  }
  final _watchers = <String, MailWatcher>{};

  /// Abruf für POP3-Konten.
  late final PopEngine pop = PopEngine(store, engine, connector, secrets.secretFor);

  bool _isPop(String accountId) => store.account(accountId)?.isPop ?? false;
  bool _watching = false;
  final _syncing = <String, Future<SyncReport>>{};
  final _newMail = StreamController<SyncReport>.broadcast();
  final _syncState = StreamController<Map<String, bool>>.broadcast();

  /// Neue Nachrichten im Posteingang (für Benachrichtigungen).
  Stream<SyncReport> get newMail => _newMail.stream;

  /// Welche Konten gerade synchronisieren (für Lade-Indikatoren).
  Stream<Map<String, bool>> get syncState => _syncState.stream;
  Map<String, bool> get currentSyncState => {for (final id in _syncing.keys) id: true};

  AccountSession _session(String accountId) {
    final account = store.account(accountId);
    if (account == null) throw StateError('Unbekanntes Konto $accountId');
    return _sessions.putIfAbsent(
        accountId, () => AccountSession(account, secrets.secretFor, connector))
      ..account = account;
  }

  // ------------------------------------------------------------- Konten

  /// Schlüsselbund-Eintrag für das eigene Passwort des Ausgangsservers
  static String smtpSecretKey(String accountId) => '$accountId#smtp';

  /// Schlüsselbund-Eintrag für die Google-Freigabe nur für Kalender und Kontakte („Kalender verbinden“)
  static String calSecretKey(String accountId) => '$accountId#cal';

  /// Freigabe für Kalender/Kontakte (Google) – getrennt vom Mail-Zugang, auch bei App-Passwort
  Future<OAuthToken?> calTokenFor(Account a) async => OAuthToken.tryParse(await credentials.readPassword(calSecretKey(a.id)));

  /// Freigabe speichern und mit den anderen Geräten (Webmailer) abgleichen
  Future<void> setCalToken(Account a, OAuthToken token) async {
    await credentials.writePassword(calSecretKey(a.id), token.encode());
    store.markAccountForSync(a.email);
  }

  /// Eigenes Passwort des Ausgangsservers (nur mit [ServerSettings.user])
  Future<String?> smtpSecretFor(Account a) async =>
      a.smtp.user == null || a.auth.isOAuth ? null : credentials.readPassword(smtpSecretKey(a.id));

  /// Prüft die Zugangsdaten und legt das Konto an.
  /// [password]: das Passwort – bei „Mit Google/Microsoft anmelden“ der
  /// gespeicherte Token ([OAuthToken.encode]).
  Future<Account> addAccount(Account account, String password, {String? smtpPassword}) async {
    if (account.auth.isOAuth) {
      await credentials.writePassword(account.id, password);
      try {
        await connector.verify(account, (await secrets.secretFor(account))!);
      } catch (_) {
        await credentials.deletePassword(account.id);
        rethrow;
      }
    } else {
      await connector.verify(account, password, smtpPassword: smtpPassword);
      await credentials.writePassword(account.id, password);
      if (account.smtp.user != null && smtpPassword != null) {
        await credentials.writePassword(smtpSecretKey(account.id), smtpPassword);
      }
    }
    store.saveAccount(account.copyWith(sortOrder: store.accounts().length));
    if (account.isPop) pop.ensureFolders(account);
    unawaited(sync(account.id).then((_) {}, onError: (_) {}));
    if (_watching) _startWatcher(account);
    return account;
  }

  Future<void> updateAccount(Account account, {String? newPassword, String? newSmtpPassword}) async {
    // Eigene Anmeldung am Ausgangsserver: prüfen und speichern (oder entfernen)
    if (account.smtp.user == null) {
      await credentials.deletePassword(smtpSecretKey(account.id));
    } else if (newSmtpPassword != null && !account.auth.isOAuth) {
      final main = newPassword ?? await credentials.readPassword(account.id) ?? '';
      final smtp = await connector.smtp(account, main, smtpPassword: newSmtpPassword);
      unawaited(smtp.quit().then((_) {}, onError: (_) {}));
      await credentials.writePassword(smtpSecretKey(account.id), newSmtpPassword);
    }
    // Ausgangsserver geändert (ohne neues Passwort): Verbindung prüfen, bevor gespeichert wird
    final before = store.account(account.id);
    if (before != null && newSmtpPassword == null && !account.auth.isOAuth &&
        (before.smtp.host != account.smtp.host || before.smtp.port != account.smtp.port ||
            before.smtp.security != account.smtp.security || before.smtp.user != account.smtp.user)) {
      final main = newPassword ?? await secrets.secretFor(account) ?? '';
      final smtp = await connector.smtp(account, main, smtpPassword: await smtpSecretFor(account));
      unawaited(smtp.quit().then((_) {}, onError: (_) {}));
    }
    if (newPassword != null) {
      if (account.auth.isOAuth) {
        final old = await credentials.readPassword(account.id);
        await credentials.writePassword(account.id, newPassword);
        try {
          await connector.verify(account, (await secrets.secretFor(account))!);
        } catch (_) {
          if (old != null) await credentials.writePassword(account.id, old);
          rethrow;
        }
      } else {
        await connector.verify(account, newPassword, smtpPassword: await smtpSecretFor(account));
        await credentials.writePassword(account.id, newPassword);
      }
    }
    store.saveAccount(account);
    if (newPassword != null || newSmtpPassword != null) store.markAccountForSync(account.email);
    await _closeSession(account.id);
    final w = _watchers.remove(account.id);
    if (w != null) {
      await w.stop();
      _startWatcher(account);
    }
  }

  Future<void> removeAccount(String accountId) async {
    await _watchers.remove(accountId)?.stop();
    await _closeSession(accountId);
    await credentials.deletePassword(accountId);
    await credentials.deletePassword(smtpSecretKey(accountId));
    await credentials.deletePassword(calSecretKey(accountId));
    store.deleteAccount(accountId);
  }

  /// Konto von einem anderen Gerät (über Angaro Cloud) übernehmen. Ohne
  /// Prüfung der Zugangsdaten – die hat das andere Gerät schon gemacht.
  Future<void> applyRemoteAccount(Account remote, String? password, {String? smtpPassword, String? calToken}) async {
    final local = store.accountByEmail(remote.email);
    final account = local == null
        ? remote.copyWith(sortOrder: store.accounts().length)
        : remote.copyWith(id: local.id, sortOrder: local.sortOrder);
    if (password != null) await credentials.writePassword(account.id, password);
    if (account.smtp.user != null && smtpPassword != null) {
      await credentials.writePassword(smtpSecretKey(account.id), smtpPassword);
    } else if (account.smtp.user == null) {
      await credentials.deletePassword(smtpSecretKey(account.id));
    }
    if (calToken != null) await credentials.writePassword(calSecretKey(account.id), calToken);
    store.saveAccount(account, fromSync: true);
    // „E-Mail nutzen“ auf einem anderen Gerät umgeschaltet
    if (local != null && local.mailOff != account.mailOff) {
      await _applyMailUse(account);
      return;
    }
    if (account.isPop) pop.ensureFolders(account);
    if (local == null) {
      unawaited(sync(account.id).then((_) {}, onError: (_) {}));
      if (_watching) _startWatcher(account);
    } else {
      await _closeSession(account.id);
      final w = _watchers.remove(account.id);
      if (w != null) {
        await w.stop();
        _startWatcher(account);
      }
    }
  }

  /// „E-Mail nutzen“ ein/aus. Aus: Konto nur für Kalender und Kontakte – Überwachung beenden und die
  /// gespeicherten Mails dieses Kontos auf dem Gerät entfernen (beim Einschalten wieder geladen).
  Future<void> setMailUse(Account account, bool use) async {
    final next = account.copyWith(mailOff: !use);
    store.saveAccount(next);
    await _applyMailUse(next);
  }

  Future<void> _applyMailUse(Account account) async {
    if (account.mailOff) {
      await _watchers.remove(account.id)?.stop();
      await _closeSession(account.id);
      store.clearMailData(account.id);
    } else {
      if (account.isPop) pop.ensureFolders(account);
      unawaited(sync(account.id).then((_) {}, onError: (_) {}));
      if (_watching) _startWatcher(account);
    }
  }

  /// Auf einem anderen Gerät entfernt → hier ebenfalls entfernen.
  Future<void> removeRemoteAccount(String email) async {
    final a = store.accountByEmail(email);
    if (a == null) return;
    await _watchers.remove(a.id)?.stop();
    await _closeSession(a.id);
    await credentials.deletePassword(a.id);
    store.deleteAccount(a.id, fromSync: true);
  }

  // ------------------------------------------------------------ Ordner

  /// Ordner umbenennen. Standardordner (und der Posteingang) bekommen nur einen
  /// eigenen Anzeigenamen – am Server umbenannt würden andere Mail-Programme
  /// z. B. den Papierkorb nicht mehr finden. Eigene Ordner werden am Server
  /// umbenannt. Leerer Name = zurück zum Standardnamen.
  Future<void> renameFolder(String accountId, String path, String newName) async {
    final f = store.folder(accountId, path);
    if (f == null) return;
    final clean = newName.trim();
    if (f.isSystem || path.toUpperCase() == 'INBOX' || _isPop(accountId)) {
      final standard = CoreText.current.folderRoleName(f.role);
      store.setFolderName(accountId, path, clean == standard ? null : clean);
      return;
    }
    if (clean.isEmpty || clean == f.name) return;
    final session = _session(accountId);
    final newPath = await session.run((c) async {
      final boxes = await session.mailboxes(c, refresh: true);
      final box = boxes.firstWhere((b) => b.path == path,
          orElse: () => throw MailConnectionException(MailErrorKind.server, CoreText.current.folderMissing(f.name)));
      final sep = box.pathSeparator;
      if (clean.contains(sep)) {
        throw MailConnectionException(MailErrorKind.server, CoreText.current.folderNameInvalid(sep));
      }
      final cut = path.lastIndexOf(sep);
      final target = cut < 0 ? clean : '${path.substring(0, cut + 1)}$clean';
      if (boxes.any((b) => b.path != path && b.path.toLowerCase() == target.toLowerCase())) {
        throw MailConnectionException(MailErrorKind.server, CoreText.current.folderExists(clean));
      }
      session.forgetMailboxes();
      await c.selectInbox(); // nicht den umzubenennenden Ordner ausgewählt lassen
      await c.renameMailbox(box, target);
      session.forgetMailboxes();
      return target;
    });
    store.renameFolderPath(accountId, path, newPath, clean);
  }

  // --------------------------------------------------------------- Sync

  /// Synchronisiert ein Konto. Parallele Aufrufe werden zusammengefasst.
  Future<SyncReport> sync(String accountId) {
    final running = _syncing[accountId];
    if (running != null) return running;
    final account = store.account(accountId);
    if (account == null) return Future.error(StateError('Unbekanntes Konto $accountId'));
    // „E-Mail nutzen“ aus: nur Kalender und Kontakte – kein Mail-Abgleich
    if (account.mailOff) return Future.value(SyncReport(accountId));
    final remote = worker;
    final run = remote != null
        // im Worker: dort werden neue Mails selbst gemeldet (kommen über emitNewMail an)
        ? flushOffline(accountId).catchError((Object _) {}).then((_) => remote.sync(accountId))
        : account.isPop
            ? pop.sync(account)
            : flushOffline(accountId).catchError((Object _) {}).then((_) => engine.syncAccount(_session(accountId)));
    final future = run.then((report) {
      if (remote == null && report.newInboxMessages.isNotEmpty) _newMail.add(report);
      wakeSnoozes();
      return report;
    }).whenComplete(() {
      _syncing.remove(accountId);
      _syncState.add(currentSyncState);
    });
    _syncing[accountId] = future;
    _syncState.add(currentSyncState);
    return future;
  }

  Future<List<SyncReport>> syncAll() =>
      Future.wait(store.accounts().map((a) => sync(a.id).catchError((Object e) {
            return SyncReport(a.id)..errors.add(e.toString());
          })));

  Future<void> syncFolder(String accountId, String path) async {
    if (worker case final remote?) return remote.syncFolder(accountId, path);
    if (_isPop(accountId)) {
      // POP3: nur der Posteingang kommt vom Server, die anderen Ordner sind lokal.
      if (store.folder(accountId, path)?.role == FolderRole.inbox) await sync(accountId);
      return;
    }
    final fresh = await engine.syncFolder(_session(accountId), path);
    final folder = store.folder(accountId, path);
    if (fresh.isNotEmpty && folder?.role == FolderRole.inbox) {
      _newMail.add(SyncReport(accountId)..newInboxMessages.addAll(fresh));
    }
  }

  /// Eine einzelne Nachricht sofort holen (Kopf + Inhalt), ohne den ganzen Ordner abzugleichen.
  Future<bool> fetchOne(MessageRef ref) async {
    if (worker case final remote?) return remote.fetchOne(ref);
    if (_isPop(ref.accountId)) return store.message(ref) != null;
    return engine.fetchOne(_session(ref.accountId), ref);
  }

  Future<int> loadOlder(String accountId, String path) async =>
      _isPop(accountId) ? 0 : (worker?.loadOlder(accountId, path) ?? engine.loadOlder(_session(accountId), path));

  /// IMAP IDLE für alle Konten starten (solange die App im Vordergrund ist).
  /// Fehler der Postfach-Überwachung (IDLE) – die App meldet sie als Fehlerbericht
  void Function(Object error, StackTrace stack)? onWatchError;

  void startWatching() {
    _watching = true;
    for (final a in store.accounts()) {
      _startWatcher(a);
    }
  }

  void _startWatcher(Account a) {
    if (_watchers.containsKey(a.id) || a.mailOff) return;
    if (worker case final remote?) {
      _watchers[a.id] = _RemoteWatcher(remote, a.id)..start();
      return;
    }
    if (a.isPop) {
      _watchers[a.id] = PopPoller(() => sync(a.id).then((_) {}))..start();
      return;
    }
    final watcher = InboxWatcher(a, secrets.secretFor, connector, onError: onWatchError, onChange: (id) async {
      final inbox = store.folderByRole(id, FolderRole.inbox);
      if (inbox != null) {
        try {
          await syncFolder(id, inbox.path);
        } catch (_) {}
      }
    });
    _watchers[a.id] = watcher..start();
  }

  /// Beim Zurückkehren in den Vordergrund: Verbindungen sind nach dem Schlaf oft still tot –
  /// neu aufbauen statt zu warten, bis es auffällt.
  Future<void> restartWatching() async {
    await stopWatching();
    startWatching();
  }

  Future<void> stopWatching() async {
    _watching = false;
    final all = _watchers.values.toList();
    _watchers.clear();
    await Future.wait(all.map((w) => w.stop()));
  }

  // -------------------------------------------------------------- Lesen

  Future<MessageContent> content(MessageRef ref, {bool allowRemote = false}) async {
    final summary = store.message(ref);
    if (summary == null) throw StateError('Nachricht nicht im Cache');
    // Zerlegen, Bereinigen und Safety Check in einem eigenen Isolate – im Oberflächen-Thread ließ das
    // den Wechsel von der Liste zur Mail haken
    var raw = store.rawBody(ref);
    if (raw == null) {
      await engine.fullMessage(_session(ref.accountId), ref);
      raw = store.rawBody(ref);
    }
    final s = store.message(ref) ?? summary;
    if (raw != null) {
      final bytes = raw, rules = TrustInfo.overlay;
      try {
        return await _contentInIsolate(s, bytes, rules, allowRemote);
      } catch (_) {
        // z. B. Ergebnis nicht übertragbar → wie bisher hier
      }
    }
    final mime = await engine.fullMessage(_session(ref.accountId), ref);
    return MimeUtils.contentOf(s, mime, allowRemote: allowRemote);
  }

  /// Original der Nachricht (.eml) – aus dem Cache oder frisch vom Server
  Future<Uint8List> rawMessage(MessageRef ref) async {
    final cached = store.rawBody(ref);
    if (cached != null) return cached;
    final mime = await engine.fullMessage(_session(ref.accountId), ref);
    return store.rawBody(ref) ?? SyncEngine.mimeBytes(mime);
  }

  Future<Uint8List?> attachment(MessageRef ref, String fetchId) async {
    final mime = await engine.fullMessage(_session(ref.accountId), ref);
    return MimeUtils.partOf(mime, fetchId)?.decodeContentBinary();
  }


  // ------------------------------------------------- Später / Erledigt

  /// Nachricht bis [until] aus dem Posteingang ausblenden.
  void snooze(MessageRef ref, DateTime until) => store.snooze(ref, until);

  /// Sofort zurückholen.
  void unsnooze(MessageRef ref) => store.unsnooze(ref);

  /// Weckt fällige Nachrichten: lokal oben einsortiert, auf dem Server wieder
  /// ungelesen, und als "neu" gemeldet (→ Benachrichtigung).
  List<MessageSummary> wakeSnoozes([DateTime? now]) {
    final woken = store.wakeDueSnoozes(now);
    final byAccount = <String, List<MessageSummary>>{};
    for (final m in woken) {
      byAccount.putIfAbsent(m.accountId, () => []).add(m);
    }
    byAccount.forEach((accountId, list) {
      if (!_newMail.isClosed) {
        _newMail.add(SyncReport(accountId)
          ..isReminder = true
          ..newInboxMessages.addAll(list));
      }
      for (final m in _isPop(accountId) ? const <MessageSummary>[] : list) {
        unawaited(_session(accountId).run((c) async {
          await _session(accountId).select(c, m.folderPath);
          await c.uidMarkUnseen(MessageSequence.fromId(m.uid, isUid: true));
        }).then((_) {}, onError: (_) {}));
      }
    });
    return woken;
  }

  /// "Erledigt": ins Archiv. Gibt es keinen Archiv-Ordner, wird einer angelegt.
  Future<void> done(MessageRef ref) async {
    var archive = store.folderByRole(ref.accountId, FolderRole.archive);
    archive ??= await _createArchive(ref.accountId);
    if (archive.path == ref.folderPath) return;
    store.unsnooze(ref);
    await move(ref, archive.path);
  }

  /// Quarantäne (Angaro Pro): Ordner „Quarantine“ suchen oder anlegen
  Future<Folder> quarantineFolder(String accountId) async {
    final found = store.folders(accountId).where((f) => f.isQuarantine).firstOrNull;
    if (found != null) return found;
    final session = _session(accountId);
    final existing = store.folders(accountId);
    final usesInboxPrefix = existing.any((f) => f.role != FolderRole.inbox && f.path.toUpperCase().startsWith('INBOX.'));
    final path = usesInboxPrefix ? 'INBOX.${Folder.quarantineName}' : Folder.quarantineName;
    await session.run((c) async {
      try {
        await c.createMailbox(path);
      } catch (_) {/* existiert evtl. schon */}
    });
    await engine.syncFolderList(session);
    final created = store.folder(accountId, path) ?? store.folders(accountId).where((f) => f.isQuarantine).firstOrNull;
    if (created == null) throw MailConnectionException(MailErrorKind.server, CoreText.current.folderMissing(Folder.quarantineName));
    return created;
  }

  /// Sender Guard (Pro): Ordner „Sender Guard“ finden oder anlegen (wie die Quarantäne)
  Future<Folder> guardFolder(String accountId) async {
    final found = store.folders(accountId).where((f) => f.isSenderGuard).firstOrNull;
    if (found != null) return found;
    final session = _session(accountId);
    final existing = store.folders(accountId);
    final usesInboxPrefix = existing.any((f) => f.role != FolderRole.inbox && f.path.toUpperCase().startsWith('INBOX.'));
    final path = usesInboxPrefix ? 'INBOX.$senderGuardFolder' : senderGuardFolder;
    await session.run((c) async {
      try {
        await c.createMailbox(path);
      } catch (_) {/* existiert evtl. schon (Push-Dienst) */}
    });
    await engine.syncFolderList(session);
    final created = store.folder(accountId, path) ?? store.folders(accountId).where((f) => f.isSenderGuard).firstOrNull;
    if (created == null) throw MailConnectionException(MailErrorKind.server, CoreText.current.folderMissing(senderGuardFolder));
    return created;
  }

  Future<Folder> _createArchive(String accountId) async {
    final session = _session(accountId);
    final existing = store.folders(accountId);
    // Server mit "INBOX."-Namensraum (z. B. Courier, cPanel) brauchen das Präfix.
    final usesInboxPrefix = existing.any((f) =>
        f.role != FolderRole.inbox && f.path.toUpperCase().startsWith('INBOX.'));
    final name = CoreText.current.archiveFolderName;
    final path = usesInboxPrefix ? 'INBOX.$name' : name;
    await session.run((c) async {
      try {
        await c.createMailbox(path);
      } catch (_) {
        // Existiert evtl. schon (z. B. unter anderem Namen ohne Rolle).
      }
    });
    await engine.syncFolderList(session);
    final created = store.folder(accountId, path) ??
        store.folderByRole(accountId, FolderRole.archive);
    if (created == null) {
      throw MailConnectionException(
          MailErrorKind.server, CoreText.current.archiveCreateFailed);
    }
    return created;
  }

  // ------------------------------------------------- Wartet auf Antwort

  List<AwaitingReply> awaitingReplies({Duration minAge = const Duration(days: 2)}) =>
      store.awaitingReplies(minAge: minAge);

  /// „Hat sich erledigt“: auch gleiche Mails an dieselben Empfänger (erneut gesendet, Kopien) gelten als erledigt
  void dismissAwaiting(MessageSummary m) {
    final id = m.messageId;
    if (id != null) store.dismissAwaiting(id);
    final subj = _baseSubject(m.subject);
    final to = m.to.map((a) => a.email.toLowerCase()).toSet();
    if (subj.isEmpty) return;
    for (final a in store.awaitingReplies(minAge: Duration.zero, maxAge: const Duration(days: 60))) {
      final o = a.message;
      if (o.messageId == null || o.messageId == id) continue;
      if (_baseSubject(o.subject) == subj && o.to.map((x) => x.email.toLowerCase()).toSet().containsAll(to)) store.dismissAwaiting(o.messageId!);
    }
  }

  static String _baseSubject(String s) =>
      s.replaceAll(RegExp(r'^\s*((re|aw|wg|fw|fwd|sv|vs|antw|tr)\s*(\[\d+\])?\s*:\s*)+', caseSensitive: false), '').trim().toLowerCase();

  // ---------------------------------------------- Einordnen / Abmelden

  void setSenderCategory(String email, MailCategory? category) =>
      store.setSenderCategory(email, category);

  /// Meldet vom Newsletter ab. Bei [UnsubscribeOutcome.openInBrowser] muss
  /// die UI [UnsubscribeResult.url] öffnen.
  Future<UnsubscribeResult> unsubscribe(MessageSummary m) async {
    final info = m.unsubscribe;
    if (info == null) return const UnsubscribeResult(UnsubscribeOutcome.unavailable);

    if (info.oneClick && info.httpUrl != null) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.postUrl(info.httpUrl!);
        req.headers.contentType =
            ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.write('List-Unsubscribe=One-Click');
        final res = await req.close().timeout(const Duration(seconds: 20));
        await res.drain<void>();
        if (res.statusCode >= 200 && res.statusCode < 300) {
          store.markUnsubscribed(m.from.email);
          return const UnsubscribeResult(UnsubscribeOutcome.done);
        }
      } catch (_) {
        // weiter mit mailto / Browser
      } finally {
        client.close(force: true);
      }
    }

    final mailto = info.mailto;
    if (mailto != null && mailto.path.contains('@')) {
      final account = store.account(m.accountId)!;
      final password = await secrets.secretFor(account);
      if (password != null) {
        final q = mailto.queryParameters;
        final mime = MessageComposer.build(
          account.copyWith(signature: ''),
          OutgoingMessage(
            accountId: account.id,
            to: [Address(Uri.decodeComponent(mailto.path))],
            subject: q['subject'] ?? 'unsubscribe',
            body: q['body'] ?? 'unsubscribe',
          ),
        );
        final smtp = await connector.smtp(account, password, smtpPassword: await smtpSecretFor(account));
        try {
          await smtp.sendMessage(mime);
          store.markUnsubscribed(m.from.email);
          return const UnsubscribeResult(UnsubscribeOutcome.done);
        } finally {
          unawaited(smtp.quit().then((_) {}, onError: (_) {}));
        }
      }
    }

    if (info.httpUrl != null) {
      store.markUnsubscribed(m.from.email);
      return UnsubscribeResult(UnsubscribeOutcome.openInBrowser, url: info.httpUrl);
    }
    return const UnsubscribeResult(UnsubscribeOutcome.unavailable);
  }

  // --------------------------------------------- Lesebestätigung (MDN)

  /// Lesebestätigung an den Absender senden.
  Future<void> sendReadReceipt(MessageRef ref) async {
    final account = store.account(ref.accountId)!;
    final original = await engine.fullMessage(_session(ref.accountId), ref);
    final mdn = MessageBuilder.buildReadReceipt(
      original,
      MailAddress(account.displayName, account.email),
      reportingUa: 'Angaro',
      subject: CoreText.current.readReceiptSubject(original.decodeSubject() ?? ''),
      // Eigener Text in der Sprache der App (statt der englischen Vorlage der Bibliothek)
      textTemplate: CoreText.current.readReceiptText(
        original.decodeSubject() ?? '',
        CoreText.current.dateTime((original.decodeDate() ?? DateTime.now()).toLocal()),
      ),
    );
    final password = await secrets.secretFor(account);
    final smtp = await connector.smtp(account, password!, smtpPassword: await smtpSecretFor(account));
    try {
      await smtp.sendMessage(mdn);
    } finally {
      unawaited(smtp.quit().then((_) {}, onError: (_) {}));
    }
    await _markMdnHandled(ref);
  }

  /// Anfrage ablehnen – Angaro fragt dann auf keinem Gerät mehr nach.
  Future<void> declineReadReceipt(MessageRef ref) => _markMdnHandled(ref);

  Future<void> _markMdnHandled(MessageRef ref) async {
    store.setReadReceiptHandled(ref);
    if (_isPop(ref.accountId)) return;
    final session = _session(ref.accountId);
    try {
      await session.run((c) async {
        await session.select(c, ref.folderPath);
        await c.uidStore(MessageSequence.fromId(ref.uid, isUid: true), [MessageFlags.keywordMdnSent],
            action: StoreAction.add);
      });
    } catch (_) {
      // nicht kritisch
    }
  }

  // ----------------------------------------------------------- Aktionen

  Future<void> setSeen(MessageRef ref, bool seen) => _optimistic(
        ref,
        offlineKind: seen ? 'seen' : 'unseen',
        local: () => store.setFlags(ref, seen: seen),
        revert: () => store.setFlags(ref, seen: !seen),
        remote: (c) => seen
            ? c.uidMarkSeen(MessageSequence.fromId(ref.uid, isUid: true))
            : c.uidMarkUnseen(MessageSequence.fromId(ref.uid, isUid: true)),
      );

  /// Mehrere Mails gelesen/ungelesen (Massenauswahl): je Konto und Ordner EIN Befehl an den Server
  Future<void> setSeenMany(List<MessageRef> refs, bool seen) async {
    final groups = <(String, String), List<MessageRef>>{};
    for (final r in refs) {
      groups.putIfAbsent((r.accountId, r.folderPath), () => []).add(r);
    }
    Object? error;
    await Future.wait(groups.entries.map((g) async {
      final (accountId, folder) = g.key;
      for (final r in g.value) {
        store.setFlags(r, seen: seen);
      }
      if (_isPop(accountId)) return;
      final session = _session(accountId);
      try {
        await session.run((c) async {
          await session.select(c, folder);
          final seq = MessageSequence.fromIds([for (final r in g.value) r.uid], isUid: true);
          seen ? await c.uidMarkSeen(seq) : await c.uidMarkUnseen(seq);
        });
      } catch (e) {
        if (isOfflineError(e)) {
          for (final r in g.value) {
            store.addOfflineOp(r, seen ? 'seen' : 'unseen');
          }
          return;
        }
        for (final r in g.value) {
          store.setFlags(r, seen: !seen);
        }
        error ??= e;
      }
    }));
    if (error != null) throw error!;
  }

  Future<void> setFlagged(MessageRef ref, bool flagged) => _optimistic(
        ref,
        offlineKind: flagged ? 'flag' : 'unflag',
        local: () => store.setFlags(ref, flagged: flagged),
        revert: () => store.setFlags(ref, flagged: !flagged),
        remote: (c) => flagged
            ? c.uidMarkFlagged(MessageSequence.fromId(ref.uid, isUid: true))
            : c.uidMarkUnflagged(MessageSequence.fromId(ref.uid, isUid: true)),
      );

  /// In den Papierkorb verschieben – oder endgültig löschen, wenn die
  /// Nachricht schon dort liegt, kein Papierkorb existiert oder [permanent] gesetzt ist
  /// (alter Stand eines weiterbearbeiteten Entwurfs).
  Future<void> delete(MessageRef ref, {bool permanent = false}) async {
    final trash = store.folderByRole(ref.accountId, FolderRole.trash);
    if (!permanent && trash != null && trash.path != ref.folderPath) {
      return move(ref, trash.path);
    }
    final summary = store.message(ref);
    if (_isPop(ref.accountId)) {
      // Lokal löschen; liegt die Nachricht noch am Server, dort beim nächsten Abruf.
      store.markPopDeleted(ref);
      store.deleteMessages(ref.accountId, ref.folderPath, [ref.uid]);
      return;
    }
    store.deleteMessages(ref.accountId, ref.folderPath, [ref.uid]);
    try {
      await _session(ref.accountId).run((c) async {
        await _session(ref.accountId).select(c, ref.folderPath);
        final seq = MessageSequence.fromId(ref.uid, isUid: true);
        await c.uidMarkDeleted(seq);
        if (c.serverInfo.supportsUidPlus) {
          await c.uidExpunge(seq);
        } else {
          await c.expunge();
        }
      });
    } catch (e) {
      if (isOfflineError(e)) {
        store.addOfflineOp(ref, 'delete');
        return;
      }
      if (summary != null) store.upsertMessages([summary]);
      rethrow;
    }
  }

  Future<void> move(MessageRef ref, String targetPath) async {
    if (_isPop(ref.accountId)) {
      store.moveLocal(ref, targetPath);
      return;
    }
    final summary = store.message(ref);
    final raw = store.rawBody(ref);
    store.deleteMessages(ref.accountId, ref.folderPath, [ref.uid]);
    final session = _session(ref.accountId);
    try {
      await session.run((c) async {
        await session.select(c, ref.folderPath);
        final seq = MessageSequence.fromId(ref.uid, isUid: true);
        if (c.serverInfo.supportsMove) {
          await c.uidMove(seq, targetMailboxPath: targetPath);
        } else {
          await c.uidCopy(seq, targetMailboxPath: targetPath);
          await c.uidMarkDeleted(seq);
          if (c.serverInfo.supportsUidPlus) {
            await c.uidExpunge(seq);
          } else {
            await c.expunge();
          }
        }
      });
    } catch (e) {
      if (isOfflineError(e)) {
        store.addOfflineOp(ref, 'move', target: targetPath);
        return;
      }
      if (summary != null) {
        store.upsertMessages([summary]);
        if (raw != null) {
          store.storeBody(ref, raw, preview: summary.preview, searchText: '');
        }
      }
      rethrow;
    }
    // Zielordner im Hintergrund nachziehen (falls schon einmal geöffnet).
    final target = store.folder(ref.accountId, targetPath);
    if (target?.lastSync != null) {
      unawaited(syncFolder(ref.accountId, targetPath).catchError((_) {}));
    }
  }

  /// Mehrere Mails auf einmal verschieben (Massenauswahl): je Konto und Ordner EIN Befehl an den Server
  /// statt einer Runde pro Mail – und die Liste ändert sich nur einmal (kein Ruckeln).
  Future<void> moveMany(List<MessageRef> refs, String Function(MessageRef) target) async {
    final groups = <(String, String, String), List<MessageRef>>{};
    for (final r in refs) {
      final t = target(r);
      if (t == r.folderPath) continue;
      groups.putIfAbsent((r.accountId, r.folderPath, t), () => []).add(r);
    }
    Object? error;
    for (final MapEntry(key: (accountId, folder, targetPath), value: list) in groups.entries) {
      if (_isPop(accountId)) {
        for (final r in list) {
          store.moveLocal(r, targetPath);
        }
        continue;
      }
      final summaries = [for (final r in list) store.message(r)].whereType<MessageSummary>().toList();
      final uids = [for (final r in list) r.uid];
      store.deleteMessages(accountId, folder, uids);
      final session = _session(accountId);
      try {
        await session.run((c) async {
          await session.select(c, folder);
          final seq = MessageSequence.fromIds(uids, isUid: true);
          if (c.serverInfo.supportsMove) {
            await c.uidMove(seq, targetMailboxPath: targetPath);
          } else {
            await c.uidCopy(seq, targetMailboxPath: targetPath);
            await c.uidMarkDeleted(seq);
            if (c.serverInfo.supportsUidPlus) {
              await c.uidExpunge(seq);
            } else {
              await c.expunge();
            }
          }
        });
      } catch (e) {
        if (isOfflineError(e)) {
          for (final r in list) {
            store.addOfflineOp(r, 'move', target: targetPath);
          }
          continue;
        }
        if (summaries.isNotEmpty) store.upsertMessages(summaries);
        error ??= e;
        continue;
      }
      final t = store.folder(accountId, targetPath);
      if (t?.lastSync != null) unawaited(syncFolder(accountId, targetPath).catchError((_) {}));
    }
    if (error != null) throw error;
  }

  /// Mehrere Mails löschen (in den Papierkorb; im Papierkorb selbst endgültig) – gebündelt wie [moveMany]
  Future<void> deleteMany(List<MessageRef> refs) async {
    final toTrash = <MessageRef>[];
    final permanent = <MessageRef>[];
    for (final r in refs) {
      final trash = store.folderByRole(r.accountId, FolderRole.trash);
      (trash != null && trash.path != r.folderPath ? toTrash : permanent).add(r);
    }
    Object? error;
    if (toTrash.isNotEmpty) {
      try {
        await moveMany(toTrash, (r) => store.folderByRole(r.accountId, FolderRole.trash)!.path);
      } catch (e) {
        error = e;
      }
    }
    final groups = <(String, String), List<MessageRef>>{};
    for (final r in permanent) {
      groups.putIfAbsent((r.accountId, r.folderPath), () => []).add(r);
    }
    for (final MapEntry(key: (accountId, folder), value: list) in groups.entries) {
      final uids = [for (final r in list) r.uid];
      if (_isPop(accountId)) {
        for (final r in list) {
          store.markPopDeleted(r);
        }
        store.deleteMessages(accountId, folder, uids);
        continue;
      }
      final summaries = [for (final r in list) store.message(r)].whereType<MessageSummary>().toList();
      store.deleteMessages(accountId, folder, uids);
      try {
        await _session(accountId).run((c) async {
          await _session(accountId).select(c, folder);
          final seq = MessageSequence.fromIds(uids, isUid: true);
          await c.uidMarkDeleted(seq);
          if (c.serverInfo.supportsUidPlus) {
            await c.uidExpunge(seq);
          } else {
            await c.expunge();
          }
        });
      } catch (e) {
        if (isOfflineError(e)) {
          for (final r in list) {
            store.addOfflineOp(r, 'delete');
          }
          continue;
        }
        if (summaries.isNotEmpty) store.upsertMessages(summaries);
        error ??= e;
      }
    }
    if (error != null) throw error;
  }

  /// Mehrere Mails erledigen (→ Archiv des jeweiligen Kontos, wird bei Bedarf angelegt)
  Future<void> doneMany(List<MessageRef> refs) async {
    final archives = <String, String>{};
    for (final id in {for (final r in refs) r.accountId}) {
      var a = store.folderByRole(id, FolderRole.archive);
      a ??= await _createArchive(id);
      archives[id] = a.path;
    }
    for (final r in refs) {
      store.unsnooze(r);
    }
    await moveMany(refs, (r) => archives[r.accountId]!);
  }

  /// Papierkorb leeren (endgültig) bzw. Spam komplett in den Papierkorb ([toTrash]).
  /// Wirkt auf den ganzen Ordner am Server, nicht nur auf geladene Mails.
  Future<int> emptyFolder(String accountId, String path, {required bool toTrash}) async {
    final local = store.messages(accountId, path, limit: 1000000);
    final trash = toTrash ? store.folderByRole(accountId, FolderRole.trash) : null;
    if (_isPop(accountId)) {
      for (final m in local) {
        if (trash != null && trash.path != path) {
          store.moveLocal(m.ref, trash.path);
        } else {
          store.markPopDeleted(m.ref);
          store.deleteMessages(accountId, path, [m.uid]);
        }
      }
      return local.length;
    }
    store.deleteMessages(accountId, path, [for (final m in local) m.uid]);
    final session = _session(accountId);
    var count = local.length;
    try {
      await session.run((c) async {
        final box = await session.select(c, path);
        count = box.messagesExists;
        if (count == 0) return;
        // UID 1:* = alle Nachrichten des Ordners
        final all = MessageSequence.fromRangeToLast(1, isUidSequence: true);
        if (trash != null && trash.path != path) {
          if (c.serverInfo.supportsMove) {
            await c.uidMove(all, targetMailboxPath: trash.path);
            return;
          }
          await c.uidCopy(all, targetMailboxPath: trash.path);
        }
        await c.uidMarkDeleted(all);
        await c.expunge();
      });
    } catch (_) {
      store.upsertMessages(local);
      rethrow;
    }
    if (trash != null && store.folder(accountId, trash.path)?.lastSync != null) {
      unawaited(syncFolder(accountId, trash.path).catchError((_) {}));
    }
    return count;
  }

  Future<void> markAllSeen(String accountId, String path) async {
    final unread = store
        .messages(accountId, path, limit: 100000)
        .where((m) => !m.isSeen)
        .map((m) => m.uid)
        .toList();
    if (unread.isEmpty) return;
    for (final uid in unread) {
      store.setFlags(MessageRef(accountId, path, uid), seen: true);
    }
    if (_isPop(accountId)) return;
    final session = _session(accountId);
    await session.run((c) async {
      await session.select(c, path);
      await c.uidMarkSeen(MessageSequence.fromIds(unread, isUid: true));
    });
  }

  /// Speicher des Postfachs (IMAP QUOTA) in Bytes: (belegt, gesamt) – null, wenn der Anbieter nichts meldet.
  Future<(int, int)?> quota(String accountId) async {
    if (_isPop(accountId)) return null;
    try {
      return await _session(accountId).run<(int, int)?>((c) async {
        if (!c.serverInfo.supports('QUOTA')) return null;
        final r = await c.getQuotaRoot(mailboxName: 'INBOX');
        for (final q in r.quotaRoots.values) {
          for (final l in q.resourceLimits) {
            final used = l.currentUsage, limit = l.usageLimit;
            if (l.name.toUpperCase() == 'STORAGE' && used != null && limit != null && limit > 0) {
              return (used * 1024, limit * 1024);
            }
          }
        }
        return null;
      });
    } catch (_) {
      return null;
    }
  }

  Future<void> _optimistic(
    MessageRef ref, {
    String? offlineKind,
    required void Function() local,
    required void Function() revert,
    required Future<Object?> Function(ImapClient c) remote,
  }) async {
    local();
    if (_isPop(ref.accountId)) return; // POP3: Markierungen nur in Angaro
    final session = _session(ref.accountId);
    try {
      await session.run((c) async {
        await session.select(c, ref.folderPath);
        await remote(c);
      });
    } catch (e) {
      // Offline: Änderung bleibt sichtbar und geht später zum Server
      if (offlineKind != null && isOfflineError(e)) {
        store.addOfflineOp(ref, offlineKind);
        return;
      }
      revert();
      rethrow;
    }
  }

  /// Keine Verbindung (kein Netz, Server nicht erreichbar, Zeitüberschreitung)?
  static bool isOfflineError(Object e) => describeError(e, '').kind == MailErrorKind.network;

  /// Wartende Aktionen und Mails zum Server bringen (beim Abgleich). Bricht bei fehlender Verbindung ab;
  /// Aktionen, die der Server ablehnt (Mail gibt es nicht mehr), werden verworfen.
  Future<void> flushOffline(String accountId) async {
    final account = store.account(accountId);
    if (account == null || account.isPop) return;
    final session = _session(accountId);
    for (final op in store.offlineOps(accountId)) {
      try {
        await session.run((c) async {
          await session.select(c, op.ref.folderPath);
          final seq = MessageSequence.fromId(op.ref.uid, isUid: true);
          switch (op.kind) {
            case 'seen':
              await c.uidMarkSeen(seq);
            case 'unseen':
              await c.uidMarkUnseen(seq);
            case 'flag':
              await c.uidMarkFlagged(seq);
            case 'unflag':
              await c.uidMarkUnflagged(seq);
            case 'move':
              if (c.serverInfo.supportsMove) {
                await c.uidMove(seq, targetMailboxPath: op.target!);
              } else {
                await c.uidCopy(seq, targetMailboxPath: op.target!);
                await c.uidMarkDeleted(seq);
                c.serverInfo.supportsUidPlus ? await c.uidExpunge(seq) : await c.expunge();
              }
            case 'delete':
              await c.uidMarkDeleted(seq);
              c.serverInfo.supportsUidPlus ? await c.uidExpunge(seq) : await c.expunge();
          }
        });
        store.deleteOfflineOp(op.id);
      } catch (e) {
        if (isOfflineError(e)) return;
        store.deleteOfflineOp(op.id);
      }
    }
    final queued = store.outgoing(accountId);
    if (queued.isEmpty) return;
    final password = await secrets.secretFor(account);
    if (password == null) return;
    final SmtpClient smtp;
    try {
      smtp = await connector.smtp(account, password, smtpPassword: await smtpSecretFor(account));
    } catch (e) {
      if (!_smtpRefused(account, e)) return;
      // Warteschlange über Microsoft Graph abarbeiten (Outlook.com ohne SMTP)
      for (final q in queued) {
        try {
          await _graphSend(account, q.mime, q.recipients);
          store.deleteOutgoing(q.id);
        } catch (_) {
          return;
        }
      }
      return;
    }
    final sent = store.folderByRole(accountId, FolderRole.sent);
    try {
      for (final q in queued) {
        final mime = MimeMessage.parseFromData(q.mime);
        await smtp.sendMessage(mime, from: MailAddress(account.displayName, account.email), recipients: [for (final r in q.recipients) MailAddress(null, r)]);
        store.deleteOutgoing(q.id);
        if (sent != null && !_serverStoresSent(account)) {
          try {
            await session.run((c) => c.appendMessage(mime, flags: [MessageFlags.seen], targetMailboxPath: sent.path));
          } catch (_) {
            // gesendet – fehlende Kopie in „Gesendet“ ist kein Fehler
          }
        }
      }
    } catch (_) {
      // nächster Versuch beim nächsten Abgleich
    } finally {
      unawaited(smtp.quit().then((_) {}, onError: (_) {}));
    }
  }

  // ------------------------------------------------------------- Senden

  /// Anmeldung am Postausgang abgelehnt bei einem Microsoft-Konto (SMTP für das Postfach abgeschaltet)
  bool _smtpRefused(Account account, Object e) =>
      account.auth == AuthMethod.microsoft && e is MailConnectionException && e.kind == MailErrorKind.authentication;

  /// Fertige Mail (MIME) über Microsoft Graph senden – legt sie selbst unter „Gesendet“ ab.
  /// Bcc steht nicht im MIME-Kopf und wird hier ergänzt.
  Future<void> _graphSend(Account account, List<int> mime, List<String> recipients) async {
    final token = await secrets.graphSendToken(account);
    if (token == null) {
      throw MailConnectionException(MailErrorKind.authentication, CoreText.current.msSendRelogin);
    }
    final text = latin1.decode(mime, allowInvalid: true);
    final split = text.indexOf(RegExp(r'\r?\n\r?\n'));
    final head = (split >= 0 ? text.substring(0, split) : text).toLowerCase();
    final visible = RegExp(r'^(?:to|cc):.*(?:\r?\n[ \t].*)*', multiLine: true).allMatches(head).map((m) => m.group(0)).join(' ');
    final bcc = recipients.where((r) => !visible.contains(r.toLowerCase())).toList();
    final body = bcc.isEmpty ? mime : [...latin1.encode('Bcc: ${bcc.join(', ')}\r\n'), ...mime];
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('https://graph.microsoft.com/v1.0/me/sendMail'));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.contentType = ContentType('text', 'plain');
      req.write(base64.encode(body));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final answer = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw MailConnectionException(MailErrorKind.authentication, CoreText.current.msSendRelogin);
      }
      if (res.statusCode >= 300) {
        throw MailConnectionException(MailErrorKind.server, 'Microsoft: ${answer.length > 200 ? answer.substring(0, 200) : answer}');
      }
    } finally {
      client.close();
    }
  }

  /// Liefert true, wenn keine Verbindung bestand und die Mail in der Warteschlange liegt (wird beim nächsten Abgleich gesendet).
  Future<bool> send(OutgoingMessage msg) async {
    final account = store.account(msg.accountId)!;
    MimeMessage? original;
    if (msg.original != null) {
      try {
        original = await engine.fullMessage(_session(account.id), msg.original!);
      } catch (e) {
        if (!isOfflineError(e)) rethrow; // offline: ohne Zitat-Kopfzeilen der Originalmail
      }
    }
    final mime = MessageComposer.build(account, msg, original: original, footer: sendFooter);

    final password = await secrets.secretFor(account);
    if (password == null) {
      throw MailConnectionException(
          MailErrorKind.authentication, CoreText.current.noPassword(account.email));
    }
    final SmtpClient smtp;
    try {
      smtp = await connector.smtp(account, password, smtpPassword: await smtpSecretFor(account));
    } catch (e) {
      // Outlook.com hat SMTP für viele private Postfächer abgeschaltet → über Microsoft Graph senden
      if (_smtpRefused(account, e)) {
        await _graphSend(account, SyncEngine.mimeBytes(mime), [for (final a in msg.allRecipients) a.email]);
        if (msg.original != null && (msg.mode == ComposeMode.reply || msg.mode == ComposeMode.replyAll)) {
          store.setFlags(msg.original!, answered: true);
        }
        return false;
      }
      if (account.isPop || !isOfflineError(e)) rethrow;
      store.queueOutgoing(account.id, SyncEngine.mimeBytes(mime), [for (final a in msg.allRecipients) a.email]);
      if (msg.original != null && (msg.mode == ComposeMode.reply || msg.mode == ComposeMode.replyAll)) {
        store.setFlags(msg.original!, answered: true);
      }
      return true;
    }
    try {
      await smtp.sendMessage(mime,
          from: MailAddress(account.displayName, account.email),
          recipients: msg.allRecipients.map(MimeUtils.toMailAddress).toList());
    } finally {
      unawaited(smtp.quit().then((_) {}, onError: (_) {}));
    }

    // Kopie im Gesendet-Ordner ablegen (Gmail & Co. machen das selbst).
    final sent = store.folderByRole(account.id, FolderRole.sent);
    if (account.isPop) {
      if (sent != null) pop.storeLocal(account, sent.path, MimeMessage.parseFromData(SyncEngine.mimeBytes(mime)));
      if (msg.original != null && (msg.mode == ComposeMode.reply || msg.mode == ComposeMode.replyAll)) {
        store.setFlags(msg.original!, answered: true);
      }
      return false;
    }
    if (sent != null && !_serverStoresSent(account)) {
      try {
        final session = _session(account.id);
        await session.run((c) => c.appendMessage(mime,
            flags: [MessageFlags.seen], targetMailboxPath: sent.path));
      } catch (_) {
        // Versand war erfolgreich – fehlende Kopie ist kein Fehler für den Nutzer.
      }
    }
    if (msg.original != null &&
        (msg.mode == ComposeMode.reply || msg.mode == ComposeMode.replyAll)) {
      final ref = msg.original!;
      store.setFlags(ref, answered: true);
      unawaited(_session(ref.accountId).run((c) async {
        await _session(ref.accountId).select(c, ref.folderPath);
        await c.uidStore(MessageSequence.fromId(ref.uid, isUid: true),
            [MessageFlags.answered], action: StoreAction.add);
      }).then((_) {}, onError: (_) {}));
    }
    if (sent != null && sent.lastSync != null) {
      unawaited(syncFolder(account.id, sent.path).catchError((_) {}));
    }
    return false;
  }

  /// Fertige Mail (MIME) wie beim Senden – für „Senden planen“ über den Push-Dienst.
  /// Liefert die Mail, die Empfänger und ob der Push-Dienst sie in „Gesendet“ ablegen soll.
  Future<(Uint8List, List<String>, bool)> buildRaw(OutgoingMessage msg) async {
    final account = store.account(msg.accountId)!;
    MimeMessage? original;
    if (msg.original != null) {
      try {
        original = await engine.fullMessage(_session(account.id), msg.original!);
      } catch (_) {
        // ohne Zitat-Kopfzeilen der Originalmail
      }
    }
    final mime = MessageComposer.build(account, msg, original: original, footer: sendFooter);
    return (
      SyncEngine.mimeBytes(mime),
      [for (final a in msg.allRecipients) a.email],
      !account.isPop && !_serverStoresSent(account),
    );
  }

  /// Entwurf im Entwürfe-Ordner ablegen (beim Schließen des Schreibfensters).
  /// Liefert false, wenn das Konto keinen Entwürfe-Ordner hat.
  Future<bool> saveDraft(OutgoingMessage msg) async {
    final account = store.account(msg.accountId)!;
    final drafts = store.folderByRole(account.id, FolderRole.drafts);
    if (drafts == null) return false;
    final mime = MessageComposer.build(account, msg);
    if (account.isPop) {
      pop.storeLocal(account, drafts.path, MimeMessage.parseFromData(SyncEngine.mimeBytes(mime)));
      return true;
    }
    final session = _session(account.id);
    await session.run((c) => c.appendMessage(mime, flags: [MessageFlags.seen, MessageFlags.draft], targetMailboxPath: drafts.path));
    if (drafts.lastSync != null) unawaited(syncFolder(account.id, drafts.path).catchError((_) {}));
    return true;
  }

  static bool _serverStoresSent(Account a) {
    final h = a.smtp.host.toLowerCase();
    return h.endsWith('gmail.com') ||
        h.endsWith('googlemail.com') ||
        h.endsWith('office365.com') ||
        h.endsWith('outlook.com');
  }

  Future<void> dispose() async {
    await stopWatching();
    await worker?.dispose();
    worker = null;
    await Future.wait(_sessions.values.map((s) => s.close()));
    _sessions.clear();
    await _newMail.close();
    await _syncState.close();
  }
}

enum UnsubscribeOutcome { done, openInBrowser, unavailable }

class UnsubscribeResult {
  const UnsubscribeResult(this.outcome, {this.url});

  final UnsubscribeOutcome outcome;
  final Uri? url;
}

/// Überwachung eines Kontos im Abgleich-Isolate
class _RemoteWatcher implements MailWatcher {
  _RemoteWatcher(this._worker, this._accountId);
  final SyncWorker _worker;
  final String _accountId;

  @override
  void start() => unawaited(_worker.startWatcher(_accountId).catchError((_) {}));

  @override
  Future<void> stop() => _worker.stopWatcher(_accountId).catchError((_) {});
}

/// Mail im eigenen Isolate aufbereiten (statisch: der Abschluss darf nichts aus dem Dienst mitnehmen)
Future<MessageContent> _contentInIsolate(MessageSummary s, Uint8List bytes, Map<String, Object?>? rules, bool allowRemote) =>
    Isolate.run(() {
      TrustInfo.setOverlay(rules);
      return MimeUtils.contentOf(s, MimeMessage.parseFromData(bytes), allowRemote: allowRemote);
    });
