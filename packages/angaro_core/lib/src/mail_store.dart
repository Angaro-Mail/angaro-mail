import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'mime_utils.dart';
import 'models.dart';
import 'smart.dart';

/// Was sich im Speicher geändert hat – die UI hört darauf und lädt neu.
class StoreChange {
  const StoreChange({this.accountId, this.folderPath, this.accountsChanged = false, this.docs});

  final String? accountId;
  final String? folderPath;
  final bool accountsChanged;

  /// Geänderte Dokument-Sammlung (z. B. 'contacts').
  final String? docs;
}

/// Lokaler Cache: Konten, Ordner, Nachrichten, Inhalte (offline) + Volltextsuche.
class MailStore {
  MailStore._(this._db) {
    _migrate();
  }

  /// Öffnet (oder erstellt) die Datenbank unter [path].
  factory MailStore.open(String path) => MailStore._(sqlite3.open(path));

  /// Für Tests.
  factory MailStore.inMemory() => MailStore._(sqlite3.openInMemory());

  final Database _db;
  final _changes = StreamController<StoreChange>.broadcast();
  late final bool hasFts;

  Stream<StoreChange> get changes => _changes.stream;

  /// Nachrichten, deren Benachrichtigung nicht mehr gebraucht wird: gelöscht, verschoben oder gelesen –
  /// egal ob hier, auf einem anderen Gerät oder im Webmailer (kommt beim Abgleich an).
  final _retracted = StreamController<List<MessageRef>>.broadcast();
  Stream<List<MessageRef>> get retracted => _retracted.stream;
  void _retract(String accountId, String folderPath, Iterable<int> uids) {
    final refs = [for (final u in uids) MessageRef(accountId, folderPath, u)];
    if (refs.isNotEmpty && _retracted.hasListener) _retracted.add(refs);
  }

  static const _schemaVersion = 4;

