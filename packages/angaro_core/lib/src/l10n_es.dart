part of 'l10n.dart';

// Kern-Texte (es). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextEs extends CoreTextEn {
  const CoreTextEs();

  @override
  String get languageCode => 'es';
  @override
  String get people => 'Personas';
  @override
  String get updates => 'Notificaciones';
  @override
  String get newsletter => 'Boletines';
  @override
  String get inbox => 'Bandeja de entrada';
  @override
  String get sent => 'Enviados';
  @override
  String get drafts => 'Borradores';
  @override
  String get trash => 'Papelera';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archivo';
  @override
  String get allMail => 'Todos los mensajes';
  @override
  String get archiveFolderName => 'Archivo';
  @override
  String get quarantineName => 'Cuarentena';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Bandeja de entrada',
        FolderRole.sent => 'Enviados',
        FolderRole.drafts => 'Borradores',
        FolderRole.trash => 'Papelera',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archivo',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'La carpeta «$name» ya no existe en el servidor.';
  @override
  String folderNameInvalid(String separator) => 'El nombre no puede contener «$separator».';
  @override
  String folderExists(String name) => 'Ya existe una carpeta llamada «$name».';
  @override
  String get snoozeTonight => 'Esta noche';
  @override
  String get snoozeIn3Hours => 'En 3 horas';
  @override
  String get snoozeTomorrow => 'Mañana por la mañana';
  @override
  String get snoozeWeekend => 'Este fin de semana';
  @override
  String get snoozeNextWeek => 'La próxima semana';
  @override
  String get replyPrefix => 'RE: ';
  @override
  String get forwardPrefix => 'RV: ';
  @override
  String quoteHeader(String date, String sender) => 'El $date, $sender escribió:';
  @override
  String get forwardTitle => '---------- Mensaje reenviado ----------';
  @override
  String get from => 'De';
  @override
  String get date => 'Fecha';
  @override
  String get subject => 'Asunto';
  @override
  String get to => 'Para';
  @override
  String get cc => 'CC';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year} a las ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'desconocido';
  @override
  String readReceiptSubject(String subject) => 'Leído: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Tu mensaje «$subject» del $date se ha mostrado.\n\nEsto confirma que se mostró, no que se haya leído o entendido.';
  @override
  String get extAi => 'Asistente de IA';
  @override
  String get extAiDesc => 'Resúmenes y respuestas sugeridas';
  @override
  String get extTemplates => 'Plantillas y envío programado';
  @override
  String get extTemplatesDesc => 'Textos predefinidos y correos a la hora que elijas';
  @override
  String get extAccounts => 'Varias firmas';
  @override
  String get extAccountsDesc => 'Varias firmas por cuenta';
  @override
  String get extThemes => 'Paquetes de temas';
  @override
  String get extThemesDesc => 'Colores adicionales y modo oscuro negro puro';
  @override
  @override
  @override
  String get extRules => 'Reglas y filtros';
  @override
  String get extRulesDesc => 'Archiva, marca o reenvía correos automáticamente, directamente en el servidor de correo.';
  @override
  String get extPgp => 'Correos cifrados (PGP)';
  @override
  String get extPgpDesc => 'Cifra y firma correos de extremo a extremo, con un clic.';
  @override
  String get extLargeFiles => 'Archivos grandes';
  @override
  String get extLargeFilesDesc => 'Envía archivos de hasta 2 GB como enlace cifrado, guardados en Alemania.';
  @override
  String get extReminders => 'Recordatorios';
  @override
  String get extRemindersDesc => 'Recordatorios antes de plazos y compromisos pendientes.';
  @override
  String get extFocus => 'Horas de silencio y VIP';
  @override
  String get extFocusDesc => 'Por la noche, solo avisos de personas importantes.';
  @override
  String get extMailTools => 'Deshacer envío y PDF';
  @override
  String get extMailToolsDesc => 'Recupera un correo enviado y guarda correos en PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Azul Angaro',
        'gold': 'Oro',
        'wald': 'Bosque',
        'sonnenuntergang': 'Atardecer',
        'traube': 'Uva',
        'kirsche': 'Cereza',
        'graphit': 'Grafito',
        'wolke': 'Nube',
        'salbei': 'Salvia',
        'sand': 'Arena',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'No se pudo iniciar sesión en $server. Comprueba el nombre de usuario y la contraseña '
      '(Gmail/iCloud/Outlook pueden requerir una contraseña de aplicación).';
  @override
  String tlsFailed(String server) => 'No se pudo establecer una conexión segura con $server (certificado/TLS).';
  @override
  String unreachable(String server) => 'No se puede acceder a $server. Comprueba tu conexión a internet y el nombre del servidor.';
  @override
  String serverError(String server, String text) => 'Error de $server: $text';
  @override
  String noPassword(String email) => 'No hay ninguna contraseña guardada para $email.';
  @override
  String get msSendRelogin => 'Outlook.com no permite enviar por SMTP en este buzón. Angaro envía entonces a través de Microsoft: vuelve a iniciar sesión en la cuenta con Microsoft (elimina la cuenta y añádela de nuevo).';
  @override
  String get archiveCreateFailed => 'No se pudo crear la carpeta de archivo.';
  @override
  String get cloudBadResponse => 'Respuesta no válida de Angaro Cloud';
  @override
  String get cloudOffline => 'Sin conexión con Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud no responde';
  @override
  String get cloudTls => 'Error en la conexión segura con Angaro Cloud';
  @override
  String get cloudSignInRequired => 'Inicia sesión con tu cuenta Angaro';
  @override
  String get invalidRecoveryCode => 'El código de recuperación no coincide';
  @override
  String get decryptFailed => 'Error al descifrar';
}
