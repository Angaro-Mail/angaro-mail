part of 'l10n.dart';

const _monthsDa = ['jan.', 'feb.', 'mar.', 'apr.', 'maj', 'jun.', 'jul.', 'aug.', 'sep.', 'okt.', 'nov.', 'dec.'];

// Kern-Texte (da). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextDa extends CoreTextEn {
  const CoreTextDa();

  @override
  String get languageCode => 'da';
  @override
  String get people => 'Personer';
  @override
  String get updates => 'Opdateringer';
  @override
  String get newsletter => 'Nyhedsbreve';
  @override
  String get inbox => 'Indbakke';
  @override
  String get sent => 'Sendt';
  @override
  String get drafts => 'Kladder';
  @override
  String get trash => 'Papirkurv';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Arkiv';
  @override
  String get allMail => 'Alle mails';
  @override
  String get archiveFolderName => 'Arkiv';
  @override
  String get quarantineName => 'Karantæne';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Indbakke',
        FolderRole.sent => 'Sendt',
        FolderRole.drafts => 'Kladder',
        FolderRole.trash => 'Papirkurv',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Arkiv',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Mappen »$name« findes ikke længere på serveren.';
  @override
  String folderNameInvalid(String separator) => 'Navnet må ikke indeholde »$separator«.';
  @override
  String folderExists(String name) => 'Der findes allerede en mappe med navnet »$name«.';
  @override
  String get snoozeTonight => 'I aften';
  @override
  String get snoozeIn3Hours => 'Om 3 timer';
  @override
  String get snoozeTomorrow => 'I morgen tidlig';
  @override
  String get snoozeWeekend => 'I weekenden';
  @override
  String get snoozeNextWeek => 'Næste uge';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => 'Den $date skrev $sender:';
  @override
  String get forwardTitle => '---------- Videresendt besked ----------';
  @override
  String get from => 'Fra';
  @override
  String get date => 'Dato';
  @override
  String get subject => 'Emne';
  @override
  String get to => 'Til';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) =>
      '${d.day}. ${_monthsDa[d.month - 1]} ${d.year} kl. ${_two(d.hour)}.${_two(d.minute)}';
  @override
  String get unknownSender => 'ukendt';
  @override
  String readReceiptSubject(String subject) => 'Læst: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Din besked ”$subject” fra $date er blevet vist.\n\nDet bekræfter, at beskeden blev vist – ikke at den er læst eller forstået.';
  @override
  String get extAi => 'AI-assistent';
  @override
  String get extAiDesc => 'Opsummeringer og svarforslag';
  @override
  String get extTemplates => 'Skabeloner og planlagt afsendelse';
  @override
  String get extTemplatesDesc => 'Tekstskabeloner og mails på det tidspunkt, du vælger';
  @override
  String get extAccounts => 'Flere signaturer';
  @override
  String get extAccountsDesc => 'Flere signaturer pr. konto';
  @override
  String get extThemes => 'Temapakker';
  @override
  String get extThemesDesc => 'Ekstra farveskemaer og kulsort mørkt tema';
  @override
  @override
  @override
  String get extRules => 'Regler og filtre';
  @override
  String get extRulesDesc => 'Sortér, markér eller videresend mails automatisk – direkte på mailserveren.';
  @override
  String get extPgp => 'Krypteret mail (PGP)';
  @override
  String get extPgpDesc => 'Kryptér og signér mails end-to-end – med ét klik.';
  @override
  String get extLargeFiles => 'Store vedhæftede filer';
  @override
  String get extLargeFilesDesc => 'Send filer op til 2 GB som krypteret link, gemt i Tyskland.';
  @override
  String get extReminders => 'Påmindelser';
  @override
  String get extRemindersDesc => 'Påmindelser før frister og åbne aftaler.';
  @override
  String get extFocus => 'Stilletid og VIP';
  @override
  String get extFocusDesc => 'Om aftenen får du kun besked om mails fra vigtige personer.';
  @override
  String get extMailTools => 'Fortryd afsendelse og PDF';
  @override
  String get extMailToolsDesc => 'Hent en sendt mail tilbage, og gem mails som PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Guld',
        'wald': 'Skov',
        'sonnenuntergang': 'Solnedgang',
        'traube': 'Drue',
        'kirsche': 'Kirsebær',
        'graphit': 'Grafit',
        'wolke': 'Sky',
        'salbei': 'Salvie',
        'sand': 'Sand',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Login på $server mislykkedes. Kontrollér brugernavn og adgangskode '
      '(Gmail/iCloud/Outlook kan kræve en appadgangskode).';
  @override
  String tlsFailed(String server) => 'Kunne ikke oprette en sikker forbindelse til $server (certifikat/TLS).';
  @override
  String unreachable(String server) => '$server kan ikke nås. Kontrollér internetforbindelsen og servernavnet.';
  @override
  String serverError(String server, String text) => 'Fejl fra $server: $text';
  @override
  String noPassword(String email) => 'Ingen adgangskode gemt for $email.';
  @override
  String get msSendRelogin => 'Outlook.com tillader ikke afsendelse via SMTP for denne postkasse. Angaro sender så via Microsoft – log ind på kontoen med Microsoft én gang til (fjern kontoen og tilføj den igen).';
  @override
  String get archiveCreateFailed => 'Kunne ikke oprette en arkivmappe.';
  @override
  String get cloudBadResponse => 'Ugyldigt svar fra Angaro Cloud';
  @override
  String get cloudOffline => 'Ingen forbindelse til Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud svarer ikke';
  @override
  String get cloudTls => 'Sikker forbindelse til Angaro Cloud mislykkedes';
  @override
  String get cloudSignInRequired => 'Log ind med din Angaro-konto';
  @override
  String get invalidRecoveryCode => 'Gendannelseskoden passer ikke';
  @override
  String get decryptFailed => 'Dekryptering mislykkedes';
}
