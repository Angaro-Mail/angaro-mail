import 'models.dart';

part 'l10n_it.dart';
part 'l10n_fr.dart';
part 'l10n_es.dart';
part 'l10n_pt.dart';
part 'l10n_nl.dart';
part 'l10n_pl.dart';
part 'l10n_tr.dart';
part 'l10n_uk.dart';
part 'l10n_cs.dart';
part 'l10n_sv.dart';
part 'l10n_da.dart';


/// Texte, die im Kern entstehen (Ordnernamen, Zitat-Kopfzeilen, Fehler …).
/// Die App setzt [CoreText.current] passend zur Gerätesprache.
abstract class CoreText {
  const CoreText();

  static CoreText current = const CoreTextDe();

  /// Sprache des Geräts (wie angaro.io), sonst Englisch.
  static CoreText forLanguage(String code) => switch (code.toLowerCase().split(RegExp('[-_]')).first) {
        'de' => const CoreTextDe(),
        'it' => const CoreTextIt(),
        'fr' => const CoreTextFr(),
        'es' => const CoreTextEs(),
        'pt' => const CoreTextPt(),
        'nl' => const CoreTextNl(),
        'pl' => const CoreTextPl(),
        'tr' => const CoreTextTr(),
        'uk' => const CoreTextUk(),
        'cs' => const CoreTextCs(),
        'sv' => const CoreTextSv(),
        'da' => const CoreTextDa(),
        _ => const CoreTextEn(),
      };

  String get languageCode;

  // Bereiche
  String get people;
  String get updates;
  String get newsletter;

  // Ordner
  String get inbox;
  String get sent;
  String get drafts;
  String get trash;
  String get junk;
  String get archive;
  String get allMail;

  /// Name eines neu angelegten Archiv-Ordners auf dem Server.
  String get archiveFolderName;

  /// Anzeigename des Quarantäne-Ordners (am Server immer „Quarantine“)
  String get quarantineName;

  /// Übersetzter Name eines Standardordners.
  String folderRoleName(FolderRole role);
  String folderMissing(String name);
  String folderNameInvalid(String separator);
  String folderExists(String name);

  // Später
  String get snoozeTonight;
  String get snoozeIn3Hours;
  String get snoozeTomorrow;
  String get snoozeWeekend;
  String get snoozeNextWeek;

  // Schreiben
  String get replyPrefix;
  String get forwardPrefix;
  String quoteHeader(String date, String sender);
  String get forwardTitle;
  String get from;
  String get date;
  String get subject;
  String get to;
  String get cc;
  String dateTime(DateTime d);
  String get unknownSender;
  String readReceiptSubject(String subject);

  /// Text der Lesebestätigung (Datum bereits formatiert)
  String readReceiptText(String subject, String date);

  // Erweiterungen
  String get extAi;
  String get extAiDesc;
  String get extTemplates;
  String get extTemplatesDesc;
  String get extAccounts;
  String get extAccountsDesc;
  String get extThemes;
  String get extThemesDesc;
  String get extRules;
  String get extRulesDesc;
  String get extPgp;
  String get extPgpDesc;
  String get extLargeFiles;
  String get extLargeFilesDesc;
  String get extReminders;
  String get extRemindersDesc;
  String get extFocus;
  String get extFocusDesc;
  String get extMailTools;
  String get extMailToolsDesc;

  Map<String, String> get paletteNames;

  // Fehler
  String authFailed(String server);
  String tlsFailed(String server);
  String unreachable(String server);
  String serverError(String server, String text);
  String noPassword(String email);
  String get msSendRelogin;
  String get archiveCreateFailed;
  String get cloudBadResponse;
  String get cloudOffline;
  String get cloudTimeout;
  String get cloudTls;
  String get cloudSignInRequired;
  String get invalidRecoveryCode;
  String get decryptFailed;
}

String _two(int v) => v.toString().padLeft(2, '0');

class CoreTextDe extends CoreText {
  const CoreTextDe();

