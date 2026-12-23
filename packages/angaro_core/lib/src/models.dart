/// Datenmodelle von Angaro. Bewusst unabhängig von enough_mail,
/// damit UI und Speicher nicht an die Bibliothek gekoppelt sind.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'pgp.dart';

import 'l10n.dart';
import 'smart.dart';
import 'trust.dart';

enum SecurityMode { ssl, starttls, none }

SecurityMode securityModeFromName(String name) =>
    SecurityMode.values.firstWhere((m) => m.name == name,
        orElse: () => SecurityMode.ssl);

/// Server-Einstellungen für IMAP oder SMTP.
class ServerSettings {
  const ServerSettings({
    required this.host,
    required this.port,
    this.security = SecurityMode.ssl,
    this.user,
  });

  final String host;
  final int port;
  final SecurityMode security;

  /// Nur Ausgangsserver: eigener Benutzer (z. B. Versanddienst wie Brevo). null = wie beim Eingang.
  /// Das zugehörige Passwort liegt getrennt im Schlüsselbund (siehe MailService.smtpSecretKey).
  final String? user;

  ServerSettings copyWith({String? host, int? port, SecurityMode? security, String? user, bool clearUser = false}) =>
      ServerSettings(
        host: host ?? this.host,
        port: port ?? this.port,
        security: security ?? this.security,
        user: clearUser ? null : (user ?? this.user),
      );

  Map<String, Object?> toJson() =>
      {'host': host, 'port': port, 'security': security.name, if (user != null) 'user': user};

  factory ServerSettings.fromJson(Map<String, Object?> json) => ServerSettings(
        host: json['host']! as String,
        port: json['port']! as int,
        security: securityModeFromName(json['security']! as String),
        user: (json['user'] as String?)?.trim().isEmpty ?? true ? null : (json['user']! as String).trim(),
      );

  @override
  String toString() => '$host:$port (${security.name})';
}

/// Wie Mails abgeholt werden.
enum IncomingProtocol {
  imap,

  /// POP3: Mails werden heruntergeladen; Ordner, Gelesen & Co. gibt es nur
  /// lokal in Angaro (bzw. über das Angaro-Konto).
  pop3;

  static IncomingProtocol fromName(String? n) => n == 'pop3' ? pop3 : imap;
}

/// Anmeldung am Mailserver.
enum AuthMethod {
  password,

  /// „Mit Google anmelden“ (XOAUTH2)
  google,

  /// „Mit Microsoft anmelden“ (XOAUTH2)
  microsoft;

  bool get isOAuth => this != password;
  static AuthMethod fromName(String? n) => values.firstWhere((v) => v.name == n, orElse: () => password);
}

/// Ein Mail-Konto. Das Passwort liegt NICHT hier, sondern im [CredentialStore].
class Account {
  const Account({
    required this.id,
    required this.email,
    required this.displayName,
    required this.userName,
    required this.imap,
    required this.smtp,
    this.colorValue = 0xFF3F51B5,
    this.signature,
    this.sortOrder = 0,
    this.protocol = IncomingProtocol.imap,
    this.auth = AuthMethod.password,
    this.popKeepOnServer = true,
    this.provider,
    this.mailOff = false,
  });

  /// „E-Mail nutzen“ aus: Konto nur für Kalender und Kontakte – kein Abgleich, keine Mitteilungen,
  /// nicht in Posteingang/Seitenleiste und nicht als Absender (gleich im Webmailer, Feld `mailOff`).
  final bool mailOff;

  /// IMAP oder POP3 – [imap] enthält dann den jeweiligen Eingangsserver.
  final IncomingProtocol protocol;
  final AuthMethod auth;

  /// POP3: Mails nach dem Abholen am Server lassen (in Angaro gelöscht →
  /// auch am Server löschen). Aus: nach dem Abholen sofort vom Server löschen.
  final bool popKeepOnServer;

  /// Anbieter-Vorlage (z. B. `gmail`), nur für Anzeige und Hilfetexte.
  final String? provider;

  bool get isPop => protocol == IncomingProtocol.pop3;

  /// Eingangsserver (IMAP oder POP3).
  ServerSettings get incoming => imap;

  final String id;
  final String email;
  final String displayName;
  final String userName;
  final ServerSettings imap;
  final ServerSettings smtp;
  final int colorValue;
  final String? signature;
  final int sortOrder;

