part of 'l10n.dart';

// Kern-Texte (tr). Nicht überschriebene Texte erscheinen auf Englisch.
class CoreTextTr extends CoreTextEn {
  const CoreTextTr();

  @override
  String get languageCode => 'tr';
  @override
  String get people => 'İnsanlar';
  @override
  String get updates => 'Güncellemeler';
  @override
  String get newsletter => 'Bültenler';
  @override
  String get inbox => 'Gelen Kutusu';
  @override
  String get sent => 'Gönderilenler';
  @override
  String get drafts => 'Taslaklar';
  @override
  String get trash => 'Çöp Kutusu';
  @override
  String get junk => 'Spam';
  @override
  String get archive => 'Arşiv';
  @override
  String get allMail => 'Tüm Postalar';
  @override
  String get archiveFolderName => 'Arşiv';
  @override
  String get quarantineName => 'Karantina';
  @override
  String folderRoleName(FolderRole role) => switch (role) {
        FolderRole.inbox => 'Gelen Kutusu',
        FolderRole.sent => 'Gönderilenler',
        FolderRole.drafts => 'Taslaklar',
        FolderRole.trash => 'Çöp Kutusu',
        FolderRole.junk => 'Spam',
        FolderRole.archive => 'Arşiv',
        FolderRole.other => '',
      };
  @override
  String folderMissing(String name) => '“$name” klasörü artık sunucuda yok.';
  @override
  String folderNameInvalid(String separator) => 'Ad “$separator” içeremez.';
  @override
  String folderExists(String name) => '“$name” adında bir klasör zaten var.';
  @override
  String get snoozeTonight => 'Bu akşam';
  @override
  String get snoozeIn3Hours => '3 saat sonra';
  @override
  String get snoozeTomorrow => 'Yarın sabah';
  @override
  String get snoozeWeekend => 'Hafta sonu';
  @override
  String get snoozeNextWeek => 'Gelecek hafta';
  @override
  String get replyPrefix => 'YNT: ';
  @override
  String get forwardPrefix => 'İLT: ';
  @override
  String quoteHeader(String date, String sender) => '$date tarihinde $sender şunu yazdı:';
  @override
  String get forwardTitle => '---------- İletilen mesaj ----------';
  @override
  String get from => 'Kimden';
  @override
  String get date => 'Tarih';
  @override
  String get subject => 'Konu';
  @override
  String get to => 'Kime';
  @override
  String get cc => 'Bilgi';
  @override
  String dateTime(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year} ${_two(d.hour)}:${_two(d.minute)}';
  @override
  String get unknownSender => 'bilinmiyor';
  @override
  String readReceiptSubject(String subject) => 'Okundu: $subject';
  @override
  String readReceiptText(String subject, String date) =>
      '$date tarihli “$subject” iletiniz görüntülendi.\n\nBu, iletinin görüntülendiğini onaylar – okunduğunu veya anlaşıldığını değil.';
  @override
  String get extAi => 'Yapay zekâ asistanı';
  @override
  String get extAiDesc => 'Özetler ve yanıt önerileri';
  @override
  String get extTemplates => 'Şablonlar ve zamanlanmış gönderim';
  @override
  String get extTemplatesDesc => 'Metin parçaları ve istediğin zamanda gönderilen e-postalar';
  @override
  String get extAccounts => 'Birden fazla imza';
  @override
  String get extAccountsDesc => 'Hesap başına birden fazla imza';
  @override
  String get extThemes => 'Tema paketleri';
  @override
  String get extThemesDesc => 'Ek renk şemaları ve zifiri siyah koyu mod';
  @override
  @override
  @override
  String get extRules => 'Kurallar ve filtreler';
  @override
  String get extRulesDesc => 'E-postaları otomatik olarak klasörlere koy, işaretle veya ilet – doğrudan posta sunucusunda.';
  @override
  String get extPgp => 'Şifreli e-posta (PGP)';
  @override
  String get extPgpDesc => 'E-postaları uçtan uca şifrele ve imzala – tek tıkla.';
  @override
  String get extLargeFiles => 'Büyük ekler';
  @override
  String get extLargeFilesDesc => '2 GB’a kadar dosyaları şifreli bağlantı olarak gönder, Almanya’da saklanır.';
  @override
  String get extReminders => 'Hatırlatmalar';
  @override
  String get extRemindersDesc => 'Son tarihlerden ve açık yükümlülüklerden önce hatırlatma.';
  @override
  String get extFocus => 'Sessiz saatler ve VIP';
  @override
  String get extFocusDesc => 'Akşamları yalnızca önemli kişilerden gelen e-postaları bildir.';
  @override
  String get extMailTools => 'Gönderimi geri al ve PDF';
  @override
  String get extMailToolsDesc => 'Gönderilen e-postayı geri al ve e-postaları PDF olarak kaydet.';
  @override
  Map<String, String> get paletteNames => const {
        'angaro': 'Angaro Lacivert',
        'gold': 'Altın',
        'wald': 'Orman',
        'sonnenuntergang': 'Gün batımı',
        'traube': 'Üzüm',
        'kirsche': 'Kiraz',
        'graphit': 'Grafit',
        'wolke': 'Bulut',
        'salbei': 'Adaçayı',
        'sand': 'Kum',
        'rose': 'Gül',
      };
  @override
  String authFailed(String server) => '$server sunucusuna giriş başarısız. Kullanıcı adını ve parolayı kontrol et '
      '(Gmail/iCloud/Outlook için gerekirse bir uygulama parolası kullan).';
  @override
  String tlsFailed(String server) => '$server ile güvenli bağlantı kurulamadı (sertifika/TLS).';
  @override
  String unreachable(String server) => '$server sunucusuna ulaşılamıyor. İnternet bağlantını ve sunucu adını kontrol et.';
  @override
  String serverError(String server, String text) => '$server hatası: $text';
  @override
  String noPassword(String email) => '$email için kayıtlı parola yok.';
  @override
  String get msSendRelogin => 'Outlook.com bu posta kutusu için SMTP ile göndermeye izin vermiyor. Angaro bu durumda Microsoft üzerinden gönderir – hesaba bir kez daha Microsoft ile giriş yap (hesabı kaldırıp yeniden ekle).';
  @override
  String get archiveCreateFailed => 'Arşiv klasörü oluşturulamadı.';
  @override
  String get cloudBadResponse => 'Angaro Cloud’dan geçersiz yanıt';
  @override
  String get cloudOffline => 'Angaro Cloud ile bağlantı yok';
  @override
  String get cloudTimeout => 'Angaro Cloud yanıt vermiyor';
  @override
  String get cloudTls => 'Angaro Cloud ile güvenli bağlantı kurulamadı';
  @override
  String get cloudSignInRequired => 'Lütfen Angaro hesabınla giriş yap';
  @override
  String get invalidRecoveryCode => 'Kurtarma kodu eşleşmiyor';
  @override
  String get decryptFailed => 'Şifre çözme başarısız';
}
