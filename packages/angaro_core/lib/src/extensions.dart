import 'dart:io' show Platform;

import 'contacts.dart';
import 'models.dart';
import 'l10n.dart';
import 'versions.g.dart';

/// Version dieser App – je Plattform eigene Nummer (versions.json, tools/bump_version.py).
/// iPad nutzt die iOS-Version (gleiche App im App Store).
class AngaroVersion {
  static (String, int) get _v =>
      angaroAppVersions[Platform.operatingSystem] ?? angaroAppVersions['android'] ?? ('0.0.0', 0);
  static String get current => _v.$1;
  static int get build => _v.$2;
  static String get label => '$current ($build)';
}

/// Die Pro-Funktionen. Die IDs entsprechen dem Server und RevenueCat.
enum Extension {
  ai('ai'),
  templates('templates'),
  accountsPlus('accounts_plus'),
  themes('themes'),
  rules('rules'),
  pgp('pgp'),
  largeFiles('large_files'),
  reminders('reminders'),
  focus('focus'),
  mailTools('mail_tools');

  const Extension(this.id);

  final String id;

  String get label {
    final t = CoreText.current;
    return switch (this) {
      ai => t.extAi,
      templates => t.extTemplates,
      accountsPlus => t.extAccounts,
      themes => t.extThemes,
      rules => t.extRules,
      pgp => t.extPgp,
      largeFiles => t.extLargeFiles,
      reminders => t.extReminders,
      focus => t.extFocus,
      mailTools => t.extMailTools,
    };
  }

  String get description {
    final t = CoreText.current;
    return switch (this) {
      ai => t.extAiDesc,
      templates => t.extTemplatesDesc,
      accountsPlus => t.extAccountsDesc,
      themes => t.extThemesDesc,
      rules => t.extRulesDesc,
      pgp => t.extPgpDesc,
      largeFiles => t.extLargeFilesDesc,
      reminders => t.extRemindersDesc,
      focus => t.extFocusDesc,
      mailTools => t.extMailToolsDesc,
    };
  }

  static Extension? byId(String id) {
    for (final e in values) {
      if (e.id == id) return e;
    }
    return null;
  }
}

/// Was dieses Konto freigeschaltet hat.
class Entitlements {
  const Entitlements({this.unlocked = const {}, this.pro = false, this.proExpiresAt, this.proRenews = false, this.proTrial = false});

  static const free = Entitlements();

  /// Angaro Free: 2 Mail-Konten (wie Webmailer `FREE_ACCOUNTS`, Cloud `FREE_MAIL_ACCOUNTS`) – mit Pro unbegrenzt (29.12.)
  static const int freeAccountLimit = 2;

  final Set<Extension> unlocked;
  final bool pro;
  final DateTime? proExpiresAt;
  /// Abo aus Store/Stripe, das sich verlängert (nicht gekündigt) – sonst endet Pro am Ablaufdatum
  final bool proRenews;
  /// Kostenloser Test ohne Zahlungsdaten
  final bool proTrial;

  bool has(Extension e) => unlocked.contains(e);

  int? get accountLimit => pro ? null : freeAccountLimit;

  factory Entitlements.fromMe(Map<String, Object?> me) {
    final ids = (me['extensions'] as List?)?.cast<String>() ?? const [];
    final purchases = (me['purchases'] as List?)?.cast<Map<String, Object?>>() ?? const [];
    final proPurchase = purchases.where((p) => p['product'] == 'pro').toList();
    // Eine unbefristete Freischaltung (z. B. vom Admin) schlägt jedes Ablaufdatum
    final unlimited = proPurchase.any((p) => p['expiresAt'] == null);
    final exp = unlimited
        ? null
        : proPurchase.map((p) => (p['expiresAt'] as num?)?.toInt()).whereType<int>().fold<int?>(null,
            (a, b) => a == null || b > a ? b : a);
    return Entitlements(
      unlocked: ids.map(Extension.byId).whereType<Extension>().toSet(),
      pro: me['pro'] == true,
      proExpiresAt: exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp),
      proRenews: proPurchase.any((p) => (p['source'] == 'stripe' || p['source'] == 'revenuecat') && p['expiresAt'] != null && p['canceledAt'] == null),
      proTrial: proPurchase.isNotEmpty && proPurchase.every((p) => p['source'] == 'trial'),
    );
  }

  Map<String, Object?> toJson() => {
        'extensions': [for (final e in unlocked) e.id],
        'pro': pro,
        'purchases': [
          if (proExpiresAt != null) {'product': 'pro', 'expiresAt': proExpiresAt!.millisecondsSinceEpoch, 'source': proTrial ? 'trial' : proRenews ? 'stripe' : 'admin'},
        ],
      };
}

