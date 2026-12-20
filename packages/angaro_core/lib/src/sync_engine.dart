import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import 'account_session.dart';
import 'mail_store.dart';
import 'mime_utils.dart';
import 'models.dart';
import 'smart.dart';
import 'l10n.dart';

/// Gleicht Server und lokalen Cache ab.
///
/// Strategie (UID-basiert, funktioniert mit jedem IMAP4rev1-Server):
///  * Erstsync: die neuesten [initialWindow] Nachrichten (Header + Flags).
///  * Folgesync: nur UIDs > höchste bekannte UID holen.
///  * Für das bekannte Fenster Flags abgleichen und gelöschte Nachrichten
///    entfernen.
///  * Kleine Nachrichten komplett vorab laden → offline lesbar & durchsuchbar.
class SyncEngine {
  SyncEngine(this._store, {this.initialWindow = 150, this.prefetchCount = 30});

  final MailStore _store;

  /// Von der App gesetzt: wartet, solange die Oberfläche gerade scrollt. Abgleich und Vorabladen
  /// laufen im selben Thread wie die Oberfläche – mitten im Scrollen ließen sie Bilder ausfallen.
  static Future<void> Function()? gate;

  /// Kurz Luft für die Oberfläche (und warten, falls gerade gescrollt wird)
  static Future<void> breathe() => gate?.call() ?? Future<void>.delayed(Duration.zero);

  final int initialWindow;
  final int prefetchCount;

  static final headerFetch = '(UID FLAGS ENVELOPE RFC822.SIZE BODYSTRUCTURE INTERNALDATE '
      'BODY.PEEK[HEADER.FIELDS (${smartHeaderFields.join(' ')})])';

  /// Ordner, die bei jedem Konto-Sync automatisch abgeglichen werden.
  // Spam auch: die Seitenleiste zeigt dort die Zahl der ungelesenen Mails
  static const autoSyncRoles = {FolderRole.inbox, FolderRole.sent, FolderRole.drafts, FolderRole.junk};

  Future<SyncReport> syncAccount(AccountSession session, {bool allFolders = false}) async {
    final report = SyncReport(session.account.id);
    final id = session.account.id;
    try {
      await syncFolderList(session);
    } catch (e) {
      report.errors.add(e.toString());
      return report;
    }
    final folders = _store.folders(id).where((f) => f.selectable);
    final now = DateTime.now();
    for (final folder in folders) {
      final wanted = allFolders ||
          autoSyncRoles.contains(folder.role) ||
          folder.lastSync != null; // vom Nutzer schon geöffnet
      if (!wanted) continue;
      // Andere Ordner als der Posteingang höchstens alle 5 Minuten – jeder Abgleich kostet Rechenzeit
      // im Oberflächen-Thread; geöffnete Ordner gleicht die App ohnehin direkt ab
      if (!allFolders && folder.role != FolderRole.inbox && folder.lastSync != null &&
          now.difference(folder.lastSync!) < const Duration(minutes: 5)) {
        continue;
      }
      try {
        final fresh = await syncFolder(session, folder.path);
        if (folder.role == FolderRole.inbox) report.newInboxMessages.addAll(fresh);
        report.foldersSynced++;
      } catch (e) {
        report.errors.add('${folder.name}: $e');
      }
    }
    return report;
  }

  Future<void> syncFolderList(AccountSession session) => session.run((client) async {
        final boxes = await session.mailboxes(client, refresh: true);
        final folders = boxes
            .map((b) => Folder(
                  accountId: session.account.id,
                  path: b.path,
                  name: b.name, // Anzeige übersetzt Folder.label
                  role: roleOf(b),
                  selectable: !b.isNotSelectable,
                ))
            .toList();
        _store.replaceFolders(session.account.id, folders);
      });

