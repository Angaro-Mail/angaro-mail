part of 'l10n.dart';

// Kern-Texte (uk). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextUk extends CoreTextEn {
  const CoreTextUk();

  @override
  String get languageCode => 'uk';
  @override
  String get people => 'Люди';
  @override
  String get updates => 'Сповіщення';
  @override
  String get newsletter => 'Розсилки';
  @override
  String get inbox => 'Вхідні';
  @override
  String get sent => 'Надіслані';
  @override
  String get drafts => 'Чернетки';
  @override
  String get trash => 'Кошик';
  @override
  String get junk => 'Спам';
  @override
  String get archive => 'Архів';
  @override
  String get allMail => 'Уся пошта';
  @override
  String get archiveFolderName => 'Архів';
  @override
  String get quarantineName => 'Карантин';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Вхідні',
        FolderRole.sent => 'Надіслані',
        FolderRole.drafts => 'Чернетки',
        FolderRole.trash => 'Кошик',
        FolderRole.junk => 'Спам',
        FolderRole.archive => 'Архів',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Папки «$name» більше немає на сервері.';
  @override
  String folderNameInvalid(String separator) => 'Назва не може містити «$separator».';
  @override
  String folderExists(String name) => 'Папка «$name» уже існує.';
  @override
  String get snoozeTonight => 'Сьогодні ввечері';
  @override
  String get snoozeIn3Hours => 'Через 3 години';
  @override
  String get snoozeTomorrow => 'Завтра вранці';
  @override
  String get snoozeWeekend => 'На вихідних';
  @override
  String get snoozeNextWeek => 'Наступного тижня';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Fwd: ';
  @override
  String quoteHeader(String date, String sender) => '$date $sender пише:';
  @override
  String get forwardTitle => '---------- Пересланий лист ----------';
  @override
  String get from => 'Від';
  @override
  String get date => 'Дата';
  @override
  String get subject => 'Тема';
  @override
  String get to => 'Кому';
  @override
  String get cc => 'Копія';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year} о ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'невідомо';
  @override
  String readReceiptSubject(String subject) => 'Прочитано: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Ваш лист «$subject» від $date було показано.\n\nЦе підтверджує лише показ листа, а не те, що його прочитали чи зрозуміли.';
  @override
  String get extAi => 'AI-асистент';
  @override
  String get extAiDesc => 'Підсумки та варіанти відповідей';
  @override
  String get extTemplates => 'Шаблони й заплановане надсилання';
  @override
  String get extTemplatesDesc => 'Готові фрагменти тексту й листи в потрібний час';
  @override
  String get extAccounts => 'Кілька підписів';
  @override
  String get extAccountsDesc => 'Кілька підписів для одного акаунта';
  @override
  String get extThemes => 'Набори тем';
  @override
  String get extThemesDesc => 'Додаткові колірні схеми й повністю чорна темна тема';
  @override
  @override
  @override
  String get extRules => 'Правила й фільтри';
  @override
  String get extRulesDesc => 'Автоматично розкладати листи по папках, позначати чи пересилати – прямо на поштовому сервері.';
  @override
  String get extPgp => 'Зашифровані листи (PGP)';
  @override
  String get extPgpDesc => 'Наскрізне шифрування й підпис листів – одним кліком.';
  @override
  String get extLargeFiles => 'Великі вкладення';
  @override
  String get extLargeFilesDesc => 'Надсилай файли до 2 ГБ як зашифроване посилання, збережені в Німеччині.';
  @override
  String get extReminders => 'Нагадування';
  @override
  String get extRemindersDesc => 'Нагадування перед термінами та відкритими зобов’язаннями.';
  @override
  String get extFocus => 'Тихі години й VIP';
  @override
  String get extFocusDesc => 'Увечері сповіщати лише про листи від важливих людей.';
  @override
  String get extMailTools => 'Скасування надсилання й PDF';
  @override
  String get extMailToolsDesc => 'Повернути вже надісланий лист і зберігати листи у PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Золото',
        'wald': 'Ліс',
        'sonnenuntergang': 'Захід сонця',
        'traube': 'Виноград',
        'kirsche': 'Вишня',
        'graphit': 'Графіт',
        'wolke': 'Хмара',
        'salbei': 'Шавлія',
        'sand': 'Пісок',
        'rose': 'Рожевий',
      };
  @override
  String authFailed(String server) => 'Не вдалося увійти на $server. Перевір ім’я користувача й пароль '
      '(для Gmail/iCloud/Outlook може знадобитися пароль застосунку).';
  @override
  String tlsFailed(String server) => 'Не вдалося встановити безпечне з’єднання з $server (сертифікат/TLS).';
  @override
  String unreachable(String server) => '$server недоступний. Перевір інтернет-з’єднання та назву сервера.';
  @override
  String serverError(String server, String text) => 'Помилка на $server: $text';
  @override
  String noPassword(String email) => 'Для $email не збережено пароль.';
  @override
  String get msSendRelogin => 'Outlook.com не дозволяє надсилати через SMTP для цієї скриньки. Тоді Angaro надсилає через Microsoft – увійди в обліковий запис через Microsoft ще раз (видали його й додай знову).';
  @override
  String get archiveCreateFailed => 'Не вдалося створити папку архіву.';
  @override
  String get cloudBadResponse => 'Недійсна відповідь від Angaro Cloud';
  @override
  String get cloudOffline => 'Немає з’єднання з Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud не відповідає';
  @override
  String get cloudTls => 'Не вдалося встановити безпечне з’єднання з Angaro Cloud';
  @override
  String get cloudSignInRequired => 'Увійди у свій акаунт Angaro';
  @override
  String get invalidRecoveryCode => 'Код відновлення не збігається';
  @override
  String get decryptFailed => 'Не вдалося розшифрувати';
}