/// Textbaustein (Erweiterung "Vorlagen").
class MailTemplate {
  MailTemplate({String? id, required this.title, required this.body, this.subject = ''})
      : id = id ?? newUuid();

  final String id;
  final String title;
  final String subject;
  final String body;

  Map<String, Object?> toJson() => {'title': title, 'subject': subject, 'body': body};

  factory MailTemplate.fromJson(String id, Map<String, Object?> j) => MailTemplate(
        id: id,
        title: j['title'] as String? ?? '',
        subject: j['subject'] as String? ?? '',
        body: j['body'] as String? ?? '',
      );
}

/// Zusätzliche Signatur (Erweiterung "Mehr Konten & Signaturen").
class Signature {
  Signature({String? id, required this.name, required this.text, this.accountEmail})
      : id = id ?? newUuid();

  final String id;
  final String name;
  final String text;

  /// null = für alle Konten.
  final String? accountEmail;

  Map<String, Object?> toJson() => {'name': name, 'text': text, 'accountEmail': accountEmail};

  factory Signature.fromJson(String id, Map<String, Object?> j) => Signature(
        id: id,
        name: j['name'] as String? ?? '',
        text: j['text'] as String? ?? '',
        accountEmail: j['accountEmail'] as String?,
      );
}

/// Eine geplante Mail (Erweiterung "Senden planen"). Wird zwischen Geräten
/// abgeglichen – senden darf jedes Gerät, auf dem das Konto eingerichtet ist.
class ScheduledMail {
  ScheduledMail({String? id, required this.accountEmail, required this.sendAt, required this.message, this.serverId})
      : id = id ?? newUuid();

  /// Auftrag beim Push-Dienst (sendet pünktlich, auch wenn kein Gerät läuft); null = Gerät sendet
  final String? serverId;

  ScheduledMail withServerId(String? id) => ScheduledMail(id: this.id, accountEmail: accountEmail, sendAt: sendAt, message: message, serverId: id);

  final String id;
  final String accountEmail;
  final DateTime sendAt;

  /// accountId darin ist geräteabhängig und wird beim Senden ersetzt.
  final OutgoingMessage message;

  Map<String, Object?> toJson() => {
        'accountEmail': accountEmail,
        'sendAt': sendAt.millisecondsSinceEpoch,
        'message': message.toJson(),
        if (serverId != null) 'serverId': serverId,
      };

  factory ScheduledMail.fromJson(String id, Map<String, Object?> j) => ScheduledMail(
        serverId: j['serverId'] as String?,
        id: id,
        accountEmail: j['accountEmail']! as String,
        sendAt: DateTime.fromMillisecondsSinceEpoch(j['sendAt']! as int),
        message: OutgoingMessage.fromJson(j['message']! as Map<String, Object?>),
      );
}

/// Design-Einstellungen (Erweiterung "Design-Pakete").
class AppearanceSettings {
  const AppearanceSettings({this.palette = 'angaro', this.pureBlack = false, this.accent, this.side, this.font = 'fraunces', this.mid, this.right, this.glow, this.compact = true, this.threads = false, this.calm = false});

  /// Kompakte Mail-Liste: Name + Betreff (bisher). Aus: zusätzlich eine Zeile vom Text der Mail.
  /// Für alle (auch ohne Pro) – deshalb nicht über [effective] zurückgesetzt.
  final bool compact;

  /// Unterhaltungen zusammenfassen: gleicher Betreff (ohne Re:/AW: …) = eine Zeile; gilt auf allen Geräten, auch ohne Pro
  final bool threads;

  /// Darstellung „Ruhig“ statt „Verspielt“ (Design → Stil); gilt für alle, auch ohne Erweiterung
  final bool calm;

  /// Zweite Farbe des Seitenhintergrunds (Verlauf): null = wie die Primärfarbe, "none" = einfarbig, sonst "#rrggbb"
  final String? glow;