  Account copyWith({
    String? displayName,
    String? userName,
    ServerSettings? imap,
    ServerSettings? smtp,
    int? colorValue,
    String? signature,
    int? sortOrder,
    String? id,
    IncomingProtocol? protocol,
    AuthMethod? auth,
    bool? popKeepOnServer,
    String? provider,
    bool? mailOff,
  }) =>
      Account(
        id: id ?? this.id,
        email: email,
        displayName: displayName ?? this.displayName,
        userName: userName ?? this.userName,
        imap: imap ?? this.imap,
        smtp: smtp ?? this.smtp,
        colorValue: colorValue ?? this.colorValue,
        signature: signature ?? this.signature,
        sortOrder: sortOrder ?? this.sortOrder,
        protocol: protocol ?? this.protocol,
        auth: auth ?? this.auth,
        popKeepOnServer: popKeepOnServer ?? this.popKeepOnServer,
        provider: provider ?? this.provider,
        mailOff: mailOff ?? this.mailOff,
      );
}

/// Bekannte Ordnerrollen (aus IMAP SPECIAL-USE bzw. Namensheuristik).
enum FolderRole { inbox, sent, drafts, trash, junk, archive, other }

FolderRole folderRoleFromName(String name) =>
    FolderRole.values.firstWhere((r) => r.name == name,
        orElse: () => FolderRole.other);

class Folder {
  const Folder({
    required this.accountId,
    required this.path,
    required this.name,
    required this.role,
    this.unreadCount = 0,
    this.totalCount = 0,
    this.uidValidity,
    this.highestUid = 0,
    this.lowestUid = 0,
    this.selectable = true,
    this.lastSync,
    this.customName,
  });

  final String accountId;
  final String path;

  /// Name am Server (letzter Teil des Pfads).
  final String name;
  final FolderRole role;

  /// Vom Nutzer vergebener Anzeigename (abgeglichen über das Angaro-Konto).
  final String? customName;

  /// Standardordner (Posteingang, Gesendet, Papierkorb …): Umbenennen ändert
  /// nur den Anzeigenamen, am Server bleibt alles, wie andere Programme es kennen.
  bool get isSystem => role != FolderRole.other;

  /// Anzeigename: eigener Name → übersetzter Standardname → Name am Server.
  /// Quarantäne-Ordner (Angaro Pro): am Server „Quarantine“, auch unter INBOX. bzw. INBOX/
  static const quarantineName = 'Quarantine';
  bool get isQuarantine => name == quarantineName || RegExp(r'(^|[./])Quarantine$').hasMatch(path);
  /// Sender Guard (Angaro Pro): Ordner „Sender Guard“ am Server
  bool get isSenderGuard => name == 'Sender Guard' || RegExp(r'(^|[./])Sender Guard$').hasMatch(path);

  String get label {
    final custom = customName?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    if (isQuarantine) return CoreText.current.quarantineName;
    if (isSenderGuard) return 'Sender Guard';
    if (!isSystem) return name;
    // Gmail: „Alle Nachrichten“ ist technisch das Archiv
    if (role == FolderRole.archive && name.toLowerCase().contains('all')) return CoreText.current.allMail;
    return CoreText.current.folderRoleName(role);
  }
  final int unreadCount;
  final int totalCount;
  final int? uidValidity;

  /// Höchste lokal bekannte UID – neue Mails haben UID > highestUid.
  final int highestUid;

  /// Niedrigste lokal bekannte UID – für "ältere laden".
  final int lowestUid;
  final bool selectable;
  final DateTime? lastSync;
}

/// Schlüssel für eigene Ordnernamen: gilt für dieselbe Adresse auf allen Geräten.
String folderNameKey(String accountEmail, String path) => '${accountEmail.toLowerCase()}\u001f$path';

class Address {
  const Address(this.email, [this.name]);

  final String email;
  final String? name;

  String get label => (name != null && name!.trim().isNotEmpty) ? name! : email;

  @override
  String toString() =>
      (name != null && name!.isNotEmpty) ? '"$name" <$email>' : email;

  @override
  bool operator ==(Object other) =>
      other is Address && other.email.toLowerCase() == email.toLowerCase();

  @override
  int get hashCode => email.toLowerCase().hashCode;

  static String encodeList(List<Address> list) =>
      list.map((a) => '${a.name ?? ''}\u001f${a.email}').join('\u001e');

