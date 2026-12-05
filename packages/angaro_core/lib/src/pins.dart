// Angepinnte Mails: bleiben oben im Posteingang. Abgeglichen als Dokumente der Sammlung „pins“
// (Ende-zu-Ende verschlüsselt) – dieselben Einträge wie im Webmailer (web/lib/pins.ts).
import 'models.dart';

const pinsCollection = 'pins';

/// FNV-1a über UTF-16-Einheiten, Basis 36 – gleich wie `fnv()` im Webmailer.
String _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(36);
}

/// Vergleichsschlüssel: Konto (klein geschrieben) + Message-ID
String pinKey(String account, String messageId) => '${account.toLowerCase()}\u001f$messageId';

/// Dokument-ID am Server – gleich wie `pinId()` im Webmailer, damit beide denselben Eintrag treffen.
String pinId(String account, String messageId) =>
    'p-${_fnv(pinKey(account, messageId))}-${_fnv('$messageId#${account.toLowerCase()}')}';

class Pin {
  const Pin({
    required this.id,
    required this.account,
    required this.messageId,
    required this.folder,
    required this.uid,
    required this.subject,
    required this.fromName,
    required this.fromEmail,
    required this.date,
    required this.pinnedAt,
  });

  final String id;

  /// Konto (E-Mail-Adresse)
  final String account;
  final String messageId;
  final String folder;
  final int uid;
  final String subject;
  final String fromName;
  final String fromEmail;
  final DateTime date;
  final DateTime pinnedAt;

  String get key => pinKey(account, messageId);

  static Pin? fromDoc(String id, Map<String, Object?> d) {
    final account = d['account'], messageId = d['messageId'];
    if (account is! String || messageId is! String || account.isEmpty || messageId.isEmpty) return null;
    DateTime ms(Object? v) => DateTime.fromMillisecondsSinceEpoch(v is num ? v.toInt() : 0);
    return Pin(
      id: id,
      account: account,
      messageId: messageId,
      folder: d['folder'] as String? ?? '',
      uid: (d['uid'] as num?)?.toInt() ?? 0,
      subject: d['subject'] as String? ?? '',
      fromName: d['fromName'] as String? ?? '',
      fromEmail: d['fromEmail'] as String? ?? '',
      date: ms(d['date']),
      pinnedAt: ms(d['pinnedAt']),
    );
  }

  static Pin of(String accountEmail, MessageSummary m) => Pin(
        id: pinId(accountEmail, m.messageId!),
        account: accountEmail,
        messageId: m.messageId!,
        folder: m.ref.folderPath,
        uid: m.ref.uid,
        subject: m.subject,
        fromName: m.from.name ?? '',
        fromEmail: m.from.email,
        date: m.date,
        pinnedAt: DateTime.now(),
      );

  Map<String, Object?> toDoc() => {
        'account': account,
        'messageId': messageId,
        'folder': folder,
        'uid': uid,
        'subject': subject,
        'fromName': fromName,
        'fromEmail': fromEmail,
        'date': date.millisecondsSinceEpoch,
        'pinnedAt': pinnedAt.millisecondsSinceEpoch,
      };
}
