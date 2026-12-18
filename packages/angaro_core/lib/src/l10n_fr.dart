part of 'l10n.dart';

// Kern-Texte (fr). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextFr extends CoreTextEn {
  const CoreTextFr();

  @override
  String get languageCode => 'fr';
  @override
  String get people => 'Personnes';
  @override
  String get updates => 'Notifications';
  @override
  String get newsletter => 'Newsletters';
  @override
  String get inbox => 'Boîte de réception';
  @override
  String get sent => 'Envoyés';
  @override
  String get drafts => 'Brouillons';
  @override
  String get trash => 'Corbeille';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Archives';
  @override
  String get allMail => 'Tous les messages';
  @override
  String get archiveFolderName => 'Archives';
  @override
  String get quarantineName => 'Quarantaine';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Boîte de réception',
        FolderRole.sent => 'Envoyés',
        FolderRole.drafts => 'Brouillons',
        FolderRole.trash => 'Corbeille',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Archives',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => 'Le dossier « $name » n’existe plus sur le serveur.';
  @override
  String folderNameInvalid(String separator) => 'Le nom ne doit pas contenir « $separator ».';
  @override
  String folderExists(String name) => 'Un dossier « $name » existe déjà.';
  @override
  String get snoozeTonight => 'Ce soir';
  @override
  String get snoozeIn3Hours => 'Dans 3 heures';
  @override
  String get snoozeTomorrow => 'Demain matin';
  @override
  String get snoozeWeekend => 'Ce week-end';
  @override
  String get snoozeNextWeek => 'La semaine prochaine';
  @override
  String get replyPrefix => 'RE : ';
  @override
  String get forwardPrefix => 'TR : ';
  @override
  String quoteHeader(String date, String sender) => 'Le $date, $sender a écrit :';
  @override
  String get forwardTitle => '---------- Message transféré ----------';
  @override
  String get from => 'De';
  @override
  String get date => 'Date';
  @override
  String get subject => 'Objet';
  @override
  String get to => 'À';
  @override
  String get cc => 'Cc';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}/${_two(d.month)}/${d.year} à ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'inconnu';
  @override
  String readReceiptSubject(String subject) => 'Lu : $subject';
  @override
  String readReceiptText(String subject, String date) =>
      'Votre message « $subject » du $date a été affiché.\n\nCela confirme l’affichage du message, pas qu’il ait été lu ou compris.';
  @override
  String get extAi => 'Assistant IA';
  @override
  String get extAiDesc => 'Résumés et réponses suggérées';
  @override
  String get extTemplates => 'Modèles et envoi programmé';
  @override
  String get extTemplatesDesc => 'Blocs de texte et e-mails à l’heure de votre choix';
  @override
  String get extAccounts => 'Plusieurs signatures';
  @override
  String get extAccountsDesc => 'Plusieurs signatures par compte';
  @override
  String get extThemes => 'Packs de thèmes';
  @override
  String get extThemesDesc => 'Couleurs supplémentaires et mode sombre noir intense';
  @override
  @override
  @override
  String get extRules => 'Règles et filtres';
  @override
  String get extRulesDesc => 'Classer, marquer ou transférer automatiquement les e-mails – directement sur le serveur mail.';
  @override
  String get extPgp => 'E-mails chiffrés (PGP)';
  @override
  String get extPgpDesc => 'Chiffrer et signer les e-mails de bout en bout – en un clic.';
  @override
  String get extLargeFiles => 'Gros fichiers';
  @override
  String get extLargeFilesDesc => 'Envoyez des fichiers jusqu’à 2 Go sous forme de lien chiffré, stockés en Allemagne.';
  @override
  String get extReminders => 'Rappels';
  @override
  String get extRemindersDesc => 'Rappels avant les échéances et les engagements ouverts.';
  @override
  String get extFocus => 'Heures calmes et VIP';
  @override
  String get extFocusDesc => 'Le soir, seuls les e-mails des personnes importantes sont notifiés.';
  @override
  String get extMailTools => 'Annuler l’envoi et PDF';
  @override
  String get extMailToolsDesc => 'Récupérer un e-mail envoyé et enregistrer les e-mails en PDF.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Navy Angaro',
        'gold': 'Or',
        'wald': 'Forêt',
        'sonnenuntergang': 'Coucher de soleil',
        'traube': 'Raisin',
        'kirsche': 'Cerise',
        'graphit': 'Graphite',
        'wolke': 'Nuage',
        'salbei': 'Sauge',
        'sand': 'Sable',
        'rose': 'Rosé',
      };
  @override
  String authFailed(String server) => 'La connexion à $server a échoué. Vérifiez le nom d’utilisateur et le mot de passe '
      '(Gmail/iCloud/Outlook peuvent exiger un mot de passe d’application).';
  @override
  String tlsFailed(String server) => 'Impossible d’établir une connexion sécurisée avec $server (certificat/TLS).';
  @override
  String unreachable(String server) => '$server est injoignable. Vérifiez votre connexion Internet et le nom du serveur.';
  @override
  String serverError(String server, String text) => 'Erreur de $server : $text';
  @override
  String noPassword(String email) => 'Aucun mot de passe enregistré pour $email.';
  @override
  String get msSendRelogin => 'Outlook.com n’autorise pas l’envoi par SMTP pour cette boîte. Angaro envoie alors via Microsoft – reconnecte le compte une fois avec Microsoft (supprime le compte et ajoute-le de nouveau).';
  @override
  String get archiveCreateFailed => 'Impossible de créer le dossier d’archives.';
  @override
  String get cloudBadResponse => 'Réponse invalide d’Angaro Cloud';
  @override
  String get cloudOffline => 'Pas de connexion à Angaro Cloud';
  @override
  String get cloudTimeout => 'Angaro Cloud ne répond pas';
  @override
  String get cloudTls => 'La connexion sécurisée à Angaro Cloud a échoué';
  @override
  String get cloudSignInRequired => 'Veuillez vous connecter avec votre compte Angaro';
  @override
  String get invalidRecoveryCode => 'Le code de récupération ne correspond pas';
  @override
  String get decryptFailed => 'Échec du déchiffrement';
}