  static List<Address> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    return raw.split('\u001e').map((e) {
      final parts = e.split('\u001f');
      final name = parts.first.isEmpty ? null : parts.first;
      return Address(parts.length > 1 ? parts[1] : parts.first, name);
    }).toList();
  }
}

/// Eintrag in einer Nachrichtenliste.
class MessageSummary {
  const MessageSummary({
    required this.accountId,
    required this.folderPath,
    required this.uid,
    required this.subject,
    required this.from,
    required this.to,
    required this.date,
    this.cc = const [],
    this.messageId,
    this.preview = '',
    this.isSeen = false,
    this.isFlagged = false,
    this.isAnswered = false,
    this.hasAttachments = false,
    this.size = 0,
    this.hasBody = false,
    this.category = MailCategory.people,
    this.signal = MailSignal.none,
    this.listUnsubscribe,
    this.listUnsubscribePost,
    this.inReplyTo,
    this.references = const [],
    this.snoozedUntil,
    this.readAt,
    this.readReceiptRequested = false,
    this.readReceiptHandled = false,
    this.authHead,
  });

  final String accountId;
  final String folderPath;
  final int uid;
  final String? messageId;
  final String subject;
  final Address from;
  final List<Address> to;
  final List<Address> cc;
  final DateTime date;
  final String preview;
  final bool isSeen;
  final bool isFlagged;
  final bool isAnswered;
  final bool hasAttachments;
  final int size;

  /// Ob der komplette Inhalt lokal (offline) verfügbar ist.
  final bool hasBody;

  /// Bereich im Posteingang (berechnet aus Signalen, Kontakten und Regeln).
  final MailCategory category;

  /// Rohsignal aus den Headern.
  final MailSignal signal;
  final String? listUnsubscribe;
  final String? listUnsubscribePost;

  /// Threading: worauf diese Nachricht antwortet.
  final String? inReplyTo;
  final List<String> references;

  /// Gesetzt, wenn die Nachricht auf "Später" verschoben ist.
  final DateTime? snoozedUntil;

  /// Eigene Nachricht: wann eine Lesebestätigung kam.
  final DateTime? readAt;

  /// Absender bittet um Lesebestätigung (Disposition-Notification-To).
  final bool readReceiptRequested;

  /// Anfrage schon beantwortet oder abgelehnt ($MDNSent).
  final bool readReceiptHandled;

  /// Safety-Check-Ersteinschätzung in der Liste: Authentication-Results, Received-SPF und Reply-To
  /// (mit \u0001 getrennt) – vom Abruf, ohne den Inhalt der Mail
  final String? authHead;

  static String? packAuthHead(String? ar, String? spf, String? replyTo) =>
      (ar == null && spf == null && replyTo == null) ? null : [ar ?? '', spf ?? '', replyTo ?? ''].join('\u0001');

  String? _authPart(int i) {
    final p = authHead?.split('\u0001');
    if (p == null || p.length <= i || p[i].isEmpty) return null;
    return p[i];
  }

  String? get authResults => _authPart(0);
  String? get receivedSpf => _authPart(1);
  String? get replyToEmail => _authPart(2);

  bool get readReceiptPending => readReceiptRequested && !readReceiptHandled;

  UnsubscribeInfo? get unsubscribe =>
      UnsubscribeInfo.parse(listUnsubscribe, listUnsubscribePost: listUnsubscribePost);

  MessageRef get ref => MessageRef(accountId, folderPath, uid);

  MessageSummary copyWith({bool? isSeen, bool? isFlagged, bool? isAnswered}) =>
      MessageSummary(
        accountId: accountId,
        folderPath: folderPath,
        uid: uid,
        messageId: messageId,
        subject: subject,
        from: from,
        to: to,
        cc: cc,
        date: date,
        preview: preview,
        isSeen: isSeen ?? this.isSeen,
        isFlagged: isFlagged ?? this.isFlagged,
        isAnswered: isAnswered ?? this.isAnswered,
        hasAttachments: hasAttachments,
        size: size,
        hasBody: hasBody,
        category: category,
        signal: signal,
        listUnsubscribe: listUnsubscribe,
        listUnsubscribePost: listUnsubscribePost,
        inReplyTo: inReplyTo,
        references: references,
        snoozedUntil: snoozedUntil,
        readAt: readAt,
        readReceiptRequested: readReceiptRequested,
        readReceiptHandled: readReceiptHandled,
        authHead: authHead,
      );
}

