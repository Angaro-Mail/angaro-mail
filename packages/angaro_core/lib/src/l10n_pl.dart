part of 'l10n.dart';

// Kern-Texte (pl). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextPl extends CoreTextEn {
  const CoreTextPl();

  @override
  String get languageCode => 'pl';
  @override
  String get people => 'Ludzie';
  @override
  String get updates => 'Powiadomienia';
  @override
  String get newsletter => 'Newslettery';
  @override
  String get inbox => 'Odebrane';
  @override
  String get sent => 'Wysłane';
  @override
  String get drafts => 'Wersje robocze';
  @override
  String get trash => 'Kosz';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archiwum';
  @override
  String get allMail => 'Wszystkie';
  @override
  String get archiveFolderName => 'Archiwum';
  @override
  String get quarantineName => 'Kwarantanna';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Odebrane',
        FolderRole.sent => 'Wysłane',
        FolderRole.drafts => 'Wersje robocze',
        FolderRole.trash => 'Kosz',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archiwum',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Folder „$name” nie istnieje już na serwerze.';
  @override
  String folderNameInvalid(String separator) => 'Nazwa nie może zawierać „$separator”.';
  @override
  String folderExists(String name) => 'Folder „$name” już istnieje.';
  @override
  String get snoozeTonight => 'Dziś wieczorem';
  @override
  String get snoozeIn3Hours => 'Za 3 godziny';
  @override
  String get snoozeTomorrow => 'Jutro rano';
  @override
  String get snoozeWeekend => 'W weekend';
  @override
  String get snoozeNextWeek => 'W przyszłym tygodniu';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => 'W dniu $date $sender napisał(a):';
  @override
  String get forwardTitle => '---------- Przekazana wiadomość ----------';
  @override
  String get from => 'Od';
  @override
  String get date => 'Data';
  @override
  String get subject => 'Temat';
  @override
  String get to => 'Do';
  @override
  String get cc => 'DW';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year} o ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'nieznany';
  @override
  String readReceiptSubject(String subject) => 'Przeczytano: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Twoja wiadomość „$subject” z $date została wyświetlona.\n\nPotwierdza to wyświetlenie wiadomości – nie to, że została przeczytana lub zrozumiana.';
  @override
  String get extAi => 'Asystent AI';
  @override
  String get extAiDesc => 'Streszczenia i propozycje odpowiedzi';
  @override
  String get extTemplates => 'Szablony i planowanie wysyłki';
  @override
  String get extTemplatesDesc => 'Gotowe fragmenty tekstu i maile wysyłane o wybranej porze';
  @override
  String get extAccounts => 'Wiele podpisów';
  @override
  String get extAccountsDesc => 'Kilka podpisów dla każdego konta';
  @override
  String get extThemes => 'Pakiety motywów';
  @override
  String get extThemesDesc => 'Dodatkowe schematy kolorów i tryb głębokiej czerni';
  @override
  @override
  @override
  String get extRules => 'Reguły i filtry';
  @override
  String get extRulesDesc => 'Automatyczne przenoszenie do folderów, oznaczanie lub przekazywanie maili – bezpośrednio na serwerze poczty.';
  @override
  String get extPgp => 'Szyfrowane maile (PGP)';
  @override
  String get extPgpDesc => 'Szyfrowanie end-to-end i podpisywanie maili – jednym kliknięciem.';
  @override
  String get extLargeFiles => 'Duże załączniki';
  @override
  String get extLargeFilesDesc => 'Wysyłaj pliki do 2 GB jako zaszyfrowany link, przechowywane w Niemczech.';
  @override
  String get extReminders => 'Przypomnienia';
  @override
  String get extRemindersDesc => 'Przypomnienia przed terminami i otwartymi zobowiązaniami.';
  @override
  String get extFocus => 'Godziny ciszy i VIP';
  @override
  String get extFocusDesc => 'Wieczorem powiadomienia tylko o mailach od ważnych osób.';
  @override
  String get extMailTools => 'Cofnij wysłanie i PDF';
  @override
  String get extMailToolsDesc => 'Wycofaj wysłanego maila i zapisuj maile jako PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Złoty',
        'wald': 'Las',
        'sonnenuntergang': 'Zachód słońca',
        'traube': 'Winogrono',
        'kirsche': 'Wiśnia',
        'graphit': 'Grafit',
        'wolke': 'Chmura',
        'salbei': 'Szałwia',
        'sand': 'Piasek',
        'rose': 'Róż',
      };
  @override
  String authFailed(String server) => 'Logowanie do $server nie powiodło się. Sprawdź nazwę użytkownika i hasło '
      '(w Gmailu/iCloud/Outlooku może być potrzebne hasło do aplikacji).';
  @override
  String tlsFailed(String server) => 'Nie można nawiązać bezpiecznego połączenia z $server (certyfikat/TLS).';
  @override
  String unreachable(String server) => 'Serwer $server jest nieosiągalny. Sprawdź połączenie z internetem i nazwę serwera.';
  @override
  String serverError(String server, String text) => 'Błąd serwera $server: $text';
  @override
  String noPassword(String email) => 'Brak zapisanego hasła dla $email.';
  @override
  String get msSendRelogin => 'Outlook.com nie pozwala na wysyłanie przez SMTP dla tej skrzynki. Angaro wysyła wtedy przez Microsoft – zaloguj konto jeszcze raz przez Microsoft (usuń konto i dodaj je ponownie).';
  @override
  String get archiveCreateFailed => 'Nie udało się utworzyć folderu archiwum.';
  @override
  String get cloudBadResponse => 'Nieprawidłowa odpowiedź z Angaro Cloud';
  @override
  String get cloudOffline => 'Brak połączenia z Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud nie odpowiada';
  @override
  String get cloudTls => 'Nie udało się nawiązać bezpiecznego połączenia z Angaro Cloud';
  @override
  String get cloudSignInRequired => 'Zaloguj się na swoje konto Angaro';
  @override
  String get invalidRecoveryCode => 'Kod odzyskiwania jest nieprawidłowy';
  @override
  String get decryptFailed => 'Odszyfrowanie nie powiodło się';
}
