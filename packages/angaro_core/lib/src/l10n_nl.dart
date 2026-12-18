part of 'l10n.dart';

// Kern-Texte (nl). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextNl extends CoreTextEn {
  const CoreTextNl();

  @override
  String get languageCode => 'nl';
  @override
  String get people => 'Mensen';
  @override
  String get updates => 'Updates';
  @override
  String get newsletter => 'Nieuwsbrieven';
  @override
  String get inbox => 'Inbox';
  @override
  String get sent => 'Verzonden';
  @override
  String get drafts => 'Concepten';
  @override
  String get trash => 'Prullenbak';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archief';
  @override
  String get allMail => 'Alle e-mail';
  @override
  String get archiveFolderName => 'Archief';
  @override
  String get quarantineName => 'Quarantaine';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Inbox',
        FolderRole.sent => 'Verzonden',
        FolderRole.drafts => 'Concepten',
        FolderRole.trash => 'Prullenbak',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archief',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'De map “$name” bestaat niet meer op de server.';
  @override
  String folderNameInvalid(String separator) => 'De naam mag geen “$separator” bevatten.';
  @override
  String folderExists(String name) => 'Er bestaat al een map met de naam ‘$name’.';
  @override
  String get snoozeTonight => 'Vanavond';
  @override
  String get snoozeIn3Hours => 'Over 3 uur';
  @override
  String get snoozeTomorrow => 'Morgenochtend';
  @override
  String get snoozeWeekend => 'Dit weekend';
  @override
  String get snoozeNextWeek => 'Volgende week';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => 'Op $date schreef $sender:';
  @override
  String get forwardTitle => '---------- Doorgestuurd bericht ----------';
  @override
  String get from => 'Van';
  @override
  String get date => 'Datum';
  @override
  String get subject => 'Onderwerp';
  @override
  String get to => 'Aan';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}-${_two(d.month)}-${d.year} om ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'onbekend';
  @override
  String readReceiptSubject(String subject) => 'Gelezen: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Je bericht ‘$subject’ van $date is weergegeven.\n\nDit bevestigt dat het bericht is weergegeven – niet dat het is gelezen of begrepen.';
  @override
  String get extAi => 'AI-assistent';
  @override
  String get extAiDesc => 'Samenvattingen en antwoordsuggesties';
  @override
  String get extTemplates => 'Sjablonen & ingepland verzenden';
  @override
  String get extTemplatesDesc => 'Tekstblokken en e-mails op het tijdstip dat jij kiest';
  @override
  String get extAccounts => 'Meerdere handtekeningen';
  @override
  String get extAccountsDesc => 'Meerdere handtekeningen per account';
  @override
  String get extThemes => 'Themapakketten';
  @override
  String get extThemesDesc => 'Extra kleurenschema’s en een pikzwarte donkere modus';
  @override
  @override
  @override
  String get extRules => 'Regels & filters';
  @override
  String get extRulesDesc => 'E-mails automatisch in mappen zetten, markeren of doorsturen – direct op de mailserver.';
  @override
  String get extPgp => 'Versleutelde e-mail (PGP)';
  @override
  String get extPgpDesc => 'E-mails end-to-end versleutelen en ondertekenen – met één klik.';
  @override
  String get extLargeFiles => 'Grote bijlagen';
  @override
  String get extLargeFilesDesc => 'Bestanden tot 2 GB versturen als versleutelde link, opgeslagen in Duitsland.';
  @override
  String get extReminders => 'Herinneringen';
  @override
  String get extRemindersDesc => 'Herinneringen vóór deadlines en openstaande toezeggingen.';
  @override
  String get extFocus => 'Stille uren & VIP';
  @override
  String get extFocusDesc => 'In de avond alleen meldingen voor belangrijke mensen.';
  @override
  String get extMailTools => 'Verzenden ongedaan maken & pdf';
  @override
  String get extMailToolsDesc => 'Een verzonden e-mail nog terughalen en e-mails als pdf opslaan.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Goud',
        'wald': 'Bos',
        'sonnenuntergang': 'Zonsondergang',
        'traube': 'Druif',
        'kirsche': 'Kers',
        'graphit': 'Grafiet',
        'wolke': 'Wolk',
        'salbei': 'Salie',
        'sand': 'Zand',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Inloggen bij $server mislukt. Controleer gebruikersnaam en wachtwoord '
      '(bij Gmail/iCloud/Outlook is mogelijk een app-wachtwoord nodig).';
  @override
  String tlsFailed(String server) => 'Geen beveiligde verbinding met $server mogelijk (certificaat/TLS).';
  @override
  String unreachable(String server) => '$server is niet bereikbaar. Controleer je internetverbinding en de servernaam.';
  @override
  String serverError(String server, String text) => 'Fout bij $server: $text';
  @override
  String noPassword(String email) => 'Geen wachtwoord opgeslagen voor $email.';
  @override
  String get msSendRelogin => 'Outlook.com staat verzenden via SMTP voor deze mailbox niet toe. Angaro verstuurt dan via Microsoft – meld het account nog één keer aan met Microsoft (verwijder het account en voeg het opnieuw toe).';
  @override
  String get archiveCreateFailed => 'Archiefmap kon niet worden aangemaakt.';
  @override
  String get cloudBadResponse => 'Ongeldig antwoord van Angaro Cloud';
  @override
  String get cloudOffline => 'Geen verbinding met Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud reageert niet';
  @override
  String get cloudTls => 'Beveiligde verbinding met Angaro Cloud mislukt';
  @override
  String get cloudSignInRequired => 'Log in met je Angaro-account';
  @override
  String get invalidRecoveryCode => 'De herstelcode klopt niet';
  @override
  String get decryptFailed => 'Ontsleutelen mislukt';
}