/// Eigene Nachricht, auf die noch keine Antwort kam.
class AwaitingReply {
  const AwaitingReply(this.message, this.waitingSince);

  final MessageSummary message;
  final DateTime waitingSince;

  int get days => DateTime.now().difference(waitingSince).inDays;
}

/// Eindeutige Referenz auf eine Nachricht.
class MessageRef {
  const MessageRef(this.accountId, this.folderPath, this.uid);

  final String accountId;
  final String folderPath;
  final int uid;

  @override
  bool operator ==(Object other) =>
      other is MessageRef &&
      other.accountId == accountId &&
      other.folderPath == folderPath &&
      other.uid == uid;

  @override
  int get hashCode => Object.hash(accountId, folderPath, uid);

  @override
  String toString() => '$accountId/$folderPath/$uid';
}

class MailAttachment {
  const MailAttachment({
    required this.fetchId,
    required this.fileName,
    required this.mimeType,
    this.size,
    this.contentId,
    this.isInline = false,
    this.bytes,
  });

  /// Inhalt bereits im Speicher (Anhang einer entschlüsselten PGP-Mail) – nicht vom Server laden
  final Uint8List? bytes;

  final String fetchId;
  final String fileName;
  final String mimeType;
  final int? size;
  final String? contentId;
  final bool isInline;
}

/// Vollständig geladene Nachricht für die Leseansicht.
class MessageContent {
  const MessageContent({
    required this.summary,
    required this.plainText,
    required this.html,
    required this.attachments,
    required this.replyTo,
    this.hasRemoteImages = false,
    this.trust,
    this.trackers = 0,
    this.scripts = 0,
    this.pgp = PgpParts.none,
    this.pgpSig,
  });

  /// PGP: verschlüsselter Inhalt, mitgeschickte Schlüssel, Autocrypt-Kopfzeile
  final PgpParts pgp;

  /// Gesetzt, wenn dieser Inhalt aus einer entschlüsselten PGP-Mail stammt
  final PgpSig? pgpSig;

  /// Safety Check (Pro): Absenderprüfung, verdächtige Links, Herkunft
  final TrustInfo? trust;

  /// Schutz-Statistik: blockierte Zählpixel und entfernte Skripte dieser Mail
  final int trackers;
  final int scripts;

  final MessageSummary summary;
  final String? plainText;
  final String? html;
  final List<MailAttachment> attachments;
  final List<Address> replyTo;
  final bool hasRemoteImages;
}

enum ComposeMode { newMessage, reply, replyAll, forward }

class OutgoingAttachment {
  const OutgoingAttachment({
    required this.fileName,
    required this.bytes,
    this.mimeType,
  });

  final String fileName;
  final List<int> bytes;
  final String? mimeType;
}

/// Alles, was zum Versenden einer Nachricht nötig ist.
class OutgoingMessage {
  const OutgoingMessage({
    required this.accountId,
    required this.to,
    this.cc = const [],
    this.bcc = const [],
    required this.subject,
    required this.body,
    this.attachments = const [],
    this.mode = ComposeMode.newMessage,
    this.original,
    this.requestReadReceipt = false,
    this.signatureHtml,
    this.bodyHtml,
    this.autoSignature = true,
    this.pgpEncrypted,
    this.autocrypt,
  });

  /// PGP/MIME: bereits verschlüsselter Inhalt (armored) – wird nur noch verpackt (RFC 3156)
  final String? pgpEncrypted;

  /// Autocrypt: eigener öffentlicher Schlüssel (Base64), damit andere verschlüsselt antworten können
  final String? autocrypt;

  final String accountId;
  final List<Address> to;
  final List<Address> cc;
  final List<Address> bcc;
  final String subject;
  final String body;
  final List<OutgoingAttachment> attachments;
  final ComposeMode mode;

  /// Bezugsnachricht bei Antwort/Weiterleitung.
  final MessageRef? original;

  /// Lesebestätigung anfordern (Erweiterung "Lesebestätigung").
  final bool requestReadReceipt;


  /// Gestaltete HTML-Signatur (aus dem Webmailer, mit Bildern als data:-Adressen).
  /// Steht nicht im [body]; beim Senden vor das Zitat gesetzt (Text- und HTML-Fassung).
  final String? signatureHtml;

  /// Formatierter Text (fett, Farbe, Größe …) als HTML – nur der Teil vor dem Zitat bzw. der
  /// Signatur; [body] bleibt die Klartext-Fassung. Ohne Formatierung null.
  final String? bodyHtml;

