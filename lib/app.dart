// Neuere Flutter-Versionen liefern CupertinoPageTransitionsBuilder schon über material_ui (Hinweis auf GitHub) – ältere brauchen den Import
// ignore: unused_import
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter_quill/flutter_quill.dart' show FlutterQuillLocalizations;
import 'package:material_ui/material_ui.dart';
import 'ui/stripe_border.dart';
import 'package:angaro_core/angaro_core.dart';

import 'l10n/language.dart';
import 'l10n/tr.dart';
import 'ui/message_view.dart' show FadeZoomPageTransitionsBuilder;
import 'ui/soft_edge.dart';
import 'ui/style.dart';
import 'state/app_controller.dart';
import 'services/app_lock.dart';
import 'ui/account_screen.dart';
import 'ui/add_account_screen.dart';
import 'ui/home_shell.dart';

/// Stellt den [AppController] im Widget-Baum bereit.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required super.child})
      : super(notifier: controller);

  static AppController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Wie [of], aber null außerhalb der App (z. B. in Tests)
  static AppController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;

  /// Wie [read], aber null außerhalb der App
  static AppController? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()?.notifier;

  /// Zugriff ohne Neuaufbau bei Änderungen (für Callbacks).
  static AppController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class AngaroApp extends StatelessWidget {
  const AngaroApp({super.key, required this.controller});

  final AppController controller;

  /// Für Navigation aus Benachrichtigungen (z. B. Geburtstag → Kontakt).
  static final navigatorKey = GlobalKey<NavigatorState>();

  ThemeData _theme(Brightness b, AppearanceSettings look) {
    // Ruhig: eine schlichte Schrift auch für Überschriften
    headingFontId = look.calm ? 'sans' : look.font;
    final calm = look.calm;
    // Wie der Webmailer: Creme, Navy, Gold – Akzent je Farbwelt (Pro)
    // Eigene Farben (Pro) – immer lesbar gemacht, wie im Webmailer
    final custom = look.palette == 'custom';
    final accent = custom
        ? Color(hexToArgb(readableAccent(look.accent ?? '#b517e0')))
        : AngaroColors.accents[look.palette] ?? AngaroColors.accents['angaro']!;
    final light = b == Brightness.light;
    final side0 = custom
        ? Color(hexToArgb(readableSide(look.side ?? '#13233a')))
        : AngaroColors.sides[look.palette] ?? AngaroColors.sides['angaro']!;
    // Helle Farbwelten (Wolke, Salbei, Sand, Rosé): im Dunkelmodus tiefe, passend getönte Spalte statt Grau
    final side = !custom && !light && side0.computeLuminance() > .5 ? Color.lerp(const Color(0xFF1C0D33), accent, .18)! : side0;
    // Helle eigene Spaltenfarbe (z. B. Weiß): dunkle Schrift statt Abdunkeln – wie im Webmailer
    // auch die hellen Farbwelten (Wolke, Salbei, Sand, Rosé)
    final sideLight = custom ? sideIsLight(look.side ?? '#13233a') : side.computeLuminance() > .5;
    // „Gold“ ist der klassische Auftritt (Creme), alle anderen Farbwelten tönen den Hintergrund
    final tinted = look.palette != 'gold';
    final k0 = calm
        ? (light ? AngaroColors.calmLight(AngaroColors.calmAccent(accent)) : AngaroColors.calmDark(AngaroColors.calmAccent(accent, dark: true), pureBlack: look.pureBlack))
        : light
            ? AngaroColors.light(accent, side: side, sideLight: sideLight, tinted: tinted)
            : AngaroColors.dark(accent, pureBlack: look.pureBlack, side: side, sideLight: sideLight, tinted: tinted);
    // Zweite Farbe des Hintergrunds (Design → Hintergrund); bei Ruhig immer einfarbig
    final k = calm ? k0 : k0.withBackdrop(
        glow: look.glow != null && look.glow != 'none' ? Color(hexToArgb(look.glow!)) : null, flat: look.glow == 'none');
    // ab hier die (bei Ruhig gedämpfte) Akzentfarbe verwenden
    final accentC = k.accent;
    // Ruhig: eckige Schaltflächen (8 px) statt Pillen
    final OutlinedBorder btnShape = calm ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)) : const StadiumBorder();
    final scheme = ColorScheme(
      brightness: b,
      primary: light ? k.strong : k.text,
      onPrimary: light ? Colors.white : k.strong,
      primaryContainer: k.sel,
      onPrimaryContainer: k.text,
      secondary: accentC,
      onSecondary: Colors.white,
      secondaryContainer: k.sel,
      onSecondaryContainer: k.text,
      tertiary: accentC,
      onTertiary: Colors.white,
      tertiaryContainer: Color.alphaBlend(accentC.withValues(alpha: light ? .14 : .22), k.pane),
      onTertiaryContainer: k.text,
      error: const Color(0xFFC0392B),
      onError: Colors.white,
      surface: k.pane,
      onSurface: k.text,
      onSurfaceVariant: k.sub,
      surfaceContainerLowest: k.pane,
      surfaceContainerLow: k.chip,
      surfaceContainer: k.chip,
      surfaceContainerHigh: k.hover,
      surfaceContainerHighest: k.sel,
      outline: k.sub,
      outlineVariant: k.border,
      inverseSurface: k.strong,
      onInverseSurface: k.sideInk,
      shadow: Colors.black,
    );
    final base = ThemeData(colorScheme: scheme, useMaterial3: true, fontFamily: sansFont);
    final t = base.textTheme;
    return base.copyWith(
      extensions: [k],
      visualDensity: VisualDensity.adaptivePlatformDensity,
      scaffoldBackgroundColor: k.bg,
      canvasColor: k.pane,
      // Einheitliches Darüberfahren (wie Webmailer var(--hover), 29.12.): Zeilen, Karten-Köpfe, runde Schaltflächen
      hoverColor: k.hover,
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.hovered) ? k.hover : s.contains(WidgetState.pressed) ? k.sel : null),
        ),
      ),
      textTheme: t.copyWith(
        headlineLarge: serif(30, color: k.text),
        headlineMedium: serif(26, color: k.text),
        headlineSmall: serif(23, color: k.text),
        titleLarge: serif(t.titleLarge?.fontSize ?? 22, color: k.text, weight: FontWeight.w700),
        titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        titleSmall: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      // Neugestaltung: Kopfzeile ohne Linie auf dem Seitenhintergrund, Titel fett und mittig,
      // Zurück als weißer Kreis mit Schatten
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: k.text,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        centerTitle: true,
        leadingWidth: 64,
        // gewählte Überschrift-Schrift (Design → Schriftart) auch in allen Seitentiteln
        titleTextStyle: serif(20, color: k.text, weight: FontWeight.w700),
      ),
      // Alle Seiten wie das Öffnen einer Mail: einblenden mit leichtem Heranzoomen statt seitlich hereinschieben
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.iOS: FadeZoomPageTransitionsBuilder(),
        TargetPlatform.android: FadeZoomPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeZoomPageTransitionsBuilder(),
        TargetPlatform.windows: FadeZoomPageTransitionsBuilder(),
        TargetPlatform.linux: FadeZoomPageTransitionsBuilder(),
      }),
      actionIconTheme: ActionIconThemeData(
        // Zurück platzsparend nur als „<“ im runden Knopf (wie Schließen)
        backButtonIconBuilder: (context) => _RoundBack(k: k, icon: Icons.chevron_left_rounded),
        closeButtonIconBuilder: (context) => _RoundBack(k: k, icon: Icons.close_rounded),
      ),
      listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 16)),
      dividerTheme: DividerThemeData(color: k.border, space: 1),
      cardTheme: CardThemeData(
        color: k.chip,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(calm ? 10 : 16), side: BorderSide(color: k.border)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: light ? k.pane : k.chip,
        contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        // Feldname klein oben IM Feld (nicht auf dem Rahmen, der sonst unterbrochen wird)
        border: FieldBorder(borderSide: BorderSide(color: k.border)),
        enabledBorder: FieldBorder(borderSide: BorderSide(color: k.border)),
        focusedBorder: FieldBorder(borderSide: BorderSide(color: accentC, width: 1.6)),
        errorBorder: const FieldBorder(borderSide: BorderSide(color: Color(0xFFB4412B))),
        focusedErrorBorder: const FieldBorder(borderSide: BorderSide(color: Color(0xFFB4412B), width: 1.6)),
      ),
      // Schaltflächen überall gleich: Pillen, gleiche Höhe und Schrift; gefüllt in der Akzentfarbe, sonst hell umrandet
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
              shape: btnShape,
              backgroundColor: accentC,
              foregroundColor: k.onAccent,
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, fontFamily: sansFont))),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
              shape: btnShape,
              elevation: 0,
              backgroundColor: accentC,
              foregroundColor: k.onAccent,
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, fontFamily: sansFont))),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
              shape: btnShape,
              side: BorderSide(color: k.border),
              foregroundColor: k.text,
              backgroundColor: k.pane,
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, fontFamily: sansFont))),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
              shape: btnShape,
              foregroundColor: light ? accentC : k.sideInk,
              textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, fontFamily: sansFont))),
      chipTheme: ChipThemeData(
        backgroundColor: k.chip,
        side: BorderSide(color: k.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(calm ? 6 : 999)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accentC,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(calm ? 10 : 18)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? accentC : null),
      ),
      checkboxTheme: CheckboxThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? accentC : null)),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accentC),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: k.side,
        contentTextStyle: TextStyle(color: k.sideInk, fontFamily: sansFont),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      // Fenster und Blätter im Kartenstil (wie im Webmailer): Farbstreifen oben, kräftige Überschrift
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: k.pane,
        dragHandleColor: sheetHandle ? null : Colors.transparent,
        shape: calm
            ? const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14)))
            : StripeBorder(borderRadius: const BorderRadius.vertical(top: Radius.circular(24)), from: const Color(0xFFFF4FD8), to: accentC),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: k.pane,
        titleTextStyle: serif(21, color: k.text, weight: FontWeight.w800),
        shape: calm
            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: k.border))
            : StripeBorder(borderRadius: BorderRadius.circular(24), from: const Color(0xFFFF4FD8), to: accentC),
      ),
      // alle Menüs wie der Mail-Filter: runde Ecken, feine Linie, weicher Schatten
      popupMenuTheme: PopupMenuThemeData(
        color: k.pane,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: .35),
        menuPadding: const EdgeInsets.all(6),
        // geöffnete Menüs liegen unter ihrer Schaltfläche, die Schaltfläche bleibt sichtbar
        position: PopupMenuPosition.under,
        textStyle: TextStyle(fontSize: 14, color: k.text, fontWeight: FontWeight.w500, fontFamily: sansFont),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: k.border)),
      ),
      drawerTheme: DrawerThemeData(backgroundColor: k.side, width: 288),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, appLanguage]),
        builder: (context, _) => MaterialApp(
          scrollBehavior: const AngaroScrollBehavior(),
        key: ValueKey(Tr.lang),
        navigatorKey: navigatorKey,
        title: 'Angaro Mail',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light, controller.appearance),
        darkTheme: _theme(Brightness.dark, controller.appearance),
        themeMode: switch (controller.themeChoice) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
        locale: Locale(Tr.lang),
        supportedLocales: [for (final l in Tr.supported) Locale(l)],
        localizationsDelegates: [...GlobalMaterialLocalizations.delegates, FlutterQuillLocalizations.delegate],
        // Gleiche Schriftgröße auf allen Geräten (1:1 wie im Webmailer): die Schriftgrößen-
        // Einstellung von Android/iOS wird nicht zusätzlich angewendet
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.0,
          minScaleFactor: 1.0,
          child: LockGate(lock: controller.lock, child: child ?? const SizedBox.shrink()),
        ),
        home: const _Gate(),
        ),
      ),
    );
  }
}

