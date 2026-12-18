part of 'l10n.dart';

const _monthsSv = ['jan.', 'feb.', 'mars', 'apr.', 'maj', 'juni', 'juli', 'aug.', 'sep.', 'okt.', 'nov.', 'dec.'];

// Kern-Texte (sv). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextSv extends CoreTextEn {
  const CoreTextSv();

  @override
  String get languageCode => 'sv';
  @override
  String get people => 'Personer';
  @override
  String get updates => 'Uppdateringar';
  @override
  String get newsletter => 'Nyhetsbrev';
  @override
  String get inbox => 'Inkorg';
  @override
  String get sent => 'Skickat';
  @override
  String get drafts => 'Utkast';
  @override
  String get trash => 'Papperskorg';
  @override
  String get junk => 'Skräppost';
  @override
  String get archive => 'Arkiv';
  @override
  String get allMail => 'Alla mejl';
  @override
  String get archiveFolderName => 'Arkiv';
  @override
  String get quarantineName => 'Karantän';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Inkorg',
        FolderRole.sent => 'Skickat',
        FolderRole.drafts => 'Utkast',
        FolderRole.trash => 'Papperskorg',
        FolderRole.junk => 'Skräppost',
        FolderRole.archive => 'Arkiv',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Mappen ”$name” finns inte längre på servern.';
  @override
  String folderNameInvalid(String separator) => 'Namnet får inte innehålla ”$separator”.';
  @override
  String folderExists(String name) => 'Det finns redan en mapp som heter ”$name”.';
  @override
  String get snoozeTonight => 'I kväll';
  @override
  String get snoozeIn3Hours => 'Om 3 timmar';
  @override
  String get snoozeTomorrow => 'I morgon bitti';
  @override
  String get snoozeWeekend => 'I helgen';
  @override
  String get snoozeNextWeek => 'Nästa vecka';
  @override
  String get replyPrefix => 'SV: ';
  @override
  String get forwardPrefix => 'VB: ';
  @override
  String quoteHeader(String date, String sender) => 'Den $date skrev $sender:';
  @override
  String get forwardTitle => '---------- Vidarebefordrat meddelande ----------';
  @override
  String get from => 'Från';
  @override
  String get date => 'Datum';
  @override
  String get subject => 'Ämne';
  @override
  String get to => 'Till';
  @override
  String get cc => 'Kopia';
  @override
  String dateTime(DateTime d) =>
      '${d.day} ${_monthsSv[d.month - 1]} ${d.year} kl. ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'okänd';
  @override
  String readReceiptSubject(String subject) => 'Läst: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Ditt meddelande ”$subject” från $date har visats.\n\nDet bekräftar att meddelandet visades – inte att det lästes eller förstods.';
  @override
  String get extAi => 'AI-assistent';
  @override
  String get extAiDesc => 'Sammanfattningar och svarsförslag';
  @override
  String get extTemplates => 'Mallar och schemalagda utskick';
  @override
  String get extTemplatesDesc => 'Textmallar och mejl som skickas när du vill';
  @override
  String get extAccounts => 'Flera signaturer';
  @override
  String get extAccountsDesc => 'Flera signaturer per konto';
  @override
  String get extThemes => 'Temapaket';
  @override
  String get extThemesDesc => 'Fler färgscheman och kolsvart mörkt läge';
  @override
  @override
  @override
  String get extRules => 'Regler och filter';
  @override
  String get extRulesDesc => 'Sortera, flagga eller vidarebefordra mejl automatiskt – direkt på mejlservern.';
  @override
  String get extPgp => 'Krypterade mejl (PGP)';
  @override
  String get extPgpDesc => 'Kryptera och signera mejl end-to-end – med ett klick.';
  @override
  String get extLargeFiles => 'Stora bilagor';
  @override
  String get extLargeFilesDesc => 'Skicka filer upp till 2 GB som krypterad länk, lagrade i Tyskland.';
  @override
  String get extReminders => 'Påminnelser';
  @override
  String get extRemindersDesc => 'Påminnelser före deadlines och öppna åtaganden.';
  @override
  String get extFocus => 'Tysta timmar och VIP';
  @override
  String get extFocusDesc => 'På kvällen aviseras bara mejl från viktiga personer.';
  @override
  String get extMailTools => 'Ångra skicka och PDF';
  @override
  String get extMailToolsDesc => 'Ta tillbaka ett skickat mejl och spara mejl som PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Guld',
        'wald': 'Skog',
        'sonnenuntergang': 'Solnedgång',
        'traube': 'Druva',
        'kirsche': 'Körsbär',
        'graphit': 'Grafit',
        'wolke': 'Moln',
        'salbei': 'Salvia',
        'sand': 'Sand',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Inloggningen på $server misslyckades. Kontrollera användarnamn och lösenord '
      '(Gmail/iCloud/Outlook kan kräva ett applösenord).';
  @override
  String tlsFailed(String server) => 'Det gick inte att upprätta en säker anslutning till $server (certifikat/TLS).';
  @override
  String unreachable(String server) => 'Det går inte att nå $server. Kontrollera internetanslutningen och servernamnet.';
  @override
  String serverError(String server, String text) => 'Fel från $server: $text';
  @override
  String noPassword(String email) => 'Inget lösenord sparat för $email.';
  @override
  String get msSendRelogin => 'Outlook.com tillåter inte att skicka via SMTP för den här brevlådan. Angaro skickar då via Microsoft – logga in på kontot med Microsoft en gång till (ta bort kontot och lägg till det igen).';
  @override
  String get archiveCreateFailed => 'Det gick inte att skapa en arkivmapp.';
  @override
  String get cloudBadResponse => 'Ogiltigt svar från Angaro Cloud';
  @override
  String get cloudOffline => 'Ingen anslutning till Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud svarar inte';
  @override
  String get cloudTls => 'Den säkra anslutningen till Angaro Cloud misslyckades';
  @override
  String get cloudSignInRequired => 'Logga in med ditt Angaro-konto';
  @override
  String get invalidRecoveryCode => 'Återställningskoden stämmer inte';
  @override
  String get decryptFailed => 'Dekrypteringen misslyckades';
}
