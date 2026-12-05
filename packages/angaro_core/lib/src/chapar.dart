import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart';

import 'mime_utils.dart';
import 'models.dart';

/// Chapar (Angaro Pro): Wegwerf-Empfangsadressen @chaparbox.com – nur Empfang.
/// Die Mails liegen verschlüsselt in der Angaro Cloud (nach 30 Tagen gelöscht).

enum ChaparState { active, off, expired, paused }

class ChaparAlias {
  ChaparAlias({
    required this.id,
    required this.address,
    required this.label,
    required this.state,
    required this.notify,
    required this.expiresAt,
    required this.total,
    required this.unread,
  });

  factory ChaparAlias.fromJson(Map<String, Object?> j) => ChaparAlias(
        id: j['id'] as String? ?? '',
        address: j['address'] as String? ?? '',
        label: j['label'] as String? ?? '',
        state: ChaparState.values.firstWhere((s) => s.name == j['state'], orElse: () => ChaparState.off),
        notify: j['notify'] == true,
        expiresAt: j['expiresAt'] is num ? DateTime.fromMillisecondsSinceEpoch((j['expiresAt'] as num).toInt()) : null,
        total: (j['total'] as num?)?.toInt() ?? 0,
        unread: (j['unread'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String address;
  final String label;
  final ChaparState state;
  final bool notify;
  final DateTime? expiresAt;
  final int total;
  final int unread;
}

class ChaparList {
  ChaparList({required this.pro, required this.domain, required this.max, required this.aliases});

  factory ChaparList.fromJson(Map<String, Object?> j) => ChaparList(
        pro: j['pro'] == true,
        domain: j['domain'] as String? ?? 'chaparbox.com',
        max: (j['max'] as num?)?.toInt() ?? 20,
        aliases: [for (final a in (j['aliases'] as List? ?? const [])) ChaparAlias.fromJson((a as Map).cast<String, Object?>())],
      );

  final bool pro;
  final String domain;
  final int max;
  final List<ChaparAlias> aliases;

  int get unread => aliases.fold(0, (n, a) => n + a.unread);
}

class ChaparMail {
  ChaparMail({
    required this.id,
    required this.aliasId,
    required this.receivedAt,
    required this.from,
    required this.fromName,
    required this.subject,
    required this.snippet,
    required this.seen,
  });

  factory ChaparMail.fromJson(Map<String, Object?> j) => ChaparMail(
        id: j['id'] as String? ?? '',
        aliasId: j['aliasId'] as String? ?? '',
        receivedAt: DateTime.fromMillisecondsSinceEpoch(((j['receivedAt'] as num?) ?? 0).toInt()),
        from: j['from'] as String? ?? '',
        fromName: j['fromName'] as String? ?? '',
        subject: j['subject'] as String? ?? '',
        snippet: j['snippet'] as String? ?? '',
        seen: j['seen'] == true,
      );

  final String id;
  final String aliasId;
  final DateTime receivedAt;
  final String from;
  final String fromName;
  final String subject;
  final String snippet;
  bool seen;

  Address get sender => Address(from, fromName.isEmpty ? null : fromName);

  MessageSummary get summary => MessageSummary(
        accountId: 'chapar',
        folderPath: aliasId,
        uid: 0,
        subject: subject,
        from: sender,
        to: const [],
        cc: const [],
        date: receivedAt,
      );
}

/// Rohtext lokal aufbereiten: Text, HTML ohne Bilder von außen und Zählpixel, Anhänge
/// [allowRemote]: externe Bilder laden („Bilder laden“) – sonst werden sie beim Aufbereiten entfernt.
MessageContent chaparContent(ChaparMail mail, List<int> raw, {bool allowRemote = false}) {
  final m = MimeMessage.parseFromData(raw is Uint8List ? raw : Uint8List.fromList(raw));
  final html = m.decodeTextHtmlPart();
  return MessageContent(
    summary: mail.summary,
    plainText: MimeUtils.plainTextOf(m),
    html: html == null ? null : MimeUtils.sanitizeHtml(MimeUtils.inlineCidImages(html, m), allowRemote: allowRemote),
    attachments: MimeUtils.attachmentsOf(m),
    replyTo: const [],
    hasRemoteImages: html != null && MimeUtils.hasRemoteContent(html),
  );
}
