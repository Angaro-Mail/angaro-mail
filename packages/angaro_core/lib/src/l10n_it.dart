part of 'l10n.dart';

// Kern-Texte (it). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextIt extends CoreTextEn {
  const CoreTextIt();

  @override
  String get languageCode => 'it';
  @override
  String get people => 'Persone';
  @override
  String get updates => 'Aggiornamenti';
  @override
  String get newsletter => 'Newsletter';
  @override
  String get inbox => 'Posta in arrivo';
  @override
  String get sent => 'Inviata';
  @override
  String get drafts => 'Bozze';
  @override
  String get trash => 'Cestino';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archivio';
  @override
  String get allMail => 'Tutti i messaggi';
  @override
  String get archiveFolderName => 'Archivio';
  @override
  String get quarantineName => 'Quarantena';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Posta in arrivo',
        FolderRole.sent => 'Inviata',
        FolderRole.drafts => 'Bozze',
        FolderRole.trash => 'Cestino',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archivio',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'La cartella «$name» non esiste più sul server.';
  @override
  String folderNameInvalid(String separator) => 'Il nome non può contenere «$separator».';
  @override
  String folderExists(String name) => 'Esiste già una cartella «$name».';
  @override
  String get snoozeTonight => 'Stasera';
  @override
  String get snoozeIn3Hours => 'Tra 3 ore';
  @override
  String get snoozeTomorrow => 'Domattina';
  @override
  String get snoozeWeekend => 'Nel fine settimana';
  @override
  String get snoozeNextWeek => 'La settimana prossima';
  @override
  String get replyPrefix => 'R: ';
  @override
  String get forwardPrefix => 'I: ';
  @override
  String quoteHeader(String date, String sender) => 'Il $date, $sender ha scritto:';
  @override
  String get forwardTitle => '---------- Messaggio inoltrato ----------';
  @override
  String get from => 'Da';
  @override
  String get date => 'Data';
  @override
  String get subject => 'Oggetto';
  @override
  String get to => 'A';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year} alle ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'sconosciuto';
  @override
  String readReceiptSubject(String subject) => 'Letto: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Il tuo messaggio «$subject» del $date è stato visualizzato.\n\nQuesto conferma solo la visualizzazione, non che sia stato letto o compreso.';
  @override
  String get extAi => 'Assistente IA';
  @override
  String get extAiDesc => 'Riassunti e risposte suggerite';
  @override
  String get extTemplates => 'Modelli e invio programmato';
  @override
  String get extTemplatesDesc => "Testi pronti ed email all'ora che preferisci";
  @override
  String get extAccounts => 'Più firme';
  @override
  String get extAccountsDesc => 'Più firme per account';
  @override
  String get extThemes => 'Pacchetti di temi';
  @override
  String get extThemesDesc => 'Colori aggiuntivi e modalità scura nero profondo';
  @override
  @override
  @override
  String get extRules => 'Regole e filtri';
  @override
  String get extRulesDesc => 'Sposta in cartelle, contrassegna o inoltra le email in automatico – direttamente sul server di posta.';
  @override
  String get extPgp => 'Email cifrate (PGP)';
  @override
  String get extPgpDesc => 'Cifra e firma le email end-to-end – con un clic.';
  @override
  String get extLargeFiles => 'Allegati grandi';
  @override
  String get extLargeFilesDesc => 'Invia file fino a 2 GB come link cifrato, salvati in Germania.';
  @override
  String get extReminders => 'Promemoria';
  @override
  String get extRemindersDesc => 'Promemoria prima di scadenze e impegni aperti.';
  @override
  String get extFocus => 'Ore di silenzio e VIP';
  @override
  String get extFocusDesc => 'La sera avvisa solo per le email delle persone importanti.';
  @override
  String get extMailTools => 'Annulla invio e PDF';
  @override
  String get extMailToolsDesc => "Recupera un'email appena inviata e salva le email come PDF.";
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Navy Angaro',
        'gold': 'Oro',
        'wald': 'Bosco',
        'sonnenuntergang': 'Tramonto',
        'traube': 'Uva',
        'kirsche': 'Ciliegia',
        'graphit': 'Grafite',
        'wolke': 'Nuvola',
        'salbei': 'Salvia',
        'sand': 'Sabbia',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Accesso a $server non riuscito. Controlla nome utente e password '
      '(con Gmail/iCloud/Outlook potrebbe servire una password per le app).';
  @override
  String tlsFailed(String server) => 'Impossibile stabilire una connessione sicura con $server (certificato/TLS).';
  @override
  String unreachable(String server) => '$server non è raggiungibile. Controlla la connessione a internet e il nome del server.';
  @override
  String serverError(String server, String text) => 'Errore da $server: $text';
  @override
  String noPassword(String email) => 'Nessuna password salvata per $email.';
  @override
  String get msSendRelogin => 'Outlook.com non consente l’invio tramite SMTP per questa casella. Angaro invia allora tramite Microsoft: accedi di nuovo all’account con Microsoft (rimuovi l’account e aggiungilo di nuovo).';
  @override
  String get archiveCreateFailed => 'Impossibile creare la cartella archivio.';
  @override
  String get cloudBadResponse => 'Risposta non valida da Angaro Cloud';
  @override
  String get cloudOffline => 'Nessuna connessione ad Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud non risponde';
  @override
  String get cloudTls => 'Connessione sicura ad Angaro Cloud non riuscita';
  @override
  String get cloudSignInRequired => 'Accedi con il tuo account Angaro';
  @override
  String get invalidRecoveryCode => 'Il codice di recupero non è corretto';
  @override
  String get decryptFailed => 'Decifratura non riuscita';
}