  @override
  String get languageCode => 'de';
  @override
  String get people => 'Personen';
  @override
  String get updates => 'Updates';
  @override
  String get newsletter => 'Newsletter';
  @override
  String get inbox => 'Posteingang';
  @override
  String get sent => 'Gesendet';
  @override
  String get drafts => 'Entwürfe';
  @override
  String get trash => 'Papierkorb';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archiv';
  @override
  String get allMail => 'Alle Nachrichten';
  @override
  String get archiveFolderName => 'Archiv';
  @override
  String get quarantineName => 'Quarantäne';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Posteingang',
        FolderRole.sent => 'Gesendet',
        FolderRole.drafts => 'Entwürfe',
        FolderRole.trash => 'Papierkorb',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archiv',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Den Ordner „$name“ gibt es am Server nicht mehr.';
  @override
  String folderNameInvalid(String separator) => 'Der Name darf kein „$separator“ enthalten.';
  @override
  String folderExists(String name) => 'Ein Ordner „$name“ existiert bereits.';
  @override
  String get snoozeTonight => 'Heute Abend';
  @override
  String get snoozeIn3Hours => 'In 3 Stunden';
  @override
  String get snoozeTomorrow => 'Morgen früh';
  @override
  String get snoozeWeekend => 'Am Wochenende';
  @override
  String get snoozeNextWeek => 'Nächste Woche';
  @override
  String get replyPrefix => 'AW: ';
  @override
  String get forwardPrefix => 'WG: ';
  @override
  String quoteHeader(String date, String sender) => 'Am $date schrieb $sender:';
  @override
  String get forwardTitle => '---------- Weitergeleitete Nachricht ----------';
  @override
  String get from => 'Von';
  @override
  String get date => 'Datum';
  @override
  String get subject => 'Betreff';
  @override
  String get to => 'An';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year} um ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'unbekannt';
  @override
  String readReceiptSubject(String subject) => 'Gelesen: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Ihre Nachricht „$subject“ vom $date wurde gelesen.\n\nDas bestätigt, dass die Nachricht angezeigt wurde – nicht, dass sie gelesen oder verstanden wurde.';
  @override
  String get extAi => 'KI-Assistent';
  @override
  String get extAiDesc => 'Zusammenfassungen und Antwortvorschläge';
  @override
  String get extTemplates => 'Vorlagen & Senden planen';
  @override
  String get extTemplatesDesc => 'Textbausteine und Mails zur gewünschten Zeit';
  @override
  String get extAccounts => 'Mehrere Signaturen';
  @override
  String get extAccountsDesc => 'Mehrere Signaturen je Konto';
  @override
  String get extThemes => 'Design-Pakete';
  @override
  String get extThemesDesc => 'Zusätzliche Farbwelten und tiefschwarzer Dunkelmodus';
  @override
  @override
  @override
  String get extRules => 'Regeln & Filter';
  @override
  String get extRulesDesc => 'Mails automatisch in Ordner legen, markieren oder weiterleiten – direkt am Mailserver.';
  @override
  String get extPgp => 'Verschlüsselte Mails (PGP)';
  @override
  String get extPgpDesc => 'Mails Ende-zu-Ende verschlüsseln und signieren – mit einem Klick.';
  @override
  String get extLargeFiles => 'Große Anhänge';
  @override
  String get extLargeFilesDesc => 'Dateien bis 2 GB als verschlüsselten Link senden, gespeichert in Deutschland.';
  @override
  String get extReminders => 'Erinnerungen';
  @override
  String get extRemindersDesc => 'Erinnerung vor Fristen und offenen Zusagen.';
  @override
  String get extFocus => 'Ruhezeiten & VIP';
  @override
  String get extFocusDesc => 'Abends nur Mails von wichtigen Menschen melden.';
  @override
  String get extMailTools => 'Senden rückgängig & PDF';
  @override
  String get extMailToolsDesc => 'Gesendete Mail noch zurückholen und Mails als PDF sichern.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro-Navy',
        'gold': 'Gold',
        'wald': 'Wald',
        'sonnenuntergang': 'Sonnenuntergang',
        'traube': 'Traube',
        'kirsche': 'Kirsche',
        'graphit': 'Graphit',
        'wolke': 'Wolke',
        'salbei': 'Salbei',
        'sand': 'Sand',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Anmeldung bei $server fehlgeschlagen. Benutzername oder Passwort prüfen '
      '(bei Gmail/iCloud/Outlook ggf. ein App-Passwort verwenden).';
  @override
  String tlsFailed(String server) => 'Sichere Verbindung zu $server nicht möglich (Zertifikat/TLS).';
  @override
  String unreachable(String server) => '$server ist nicht erreichbar. Internetverbindung und Servername prüfen.';
  @override
  String serverError(String server, String text) => 'Fehler bei $server: $text';
  @override
  String noPassword(String email) => 'Kein Passwort für $email gespeichert.';
  @override
  String get msSendRelogin => 'Outlook.com lässt für dieses Postfach kein Senden über SMTP zu. Angaro sendet dann über Microsoft – dafür das Konto einmal neu mit Microsoft anmelden (Konto entfernen und wieder hinzufügen).';
  @override
  String get archiveCreateFailed => 'Archiv-Ordner konnte nicht angelegt werden.';
  @override
  String get cloudBadResponse => 'Ungültige Antwort von Angaro Cloud';
  @override
  String get cloudOffline => 'Keine Verbindung zu Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud antwortet nicht';
  @override
  String get cloudTls => 'Sichere Verbindung zu Angaro Cloud fehlgeschlagen';
  @override
  String get cloudSignInRequired => 'Bitte mit deinem Angaro-Konto anmelden';
  @override
  String get invalidRecoveryCode => 'Der Wiederherstellungscode stimmt nicht';
  @override
  String get decryptFailed => 'Entschlüsseln fehlgeschlagen';
}

