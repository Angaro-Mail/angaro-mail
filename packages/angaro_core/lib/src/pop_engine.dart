import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import 'connection.dart';
import 'credential_store.dart';
import 'inbox_watcher.dart';
import 'l10n.dart';
import 'mail_store.dart';
import 'mime_utils.dart';
import 'models.dart';
import 'sync_engine.dart';

/// Abruf für POP3-Konten.
///
/// POP3 kennt nur einen Posteingang ohne Ordner und Markierungen. Angaro lädt
/// neue Nachrichten (erkannt an der UIDL) herunter und führt Ordner, Gelesen,
/// Markiert usw. lokal. Je nach Einstellung bleiben die Nachrichten am Server
/// (in Angaro endgültig gelöscht → auch dort gelöscht) oder werden nach dem
/// Abholen gleich vom Server entfernt.
class PopEngine {
  PopEngine(this._store, this._engine, this._connector, this._secret);

  final MailStore _store;
  final SyncEngine _engine;
  final Connector _connector;
  final SecretProvider _secret;

  /// Beim ersten Abruf höchstens so viele (neueste) Nachrichten laden.
  static const firstSyncLimit = 300;

  /// Lokale Ordner eines POP3-Kontos (Anzeige übersetzt über [Folder.label]).
  static const localFolders = [
    ('INBOX', FolderRole.inbox),
    ('Sent', FolderRole.sent),
    ('Drafts', FolderRole.drafts),
    ('Archive', FolderRole.archive),
    ('Trash', FolderRole.trash),
  ];

  void ensureFolders(Account a) {
    final existing = {for (final f in _store.folders(a.id)) f.path};
    if (localFolders.every((f) => existing.contains(f.$1))) return;
    _store.replaceFolders(a.id, [
      for (final f in _store.folders(a.id)) f,
      for (final (path, role) in localFolders)
        if (!existing.contains(path)) Folder(accountId: a.id, path: path, name: path, role: role),
    ]);
  }

  Future<SyncReport> sync(Account a) async {
    ensureFolders(a);
    final report = SyncReport(a.id);
    final secret = await _secret(a);
    if (secret == null) {
      throw MailConnectionException(MailErrorKind.authentication, CoreText.current.noPassword(a.email));
    }
    final pop = await _connector.pop(a, secret);
    try {
      final listings = await pop.uidList();
      final onServer = <String, int>{
        for (final l in listings)
          if (l.uid != null) l.uid!: l.id,
      };
      final known = _store.popUidls(a.id);

      // 1) In Angaro endgültig gelöscht → am Server löschen
      for (final e in known.entries.where((e) => e.value.pendingDelete)) {
        final id = onServer.remove(e.key);
        if (id != null) await pop.delete(id);
        _store.forgetPopUidl(a.id, e.key);
      }

      // 2) Am Server nicht mehr vorhanden → Zuordnung vergessen (lokal bleibt alles)
      for (final uidl in known.keys) {
        if (!onServer.containsKey(uidl)) _store.forgetPopUidl(a.id, uidl);
      }

      // 3) Neue Nachrichten, älteste zuerst
      final fresh = onServer.entries.where((e) => !known.containsKey(e.key)).toList()
        ..sort((x, y) => x.value.compareTo(y.value));
      if (known.isEmpty && fresh.length > firstSyncLimit) {
        // Erster Abruf eines vollen Postfachs: ältere nur merken, nicht laden.
        for (final e in fresh.take(fresh.length - firstSyncLimit)) {
          _store.setPopUidl(a.id, e.key, null, null);
        }
        fresh.removeRange(0, fresh.length - firstSyncLimit);
      }
      for (final e in fresh) {
        final mime = await pop.retrieve(e.value);
        final uid = _store.nextLocalUid(a.id, 'INBOX');
        mime.uid = uid;
        final summary = MimeUtils.summaryFromFetch(a.id, 'INBOX', mime);
        _store.upsertMessages([summary]);
        final ref = MessageRef(a.id, 'INBOX', uid);
        // Der POP3-Client liefert echten Text (UTF-8 dekodiert), keinen Byte-String.
        _engine.storeFullMessage(ref, mime, raw: Uint8List.fromList(utf8.encode(mime.renderMessage())));
        report.newInboxMessages.add(_store.message(ref) ?? summary);
        if (a.popKeepOnServer) {
          _store.setPopUidl(a.id, e.key, 'INBOX', uid);
        } else {
          await pop.delete(e.value);
        }
      }
      _store.updateFolderState(a.id, 'INBOX', total: _store.messages(a.id, 'INBOX', limit: 1 << 30).length);
      _store.refreshUnreadCount(a.id, 'INBOX');
      report.foldersSynced = 1;
      await pop.quit();
    } finally {
      unawaited(pop.disconnect().then((_) {}, onError: (_) {}));
    }
    return report;
  }

  /// Nachricht lokal ablegen (z. B. Kopie im Gesendet-Ordner).
  MessageRef storeLocal(Account a, String path, MimeMessage mime, {bool seen = true}) {
    final uid = _store.nextLocalUid(a.id, path);
    mime.uid = uid;
    if (seen) mime.isSeen = true;
    final summary = MimeUtils.summaryFromFetch(a.id, path, mime);
    _store.upsertMessages([summary]);
    final ref = MessageRef(a.id, path, uid);
    _engine.storeFullMessage(ref, mime);
    return ref;
  }
}

/// Fragt POP3-Postfächer regelmäßig ab, solange die App läuft (POP3 kennt
/// kein Push wie IMAP IDLE).
class PopPoller implements MailWatcher {
  PopPoller(this.onTick, {this.interval = const Duration(minutes: 3)});

  final Future<void> Function() onTick;
  final Duration interval;
  Timer? _timer;
  bool _busy = false;

  @override
  void start() {
    _timer ??= Timer.periodic(interval, (_) async {
      if (_busy) return;
      _busy = true;
      try {
        await onTick();
      } catch (_) {
      } finally {
        _busy = false;
      }
    });
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }
}