  /// Gleicht einen Ordner ab und liefert die *neu* eingetroffenen Nachrichten.
  Future<List<MessageSummary>> syncFolder(AccountSession session, String path) async {
    final accountId = session.account.id;
    final fresh = <MessageSummary>[];
    await breathe();

    await session.run((client) async {
      final box = await session.select(client, path, force: true);
      var local = _store.folder(accountId, path);
      if (local == null) return;

      if (local.uidValidity != null &&
          box.uidValidity != null &&
          local.uidValidity != box.uidValidity) {
        _store.resetFolder(accountId, path);
        local = _store.folder(accountId, path)!;
      }

      final exists = box.messagesExists;
      if (exists == 0) {
        final known = _store.knownUids(accountId, path);
        _store.deleteMessages(accountId, path, known);
        _store.updateFolderState(accountId, path,
            uidValidity: box.uidValidity, highestUid: 0, lowestUid: 0, total: 0);
        return;
      }

      final isFirstSync = local.highestUid == 0;
      final List<MimeMessage> fetched;
      if (isFirstSync) {
        final start = math.max(1, exists - initialWindow + 1);
        final result = await client.fetchMessages(
            MessageSequence.fromRange(start, exists), headerFetch);
        fetched = result.messages;
      } else {
        final result = await client.uidFetchMessages(
            MessageSequence.fromRangeToLast(local.highestUid + 1, isUidSequence: true),
            headerFetch);
        // "n:*" liefert immer mindestens die letzte Nachricht – filtern.
        fetched = result.messages.where((m) => (m.uid ?? 0) > local!.highestUid).toList();
      }

      await breathe();
      final summaries = fetched
          .where((m) => m.uid != null)
          .map((m) => MimeUtils.summaryFromFetch(accountId, path, m))
          .toList();

      // Flags & Löschungen im bekannten Fenster abgleichen.
      if (!isFirstSync && local.lowestUid > 0) {
        final flagResult = await client.uidFetchMessages(
            MessageSequence.fromRange(local.lowestUid, local.highestUid, isUidSequence: true),
            '(UID FLAGS)');
        await breathe();
        final onServer = <int>{};
        final known = _store.knownFlags(accountId, path);
        final changed = <int, ({bool seen, bool flagged, bool answered})>{};
        for (final m in flagResult.messages) {
          final uid = m.uid;
          if (uid == null) continue;
          onServer.add(uid);
          final k = known[uid];
          if (k != null &&
              (k.seen != m.isSeen || k.flagged != m.isFlagged || k.answered != m.isAnswered)) {
            changed[uid] = (seen: m.isSeen, flagged: m.isFlagged, answered: m.isAnswered);
          }
        }
        // nur im abgefragten Bereich: vorab geholte neuere Mails (fetchOne) nicht als gelöscht werten
        final removed = known.keys.where((uid) => uid <= local!.highestUid && !onServer.contains(uid)).toList();
        _store.deleteMessages(accountId, path, removed);
        _store.setFlagsBulk(accountId, path, changed);
      }

      await breathe();
      // schon vorab geholt (fetchOne, z. B. nach Tippen auf eine Benachrichtigung): nicht noch einmal als neu melden
      final before = summaries.isEmpty
          ? const <int>{}
          : _store.knownUids(accountId, path, minUid: summaries.map((s) => s.uid).reduce(math.min)).toSet();
      _store.upsertMessages(summaries);
      // Mit berechneter Kategorie zurückgeben (für Benachrichtigungen).
      if (!isFirstSync) {
        fresh.addAll(summaries.where((s) => !before.contains(s.uid)).map((s) => _store.message(s.ref) ?? s));
      }

      final allUids = _store.knownUids(accountId, path);
      _store.updateFolderState(
        accountId,
        path,
        uidValidity: box.uidValidity,
        highestUid: allUids.isEmpty ? 0 : allUids.last,
        lowestUid: allUids.isEmpty ? 0 : allUids.first,
        total: exists,
      );
      _store.refreshUnreadCount(accountId, path);
    });

    // Inhalte vorab laden ist Zugabe: scheitert es, dürfen die neuen Mails nicht verloren gehen –
    // sonst sind sie gespeichert, aber niemand erfährt davon (keine Benachrichtigung)
    try {
      await prefetchBodies(session, path);
    } catch (_) {}
    return fresh;
  }

