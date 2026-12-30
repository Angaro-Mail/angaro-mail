// Erzeugt aus web/lib/leak-alert-i18n.ts (LEAK_TEXT.de) – Texte für Leak Alert in den Apps, Übersetzungen in den l10n-Dateien.
// ignore_for_file: non_constant_identifier_names

import '../l10n/tr.dart';

abstract final class LeakT {
  static String get nav => tr("Leak Alert");
  static String get lead => tr("Alle deine Adressen – Angaro-Konto, Mail-Konten, Angaro-Adressen, Aliase und Chapar – werden jede Woche automatisch geprüft. Taucht eine in einem neuen Datenleck auf, bekommst du sofort eine Mitteilung. Abgeglichen wird mit über 800 bekannten Datenlecks mit mehr als 11 Milliarden Datensätzen.");
  static String get proOnly => tr("Die Überwachung deiner Adressen gibt es mit Angaro Pro. Den Passwort-Check darunter kannst du immer nutzen.");
  static String get toPro => tr("Zu Angaro Pro");
  static String get unavailable => tr("Leak Alert ist gerade nicht verfügbar.");
  static String get consent => tr("Zum Prüfen schickt die Angaro Cloud deine Adressen (ohne deine IP-Adresse) an XposedOrNot (Jejo InfoSec, Indien; Server in den USA). Laut Anbieter werden die Abfragen dort nicht gespeichert. Mehr in der Datenschutzerklärung.");
  static String get turnOn => tr("Leak Alert einschalten");
  static String get turnOff => tr("Ausschalten");
  static String get watch => tr("Überwachen");
  static String get srcLogin => tr("Angaro-Konto");
  static String get srcAccounts => tr("Mail-Konten");
  static String get srcAngaro => tr("@angaro.me und Aliase");
  static String get srcChapar => tr("Chapar-Adressen");
  static String get notify => tr("Melden per");
  static String get push => tr("Mitteilung (alle Geräte)");
  static String get mail => tr("E-Mail");
  static String get riskHigh => tr("Risiko: hoch");
  static String get riskMid => tr("Risiko: mittel");
  static String get riskLow => tr("Risiko: niedrig");
  static String get riskNone => tr("Keine offenen Funde");
  static String openN(Object n) => tr("{n} offene Funde", {'n': n});
  static String get openOne => tr("1 offener Fund");
  static String withPw(Object n) => tr("{n} mit Passwort", {'n': n});
  static String checked(Object date) => tr("zuletzt geprüft {date}", {'date': date});
  static String get never => tr("noch nicht geprüft");
  static String get checking => tr("Wird geprüft …");
  static String get checkNow => tr("Jetzt prüfen");
  static String get addresses => tr("Überwachte Adressen");
  static String get clean => tr("sauber");
  static String leaksN(Object n) => tr("{n} Lecks", {'n': n});
  static String get leakOne => tr("1 Leck");
  static String breachOf(Object date) => tr("Datenleck vom {date}", {'date': date});
  static String foundOn(Object date) => tr("gefunden am {date}", {'date': date});
  static String records(Object n) => tr("{n} betroffene Konten", {'n': n});
  static String get affected => tr("Betroffen");
  static String get passwords => tr("Passwörter");
  static String get urgent => tr("Dringend");
  static String get older => tr("Älter");
  static String get done => tr("Erledigt");
  static String get reopen => tr("Wieder öffnen");
  static String actPw(Object name) => tr("Passwort bei {name} ändern – und überall, wo du es noch nutzt", {'name': name});
  static String actSafety(Object domain) => tr("Safety Check warnt 90 Tage bei Mails von {domain}", {'domain': domain});
  static String get actPhone => tr("Telefonnummer betroffen: Vorsicht bei Anrufen und SMS");
  static String get actAddr => tr("Postadresse betroffen: Vorsicht bei Briefen mit Zahlungsaufforderung");
  static String get none => tr("Keine Funde – deine Adressen tauchen in keinem bekannten Datenleck auf.");
  static String get noneYet => tr("Nach dem Einschalten dauert die erste Prüfung etwa eine Minute.");
  static String showDone(Object n) => tr("Erledigte anzeigen ({n})", {'n': n});
  static String get hideDone => tr("Erledigte ausblenden");
  static String get deleteAll => tr("Alle Funde und Einstellungen löschen");
  static String get deleteAsk => tr("Alle Funde und Einstellungen von Leak Alert löschen?");
  static String get pwTitle => tr("Passwort-Check");
  static String get pwLead => tr("Geprüft wird nur auf deinem Gerät – das Passwort verlässt es nie (nur die ersten 5 Zeichen seines Prüfwerts).");
  static String pwFound(Object n) => tr("{n}× in Lecks", {'n': n});
  static String get pwClean => tr("nicht gefunden");
  static String get pwInput => tr("Beliebiges Passwort prüfen …");
  static String get pwCheck => tr("Prüfen");
  static String pwBad(Object n) => tr("Dieses Passwort kommt {n}-mal in Datenlecks vor. Bitte nicht verwenden.", {'n': n});
  static String get pwOk => tr("In keinem bekannten Datenleck gefunden.");
  static String get pwError => tr("Passwort-Check gerade nicht erreichbar.");
  static String kind(String k) => switch (k) { "login" => tr("Angaro-Konto"), "account" => tr("Mail-Konto"), "angaro" => tr("Angaro-Adresse"), "alias" => tr("Alias"), "chapar" => tr("Chapar"), _ => k };
  static String pw(String k) => switch (k) { "plain" => tr("im Klartext gespeichert"), "easy" => tr("leicht zu knacken (schwach gespeichert)"), "hard" => tr("gut geschützt gespeichert"), "unknown" => tr("unbekannt"), _ => k };
  static String data(String k) => switch (k) { "email" => tr("E-Mail"), "password" => tr("Passwort"), "name" => tr("Name"), "phone" => tr("Telefon"), "address" => tr("Adresse"), "username" => tr("Benutzername"), "birth" => tr("Geburtsdatum"), "ip" => tr("IP-Adresse"), "other" => tr("Weitere Daten"), _ => k };
}
