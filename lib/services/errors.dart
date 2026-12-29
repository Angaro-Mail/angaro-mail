import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';

import '../l10n/tr.dart';

/// Fehlermeldung für Endnutzer: verständlicher Text plus Fehlercode für den Support
/// (Codes wie im Webmailer, siehe ErrorCodes). Beispiel: „Keine Internetverbindung. … (Fehlercode E901)“
String friendlyError(Object error) {
  var code = ErrorCodes.of(error);
  if (error is CloudException) {
    // Anbieter ohne Kalender-/Kontaktzugang (z. B. Hostinger) – Satz statt Fehlercode (= web/lib/no-dav-i18n.ts)
    final d = noDavText(error.code, error.message);
    if (d != null) return d;
    if (error.isOffline) {
      code = 'E401';
    } else if (error.isUnauthorized) {
      code = 'E301';
    } else if (error.message.trim().isNotEmpty) {
      // Meldungen von Angaro Cloud sind schon verständlich formuliert
      return '${tr(error.message)} (${tr('Fehlercode {code}', {'code': 'C${error.status}'})})';
    }
  }
  // Bereits verständlich und übersetzt (mit Servername) – nur den Code anhängen
  if (error is MailConnectionException && error.message.trim().isNotEmpty) {
    return '${error.message} (${tr('Fehlercode {code}', {'code': code})})';
  }
  var text = errorText(code);
  if (code == 'E501') {
    final r = ErrorCodes.reason(error);
    if (r.isNotEmpty) text = '${text.replaceFirst(RegExp(r'\.$'), '')}: $r';
  }
  return '$text (${tr('Fehlercode {code}', {'code': code})})';
}

String errorText(String code) => switch (code) {
    'E101' => tr('Der Mailserver hat die Anmeldung abgelehnt. Bitte prüfe Benutzername und Passwort – manche Anbieter verlangen ein App-Passwort.'),
    'E102' => tr('Die Anmeldung bei Google oder Microsoft ist abgelaufen. Bitte verbinde das Konto in den Einstellungen neu.'),
    'E201' => tr('Der Mailserver wurde nicht gefunden. Bitte prüfe die Serveradresse in den Kontoeinstellungen.'),
    'E202' => tr('Der Mailserver antwortet gerade nicht. Bitte versuche es in ein paar Minuten noch einmal.'),
    'E203' => tr('Angaro erreicht deinen Mailserver gerade nicht. Das liegt an unserer Seite – wir kümmern uns darum.'),
    'E204' => tr('Die sichere Verbindung zum Mailserver ist fehlgeschlagen. Bitte prüfe Port und Verschlüsselung (SSL/STARTTLS).'),
    'E205' => tr('Diese Serveradresse oder dieser Port ist hier nicht erlaubt.'),
    'E301' => tr('Deine Sitzung ist abgelaufen. Bitte melde dich erneut an.'),
    'E302' => tr('Bitte bestätige zuerst deine E-Mail-Adresse – den Link haben wir dir geschickt.'),
    'E303' => tr('Zu viele Anfragen in kurzer Zeit. Bitte warte einen Moment.'),
    'E401' => tr('Angaro Cloud ist gerade nicht erreichbar. Deine Mails sind sicher – bitte versuche es später noch einmal.'),
    'E501' => tr('Der Mailserver hat die Aktion abgelehnt.'),
    'E502' => tr('Die Nachricht oder der Ordner existiert nicht mehr. Bitte aktualisiere die Ansicht.'),
    'E503' => tr('Das unterstützt dein Mailserver leider nicht.'),
    'E504' => tr('Das Postfach ist voll. Bitte lösche alte Mails oder leere den Papierkorb.'),
    'E505' => tr('Der Mailserver hat die Mail nicht angenommen. Bitte prüfe die Empfängeradressen.'),
    'E506' => tr('Die Mail ist zu groß für deinen Mailserver. Bitte verkleinere die Anhänge.'),
    'E901' => tr('Keine Internetverbindung. Bitte prüfe WLAN oder mobile Daten.'),
    'E999' => tr('Etwas ist schiefgelaufen. Bitte versuche es noch einmal.'),
    _ => tr('Etwas ist schiefgelaufen. Bitte versuche es noch einmal.'),
  };

/// Netz kurz weg (Hintergrund, Funkloch, Aufwachen am iPad) – kein Programmfehler, nicht melden.
/// Anmeldung am Mailserver abgelehnt (falsches/abgelaufenes Passwort) – kein Fehler der App,
/// die Person sieht den Hinweis am Konto; nicht als Fehlerbericht melden
bool isMailAuthFailure(Object e) {
  if (e is MailConnectionException && e.kind == MailErrorKind.authentication) return true;
  return RegExp(r'Anmeldung bei .* fehlgeschlagen|AUTHENTICATIONFAILED|Invalid credentials|authentication failed|LOGIN failed', caseSensitive: false).hasMatch('$e');
}

bool isTransientNetworkError(Object e) {
  if (e is SocketException || e is HttpException || e is TimeoutException || e is HandshakeException) return true;
  if (e is OSError) return const {9, 32, 50, 51, 54, 57, 60, 61, 64, 65, 101, 103, 104, 107, 110, 111, 113}.contains(e.errorCode);
  if (e is CloudException) return e.status == 0;
  if (e is MailConnectionException) return e.kind == MailErrorKind.network;
  // Überwachung (IDLE): Verbindung im Hintergrund vom System getrennt – kommt als StateError/Text
  // („Bad state: connection lost: SocketException: Bad file descriptor“), verbindet sich von selbst neu
  if (e is StateError || e is String) {
    return RegExp(r'connection lost|SocketException|Bad file descriptor|Connection reset|Broken pipe|Connection closed|no server greeting|^Bad state: timeout$|timed? ?out', caseSensitive: false)
        .hasMatch('$e'.trim());
  }
  return false;
}

/// „Kein Kalender (CalDAV) / Keine Kontakte (CardDAV) beim Anbieter gefunden [Hostinger]“ → verständlicher Satz
String? noDavText(String code, String message) {
  if (code != 'unsupported') return null;
  final cal = message.contains('(CalDAV)'), card = message.contains('(CardDAV)');
  if (!cal && !card) return null;
  final p = RegExp(r'\[([^\]]+)\]\s*$').firstMatch(message)?.group(1);
  if (cal) {
    return p != null
        ? tr('{p} bietet keinen Kalenderzugang für andere Apps (CalDAV). Die Termine dieses Kontos siehst du nur bei {p} im Browser – deine Angaro-Kalender funktionieren trotzdem.', {'p': p})
        : tr('Dein Mail-Anbieter bietet keinen Kalenderzugang für andere Apps (CalDAV). Deine Angaro-Kalender funktionieren trotzdem.');
  }
  return p != null
      ? tr('{p} bietet keinen Kontaktzugang für andere Apps (CardDAV). Deine Kontakte bleiben in Angaro gespeichert.', {'p': p})
      : tr('Dein Mail-Anbieter bietet keinen Kontaktzugang für andere Apps (CardDAV). Deine Kontakte bleiben in Angaro gespeichert.');
}
