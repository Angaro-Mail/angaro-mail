part of 'l10n.dart';

// Kern-Texte (cs). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextCs extends CoreTextEn {
  const CoreTextCs();

  @override
  String get languageCode => 'cs';
  @override
  String get people => 'Lidé';
  @override
  String get updates => 'Novinky';
  @override
  String get newsletter => 'Newslettery';
  @override
  String get inbox => 'Doručená pošta';
  @override
  String get sent => 'Odeslaná pošta';
  @override
  String get drafts => 'Koncepty';
  @override
  String get trash => 'Koš';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archiv';
  @override
  String get allMail => 'Všechny zprávy';
  @override
  String get archiveFolderName => 'Archiv';
  @override
  String get quarantineName => 'Karanténa';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Doručená pošta',
        FolderRole.sent => 'Odeslaná pošta',
        FolderRole.drafts => 'Koncepty',
        FolderRole.trash => 'Koš',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archiv',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Složka „$name“ už na serveru neexistuje.';
  @override
  String folderNameInvalid(String separator) => 'Název nesmí obsahovat „$separator“.';
  @override
  String folderExists(String name) => 'Složka „$name“ už existuje.';
  @override
  String get snoozeTonight => 'Dnes večer';
  @override
  String get snoozeIn3Hours => 'Za 3 hodiny';
  @override
  String get snoozeTomorrow => 'Zítra ráno';
  @override
  String get snoozeWeekend => 'O víkendu';
  @override
  String get snoozeNextWeek => 'Příští týden';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => 'Dne $date napsal(a) $sender:';
  @override
  String get forwardTitle => '---------- Přeposlaná zpráva ----------';
  @override
  String get from => 'Od';
  @override
  String get date => 'Datum';
  @override
  String get subject => 'Předmět';
  @override
  String get to => 'Komu';
  @override
  String get cc => 'Kopie';
  @override
  String dateTime(DateTime d) => '${d.day}. ${d.month}. ${d.year} v ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'neznámý';
  @override
  String readReceiptSubject(String subject) => 'Přečteno: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Vaše zpráva „$subject“ ze dne $date byla zobrazena.\n\nPotvrzuje to zobrazení zprávy – ne to, že byla přečtena nebo pochopena.';
  @override
  String get extAi => 'AI asistent';
  @override
  String get extAiDesc => 'Shrnutí a návrhy odpovědí';
  @override
  String get extTemplates => 'Šablony a naplánované odeslání';
  @override
  String get extTemplatesDesc => 'Textové bloky a e-maily v čase, který si zvolíš';
  @override
  String get extAccounts => 'Více podpisů';
  @override
  String get extAccountsDesc => 'Více podpisů na účet';
  @override
  String get extThemes => 'Balíčky motivů';
  @override
  String get extThemesDesc => 'Další barevná schémata a tmavý režim v čisté černé';
  @override
  @override
  @override
  String get extRules => 'Pravidla a filtry';
  @override
  String get extRulesDesc => 'Automaticky řadit e-maily do složek, označovat nebo přeposílat – přímo na poštovním serveru.';
  @override
  String get extPgp => 'Šifrované e-maily (PGP)';
  @override
  String get extPgpDesc => 'Šifruj a podepisuj e-maily end-to-end – jedním kliknutím.';
  @override
  String get extLargeFiles => 'Velké přílohy';
  @override
  String get extLargeFilesDesc => 'Posílej soubory až 2 GB jako šifrovaný odkaz, uložené v Německu.';
  @override
  String get extReminders => 'Připomínky';
  @override
  String get extRemindersDesc => 'Připomínky před termíny a otevřenými závazky.';
  @override
  String get extFocus => 'Klidové hodiny a VIP';
  @override
  String get extFocusDesc => 'Večer hlásit jen e-maily od důležitých lidí.';
  @override
  String get extMailTools => 'Zrušit odeslání a PDF';
  @override
  String get extMailToolsDesc => 'Vrátit odeslaný e-mail a ukládat e-maily jako PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Zlatá',
        'wald': 'Les',
        'sonnenuntergang': 'Západ slunce',
        'traube': 'Hrozen',
        'kirsche': 'Třešeň',
        'graphit': 'Grafit',
        'wolke': 'Mrak',
        'salbei': 'Šalvěj',
        'sand': 'Písek',
        'rose': 'Růžová',
      };
  @override
  String authFailed(String server) => 'Přihlášení k $server se nezdařilo. Zkontroluj uživatelské jméno a heslo '
      '(u Gmailu/iCloudu/Outlooku případně použij heslo aplikace).';
  @override
  String tlsFailed(String server) => 'Zabezpečené spojení s $server nelze navázat (certifikát/TLS).';
  @override
  String unreachable(String server) => '$server není dostupný. Zkontroluj připojení k internetu a název serveru.';
  @override
  String serverError(String server, String text) => 'Chyba na $server: $text';
  @override
  String noPassword(String email) => 'Pro $email není uložené heslo.';
  @override
  String get msSendRelogin => 'Outlook.com u této schránky nepovoluje odesílání přes SMTP. Angaro pak odesílá přes Microsoft – přihlas účet ještě jednou přes Microsoft (účet odeber a znovu přidej).';
  @override
  String get archiveCreateFailed => 'Složku archivu se nepodařilo vytvořit.';
  @override
  String get cloudBadResponse => 'Neplatná odpověď od Angaro Cloud';
  @override
  String get cloudOffline => 'Žádné spojení s Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud neodpovídá';
  @override
  String get cloudTls => 'Zabezpečené spojení s Angaro Cloud se nezdařilo';
  @override
  String get cloudSignInRequired => 'Přihlas se prosím svým účtem Angaro';
  @override
  String get invalidRecoveryCode => 'Kód pro obnovení nesouhlasí';
  @override
  String get decryptFailed => 'Dešifrování se nezdařilo';
}
