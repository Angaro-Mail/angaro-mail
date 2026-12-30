/// Die "schlauen" Funktionen von Angaro – reine Logik, ohne Netzwerk:
/// Einordnung (Personen / Updates / Newsletter), Abmelde-Links,
/// Erkennen offener Fragen und Später-Zeitpunkte.
library;

import 'l10n.dart';
import 'models.dart';

/// Bereiche des Posteingangs.
enum MailCategory {
  people,
  updates,
  newsletter;

  String get label => switch (this) {
        people => CoreText.current.people,
        updates => CoreText.current.updates,
        newsletter => CoreText.current.newsletter,
      };

  static MailCategory fromIndex(int? i) =>
      (i == null || i < 0 || i >= values.length) ? people : values[i];
}

/// Was die Header über eine Nachricht verraten (wird beim Abruf gespeichert).
/// Die endgültige Einordnung berücksichtigt zusätzlich bekannte Kontakte und
/// Regeln des Nutzers – siehe [MailStore].
enum MailSignal {
  /// keine Hinweise → vermutlich ein Mensch
  none,

  /// automatisch erzeugt: Rechnung, Bestellung, Code, Benachrichtigung …
  automated,

  /// Verteiler / Newsletter / Marketing
  bulk,

  /// Zustell- oder Lesebericht – immer "Updates", auch von Kontakten.
  report,
}

/// Header, die beim Abruf zusätzlich geholt werden.
const smartHeaderFields = [
  'LIST-UNSUBSCRIBE',
  'LIST-UNSUBSCRIBE-POST',
  'LIST-ID',
  'PRECEDENCE',
  'AUTO-SUBMITTED',
  'X-AUTO-RESPONSE-SUPPRESS',
  'FEEDBACK-ID',
  'X-CAMPAIGN',
  'X-MAILGUN-TAG',
  'X-CSA-COMPLAINTS',
  'REFERENCES',
  'DISPOSITION-NOTIFICATION-TO',
  // Safety Check in der Liste: Ergebnis der Absender-Prüfung des eigenen Mailservers
  'AUTHENTICATION-RESULTS',
  'RECEIVED-SPF',
];

class MailClassifier {
  MailClassifier._();

  static final _noReply = RegExp(
      r'^(no-?reply|do-?not-?reply|donotreply|noreply[-.+].*|notifications?|notify|alerts?|'
      r'mailer-daemon|postmaster|bounces?|automated|system|newsletter|news|marketing|info-noreply)'
      r'(\+.*)?$',
      caseSensitive: false);

  static final _transactional = RegExp(
      r'rechnung|invoice|receipt|quittung|beleg|zahlung|payment|bezahlt|paid|'
      r'bestellung|order|auftrag|versand|versendet|shipped|lieferung|delivery|zugestellt|'
      r'passwort|password|code|anmeld|login|sign.?in|verif|bestätig|confirm|'
      r'termin|appointment|buchung|booking|reservierung|ticket|'
      r'kontoauszug|statement|mahnung|erinnerung|reminder|sicherheit|security',
      caseSensitive: false);

  /// Liest die Signale aus den Headern ([headers] mit klein geschriebenen Namen).
  static MailSignal signalOf({
    required String fromEmail,
    required String subject,
    required Map<String, String> headers,
  }) {
    String? h(String name) => headers[name];
    final local = fromEmail.split('@').first;
    final precedence = h('precedence')?.toLowerCase().trim();
    final autoSubmitted = h('auto-submitted')?.toLowerCase().trim();

    final isList = h('list-unsubscribe') != null ||
        h('list-id') != null ||
        precedence == 'bulk' ||
        precedence == 'list' ||
        h('x-campaign') != null ||
        h('x-csa-complaints') != null ||
        (h('feedback-id')?.toLowerCase().contains('campaign') ?? false);
    final isAuto = (autoSubmitted != null && autoSubmitted != 'no') ||
        h('x-auto-response-suppress') != null ||
        precedence == 'junk' ||
        precedence == 'auto_reply' ||
        _noReply.hasMatch(local);
    final looksTransactional = _transactional.hasMatch(subject);

    if (isList) {
      // Viele Shops schicken auch Rechnungen über Newsletter-Systeme.
      return looksTransactional ? MailSignal.automated : MailSignal.bulk;
    }
    if (isAuto) return MailSignal.automated;
    return MailSignal.none;
  }

  /// Ob der eigene Text (ohne Zitat und Signatur) eine Frage stellt –
  /// dann warten wir auf eine Antwort.
  static bool asksQuestion(String text) => ownText(text).contains('?');

  /// Nur der selbst geschriebene Teil einer Nachricht.
  static String ownText(String text) {
    final lines = <String>[];
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t == '--' || t == '-- ') break; // Signatur
      if (RegExp(r'^(Am|On) .{4,120}(schrieb|wrote).*:$').hasMatch(t)) break;
      if (t.startsWith('-----') && t.toLowerCase().contains('nachricht')) break;
      if (t.startsWith('-----') && t.toLowerCase().contains('message')) break;
      if (t.startsWith('>')) continue;
      lines.add(line);
    }
    return lines.join('\n');
  }
}