  void _migrate() {
    _db.execute('PRAGMA journal_mode = WAL;');
    // Abgleich läuft mit eigener Verbindung in einem zweiten Isolate: kurz warten statt „database is locked“
    _db.execute('PRAGMA busy_timeout = 4000;');
    _db.execute('PRAGMA foreign_keys = ON;');
    final version = _db.userVersion;
    if (version < 1) {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS accounts (
          id TEXT PRIMARY KEY,
          email TEXT NOT NULL,
          display_name TEXT NOT NULL,
          user_name TEXT NOT NULL,
          imap TEXT NOT NULL,
          smtp TEXT NOT NULL,
          color INTEGER NOT NULL,
          signature TEXT,
          sort_order INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS folders (
          account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
          path TEXT NOT NULL,
          name TEXT NOT NULL,
          role TEXT NOT NULL,
          unread INTEGER NOT NULL DEFAULT 0,
          total INTEGER NOT NULL DEFAULT 0,
          uid_validity INTEGER,
          highest_uid INTEGER NOT NULL DEFAULT 0,
          lowest_uid INTEGER NOT NULL DEFAULT 0,
          selectable INTEGER NOT NULL DEFAULT 1,
          last_sync INTEGER,
          PRIMARY KEY (account_id, path)
        );
        CREATE TABLE IF NOT EXISTS messages (
          account_id TEXT NOT NULL,
          folder_path TEXT NOT NULL,
          uid INTEGER NOT NULL,
          message_id TEXT,
          subject TEXT NOT NULL,
          from_addr TEXT NOT NULL,
          to_addr TEXT NOT NULL,
          cc_addr TEXT NOT NULL,
          date INTEGER NOT NULL,
          preview TEXT NOT NULL DEFAULT '',
          seen INTEGER NOT NULL DEFAULT 0,
          flagged INTEGER NOT NULL DEFAULT 0,
          answered INTEGER NOT NULL DEFAULT 0,
          has_attachments INTEGER NOT NULL DEFAULT 0,
          size INTEGER NOT NULL DEFAULT 0,
          raw BLOB,
          from_email TEXT NOT NULL DEFAULT '',
          signal INTEGER NOT NULL DEFAULT 0,
          list_unsub TEXT,
          list_unsub_post TEXT,
          in_reply_to TEXT,
          refs TEXT NOT NULL DEFAULT '',
          sort_date INTEGER NOT NULL DEFAULT 0,
          asks_question INTEGER,
          mdn_requested INTEGER NOT NULL DEFAULT 0,
          mdn_sent INTEGER NOT NULL DEFAULT 0,
          auth_head TEXT,
          PRIMARY KEY (account_id, folder_path, uid),
          FOREIGN KEY (account_id, folder_path)
            REFERENCES folders(account_id, path) ON DELETE CASCADE
        );
        CREATE INDEX IF NOT EXISTS idx_messages_date ON messages(sort_date DESC);
        CREATE INDEX IF NOT EXISTS idx_messages_folder
          ON messages(account_id, folder_path, sort_date DESC);
        CREATE INDEX IF NOT EXISTS idx_messages_from ON messages(from_email);
        CREATE INDEX IF NOT EXISTS idx_messages_msgid ON messages(message_id);

        -- Adressen, an die der Nutzer selbst geschrieben hat → "Personen"
        CREATE TABLE IF NOT EXISTS correspondents (
          email TEXT PRIMARY KEY,
          sent_count INTEGER NOT NULL DEFAULT 0,
          last_sent INTEGER
        );
        -- Manuelle Einordnung eines Absenders + Abmeldestatus
        CREATE TABLE IF NOT EXISTS sender_rules (
          email TEXT PRIMARY KEY,
          category INTEGER,
          unsubscribed_at INTEGER
        );
        -- Message-IDs, auf die bereits jemand geantwortet hat
        CREATE TABLE IF NOT EXISTS thread_replies (
          message_id TEXT PRIMARY KEY,
          replied_at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS followup_dismissed (
          message_id TEXT PRIMARY KEY
        );
        -- Abgeglichene Dokumente: Kontakte, Vorlagen, Signaturen, geplante Mails, Einstellungen
        CREATE TABLE IF NOT EXISTS docs (
          collection TEXT NOT NULL,
          id TEXT NOT NULL,
          data TEXT NOT NULL,
          modified_at INTEGER NOT NULL,
          PRIMARY KEY (collection, id)
        );
        CREATE TABLE IF NOT EXISTS address_book_emails (
          email TEXT NOT NULL,
          contact_id TEXT NOT NULL,
          PRIMARY KEY (email, contact_id)
        );
        CREATE TABLE IF NOT EXISTS read_receipts (
          message_id TEXT PRIMARY KEY,
          reader TEXT,
          read_at INTEGER NOT NULL
        );
        -- Offline: Aktionen (gelesen, markiert, verschieben, löschen), die noch zum Mailserver müssen
        CREATE TABLE IF NOT EXISTS offline_ops (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          account_id TEXT NOT NULL,
          kind TEXT NOT NULL,
          folder TEXT NOT NULL,
          uid INTEGER NOT NULL,
          target TEXT,
          created_at INTEGER NOT NULL
        );
        -- Offline: fertige Mails, die gesendet werden, sobald wieder Netz da ist
        CREATE TABLE IF NOT EXISTS offline_outbox (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          account_id TEXT NOT NULL,
          mime BLOB NOT NULL,
          recipients TEXT NOT NULL,
          created_at INTEGER NOT NULL
        );
        -- Lokale Änderungen, die noch zu Angaro Cloud müssen
        CREATE TABLE IF NOT EXISTS sync_outbox (
          collection TEXT NOT NULL,
          local_key TEXT NOT NULL,
          modified_at INTEGER NOT NULL,
          PRIMARY KEY (collection, local_key)
        );
        CREATE TABLE IF NOT EXISTS kv (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS snoozes (
          account_id TEXT NOT NULL,
          folder_path TEXT NOT NULL,
          uid INTEGER NOT NULL,
          until INTEGER NOT NULL,
          PRIMARY KEY (account_id, folder_path, uid)
        );
      ''');
    }
    if (version < 2) {
      // POP3 und „Mit Google/Microsoft anmelden“
      for (final col in [
        "protocol TEXT NOT NULL DEFAULT 'imap'",
        "auth TEXT NOT NULL DEFAULT 'password'",
        'pop_keep INTEGER NOT NULL DEFAULT 1',
        'provider TEXT',
      ]) {
        try {
          _db.execute('ALTER TABLE accounts ADD COLUMN $col');
        } on SqliteException {
          // Spalte existiert schon
        }
      }
      _db.execute('''
        -- POP3: welche Server-Nachricht (UIDL) zu welcher lokalen Nachricht gehört
        CREATE TABLE IF NOT EXISTS pop_uidl (
          account_id TEXT NOT NULL,
          uidl TEXT NOT NULL,
          folder_path TEXT,
          uid INTEGER,
          pending_delete INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (account_id, uidl)
        );
      ''');
    }
    if (version < 3) {
      // Safety Check in der Liste: Kopfzeilen der Absender-Prüfung
      try {
        _db.execute('ALTER TABLE messages ADD COLUMN auth_head TEXT');
      } on SqliteException {
        // Spalte existiert schon
      }
    }
    if (version < 4) {
      // „E-Mail nutzen“ aus: Konto nur für Kalender und Kontakte
      try {
        _db.execute('ALTER TABLE accounts ADD COLUMN mail_off INTEGER NOT NULL DEFAULT 0');
      } on SqliteException {
        // Spalte existiert schon
      }
    }
    _db.userVersion = _schemaVersion;

    // Volltextsuche (FTS5). Fällt auf LIKE zurück, falls nicht verfügbar.
    try {
      _db.execute('''
        CREATE VIRTUAL TABLE IF NOT EXISTS message_fts USING fts5(
          account_id UNINDEXED, folder_path UNINDEXED, uid UNINDEXED,
          subject, sender, body, tokenize = 'unicode61 remove_diacritics 2'
        );
      ''');
      hasFts = true;
    } on SqliteException {
      hasFts = false;
    }
  }

  void _notify(StoreChange change) {
    if (!_changes.isClosed) _changes.add(change);
  }

  /// Änderung durch die zweite Verbindung (Abgleich im eigenen Isolate): Zwischenspeicher leeren
  /// und wie eine eigene Änderung melden
  void applyExternalChange(StoreChange change) {
    _docCache.clear();
    _roles.clear();
    _notify(change);
  }

  void applyExternalRetract(List<MessageRef> refs) {
    if (refs.isNotEmpty && _retracted.hasListener && !_retracted.isClosed) _retracted.add(refs);
  }

  void applyExternalLocalChange(String collection, String localKey) {
    if (!_localChanges.isClosed) _localChanges.add((collection, localKey));
  }

  T transaction<T>(T Function() action) {
    _db.execute('BEGIN');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---------------------------------------------------------------- Konten

  /// Alphabetisch nach Adresse – gleiche Reihenfolge wie im Webmailer
  List<Account> accounts() => _db
      .select('SELECT * FROM accounts ORDER BY lower(email)')
      .map(_accountFromRow)
      .toList();

  Account? account(String id) {
    final rows = _db.select('SELECT * FROM accounts WHERE id = ?', [id]);
    return rows.isEmpty ? null : _accountFromRow(rows.first);
  }

  Account? accountByEmail(String email) {
    for (final a in accounts()) {
      if (a.email.toLowerCase() == email.toLowerCase()) return a;
    }
    return null;
  }

  /// [fromSync]: Änderung kommt aus Angaro Cloud → nicht zurückschicken.
  void saveAccount(Account a, {bool fromSync = false}) {
    final before = account(a.id);
    _db.execute('''
      INSERT INTO accounts (id, email, display_name, user_name, imap, smtp, color, signature, sort_order,
        protocol, auth, pop_keep, provider, mail_off)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        display_name = excluded.display_name, user_name = excluded.user_name,
        imap = excluded.imap, smtp = excluded.smtp, color = excluded.color,
        signature = excluded.signature, sort_order = excluded.sort_order,
        protocol = excluded.protocol, auth = excluded.auth, pop_keep = excluded.pop_keep,
        provider = excluded.provider, mail_off = excluded.mail_off
    ''', [
      a.id,
      a.email,
      a.displayName,
      a.userName,
      jsonEncode(a.imap.toJson()),
      jsonEncode(a.smtp.toJson()),
      a.colorValue,
      a.signature,
      a.sortOrder,
      a.protocol.name,
      a.auth.name,
      a.popKeepOnServer ? 1 : 0,
      a.provider,
      a.mailOff ? 1 : 0,
    ]);
    // Nur die Reihenfolge geändert → nichts abzugleichen (bleibt pro Gerät).
    if (!fromSync && (before == null || !_sameAccountSettings(before, a))) markAccountForSync(a.email);
    _notify(StoreChange(accountId: a.id, accountsChanged: true));
  }

  static bool _sameAccountSettings(Account x, Account y) =>
      x.protocol == y.protocol &&
      x.auth == y.auth &&
      x.popKeepOnServer == y.popKeepOnServer &&
      x.mailOff == y.mailOff &&
      x.displayName == y.displayName &&
      x.userName == y.userName &&
      jsonEncode(x.imap.toJson()) == jsonEncode(y.imap.toJson()) &&
      jsonEncode(x.smtp.toJson()) == jsonEncode(y.smtp.toJson()) &&
      x.colorValue == y.colorValue &&
      x.signature == y.signature;

  /// Mail-Konten (inkl. Passwort, Ende-zu-Ende verschlüsselt) über das
  /// Angaro-Konto abgleichen? Gilt pro Gerät, Standard: ja.
  bool get accountSyncEnabled => kvGet('cloud.syncAccounts') != 'false';

  /// Ausschalten zieht die Konten dieses Geräts aus der Cloud zurück
  /// (die anderen Geräte behalten sie), Einschalten lädt sie wieder hoch.
  set accountSyncEnabled(bool on) {
    kvSet('cloud.syncAccounts', on ? 'true' : 'false');
    for (final a in accounts()) {
      _localChange('mail_accounts', a.email.toLowerCase());
    }
  }

  /// Konto zum Abgleich vormerken (z. B. nach einer Passwortänderung).
  void markAccountForSync(String email) {
    if (accountSyncEnabled) _localChange('mail_accounts', email.toLowerCase());
  }

  /// Gespeicherte Mails und Ordner eines Kontos entfernen, das Konto selbst bleibt („E-Mail nutzen“ aus)
  void clearMailData(String id) {
    transaction(() {
      if (hasFts) _db.execute('DELETE FROM message_fts WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM snoozes WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM pop_uidl WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM folders WHERE account_id = ?', [id]);
      _roles.clear();
    });
    _notify(StoreChange(accountId: id, accountsChanged: true));
  }

  void deleteAccount(String id, {bool fromSync = false}) {
    final a = account(id);
    if (a != null && !fromSync) markAccountForSync(a.email);
    transaction(() {
      if (hasFts) {
        _db.execute('DELETE FROM message_fts WHERE account_id = ?', [id]);
      }
      _db.execute('DELETE FROM snoozes WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM pop_uidl WHERE account_id = ?', [id]);
      _roles.clear();
      _db.execute('DELETE FROM accounts WHERE id = ?', [id]);
    });
    _notify(StoreChange(accountId: id, accountsChanged: true));
  }

  Account _accountFromRow(Row r) => Account(
        id: r['id'] as String,
        email: r['email'] as String,
        displayName: r['display_name'] as String,
        userName: r['user_name'] as String,
        imap: ServerSettings.fromJson(
            jsonDecode(r['imap'] as String) as Map<String, Object?>),
        smtp: ServerSettings.fromJson(
            jsonDecode(r['smtp'] as String) as Map<String, Object?>),
        colorValue: r['color'] as int,
        signature: r['signature'] as String?,
        sortOrder: r['sort_order'] as int,
        protocol: IncomingProtocol.fromName(r['protocol'] as String?),
        auth: AuthMethod.fromName(r['auth'] as String?),
        popKeepOnServer: (r['pop_keep'] as int? ?? 1) == 1,
        provider: r['provider'] as String?,
        mailOff: (r['mail_off'] as int? ?? 0) == 1,
      );

  // ---------------------------------------------------------------- Ordner

  List<Folder> folders(String accountId) => _db
      .select('''SELECT f.*, d.data AS custom_name FROM folders f
        LEFT JOIN accounts a ON a.id = f.account_id
        LEFT JOIN docs d ON d.collection = 'folder_names' AND d.id = lower(a.email) || char(31) || f.path
        WHERE f.account_id = ? ORDER BY f.path''',
          [accountId])
      .map(_folderFromRow)
      .toList()
    ..sort(_compareFolders);

  /// Rolle eines Ordners aus dem Speicher (ohne Datenbank-Abfrage). Die Mail-Liste fragt das für
  /// jede Zeile beim Hineinscrollen ab – eine SQL-Abfrage je Zeile hat das Scrollen stocken lassen.
  final _roles = <String, FolderRole?>{};
  FolderRole? folderRole(String accountId, String path) =>
      _roles.putIfAbsent('$accountId\u0000$path', () {
        final rows = _db.select('SELECT role FROM folders WHERE account_id = ? AND path = ?', [accountId, path]);
        return rows.isEmpty ? null : folderRoleFromName(rows.first['role'] as String);
      });

  Folder? folder(String accountId, String path) {
    final rows = _db.select(
        '''SELECT f.*, d.data AS custom_name FROM folders f
        LEFT JOIN accounts a ON a.id = f.account_id
        LEFT JOIN docs d ON d.collection = 'folder_names' AND d.id = lower(a.email) || char(31) || f.path
        WHERE f.account_id = ? AND f.path = ?''',
        [accountId, path]);
    return rows.isEmpty ? null : _folderFromRow(rows.first);
  }

  Folder? folderByRole(String accountId, FolderRole role) {
    final rows = _db.select(
        '''SELECT f.*, d.data AS custom_name FROM folders f
        LEFT JOIN accounts a ON a.id = f.account_id
        LEFT JOIN docs d ON d.collection = 'folder_names' AND d.id = lower(a.email) || char(31) || f.path
        WHERE f.account_id = ? AND f.role = ? LIMIT 1''',
        [accountId, role.name]);
    return rows.isEmpty ? null : _folderFromRow(rows.first);
  }

  static int _compareFolders(Folder a, Folder b) {
    const order = [
      FolderRole.inbox,
      FolderRole.drafts,
      FolderRole.sent,
      FolderRole.archive,
      FolderRole.junk,
      FolderRole.trash,
      FolderRole.other,
    ];
    final c = order.indexOf(a.role).compareTo(order.indexOf(b.role));
    return c != 0 ? c : _sortKey(a.path).compareTo(_sortKey(b.path));
  }

  /// Wie im Webmailer: Groß/klein egal, Umlaute wie ihr Grundbuchstabe (Ägypten vor Curacao)
  static String _sortKey(String s) {
    const map = {'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss', 'à': 'a', 'á': 'a', 'â': 'a', 'é': 'e', 'è': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'ú': 'u', 'ù': 'u', 'ç': 'c', 'ñ': 'n', 'å': 'a', 'ø': 'o', 'æ': 'ae'};
    final lower = s.toLowerCase();
    final b = StringBuffer();
    for (final ch in lower.split('')) {
      b.write(map[ch] ?? ch);
    }
    return b.toString();
  }

  /// Gleicht die Ordnerliste mit dem Server ab: neue anlegen, fehlende löschen.
  void replaceFolders(String accountId, List<Folder> serverFolders) {
    _roles.clear();
    transaction(() {
      final existing = {for (final f in folders(accountId)) f.path};
      final incoming = {for (final f in serverFolders) f.path};
      for (final path in existing.difference(incoming)) {
        _deleteFolderMessagesFts(accountId, path);
        _db.execute('DELETE FROM folders WHERE account_id = ? AND path = ?',
            [accountId, path]);
      }
      for (final f in serverFolders) {
        _db.execute('''
          INSERT INTO folders (account_id, path, name, role, selectable)
          VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(account_id, path) DO UPDATE SET
            name = excluded.name, role = excluded.role, selectable = excluded.selectable
        ''', [accountId, f.path, f.name, f.role.name, f.selectable ? 1 : 0]);
      }
    });
    _notify(StoreChange(accountId: accountId));
  }

  void updateFolderState(
    String accountId,
    String path, {
    int? uidValidity,
    int? highestUid,
    int? lowestUid,
    int? total,
  }) {
    _db.execute('''
      UPDATE folders SET
        uid_validity = COALESCE(?, uid_validity),
        highest_uid = COALESCE(?, highest_uid),
        lowest_uid = COALESCE(?, lowest_uid),
        total = COALESCE(?, total),
        last_sync = ?
      WHERE account_id = ? AND path = ?
    ''', [
      uidValidity,
      highestUid,
      lowestUid,
      total,
      DateTime.now().millisecondsSinceEpoch,
      accountId,
      path,
    ]);
    // Gesamtzahl geändert (z. B. Ordner geleert) → Anzeige „n Mails“ sofort aktualisieren
    if (total != null) _notify(StoreChange(accountId: accountId, folderPath: path));
  }

  /// Berechnet Ungelesen-Zähler aus dem Cache neu.
  void refreshUnreadCount(String accountId, String path) {
    _db.execute('''
      UPDATE folders SET unread = (
        SELECT COUNT(*) FROM messages
        WHERE account_id = ? AND folder_path = ? AND seen = 0
      ) WHERE account_id = ? AND path = ?
    ''', [accountId, path, accountId, path]);
    _notify(StoreChange(accountId: accountId, folderPath: path));
  }

  /// Wird bei geänderter UIDVALIDITY aufgerufen: alle Nachrichten verwerfen.
  void resetFolder(String accountId, String path) {
    transaction(() {
      _deleteFolderMessagesFts(accountId, path);
      _db.execute(
          'DELETE FROM messages WHERE account_id = ? AND folder_path = ?',
          [accountId, path]);
      _db.execute('''
        UPDATE folders SET highest_uid = 0, lowest_uid = 0, unread = 0, total = 0
        WHERE account_id = ? AND path = ?
      ''', [accountId, path]);
    });
    _notify(StoreChange(accountId: accountId, folderPath: path));
  }

  void _deleteFolderMessagesFts(String accountId, String path) {
    _db.execute('DELETE FROM snoozes WHERE account_id = ? AND folder_path = ?',
        [accountId, path]);
    if (!hasFts) return;
    _db.execute(
        'DELETE FROM message_fts WHERE account_id = ? AND folder_path = ?',
        [accountId, path]);
  }

  Folder _folderFromRow(Row r) => Folder(
        accountId: r['account_id'] as String,
        path: r['path'] as String,
        name: r['name'] as String,
        role: folderRoleFromName(r['role'] as String),
        unreadCount: r['unread'] as int,
        totalCount: r['total'] as int,
        uidValidity: r['uid_validity'] as int?,
        highestUid: r['highest_uid'] as int,
        lowestUid: r['lowest_uid'] as int,
        selectable: (r['selectable'] as int) == 1,
        lastSync: r['last_sync'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(r['last_sync'] as int),
        customName: _customName(r),
      );

  static String? _customName(Row r) {
    if (!r.containsKey('custom_name') || r['custom_name'] == null) return null;
    return (jsonDecode(r['custom_name'] as String) as Map)['name'] as String?;
  }

  /// Eigener Anzeigename für einen Ordner (null/leer = Standardname).
  /// Wird über das Angaro-Konto auf alle Geräte und in den Webmailer übertragen.
  void setFolderName(String accountId, String path, String? name) {
    final a = account(accountId);
    if (a == null) return;
    final key = folderNameKey(a.email, path);
    final clean = name?.trim();
    if (clean == null || clean.isEmpty) {
      if (doc('folder_names', key) != null) deleteDoc('folder_names', key);
    } else {
      putDoc('folder_names', key, {'email': a.email.toLowerCase(), 'path': path, 'name': clean});
    }
    _notify(StoreChange(accountId: accountId, folderPath: path));
  }

  /// Ordner wurde am Server umbenannt: lokale Nachrichten mitnehmen statt neu laden.
  void renameFolderPath(String accountId, String oldPath, String newPath, String newName) {
    if (oldPath == newPath || folder(accountId, oldPath) == null) return;
    transaction(() {
      final subs = [
        for (final f in folders(accountId))
          if (f.path.startsWith('$oldPath/') || f.path.startsWith('$oldPath.')) f,
      ];
      _moveFolder(accountId, oldPath, newPath, newName);
      for (final f in subs) {
        _moveFolder(accountId, f.path, newPath + f.path.substring(oldPath.length), f.name);
      }
    });
    _notify(StoreChange(accountId: accountId, folderPath: newPath));
  }

  void _moveFolder(String accountId, String from, String to, String name) {
    _roles.clear();
    _db.execute('''
      INSERT OR REPLACE INTO folders (account_id, path, name, role, unread, total, uid_validity,
        highest_uid, lowest_uid, selectable, last_sync)
      SELECT account_id, ?, ?, role, unread, total, uid_validity, highest_uid, lowest_uid, selectable, last_sync
      FROM folders WHERE account_id = ? AND path = ?
    ''', [to, name, accountId, from]);
    _movePath(accountId, from, to);
    _db.execute('DELETE FROM folders WHERE account_id = ? AND path = ?', [accountId, from]);
  }

  void _movePath(String accountId, String from, String to) {
    for (final table in ['messages', 'snoozes', if (hasFts) 'message_fts']) {
      _db.execute('UPDATE $table SET folder_path = ? WHERE account_id = ? AND folder_path = ?', [to, accountId, from]);
    }
  }

  // ------------------------------------------------------------ Nachrichten

  /// Spalten für Listen (ohne den großen raw-Inhalt) inkl. berechneter
  /// Kategorie und Später-Zeitpunkt. Erwartet Alias `m` für messages.
  static const _columns = '''
    m.account_id, m.folder_path, m.uid, m.message_id, m.subject, m.from_addr,
    m.to_addr, m.cc_addr, m.date, m.preview, m.seen, m.flagged, m.answered,
    m.has_attachments, m.size, m.raw IS NOT NULL AS has_body, m.signal,
    m.list_unsub, m.list_unsub_post, m.in_reply_to, m.refs, sz.until AS snoozed_until,
    m.mdn_requested, m.mdn_sent, rr.read_at, m.auth_head,
    CASE
      WHEN m.signal = 3 THEN 1
      WHEN r.category IS NOT NULL THEN r.category
      WHEN ab.email IS NOT NULL THEN 0
      WHEN m.signal = 2 THEN 2
      WHEN c.email IS NOT NULL THEN 0
      WHEN m.signal = 1 THEN 1
      ELSE 0
    END AS category
  ''';

  static const _joins = '''
    LEFT JOIN sender_rules r ON r.email = m.from_email
    LEFT JOIN correspondents c ON c.email = m.from_email
    LEFT JOIN (SELECT DISTINCT email FROM address_book_emails) ab ON ab.email = m.from_email
    LEFT JOIN read_receipts rr ON rr.message_id = m.message_id
    LEFT JOIN snoozes sz ON sz.account_id = m.account_id
      AND sz.folder_path = m.folder_path AND sz.uid = m.uid
  ''';

  /// Bedingung "nicht auf Später verschoben".
  static const _notSnoozed = '(sz.until IS NULL OR sz.until <= ?)';

  int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Speichert/aktualisiert Nachrichten-Header. Flags werden überschrieben,
  /// bereits geladene Inhalte (raw) und das Sortierdatum bleiben erhalten.
  void upsertMessages(List<MessageSummary> messages) {
    if (messages.isEmpty) return;
    final first = messages.first;
    final role = folder(first.accountId, first.folderPath)?.role;
    transaction(() {
      final stmt = _db.prepare('''
        INSERT INTO messages (account_id, folder_path, uid, message_id, subject,
          from_addr, to_addr, cc_addr, date, preview, seen, flagged, answered,
          has_attachments, size, from_email, signal, list_unsub, list_unsub_post,
          in_reply_to, refs, sort_date, mdn_requested, mdn_sent, auth_head)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, folder_path, uid) DO UPDATE SET
          seen = excluded.seen, flagged = excluded.flagged,
          auth_head = COALESCE(excluded.auth_head, auth_head),
          answered = excluded.answered, mdn_sent = MAX(mdn_sent, excluded.mdn_sent)
      ''');
      final reply = _db.prepare(
          'INSERT OR IGNORE INTO thread_replies (message_id, replied_at) VALUES (?, ?)');
      final exists = _db.prepare(
          'SELECT 1 FROM messages WHERE account_id = ? AND folder_path = ? AND uid = ?');
      final contact = _db.prepare('''
        INSERT INTO correspondents (email, sent_count, last_sent) VALUES (?, 1, ?)
        ON CONFLICT(email) DO UPDATE SET sent_count = sent_count + 1,
          last_sent = MAX(COALESCE(last_sent, 0), excluded.last_sent)
      ''');
      try {
        for (final m in messages) {
          final date = m.date.millisecondsSinceEpoch;
          final isNew = exists.select([m.accountId, m.folderPath, m.uid]).isEmpty;
          stmt.execute([
            m.accountId,
            m.folderPath,
            m.uid,
            m.messageId,
            m.subject,
            Address.encodeList([m.from]),
            Address.encodeList(m.to),
            Address.encodeList(m.cc),
            date,
            m.preview,
            m.isSeen ? 1 : 0,
            m.isFlagged ? 1 : 0,
            m.isAnswered ? 1 : 0,
            m.hasAttachments ? 1 : 0,
            m.size,
            m.from.email.toLowerCase(),
            m.signal.index,
            m.listUnsubscribe,
            m.listUnsubscribePost,
            m.inReplyTo,
            m.references.join(' '),
            date,
            m.readReceiptRequested ? 1 : 0,
            m.readReceiptHandled ? 1 : 0,
            m.authHead,
          ]);
          if (role == FolderRole.sent) {
            // Wem der Nutzer schreibt, ist ein Mensch.
            if (isNew) {
              for (final a in {...m.to, ...m.cc}) {
                contact.execute([a.email.toLowerCase(), date]);
              }
            }
          } else {
            // Antworten anderer erledigen "Wartet auf Antwort".
            for (final id in {if (m.inReplyTo != null) m.inReplyTo!, ...m.references}) {
              reply.execute([id, date]);
            }
          }
        }
      } finally {
        stmt.close();
        exists.close();
        reply.close();
        contact.close();
      }
    });
    refreshUnreadCount(first.accountId, first.folderPath);
  }

  /// Speichert den vollständigen MIME-Inhalt (für Offline-Lesen & Suche).
  void storeBody(MessageRef ref, Uint8List raw,
      {required String preview,
      required String searchText,
      bool? hasAttachments,
      bool? asksQuestion}) {
    transaction(() {
      _db.execute('''
        UPDATE messages SET raw = ?, preview = ?,
          has_attachments = COALESCE(?, has_attachments),
          asks_question = COALESCE(?, asks_question)
        WHERE account_id = ? AND folder_path = ? AND uid = ?
      ''', [
        raw,
        preview,
        hasAttachments == null ? null : (hasAttachments ? 1 : 0),
        asksQuestion == null ? null : (asksQuestion ? 1 : 0),
        ref.accountId,
        ref.folderPath,
        ref.uid,
      ]);
      if (hasFts) {
        final rows = _db.select('''
          SELECT subject, from_addr FROM messages
          WHERE account_id = ? AND folder_path = ? AND uid = ?
        ''', [ref.accountId, ref.folderPath, ref.uid]);
        if (rows.isNotEmpty) {
          final sender = Address.decodeList(rows.first['from_addr'] as String)
              .map((a) => '${a.name ?? ''} ${a.email}')
              .join(' ');
          _db.execute('''
            DELETE FROM message_fts WHERE account_id = ? AND folder_path = ? AND uid = ?
          ''', [ref.accountId, ref.folderPath, ref.uid]);
          _db.execute('''
            INSERT INTO message_fts (account_id, folder_path, uid, subject, sender, body)
            VALUES (?, ?, ?, ?, ?, ?)
          ''', [
            ref.accountId,
            ref.folderPath,
            ref.uid,
            rows.first['subject'],
            sender,
            searchText,
          ]);
        }
      }
    });
    _notify(StoreChange(accountId: ref.accountId, folderPath: ref.folderPath));
  }

  /// Roher MIME-Inhalt als Bytes (so wie vom Server geliefert).
  Uint8List? rawBody(MessageRef ref) {
    final rows = _db.select('''
      SELECT raw FROM messages WHERE account_id = ? AND folder_path = ? AND uid = ?
    ''', [ref.accountId, ref.folderPath, ref.uid]);
    if (rows.isEmpty) return null;
    final v = rows.first['raw'];
    if (v == null) return null;
    if (v is Uint8List) return v;
    if (v is String) return Uint8List.fromList(utf8.encode(v));
    return Uint8List.fromList(v as List<int>);
  }

  MessageSummary? message(MessageRef ref) {
    final rows = _db.select('''
      SELECT $_columns FROM messages m $_joins
      WHERE m.account_id = ? AND m.folder_path = ? AND m.uid = ?
    ''', [ref.accountId, ref.folderPath, ref.uid]);
    return rows.isEmpty ? null : _messageFromRow(rows.first);
  }

  /// Nachricht eines Ordners über ihre Message-ID (z. B. für angepinnte Mails).
  MessageSummary? messageByMessageId(String accountId, String folderPath, String messageId) {
    final rows = _db.select('''
      SELECT $_columns FROM messages m $_joins
      WHERE m.account_id = ? AND m.folder_path = ? AND m.message_id = ?
      ORDER BY m.uid DESC LIMIT 1
    ''', [accountId, folderPath, messageId]);
    return rows.isEmpty ? null : _messageFromRow(rows.first);
  }

  /// Nachrichten eines Ordners (ohne verschobene), optional nur ein Bereich.
  /// Safety Check „Erstkontakt“: bisherige Mails von dieser Adresse (alle Konten, ohne die geöffnete) plus selbst gesendete
  ({int count, int? first}) senderHistory(String email, {MessageRef? skip}) {
    final e = email.trim().toLowerCase();
    final r = _db.select(
        'SELECT COUNT(*) AS n, MIN(date) AS first FROM messages WHERE from_email = ? AND NOT (account_id = ? AND folder_path = ? AND uid = ?)',
        [e, skip?.accountId ?? '', skip?.folderPath ?? '', skip?.uid ?? -1]).first;
    final sent = _db.select('SELECT sent_count FROM correspondents WHERE email = ?', [e]);
    final n = (r['n'] as int? ?? 0) + (sent.isEmpty ? 0 : sent.first['sent_count'] as int? ?? 0);
    return (count: n, first: r['first'] as int?);
  }

  List<MessageSummary> messages(String accountId, String folderPath,
      {MailCategory? category, int limit = 100, int offset = 0, bool flagged = false}) {
    final catFilter = category == null ? '' : 'AND category = ${category.index}';
    return _db
        .select('''
      SELECT * FROM (
        SELECT $_columns, m.sort_date FROM messages m $_joins
        WHERE m.account_id = ? AND m.folder_path = ? AND $_notSnoozed${flagged ? ' AND m.flagged = 1' : ''}
      ) WHERE 1 = 1 $catFilter
      ORDER BY sort_date DESC, uid DESC LIMIT ? OFFSET ?
    ''', [accountId, folderPath, _now, limit, offset])
        .map(_messageFromRow)
        .toList();
  }

  /// Gemeinsamer Posteingang über alle Konten, optional nur ein Bereich.
  List<MessageSummary> unifiedInbox({MailCategory? category, int limit = 100, int offset = 0, bool flagged = false}) {
    final catFilter = category == null ? '' : 'AND category = ${category.index}';
    return _db
        .select('''
      SELECT * FROM (
        SELECT $_columns, m.sort_date FROM messages m $_joins
        JOIN folders f ON f.account_id = m.account_id AND f.path = m.folder_path
        WHERE f.role = 'inbox' AND $_notSnoozed${flagged ? ' AND m.flagged = 1' : ''}
      ) WHERE 1 = 1 $catFilter
      ORDER BY sort_date DESC, uid DESC LIMIT ? OFFSET ?
    ''', [_now, limit, offset])
        .map(_messageFromRow)
        .toList();
  }

  /// Ungelesene je Bereich im Posteingang (eines oder aller Konten).
  Map<MailCategory, int> categoryUnread({String? accountId}) {
    final rows = _db.select('''
      SELECT category, COUNT(*) AS n FROM (
        SELECT $_columns FROM messages m $_joins
        JOIN folders f ON f.account_id = m.account_id AND f.path = m.folder_path
        WHERE f.role = 'inbox' AND m.seen = 0 AND $_notSnoozed
          ${accountId == null ? '' : 'AND m.account_id = ?'}
      ) GROUP BY category
    ''', [_now, if (accountId != null) accountId]);
    return {
      for (final c in MailCategory.values) c: 0,
      for (final r in rows) MailCategory.fromIndex(r['category'] as int): r['n'] as int,
    };
  }

  /// Ungelesene im Posteingang als (Konto, UID) – damit die Zahl am App-Symbol keine Mail doppelt zählt
  List<(String, int)> unreadInboxKeys({int limit = 400}) => _db
      .select('''
      SELECT m.account_id AS a, m.uid AS u FROM messages m $_joins
      JOIN folders f ON f.account_id = m.account_id AND f.path = m.folder_path
      WHERE f.role = 'inbox' AND m.seen = 0 AND $_notSnoozed
      ORDER BY m.sort_date DESC LIMIT ?
    ''', [_now, limit])
      .map((r) => (r['a'] as String, r['u'] as int))
      .toList();

  int unifiedUnreadCount() => categoryUnread()[MailCategory.people]!;

  // ------------------------------------------------------- Einordnung

  /// Absender dauerhaft einem Bereich zuordnen.
  void setSenderCategory(String email, MailCategory? category, {bool fromSync = false}) {
    final e = email.toLowerCase();
    if (category == null) {
      _db.execute('UPDATE sender_rules SET category = NULL WHERE email = ?', [e]);
    } else {
      _db.execute('''
        INSERT INTO sender_rules (email, category) VALUES (?, ?)
        ON CONFLICT(email) DO UPDATE SET category = excluded.category
      ''', [e, category.index]);
    }
    if (!fromSync) _localChange('sender_rules', e);
    _notify(const StoreChange());
  }

  void markUnsubscribed(String email, {DateTime? at, bool fromSync = false}) {
    final e = email.toLowerCase();
    _db.execute('''
      INSERT INTO sender_rules (email, category, unsubscribed_at) VALUES (?, 2, ?)
      ON CONFLICT(email) DO UPDATE SET unsubscribed_at = excluded.unsubscribed_at
    ''', [e, (at ?? DateTime.now()).millisecondsSinceEpoch]);
    if (!fromSync) _localChange('sender_rules', e);
    _notify(const StoreChange());
  }

  /// Regel eines Absenders (für den Abgleich).
  ({MailCategory? category, DateTime? unsubscribedAt})? senderRule(String email) {
    final rows = _db.select('SELECT category, unsubscribed_at FROM sender_rules WHERE email = ?',
        [email.toLowerCase()]);
    if (rows.isEmpty) return null;
    final c = rows.first['category'] as int?;
    final u = rows.first['unsubscribed_at'] as int?;
    return (
      category: c == null ? null : MailCategory.fromIndex(c),
      unsubscribedAt: u == null ? null : DateTime.fromMillisecondsSinceEpoch(u),
    );
  }

  void putSenderRule(String email, MailCategory? category, DateTime? unsubscribedAt) {
    _db.execute('''
      INSERT INTO sender_rules (email, category, unsubscribed_at) VALUES (?, ?, ?)
      ON CONFLICT(email) DO UPDATE SET category = excluded.category,
        unsubscribed_at = excluded.unsubscribed_at
    ''', [email.toLowerCase(), category?.index, unsubscribedAt?.millisecondsSinceEpoch]);
    _notify(const StoreChange());
  }

  List<String> senderRuleEmails() =>
      _db.select('SELECT email FROM sender_rules').map((r) => r['email'] as String).toList();

  bool isUnsubscribed(String email) => _db.select(
      'SELECT 1 FROM sender_rules WHERE email = ? AND unsubscribed_at IS NOT NULL',
      [email.toLowerCase()]).isNotEmpty;

  /// Bekannte Person: im Adressbuch oder schon einmal angeschrieben.
  bool isContact(String email) => _db.select('''
        SELECT 1 FROM correspondents WHERE email = ?1
        UNION SELECT 1 FROM address_book_emails WHERE email = ?1
      ''', [email.toLowerCase()]).isNotEmpty;

  // -------------------------------------------------------- Später

  static String snoozeKey(MessageRef ref) => '${ref.accountId}\u001f${ref.folderPath}\u001f${ref.uid}';

  static MessageRef refFromSnoozeKey(String key) {
    final p = key.split('\u001f');
    return MessageRef(p[0], p[1], int.parse(p[2]));
  }

  DateTime? snoozedUntil(MessageRef ref) {
    final rows = _db.select('SELECT until FROM snoozes WHERE account_id = ? AND folder_path = ? AND uid = ?',
        [ref.accountId, ref.folderPath, ref.uid]);
    return rows.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(rows.first['until'] as int);
  }

  List<MessageRef> snoozeRefs() => _db
      .select('SELECT account_id, folder_path, uid FROM snoozes')
      .map((r) => MessageRef(r['account_id'] as String, r['folder_path'] as String, r['uid'] as int))
      .toList();

  void snooze(MessageRef ref, DateTime until, {bool fromSync = false}) {
    if (!fromSync) _localChange('snoozes', snoozeKey(ref));
    _db.execute('''
      INSERT INTO snoozes (account_id, folder_path, uid, until) VALUES (?, ?, ?, ?)
      ON CONFLICT(account_id, folder_path, uid) DO UPDATE SET until = excluded.until
    ''', [ref.accountId, ref.folderPath, ref.uid, until.millisecondsSinceEpoch]);
    _notify(StoreChange(accountId: ref.accountId, folderPath: ref.folderPath));
  }

  void unsnooze(MessageRef ref, {bool fromSync = false}) {
    if (!fromSync) _localChange('snoozes', snoozeKey(ref));
    _db.execute('DELETE FROM snoozes WHERE account_id = ? AND folder_path = ? AND uid = ?',
        [ref.accountId, ref.folderPath, ref.uid]);
    _notify(StoreChange(accountId: ref.accountId, folderPath: ref.folderPath));
  }

  /// Alle verschobenen Nachrichten, nächste zuerst.
  List<MessageSummary> snoozed() => _db
      .select('''
        SELECT $_columns FROM messages m $_joins
        WHERE sz.until > ? ORDER BY sz.until
      ''', [_now])
      .map(_messageFromRow)
      .toList();

  /// Nächster Weck-Zeitpunkt (für einen Timer in der App).
  DateTime? nextSnoozeWake() {
    final rows = _db.select('SELECT MIN(until) AS t FROM snoozes WHERE until > ?', [_now]);
    final t = rows.first['t'] as int?;
    return t == null ? null : DateTime.fromMillisecondsSinceEpoch(t);
  }

  /// Fällige Nachrichten "aufwecken": wieder ungelesen und oben einsortiert.
  /// Liefert die geweckten Nachrichten.
  List<MessageSummary> wakeDueSnoozes([DateTime? now]) {
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final due = _db
        .select('SELECT account_id, folder_path, uid FROM snoozes WHERE until <= ?', [t])
        .map((r) => MessageRef(r['account_id'] as String, r['folder_path'] as String, r['uid'] as int))
        .toList();
    if (due.isEmpty) return const [];
    transaction(() {
      for (final ref in due) {
        _localChange('snoozes', snoozeKey(ref));
        _db.execute('''
          UPDATE messages SET sort_date = ?, seen = 0
          WHERE account_id = ? AND folder_path = ? AND uid = ?
        ''', [t, ref.accountId, ref.folderPath, ref.uid]);
        _db.execute('DELETE FROM snoozes WHERE account_id = ? AND folder_path = ? AND uid = ?',
            [ref.accountId, ref.folderPath, ref.uid]);
      }
    });
    for (final ref in due.map((r) => (r.accountId, r.folderPath)).toSet()) {
      refreshUnreadCount(ref.$1, ref.$2);
    }
    return due.map(message).whereType<MessageSummary>().toList();
  }

  // ------------------------------------------------ Wartet auf Antwort

  /// Eigene Nachrichten mit offener Frage, auf die noch niemand geantwortet
  /// hat – älter als [minAge], jünger als [maxAge].
  List<AwaitingReply> awaitingReplies({
    Duration minAge = const Duration(days: 2),
    Duration maxAge = const Duration(days: 30),
    DateTime? now,
  }) {
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final rows = _db.select('''
      SELECT $_columns FROM messages m $_joins
      JOIN folders f ON f.account_id = m.account_id AND f.path = m.folder_path
      WHERE f.role = 'sent'
        AND m.message_id IS NOT NULL
        AND m.date <= ? AND m.date >= ?
        AND COALESCE(m.asks_question, 1) = 1
        AND m.to_addr != ''
        AND NOT EXISTS (SELECT 1 FROM thread_replies tr WHERE tr.message_id = m.message_id)
        -- „Hat sich erledigt“: gilt für die Mail selbst (Schreibweise der Message-ID egal) und für alles, was im selben
        -- Verlauf darauf folgt (Nachfassen, erneut gesendet als Antwort) – sonst kam „dieselbe“ Mail immer wieder
        AND NOT EXISTS (SELECT 1 FROM followup_dismissed d WHERE lower(trim(d.message_id, '<> ')) = lower(trim(m.message_id, '<> '))
          OR (m.in_reply_to IS NOT NULL AND lower(trim(d.message_id, '<> ')) = lower(trim(m.in_reply_to, '<> ')))
          OR (m.refs IS NOT NULL AND m.refs != '' AND instr(lower(m.refs), lower(trim(d.message_id, '<> '))) > 0))
        AND NOT EXISTS (
          SELECT 1 FROM messages s2
          JOIN folders f2 ON f2.account_id = s2.account_id AND f2.path = s2.folder_path
          WHERE f2.role = 'sent' AND s2.uid != m.uid
            AND (s2.in_reply_to = m.message_id OR instr(s2.refs, m.message_id) > 0))
      ORDER BY m.date DESC
    ''', [t - minAge.inMilliseconds, t - maxAge.inMilliseconds]);
    return rows.map((r) {
      final m = _messageFromRow(r);
      return AwaitingReply(m, m.date);
    }).toList();
  }

  void dismissAwaiting(String messageId, {bool fromSync = false}) {
    _db.execute('INSERT OR IGNORE INTO followup_dismissed (message_id) VALUES (?)', [messageId]);
    if (!fromSync) _localChange('dismissed', messageId);
    _notify(const StoreChange());
  }

  List<String> dismissedIds() =>
      _db.select('SELECT message_id FROM followup_dismissed').map((r) => r['message_id'] as String).toList();

  // ------------------------------------------------ Lesebestätigungen

  void addReadReceipt(String originalMessageId, {String? reader, DateTime? at}) {
    _db.execute('INSERT OR IGNORE INTO read_receipts (message_id, reader, read_at) VALUES (?, ?, ?)',
        [originalMessageId, reader, (at ?? DateTime.now()).millisecondsSinceEpoch]);
    _notify(const StoreChange());
  }

  /// Anfrage beantwortet oder abgelehnt.
  void setReadReceiptHandled(MessageRef ref) {
    _db.execute('UPDATE messages SET mdn_sent = 1 WHERE account_id = ? AND folder_path = ? AND uid = ?',
        [ref.accountId, ref.folderPath, ref.uid]);
    _notify(StoreChange(accountId: ref.accountId, folderPath: ref.folderPath));
  }

  // ------------------------------------------------------ Dokumente

  /// Alle Dokumente einer Sammlung (Kontakte, Vorlagen, Signaturen, …).
  List<(String, Map<String, Object?>)> docs(String collection) => _db
      .select('SELECT id, data FROM docs WHERE collection = ? ORDER BY modified_at', [collection])
      .map((r) => (r['id'] as String, jsonDecode(r['data'] as String) as Map<String, Object?>))
      .toList();

  /// Gelesene Dokumente im Speicher (Einstellungen werden beim Zeichnen jeder Listenzeile gelesen –
  /// ohne Speicher je Zeile eine Datenbank-Abfrage plus JSON). Jede Änderung leert den Eintrag.
  final _docCache = <String, Map<String, Object?>?>{};

  Map<String, Object?>? doc(String collection, String id) {
    final hit = _docCache.putIfAbsent('$collection\u0000$id', () {
      final rows = _db.select('SELECT data FROM docs WHERE collection = ? AND id = ?', [collection, id]);
      return rows.isEmpty ? null : jsonDecode(rows.first['data'] as String) as Map<String, Object?>;
    });
    // flache Kopie: Aufrufer dürfen das Ergebnis verändern, ohne den Speicher zu verfälschen
    return hit == null ? null : Map.of(hit);
  }

  void putDoc(String collection, String id, Map<String, Object?> data,
      {bool fromSync = false, DateTime? modifiedAt}) {
    _docCache.remove('$collection\u0000$id');
    transaction(() {
      _db.execute('''
        INSERT INTO docs (collection, id, data, modified_at) VALUES (?, ?, ?, ?)
        ON CONFLICT(collection, id) DO UPDATE SET data = excluded.data, modified_at = excluded.modified_at
      ''', [collection, id, jsonEncode(data), (modifiedAt ?? DateTime.now()).millisecondsSinceEpoch]);
      if (collection == 'contacts') _indexContactEmails(id, data);
      if (!fromSync) _localChange(collection, id);
    });
    _notify(StoreChange(docs: collection));
  }

  void deleteDoc(String collection, String id, {bool fromSync = false}) {
    transaction(() {
      _docCache.remove('$collection\u0000$id');
      _db.execute('DELETE FROM docs WHERE collection = ? AND id = ?', [collection, id]);
      if (collection == 'contacts') {
        _db.execute('DELETE FROM address_book_emails WHERE contact_id = ?', [id]);
      }
      if (!fromSync) _localChange(collection, id);
    });
    _notify(StoreChange(docs: collection));
  }

  void _indexContactEmails(String id, Map<String, Object?> data) {
    _db.execute('DELETE FROM address_book_emails WHERE contact_id = ?', [id]);
    if (data['deletedAt'] != null) return; // im Papierkorb: zählt nicht als Kontakt
    for (final e in (data['emails'] as List? ?? const []).cast<String>()) {
      if (e.trim().isEmpty) continue;
      _db.execute('INSERT OR IGNORE INTO address_book_emails (email, contact_id) VALUES (?, ?)',
          [e.trim().toLowerCase(), id]);
    }
  }

  /// Kontakt-ID zu einer Adresse (falls im Adressbuch).
  String? contactIdForEmail(String email) {
    final rows = _db.select('SELECT contact_id FROM address_book_emails WHERE email = ? LIMIT 1',
        [email.toLowerCase()]);
    return rows.isEmpty ? null : rows.first['contact_id'] as String;
  }

  /// Vorschläge für Empfänger: Adressbuch + bisher Angeschriebene.
  List<Address> suggestAddresses(String query, {int limit = 8}) {
    final q = '%${query.toLowerCase()}%';
    final out = <Address>[];
    final seen = <String>{};
    for (final (_, data) in docs('contacts')) {
      if (data['deletedAt'] != null) continue;
      final name = '${data['firstName'] ?? ''} ${data['lastName'] ?? ''}'.trim();
      for (final e in (data['emails'] as List? ?? const []).cast<String>()) {
        final hay = '$name $e'.toLowerCase();
        if (hay.contains(query.toLowerCase()) && seen.add(e.toLowerCase())) {
          out.add(Address(e, name.isEmpty ? null : name));
        }
      }
    }
    for (final r in _db.select(
        'SELECT email FROM correspondents WHERE email LIKE ? ORDER BY sent_count DESC LIMIT ?', [q, limit])) {
      final e = r['email'] as String;
      if (seen.add(e)) out.add(Address(e));
    }
    return out.take(limit).toList();
  }

  // ------------------------------------------- Abgleich mit Angaro Cloud

  final _localChanges = StreamController<(String, String)>.broadcast();

  /// Lokale Änderungen (Sammlung, lokaler Schlüssel) → Angaro Cloud.
  Stream<(String, String)> get localChanges => _localChanges.stream;

  void _localChange(String collection, String localKey) {
    _db.execute('''
      INSERT INTO sync_outbox (collection, local_key, modified_at) VALUES (?, ?, ?)
      ON CONFLICT(collection, local_key) DO UPDATE SET modified_at = excluded.modified_at
    ''', [collection, localKey, DateTime.now().millisecondsSinceEpoch]);
    if (!_localChanges.isClosed) _localChanges.add((collection, localKey));
  }

  /// Alles erneut hochladen (z. B. beim ersten Anmelden mit vorhandenen Daten).
  void markAllForSync() {
    transaction(() {
      for (final r in _db.select('SELECT collection, id FROM docs')) {
        _localChange(r['collection'] as String, r['id'] as String);
      }
      for (final e in senderRuleEmails()) {
        _localChange('sender_rules', e);
      }
      for (final ref in snoozeRefs()) {
        _localChange('snoozes', snoozeKey(ref));
      }
      for (final id in dismissedIds()) {
        _localChange('dismissed', id);
      }
      if (accountSyncEnabled) {
        for (final a in accounts()) {
          _localChange('mail_accounts', a.email.toLowerCase());
        }
      }
    });
  }

  List<({String collection, String localKey, int modifiedAt})> pendingSync({int limit = 500}) => _db
      .select('SELECT collection, local_key, modified_at FROM sync_outbox ORDER BY modified_at LIMIT ?', [limit])
      .map((r) => (
            collection: r['collection'] as String,
            localKey: r['local_key'] as String,
            modifiedAt: r['modified_at'] as int,
          ))
      .toList();

  /// Hochgeladene Einträge entfernen (nur wenn seither nicht erneut geändert).
  void clearPending(List<({String collection, String localKey, int modifiedAt})> sent) {
    transaction(() {
      for (final p in sent) {
        _db.execute('DELETE FROM sync_outbox WHERE collection = ? AND local_key = ? AND modified_at <= ?',
            [p.collection, p.localKey, p.modifiedAt]);
      }
    });
  }

  void clearAllPending() => _db.execute('DELETE FROM sync_outbox');

  /// Liegen abgeglichene persönliche Daten (Kontakte, Einstellungen, Regeln …) auf dem Gerät?
  bool get hasPersonalDocs => _db.select('SELECT 1 FROM docs LIMIT 1').isNotEmpty || _db.select('SELECT 1 FROM sender_rules LIMIT 1').isNotEmpty;

  /// Persönliche Daten des bisherigen Angaro-Kontos von diesem Gerät entfernen (Kontowechsel).
  /// Mail-Konten entfernt der MailService (Zugangsdaten im Schlüsselbund) vorher selbst.
  void wipePersonalData() => transaction(() {
        for (final t in ['docs', 'sender_rules', 'snoozes', 'followup_dismissed', 'address_book_emails', 'correspondents',
          'read_receipts', 'thread_replies', 'offline_ops', 'offline_outbox', 'sync_outbox']) {
          _db.execute('DELETE FROM $t');
        }
        // persönliche Zwischenstände (Schutz-Statistik, Belege, Wochenbericht, Abo-Stand, Design nur fürs Gerät …);
        // Geräte-Einstellungen wie Ton, Spaltenbreiten, App-Sperre bleiben
        for (final pre in ['cloud.', 'protect.', 'push.', 'receipts.', 'report.', 'design.']) {
          _db.execute("DELETE FROM kv WHERE key LIKE ? ESCAPE '\\'", ['${pre.replaceAll('_', r'\_')}%']);
        }
      });

  String? kvGet(String key) {
    final rows = _db.select('SELECT value FROM kv WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  void kvSet(String key, String? value) {
    if (value == null) {
      _db.execute('DELETE FROM kv WHERE key = ?', [key]);
    } else {
      _db.execute('INSERT INTO kv (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
          [key, value]);
    }
  }

  // ------------------------------------------------------------ Abgleich

  /// UIDs, die lokal für einen Ordner bekannt sind (für den Abgleich).
  List<int> knownUids(String accountId, String folderPath, {int? minUid}) => _db
      .select('''
        SELECT uid FROM messages WHERE account_id = ? AND folder_path = ?
          AND uid >= ? ORDER BY uid
      ''', [accountId, folderPath, minUid ?? 0])
      .map((r) => r['uid'] as int)
      .toList();

  /// Flags aller lokal bekannten Nachrichten eines Ordners (für den Abgleich).
  Map<int, ({bool seen, bool flagged, bool answered})> knownFlags(
          String accountId, String folderPath) =>
      {
        for (final r in _db.select('''
          SELECT uid, seen, flagged, answered FROM messages
          WHERE account_id = ? AND folder_path = ?
        ''', [accountId, folderPath]))
          r['uid'] as int: (
            seen: r['seen'] == 1,
            flagged: r['flagged'] == 1,
            answered: r['answered'] == 1,
          )
      };

  /// UIDs ohne lokal gespeicherten Inhalt (für Offline-Vorabladen).
  List<int> uidsWithoutBody(String accountId, String folderPath,
          {int maxSize = 512 * 1024, int limit = 50}) =>
      _db
          .select('''
        SELECT uid FROM messages WHERE account_id = ? AND folder_path = ?
          AND raw IS NULL AND size <= ? ORDER BY uid DESC LIMIT ?
      ''', [accountId, folderPath, maxSize, limit])
          .map((r) => r['uid'] as int)
          .toList();

  void setFlags(MessageRef ref, {bool? seen, bool? flagged, bool? answered}) {
    _db.execute('''
      UPDATE messages SET
        seen = COALESCE(?, seen), flagged = COALESCE(?, flagged),
        answered = COALESCE(?, answered)
      WHERE account_id = ? AND folder_path = ? AND uid = ?
    ''', [
      seen == null ? null : (seen ? 1 : 0),
      flagged == null ? null : (flagged ? 1 : 0),
      answered == null ? null : (answered ? 1 : 0),
      ref.accountId,
      ref.folderPath,
      ref.uid,
    ]);
    refreshUnreadCount(ref.accountId, ref.folderPath);
    if (seen == true) _retract(ref.accountId, ref.folderPath, [ref.uid]);
  }

  /// Flags für viele Nachrichten auf einmal (Sync).
  void setFlagsBulk(String accountId, String folderPath,
      Map<int, ({bool seen, bool flagged, bool answered})> flags) {
    if (flags.isEmpty) return;
    transaction(() {
      final stmt = _db.prepare('''
        UPDATE messages SET seen = ?, flagged = ?, answered = ?
        WHERE account_id = ? AND folder_path = ? AND uid = ?
      ''');
      try {
        flags.forEach((uid, f) => stmt.execute([
              f.seen ? 1 : 0,
              f.flagged ? 1 : 0,
              f.answered ? 1 : 0,
              accountId,
              folderPath,
              uid,
            ]));
      } finally {
        stmt.close();
      }
    });
    refreshUnreadCount(accountId, folderPath);
    _retract(accountId, folderPath, [for (final e in flags.entries) if (e.value.seen) e.key]);
  }

  void deleteMessages(String accountId, String folderPath, List<int> uids) {
    if (uids.isEmpty) return;
    transaction(() {
      // Gesamtzahl im Ordner gleich mitführen („14 Mails“) – der nächste Abgleich setzt den Stand am Server
      final present = _db.select('SELECT COUNT(*) AS n FROM messages WHERE account_id = ? AND folder_path = ? AND uid IN (${List.filled(uids.length < 900 ? uids.length : 900, '?').join(',')})',
          [accountId, folderPath, ...uids.take(900)]).first['n'] as int;
      if (present > 0) {
        _db.execute('UPDATE folders SET total = MAX(0, total - ?) WHERE account_id = ? AND path = ?', [present, accountId, folderPath]);
      }
      for (final chunk in _chunks(uids, 500)) {
        final placeholders = List.filled(chunk.length, '?').join(',');
        for (final table in ['messages', 'snoozes', if (hasFts) 'message_fts']) {
          _db.execute('''
            DELETE FROM $table WHERE account_id = ? AND folder_path = ?
              AND uid IN ($placeholders)
          ''', [accountId, folderPath, ...chunk]);
        }
      }
    });
    refreshUnreadCount(accountId, folderPath);
    _retract(accountId, folderPath, uids);
  }

  // ------------------------------------------------- Lokale Ordner (POP3)

  /// Nächste freie lokale UID in einem Ordner (POP3-Konten haben keine Server-UIDs).
  int nextLocalUid(String accountId, String path) {
    final r = _db.select('''
      SELECT MAX(COALESCE((SELECT highest_uid FROM folders WHERE account_id = ? AND path = ?), 0),
                 COALESCE((SELECT MAX(uid) FROM messages WHERE account_id = ? AND folder_path = ?), 0)) AS m
    ''', [accountId, path, accountId, path]);
    final next = (r.first['m'] as int) + 1;
    _db.execute('UPDATE folders SET highest_uid = ? WHERE account_id = ? AND path = ?', [next, accountId, path]);
    return next;
  }

  /// Nachricht lokal in einen anderen Ordner legen (POP3). Liefert die neue Adresse.
  MessageRef moveLocal(MessageRef ref, String targetPath) {
    final uid = nextLocalUid(ref.accountId, targetPath);
    transaction(() {
      for (final table in ['messages', 'snoozes', if (hasFts) 'message_fts']) {
        _db.execute('UPDATE $table SET folder_path = ?, uid = ? WHERE account_id = ? AND folder_path = ? AND uid = ?',
            [targetPath, uid, ref.accountId, ref.folderPath, ref.uid]);
      }
      _db.execute('UPDATE pop_uidl SET folder_path = ?, uid = ? WHERE account_id = ? AND folder_path = ? AND uid = ?',
          [targetPath, uid, ref.accountId, ref.folderPath, ref.uid]);
    });
    refreshUnreadCount(ref.accountId, ref.folderPath);
    refreshUnreadCount(ref.accountId, targetPath);
    return MessageRef(ref.accountId, targetPath, uid);
  }

  /// POP3: bekannte Server-Nachrichten (UIDL) eines Kontos.
  Map<String, ({String? folder, int? uid, bool pendingDelete})> popUidls(String accountId) => {
        for (final r in _db.select('SELECT uidl, folder_path, uid, pending_delete FROM pop_uidl WHERE account_id = ?', [accountId]))
          r['uidl'] as String: (
            folder: r['folder_path'] as String?,
            uid: r['uid'] as int?,
            pendingDelete: (r['pending_delete'] as int) == 1,
          ),
      };

  void setPopUidl(String accountId, String uidl, String? folder, int? uid) => _db.execute('''
        INSERT INTO pop_uidl (account_id, uidl, folder_path, uid, pending_delete) VALUES (?, ?, ?, ?, 0)
        ON CONFLICT(account_id, uidl) DO UPDATE SET folder_path = excluded.folder_path, uid = excluded.uid
      ''', [accountId, uidl, folder, uid]);

  void forgetPopUidl(String accountId, String uidl) =>
      _db.execute('DELETE FROM pop_uidl WHERE account_id = ? AND uidl = ?', [accountId, uidl]);

  /// Endgültig gelöscht → beim nächsten Abruf auch am Server löschen.
  void markPopDeleted(MessageRef ref) => _db.execute('''
        UPDATE pop_uidl SET pending_delete = 1, folder_path = NULL, uid = NULL
        WHERE account_id = ? AND folder_path = ? AND uid = ?
      ''', [ref.accountId, ref.folderPath, ref.uid]);

  // ------------------------------------------------------------ Offline-Warteschlange

  void addOfflineOp(MessageRef ref, String kind, {String? target}) => _db.execute(
      'INSERT INTO offline_ops (account_id, kind, folder, uid, target, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      [ref.accountId, kind, ref.folderPath, ref.uid, target, DateTime.now().millisecondsSinceEpoch]);

  List<({int id, MessageRef ref, String kind, String? target})> offlineOps(String accountId) => [
        for (final r in _db.select('SELECT id, folder, uid, kind, target FROM offline_ops WHERE account_id = ? ORDER BY id', [accountId]))
          (id: r['id'] as int, ref: MessageRef(accountId, r['folder'] as String, r['uid'] as int), kind: r['kind'] as String, target: r['target'] as String?),
      ];

  void deleteOfflineOp(int id) => _db.execute('DELETE FROM offline_ops WHERE id = ?', [id]);

  void queueOutgoing(String accountId, Uint8List mime, List<String> recipients) => _db.execute(
      'INSERT INTO offline_outbox (account_id, mime, recipients, created_at) VALUES (?, ?, ?, ?)',
      [accountId, mime, recipients.join('\n'), DateTime.now().millisecondsSinceEpoch]);

  List<({int id, Uint8List mime, List<String> recipients})> outgoing(String accountId) => [
        for (final r in _db.select('SELECT id, mime, recipients FROM offline_outbox WHERE account_id = ? ORDER BY id', [accountId]))
          (id: r['id'] as int, mime: Uint8List.fromList(r['mime'] as List<int>), recipients: (r['recipients'] as String).split('\n').where((x) => x.isNotEmpty).toList()),
      ];

  void deleteOutgoing(int id) => _db.execute('DELETE FROM offline_outbox WHERE id = ?', [id]);

  /// Anzahl gespeicherter Mails eines Kontos (POP3: nur hier vorhanden)
  int messageCountOf(String accountId) => _db.select('SELECT COUNT(*) AS n FROM messages WHERE account_id = ?', [accountId]).first['n'] as int;

  /// Wartende Mails und Aktionen (für die Anzeige „wartet auf Verbindung“)
  ({int mails, int actions}) offlinePending() => (
        mails: _db.select('SELECT COUNT(*) AS n FROM offline_outbox').first['n'] as int,
        actions: _db.select('SELECT COUNT(*) AS n FROM offline_ops').first['n'] as int,
      );

  /// Offline-Suche in Betreff, Absender und (falls geladen) Text.
  /// Betreff ohne „Re:“, „AW:“, „Fwd:“ … (für den Verlauf)
  static String threadSubject(String s) =>
      s.replaceFirst(RegExp(r'^\s*((re|aw|wg|fw|fwd|antw|sv|vs|odp|ynt|r)\s*(\[\d+\])?\s*:\s*)+', caseSensitive: false), '').trim().toLowerCase();

  /// Mails derselben Unterhaltung in diesem Konto (gleicher Betreff), älteste zuerst, höchstens [limit]
  List<MessageSummary> thread(MessageSummary m, {int limit = 12}) {
    final core = threadSubject(m.subject);
    if (core.isEmpty) return [m];
    final like = '%${core.replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final rows = _db
        .select('''
      SELECT $_columns, m.sort_date FROM messages m $_joins
      WHERE m.account_id = ? AND m.subject LIKE ? ESCAPE '\\'
      ORDER BY m.date DESC LIMIT 80
    ''', [m.accountId, like])
        .map(_messageFromRow)
        .where((x) => threadSubject(x.subject) == core)
        .toList();
    final seen = <String>{};
    final out = <MessageSummary>[];
    for (final x in [m, ...rows]) {
      // Dieselbe Mail in mehreren Ordnern (z. B. Gmail „Alle Nachrichten“) nur einmal
      final key = x.messageId ?? '${x.folderPath}|${x.uid}';
      if (seen.add(key)) out.add(x);
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out.length > limit ? out.sublist(out.length - limit) : out;
  }

  List<MessageSummary> search(String query, {String? accountId, int limit = 100}) {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final like = '%${q.replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final accountFilter = accountId == null ? '' : 'AND m.account_id = ?';
    final accountParams = accountId == null ? <Object?>[] : [accountId];

    // Header-Treffer (auch für Mails ohne geladenen Inhalt)
    final sql = StringBuffer('''
      SELECT $_columns, m.sort_date FROM messages m $_joins
      WHERE (m.subject LIKE ? ESCAPE '\\' OR m.from_addr LIKE ? ESCAPE '\\'
             OR m.to_addr LIKE ? ESCAPE '\\' OR m.preview LIKE ? ESCAPE '\\')
      $accountFilter
    ''');
    final params = <Object?>[like, like, like, like, ...accountParams];

    if (hasFts) {
      final ftsQuery = _toFtsQuery(q);
      if (ftsQuery.isNotEmpty) {
        sql.write('''
          UNION
          SELECT $_columns, m.sort_date FROM message_fts f
          JOIN messages m ON m.account_id = f.account_id
            AND m.folder_path = f.folder_path AND m.uid = f.uid
          $_joins
          WHERE message_fts MATCH ? $accountFilter
        ''');
        params
          ..add(ftsQuery)
          ..addAll(accountParams);
      }
    }
    sql.write(' ORDER BY sort_date DESC LIMIT ?');
    params.add(limit);
    return _db.select(sql.toString(), params).map(_messageFromRow).toList();
  }

  /// Wandelt Nutzereingabe in eine sichere FTS5-Abfrage (Präfixsuche je Wort).
  static String _toFtsQuery(String input) => input
      .split(RegExp(r'\s+'))
      .map((w) => w.replaceAll('"', ''))
      .where((w) => w.isNotEmpty)
      .map((w) => '"$w"*')
      .join(' ');

  MessageSummary _messageFromRow(Row r) {
    final from = Address.decodeList(r['from_addr'] as String);
    final refs = (r['refs'] as String?) ?? '';
    final snoozed = r['snoozed_until'] as int?;
    return MessageSummary(
      accountId: r['account_id'] as String,
      folderPath: r['folder_path'] as String,
      uid: r['uid'] as int,
      messageId: r['message_id'] as String?,
      subject: wellFormed(r['subject'] as String),
      from: from.isEmpty ? const Address('') : from.first,
      to: Address.decodeList(r['to_addr'] as String),
      cc: Address.decodeList(r['cc_addr'] as String),
      date: DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
      preview: wellFormed(r['preview'] as String),
      isSeen: (r['seen'] as int) == 1,
      isFlagged: (r['flagged'] as int) == 1,
      isAnswered: (r['answered'] as int) == 1,
      hasAttachments: (r['has_attachments'] as int) == 1,
      size: r['size'] as int,
      hasBody: (r['has_body'] as int) == 1,
      category: MailCategory.fromIndex(r['category'] as int?),
      signal: MailSignal.values[(r['signal'] as int?) ?? 0],
      listUnsubscribe: r['list_unsub'] as String?,
      listUnsubscribePost: r['list_unsub_post'] as String?,
      inReplyTo: r['in_reply_to'] as String?,
      references: refs.isEmpty ? const [] : refs.split(' '),
      snoozedUntil: snoozed == null || snoozed <= _now
          ? null
          : DateTime.fromMillisecondsSinceEpoch(snoozed),
      readAt: r['read_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['read_at'] as int),
      readReceiptRequested: r['mdn_requested'] == 1,
      readReceiptHandled: r['mdn_sent'] == 1,
      authHead: r['auth_head'] as String?,
    );
  }

  static Iterable<List<T>> _chunks<T>(List<T> list, int size) sync* {
    for (var i = 0; i < list.length; i += size) {
      yield list.sublist(i, i + size > list.length ? list.length : i + size);
    }
  }

  bool _closed = false;

  /// Datenbank geschlossen (z. B. nach Profilwechsel) – späte Timer dürfen dann nichts mehr lesen
  bool get isClosed => _closed;

  void close() {
    _closed = true;
    _changes.close();
    _localChanges.close();
    _db.close();
  }
}