/// Ohne Angaro-Konto → Willkommen (Konto erstellen oder einloggen) – Angaro braucht immer ein Angaro-Konto;
/// angemeldet ohne Mail-Konto → Einrichtung; sonst die eigentliche App.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    // Nach „Alle Geräte abmelden“ (Admin) oder Sperre: zuerst wieder anmelden
    if (c.sessionLost) {
      return AccountScreen(reason: tr('Du wurdest von deinem Angaro-Konto abgemeldet. Bitte melde dich erneut an.'), locked: true);
    }
    if (!c.cloud.isSignedIn) return const AngaroWelcome();
    return c.hasAccounts ? const HomeShell() : const AddAccountScreen(isOnboarding: true);
  }
}


/// Zurück/Schließen in der Kopfzeile: weißer Kreis mit weichem Schatten (Neugestaltung)
class _RoundBack extends StatelessWidget {
  const _RoundBack({required this.k, required this.icon});

  final AngaroColors k;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: k.pane,
          shape: BoxShape.circle,
          border: Border.all(color: k.border.withValues(alpha: .7)),
          boxShadow: Theme.of(context).brightness == Brightness.dark || k.calm
              ? null
              : [BoxShadow(color: const Color(0xFF13233A).withValues(alpha: .08), blurRadius: 10, offset: const Offset(0, 3))],
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 22, color: k.text),
      );
}