const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class CoreTextEn extends CoreText {
  const CoreTextEn();

  @override
  String get languageCode => 'en';
  @override
  String get people => 'People';
  @override
  String get updates => 'Updates';
  @override
  String get newsletter => 'Newsletters';
  @override
  String get inbox => 'Inbox';
  @override
  String get sent => 'Sent';
  @override
  String get drafts => 'Drafts';
  @override
  String get trash => 'Trash';
  @override
  String get junk => 'Junk';
  @override
  String get archive => 'Archive';
  @override
  String get allMail => 'All Mail';
  @override
  String get archiveFolderName => 'Archive';
  @override
  String get quarantineName => 'Quarantine';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Inbox',
        FolderRole.sent => 'Sent',
        FolderRole.drafts => 'Drafts',
        FolderRole.trash => 'Trash',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archive',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'The folder “$name” no longer exists on the server.';
  @override
  String folderNameInvalid(String separator) => 'The name must not contain “$separator”.';
  @override
  String folderExists(String name) => 'A folder named “$name” already exists.';
  @override
  String get snoozeTonight => 'This evening';
  @override
  String get snoozeIn3Hours => 'In 3 hours';
  @override
  String get snoozeTomorrow => 'Tomorrow morning';
  @override
  String get snoozeWeekend => 'This weekend';
  @override
  String get snoozeNextWeek => 'Next week';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => 'On $date, $sender wrote:';
  @override
  String get forwardTitle => '---------- Forwarded message ----------';
  @override
  String get from => 'From';
  @override
  String get date => 'Date';
  @override
  String get subject => 'Subject';
  @override
  String get to => 'To';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) =>
      '${d.day} ${_monthsEn[d.month - 1]} ${d.year} at ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'unknown';
  @override
  String readReceiptSubject(String subject) => 'Read: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Your message "$subject" sent $date has been displayed.\n\nThis confirms that the message was displayed – not that it was read or understood.';
  @override
  String get extAi => 'AI Assistant';
  @override
  String get extAiDesc => 'Summaries and reply suggestions';
  @override
  String get extTemplates => 'Templates & Send Later';
  @override
  String get extTemplatesDesc => 'Text snippets and emails at the time you choose';
  @override
  String get extAccounts => 'Multiple Signatures';
  @override
  String get extAccountsDesc => 'Several signatures per account';
  @override
  String get extThemes => 'Design Packs';
  @override
  String get extThemesDesc => 'Extra color themes and a true-black dark mode';
  @override
  @override
  @override
  String get extRules => 'Rules & filters';
  @override
  String get extRulesDesc => 'Automatically file, mark or forward emails – right on the mail server.';
  @override
  String get extPgp => 'Encrypted email (PGP)';
  @override
  String get extPgpDesc => 'Encrypt and sign emails end to end – with one click.';
  @override
  String get extLargeFiles => 'Large attachments';
  @override
  String get extLargeFilesDesc => 'Send files up to 2 GB as an encrypted link, stored in Germany.';
  @override
  String get extReminders => 'Reminders';
  @override
  String get extRemindersDesc => 'Reminders before deadlines and open commitments.';
  @override
  String get extFocus => 'Quiet hours & VIP';
  @override
  String get extFocusDesc => 'In the evening, only notify for important people.';
  @override
  String get extMailTools => 'Undo send & PDF';
  @override
  String get extMailToolsDesc => 'Take back a sent email and save emails as PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Gold',
        'wald': 'Forest',
        'sonnenuntergang': 'Sunset',
        'traube': 'Grape',
        'kirsche': 'Cherry',
        'graphit': 'Graphite',
        'wolke': 'Cloud',
        'salbei': 'Sage',
        'sand': 'Sand',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Sign-in to $server failed. Check your username and password '
      '(Gmail/iCloud/Outlook may require an app password).';
  @override
  String tlsFailed(String server) => 'Could not establish a secure connection to $server (certificate/TLS).';
  @override
  String unreachable(String server) => "Can't reach $server. Check your internet connection and the server name.";
  @override
  String serverError(String server, String text) => 'Error from $server: $text';
  @override
  String noPassword(String email) => 'No password saved for $email.';
  @override
  String get msSendRelogin => 'Outlook.com doesn’t allow sending via SMTP for this mailbox. Angaro then sends via Microsoft – sign in to the account with Microsoft once more (remove the account and add it again).';
  @override
  String get archiveCreateFailed => 'Could not create an archive folder.';
  @override
  String get cloudBadResponse => 'Invalid response from Angaro Cloud';
  @override
  String get cloudOffline => 'No connection to Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud is not responding';
  @override
  String get cloudTls => 'Secure connection to Angaro Cloud failed';
  @override
  String get cloudSignInRequired => 'Please sign in with your Angaro account';
  @override
  String get invalidRecoveryCode => "The recovery code doesn't match";
  @override
  String get decryptFailed => 'Decryption failed';
}