/// Wie man sich von einem Newsletter abmelden kann (RFC 2369 / RFC 8058).
class UnsubscribeInfo {
  const UnsubscribeInfo({this.httpUrl, this.mailto, this.oneClick = false});

  final Uri? httpUrl;
  final Uri? mailto;

  /// Abmelden per HTTP-POST ohne Webseite (RFC 8058).
  final bool oneClick;

  bool get isAvailable => httpUrl != null || mailto != null;

  static UnsubscribeInfo? parse(String? listUnsubscribe, {String? listUnsubscribePost}) {
    if (listUnsubscribe == null || listUnsubscribe.trim().isEmpty) return null;
    Uri? http;
    Uri? mail;
    for (final m in RegExp(r'<([^>]+)>').allMatches(listUnsubscribe)) {
      final uri = Uri.tryParse(m.group(1)!.trim().replaceAll(RegExp(r'\s'), ''));
      if (uri == null) continue;
      if ((uri.scheme == 'https' || uri.scheme == 'http') && http == null) http = uri;
      if (uri.scheme == 'mailto' && mail == null) mail = uri;
    }
    final info = UnsubscribeInfo(
      httpUrl: http,
      mailto: mail,
      oneClick: http != null &&
          (listUnsubscribePost?.toLowerCase().contains('one-click') ?? false),
    );
    return info.isAvailable ? info : null;
  }
}

/// Vorschläge für "Später".
enum SnoozeKind { tonight, later, tomorrow, weekend, nextWeek }

class SnoozePreset {
  const SnoozePreset(this.label, this.until, this.kind);

  final String label;
  final DateTime until;
  final SnoozeKind kind;

  static List<SnoozePreset> presets(DateTime now) {
    DateTime at(DateTime day, int hour) => DateTime(day.year, day.month, day.day, hour);
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final t = CoreText.current;
    final list = <SnoozePreset>[];
    if (now.hour < 17) {
      list.add(SnoozePreset(t.snoozeTonight, at(today, 18), SnoozeKind.tonight));
    } else {
      list.add(SnoozePreset(t.snoozeIn3Hours, now.add(const Duration(hours: 3)), SnoozeKind.later));
    }
    list.add(SnoozePreset(t.snoozeTomorrow, at(tomorrow, 8), SnoozeKind.tomorrow));
    // Samstag 9:00 (falls schon Wochenende: nächster Samstag)
    var toSaturday = (DateTime.saturday - now.weekday + 7) % 7;
    if (toSaturday == 0) toSaturday = 7;
    list.add(SnoozePreset(t.snoozeWeekend, at(today.add(Duration(days: toSaturday)), 9), SnoozeKind.weekend));
    final monday = today.add(Duration(days: 8 - now.weekday));
    list.add(SnoozePreset(t.snoozeNextWeek, at(monday, 8), SnoozeKind.nextWeek));
    return list;
  }
}

// ------------------------------------------------------- Pillen im Posteingang
// Wie im Webmailer (web/lib/mail/classify.ts → kindOf): Erkennung am Betreff, mehrsprachig.
// Rechnung geht vor Bestellung („Rechnung zu deiner Bestellung“).

/// Pillen im Posteingang: Alle, Bestellungen, Newsletter, Rechnungen.
/// Pillen im Posteingang; unread = nur ungelesene
enum MailKind { all, unread, flagged, orders, newsletter, invoices }

final _invoiceRe = RegExp(
    r'rechnung|invoice|receipt|quittung|zahlungsbeleg|zahlungsbestätigung|payment (confirmation|received)|fattura|ricevuta|facture|reçu|factura|recibo|fatura|nota fiscal|faktura|paragon|factuur|kvitto|kvittering|rachunek|рахунок|квитанц|fiş|makbuz|gutschrift|credit note|abrechnung|beitragsvorschreibung|vorschreibung',
    caseSensitive: false);
final _orderRe = RegExp(
    r'bestellung|bestellt|\border|auftrag|versand|versendet|verschickt|shipped|shipping|dispatch|lieferung|delivery|delivered|zugestellt|sendung|paket|parcel|package|tracking|sendungsverfolgung|ordine|spedi|commande|expédi|livraison|pedido|envío|enviado|encomenda|entrega|zamówienie|wysyłk|bestelling|verzonden|beställning|leverans|bestilling|forsendelse|sipariş|kargo|замовлення|objednávk|zásilk',
    caseSensitive: false);

/// Pille einer Nachricht (nur Rechnungen, Bestellungen, Newsletter – sonst null = nur unter „Alle“).
MailKind? kindOf(String? subject, MailCategory category) {
  final s = subject ?? '';
  if (_invoiceRe.hasMatch(s)) return MailKind.invoices;
  if (_orderRe.hasMatch(s)) return MailKind.orders;
  return category == MailCategory.newsletter ? MailKind.newsletter : null;
}

extension MailKindMatch on MailKind {
  bool matches(MessageSummary m) =>
      this == MailKind.all ||
      (this == MailKind.unread ? !m.isSeen : this == MailKind.flagged ? m.isFlagged : kindOf(m.subject, m.category) == this);
}