  /// Text-Signatur des Kontos beim Senden ergänzen, falls sie fehlt. Das Verfassen-Fenster
  /// setzt die Signatur selbst (auch „Keine Signatur“) und schaltet das aus.
  final bool autoSignature;

  List<Address> get allRecipients => [...to, ...cc, ...bcc];

  OutgoingMessage withAccount(String accountId) => OutgoingMessage(
        accountId: accountId,
        to: to,
        cc: cc,
        bcc: bcc,
        subject: subject,
        body: body,
        attachments: attachments,
        mode: original == null ? ComposeMode.newMessage : mode,
        original: original == null ? null : MessageRef(accountId, original!.folderPath, original!.uid),
        requestReadReceipt: requestReadReceipt,
        signatureHtml: signatureHtml,
        bodyHtml: bodyHtml,
        autoSignature: autoSignature,
        pgpEncrypted: pgpEncrypted,
        autocrypt: autocrypt,
      );

  static List<Map<String, String?>> _addr(List<Address> l) =>
      [for (final a in l) {'email': a.email, 'name': a.name}];
  static List<Address> _parseAddr(Object? l) => [
        for (final m in (l as List? ?? const []).cast<Map<String, Object?>>())
          Address(m['email']! as String, m['name'] as String?),
      ];

  Map<String, Object?> toJson() => {
        'to': _addr(to),
        'cc': _addr(cc),
        'bcc': _addr(bcc),
        'subject': subject,
        'body': body,
        'mode': mode.name,
        'original': original == null
            ? null
            : {'folder': original!.folderPath, 'uid': original!.uid},
        'requestReadReceipt': requestReadReceipt,
        if (signatureHtml != null) 'signatureHtml': signatureHtml,
        if (bodyHtml != null) 'bodyHtml': bodyHtml,
        if (!autoSignature) 'autoSignature': false,
        if (pgpEncrypted != null) 'pgp': pgpEncrypted,
        if (autocrypt != null) 'autocrypt': autocrypt,
        'attachments': [
          for (final a in attachments)
            {'fileName': a.fileName, 'mimeType': a.mimeType, 'data': base64Encode(a.bytes)},
        ],
      };

  factory OutgoingMessage.fromJson(Map<String, Object?> j, {String accountId = ''}) {
    final o = j['original'] as Map<String, Object?>?;
    return OutgoingMessage(
      accountId: accountId,
      to: _parseAddr(j['to']),
      cc: _parseAddr(j['cc']),
      bcc: _parseAddr(j['bcc']),
      subject: j['subject'] as String? ?? '',
      body: j['body'] as String? ?? '',
      mode: ComposeMode.values.firstWhere((m) => m.name == j['mode'], orElse: () => ComposeMode.newMessage),
      original: o == null ? null : MessageRef(accountId, o['folder']! as String, o['uid']! as int),
      requestReadReceipt: j['requestReadReceipt'] as bool? ?? false,
      signatureHtml: j['signatureHtml'] as String?,
      bodyHtml: j['bodyHtml'] as String?,
      autoSignature: j['autoSignature'] as bool? ?? true,
      pgpEncrypted: j['pgp'] as String?,
      autocrypt: j['autocrypt'] as String?,
      attachments: [
        for (final a in (j['attachments'] as List? ?? const []).cast<Map<String, Object?>>())
          OutgoingAttachment(
            fileName: a['fileName']! as String,
            mimeType: a['mimeType'] as String?,
            bytes: base64Decode(a['data']! as String),
          ),
      ],
    );
  }
}

/// Ergebnis eines Sync-Laufs – für Benachrichtigungen.
class SyncReport {
  SyncReport(this.accountId);

  final String accountId;
  final List<MessageSummary> newInboxMessages = [];
  int foldersSynced = 0;

  /// Geweckte "Später"-Mails – darüber wird immer benachrichtigt.
  bool isReminder = false;

  /// Worüber eine Benachrichtigung erscheinen soll: neue ungelesene Mails von
  /// Personen (Updates und Newsletter bleiben still) sowie Erinnerungen.
  List<MessageSummary> get notifiable => newInboxMessages
      .where((m) => !m.isSeen && (isReminder || m.category == MailCategory.people))
      .toList();
  final List<String> errors = [];

  bool get hasErrors => errors.isNotEmpty;
}