  /// Eigene Farben: mittlere Spalte (Liste) und rechte Spalte (Lesen), "#rrggbb"; null = automatisch
  final String? mid;
  final String? right;

  /// Schrift der Überschriften (PEYK und Safety Check behalten ihre eigene Schrift)
  final String font;

  /// Wählbare Überschrift-Schriften: id → Name (Fraunces ist die bisherige)
  static const fonts = {
    'fraunces': 'Fraunces', 'roboto': 'Roboto', 'opensans': 'Open Sans', 'notosans': 'Noto Sans',
    'ubuntu': 'Ubuntu', 'quicksand': 'Quicksand', 'titillium': 'Titillium Web', 'comfortaa': 'Comfortaa',
  };

  /// [clearMid]/[clearRight]: Spaltenfarbe wieder automatisch
  AppearanceSettings copyWith({String? palette, bool? pureBlack, String? accent, String? side, String? font, String? mid, String? right, bool clearMid = false, bool clearRight = false, String? glow, bool clearGlow = false, bool? compact, bool? threads, bool? calm}) => AppearanceSettings(
        palette: palette ?? this.palette,
        pureBlack: pureBlack ?? this.pureBlack,
        accent: accent ?? this.accent,
        side: side ?? this.side,
        font: font ?? this.font,
        mid: clearMid ? null : mid ?? this.mid,
        right: clearRight ? null : right ?? this.right,
        glow: clearGlow ? null : glow ?? this.glow,
        compact: compact ?? this.compact,
        threads: threads ?? this.threads,
        calm: calm ?? this.calm,
      );

  final String palette;
  final bool pureBlack;

  /// Eigene Farben (palette == 'custom'): "#rrggbb" für Schaltflächen und linke Spalte
  final String? accent;
  final String? side;

  /// Farbwelten: id → Grundfarbe. "angaro" ist gratis.
  static const paletteColors = {
    'angaro': 0xFFB517E0, // Magenta-Violett aus dem Logo
    'gold': 0xFFB98535, // klassisch: Navy mit Gold
    'wald': 0xFF1D9E75,
    'sonnenuntergang': 0xFFE8693C,
    'traube': 0xFF7E57C2,
    'kirsche': 0xFFD4537E,
    'graphit': 0xFF5F6B7A,
    // helle linke Spalte
    'wolke': 0xFF6247FF,
    'salbei': 0xFF1A8A66,
    'sand': 0xFFA8742A,
    'rose': 0xFFC7466F,
  };

  /// id → (Name in der App-Sprache, Grundfarbe)
  static Map<String, (String, int)> get palettes => {
        for (final e in paletteColors.entries) e.key: (CoreText.current.paletteNames[e.key] ?? e.key, e.value),
      };

  int get seed => paletteColors[palette] ?? paletteColors['angaro']!;

  /// Ohne Erweiterung gilt immer das Standard-Design.
  AppearanceSettings effective(Entitlements e) =>
      e.has(Extension.themes) ? this : AppearanceSettings(compact: compact, threads: threads, calm: calm);

  Map<String, Object?> toJson() => {
        'palette': palette,
        'pureBlack': pureBlack,
        if (accent != null) 'accent': accent,
        if (side != null) 'side': side,
        if (font != 'fraunces') 'font': font,
        if (mid != null) 'mid': mid,
        if (right != null) 'right': right,
        if (glow != null) 'glow': glow,
        if (!compact) 'compact': false,
        if (threads) 'threads': true,
        if (calm) 'calm': true,
      };

  factory AppearanceSettings.fromJson(Map<String, Object?> j) => AppearanceSettings(
        palette: j['palette'] as String? ?? 'angaro',
        pureBlack: j['pureBlack'] as bool? ?? false,
        accent: j['accent'] as String?,
        side: j['side'] as String?,
        font: fonts.containsKey(j['font']) ? j['font']! as String : 'fraunces',
        mid: j['mid'] as String?,
        right: j['right'] as String?,
        compact: j['compact'] != false,
        threads: j['threads'] == true,
        calm: j['calm'] == true,
        glow: j['glow'] is String && (j['glow'] == 'none' || RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(j['glow']! as String)) ? j['glow']! as String : null,
      );
}
