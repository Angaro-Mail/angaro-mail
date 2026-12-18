part of 'l10n.dart';

// Kern-Texte (pt, Português do Brasil). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextPt extends CoreTextEn {
  const CoreTextPt();

  @override
  String get languageCode => 'pt';
  @override
  String get people => 'Pessoas';
  @override
  String get updates => 'Atualizações';
  @override
  String get newsletter => 'Newsletters';
  @override
  String get inbox => 'Caixa de entrada';
  @override
  String get sent => 'Enviados';
  @override
  String get drafts => 'Rascunhos';
  @override
  String get trash => 'Lixeira';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Arquivo';
  @override
  String get allMail => 'Todos os e-mails';
  @override
  String get archiveFolderName => 'Arquivo';
  @override
  String get quarantineName => 'Quarentena';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Caixa de entrada',
        FolderRole.sent => 'Enviados',
        FolderRole.drafts => 'Rascunhos',
        FolderRole.trash => 'Lixeira',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Arquivo',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'A pasta “$name” não existe mais no servidor.';
  @override
  String folderNameInvalid(String separator) => 'O nome não pode conter “$separator”.';
  @override
  String folderExists(String name) => 'Já existe uma pasta chamada «$name».';
  @override
  String get snoozeTonight => 'Hoje à noite';
  @override
  String get snoozeIn3Hours => 'Em 3 horas';
  @override
  String get snoozeTomorrow => 'Amanhã de manhã';
  @override
  String get snoozeWeekend => 'No fim de semana';
  @override
  String get snoozeNextWeek => 'Na próxima semana';
  @override
  String get replyPrefix => 'Re: ';
  @override
  String get forwardPrefix => 'Enc: ';
  @override
  String quoteHeader(String date, String sender) => 'Em $date, $sender escreveu:';
  @override
  String get forwardTitle => '---------- Mensagem encaminhada ----------';
  @override
  String get from => 'De';
  @override
  String get date => 'Data';
  @override
  String get subject => 'Assunto';
  @override
  String get to => 'Para';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year} às ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'desconhecido';
  @override
  String readReceiptSubject(String subject) => 'Lido: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Sua mensagem “$subject” de $date foi exibida.\n\nIsso confirma que a mensagem foi exibida – não que foi lida ou compreendida.';
  @override
  String get extAi => 'Assistente de IA';
  @override
  String get extAiDesc => 'Resumos e sugestões de resposta';
  @override
  String get extTemplates => 'Modelos e envio agendado';
  @override
  String get extTemplatesDesc => 'Trechos de texto e e-mails no horário que você escolher';
  @override
  String get extAccounts => 'Várias assinaturas';
  @override
  String get extAccountsDesc => 'Várias assinaturas por conta';
  @override
  String get extThemes => 'Pacotes de temas';
  @override
  String get extThemesDesc => 'Esquemas de cores extras e modo escuro preto puro';
  @override
  @override
  @override
  String get extRules => 'Regras e filtros';
  @override
  String get extRulesDesc => 'Arquive, sinalize ou encaminhe e-mails automaticamente – direto no servidor de e-mail.';
  @override
  String get extPgp => 'E-mail criptografado (PGP)';
  @override
  String get extPgpDesc => 'Criptografe e assine e-mails de ponta a ponta – com um clique.';
  @override
  String get extLargeFiles => 'Anexos grandes';
  @override
  String get extLargeFilesDesc => 'Envie arquivos de até 2 GB como link criptografado, armazenados na Alemanha.';
  @override
  String get extReminders => 'Lembretes';
  @override
  String get extRemindersDesc => 'Lembretes antes de prazos e compromissos em aberto.';
  @override
  String get extFocus => 'Horário silencioso e VIP';
  @override
  String get extFocusDesc => 'À noite, notificar só e-mails de pessoas importantes.';
  @override
  String get extMailTools => 'Desfazer envio e PDF';
  @override
  String get extMailToolsDesc => 'Recupere um e-mail enviado e salve e-mails como PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Navy',
        'gold': 'Dourado',
        'wald': 'Floresta',
        'sonnenuntergang': 'Pôr do sol',
        'traube': 'Uva',
        'kirsche': 'Cereja',
        'graphit': 'Grafite',
        'wolke': 'Nuvem',
        'salbei': 'Sálvia',
        'sand': 'Areia',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'Falha ao entrar em $server. Verifique o nome de usuário e a senha '
      '(no Gmail/iCloud/Outlook, pode ser necessária uma senha de app).';
  @override
  String tlsFailed(String server) => 'Não foi possível estabelecer uma conexão segura com $server (certificado/TLS).';
  @override
  String unreachable(String server) => 'Não foi possível acessar $server. Verifique sua conexão com a internet e o nome do servidor.';
  @override
  String serverError(String server, String text) => 'Erro em $server: $text';
  @override
  String noPassword(String email) => 'Nenhuma senha salva para $email.';
  @override
  String get msSendRelogin => 'O Outlook.com não permite enviar por SMTP nesta caixa. O Angaro envia então através da Microsoft – volta a entrar na conta com a Microsoft (remove a conta e adiciona-a de novo).';
  @override
  String get archiveCreateFailed => 'Não foi possível criar a pasta de arquivo.';
  @override
  String get cloudBadResponse => 'Resposta inválida do Angaro Cloud';
  @override
  String get cloudOffline => 'Sem conexão com o Angaro Cloud';
  @override
  String get cloudTimeout => 'O Angaro Cloud não está respondendo';
  @override
  String get cloudTls => 'Falha na conexão segura com o Angaro Cloud';
  @override
  String get cloudSignInRequired => 'Entre com sua conta Angaro';
  @override
  String get invalidRecoveryCode => 'O código de recuperação não confere';
  @override
  String get decryptFailed => 'Falha na descriptografia';
}