  /// Lädt ältere Nachrichten nach (beim Scrollen ans Listenende).
  Future<int> loadOlder(AccountSession session, String path, {int count = 50}) async {
    final accountId = session.account.id;
    final local = _store.folder(accountId, path);
    if (local == null || local.lowestUid <= 1) return 0;
    var added = 0;
    await session.run((client) async {
      await session.select(client, path);
      final search = await client.uidSearchMessages(
          searchCriteria: 'UID 1:${local.lowestUid - 1}');
      final uids = search.matchingSequence?.toList() ?? const <int>[];
      if (uids.isEmpty) {
        // Nichts Älteres mehr → Untergrenze auf 1 setzen.
        _store.updateFolderState(accountId, path, lowestUid: 1);
        return;
      }
      uids.sort();
      final page = uids.sublist(math.max(0, uids.length - count));
      final result = await client.uidFetchMessages(
          MessageSequence.fromIds(page, isUid: true), headerFetch);
      final summaries = result.messages
          .where((m) => m.uid != null)
          .map((m) => MimeUtils.summaryFromFetch(accountId, path, m))
          .toList();
      _store.upsertMessages(summaries);
      _store.updateFolderState(accountId, path, lowestUid: page.first);
      added = summaries.length;
    });
    return added;
  }

  /// Lädt komplette Inhalte kleiner Nachrichten für Offline-Nutzung.
  Future<void> prefetchBodies(AccountSession session, String path) async {
    final accountId = session.account.id;
    final uids = _store.uidsWithoutBody(accountId, path, limit: prefetchCount);
    if (uids.isEmpty) return;
    await session.run((client) async {
      await session.select(client, path);
      final result = await client.uidFetchMessages(
          MessageSequence.fromIds(uids, isUid: true), '(UID BODY.PEEK[])');
      for (final m in result.messages) {
        final uid = m.uid;
        if (uid == null) continue;
        // je Mail kurz Luft holen: 30 Mails am Stück zerlegen blockierte die Oberfläche fast eine Sekunde
        await breathe();
        storeFullMessage(MessageRef(accountId, path, uid), m);
      }
    });
  }

  /// Genau eine Nachricht sofort holen – Kopfzeilen und Inhalt in einem Abruf (Tippen auf eine
  /// Benachrichtigung, Push im Hintergrund). Der Ordnerstand bleibt unverändert; der nächste Abgleich
  /// übernimmt sie, ohne sie erneut als neu zu melden. `false` = nicht (mehr) auf dem Server.
  Future<bool> fetchOne(AccountSession session, MessageRef ref) async {
    if (_store.message(ref) != null && _store.rawBody(ref) != null) return true;
    // nicht hinter dem Abgleich nach dem Aufwecken anstellen – notfalls eigene Verbindung
    return session.runNow((client, own) async {
      if (own) {
        await client.selectMailboxByPath(ref.folderPath);
      } else {
        await session.select(client, ref.folderPath);
      }
      final result = await client.uidFetchMessage(ref.uid, '(UID FLAGS ENVELOPE RFC822.SIZE BODYSTRUCTURE INTERNALDATE BODY.PEEK[])');
      if (result.messages.isEmpty || result.messages.first.uid == null) return false;
      final m = result.messages.first;
      if (_store.message(ref) == null) _store.upsertMessages([MimeUtils.summaryFromFetch(ref.accountId, ref.folderPath, m)]);
      storeFullMessage(ref, m);
      return true;
    });
  }