/// Runder Rahmen für Eingabefelder. Anders als OutlineInputBorder (isOutline = false) setzt Flutter den
/// Feldnamen beim Tippen klein oben ins Feld, statt ihn auf den Rahmen zu legen und diesen zu unterbrechen.
class FieldBorder extends InputBorder {
  const FieldBorder({super.borderSide = const BorderSide(), this.radius = 14});

  final double radius;

  @override
  bool get isOutline => false;

  @override
  FieldBorder copyWith({BorderSide? borderSide, double? radius}) =>
      FieldBorder(borderSide: borderSide ?? this.borderSide, radius: radius ?? this.radius);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(borderSide.width);

  @override
  FieldBorder scale(double t) => FieldBorder(borderSide: borderSide.scale(t), radius: radius * t);

  RRect _rrect(Rect rect) => RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_rrect(rect).deflate(borderSide.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()..addRRect(_rrect(rect));

  @override
  void paint(Canvas canvas, Rect rect,
      {double? gapStart, double gapExtent = 0.0, double gapPercentage = 0.0, TextDirection? textDirection}) {
    if (borderSide.style == BorderStyle.none) return;
    canvas.drawRRect(_rrect(rect).deflate(borderSide.width / 2), borderSide.toPaint());
  }

  @override
  bool operator ==(Object other) => other is FieldBorder && other.borderSide == borderSide && other.radius == radius;

  @override
  int get hashCode => Object.hash(borderSide, radius);
}