  /// Holt eine Nachricht vollständig (vom Cache oder Server).
  Future<MimeMessage> fullMessage(AccountSession session, MessageRef ref) async {
    final raw = _store.rawBody(ref);
    if (raw != null) return MimeMessage.parseFromData(raw);
    return session.run((client) async {
      await session.select(client, ref.folderPath);
      final result = await client.uidFetchMessage(ref.uid, '(UID BODY.PEEK[])');
      if (result.messages.isEmpty) {
        throw StateError('Nachricht wurde auf dem Server nicht gefunden.');
      }
      final m = result.messages.first;
      storeFullMessage(ref, m);
      return m;
    });
  }

  /// [raw]: unveränderte Bytes, falls bekannt (sonst aus [m] erzeugt).
  void storeFullMessage(MessageRef ref, MimeMessage m, {Uint8List? raw}) {
    final receipt = MimeUtils.parseReadReceipt(m);
    if (receipt != null) {
      _store.addReadReceipt(receipt.messageId, reader: receipt.reader, at: m.decodeDate());
    }
    final text = MimeUtils.plainTextOf(m);
    _store.storeBody(
      ref,
      raw ?? mimeBytes(m),
      preview: MimeUtils.previewOf(m),
      searchText: text.length > 20000 ? cutText(text, 20000) : text,
      hasAttachments: m.hasAttachments(),
      asksQuestion: MailClassifier.asksQuestion(text),
    );
  }

  /// enough_mail liefert beim Rendern einer vom Server gelesenen Nachricht
  /// einen "Byte-String" (ein Zeichen = ein Byte). Selbst erzeugte Nachrichten
  /// können echte Unicode-Zeichen enthalten → dann UTF-8.
  static Uint8List mimeBytes(MimeMessage m) {
    final text = m.renderMessage();
    final isByteString = text.codeUnits.every((c) => c < 256);
    return Uint8List.fromList(isByteString ? latin1.encode(text) : utf8.encode(text));
  }

  // ------------------------------------------------------------- Helfer

  static FolderRole roleOf(Mailbox b) {
    if (b.isInbox || b.path.toUpperCase() == 'INBOX') return FolderRole.inbox;
    if (b.isSent) return FolderRole.sent;
    if (b.isDrafts) return FolderRole.drafts;
    if (b.isTrash) return FolderRole.trash;
    if (b.isJunk) return FolderRole.junk;
    if (b.isArchive) return FolderRole.archive;
    return roleFromName(b.name);
  }

  /// Heuristik für Server ohne SPECIAL-USE (deutsch & englisch).
  static FolderRole roleFromName(String name) {
    final n = name.toLowerCase();
    bool any(List<String> words) => words.any((w) => n == w || n.endsWith('.$w') || n.endsWith('/$w'));
    if (any(['sent', 'sent items', 'sent messages', 'gesendet', 'gesendete objekte', 'gesendete elemente'])) {
      return FolderRole.sent;
    }
    if (any(['drafts', 'draft', 'entwürfe', 'entwurf'])) return FolderRole.drafts;
    if (any(['trash', 'deleted', 'deleted items', 'deleted messages', 'papierkorb', 'gelöschte elemente', 'gelöschte objekte', 'bin'])) {
      return FolderRole.trash;
    }
    if (any(['spam', 'junk', 'junk e-mail', 'junk-e-mail', 'bulk mail'])) return FolderRole.junk;
    if (any(['archive', 'archiv', 'all mail', 'alle nachrichten'])) return FolderRole.archive;
    return FolderRole.other;
  }

  /// Anzeigename in der Sprache der App (bei jedem Ordner-Abgleich aktualisiert).
  static String displayName(Mailbox b) {
    final t = CoreText.current;
    return switch (roleOf(b)) {
      FolderRole.inbox => t.inbox,
      FolderRole.sent => t.sent,
      FolderRole.drafts => t.drafts,
      FolderRole.trash => t.trash,
      FolderRole.junk => t.junk,
      FolderRole.archive => b.name.toLowerCase().contains('all') ? t.allMail : t.archive,
      FolderRole.other => b.name,
    };
  }
}
