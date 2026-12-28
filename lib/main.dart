import 'dart:async';
import 'dart:io';

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:angaro_core/angaro_core.dart';

import 'app.dart';
import 'l10n/language.dart';
import 'services/errors.dart';
import 'services/home_widgets.dart';
import 'services/background_sync.dart';
import 'services/desktop_tray.dart';
import 'services/environment.dart';
import 'services/notifications.dart';
import 'services/push.dart';
import 'services/runtime.dart';
import 'services/update_check.dart';
import 'ui/weekly_report_screen.dart';
import 'ui/composer_screen.dart';
import 'ui/contact_detail.dart';
import 'ui/contacts_screen.dart';
import 'calendar/calendar_view.dart' show CalendarScreen;
import 'l10n/tr.dart';
import 'package:quick_actions/quick_actions.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Lizenzen der wählbaren Überschrift-Schriften (OFL/UFL verlangen sie neben der Schrift)
  LicenseRegistry.addLicense(() async* {
    for (final (pkg, file) in const [
      ('Roboto', 'Roboto-OFL.txt'), ('Open Sans', 'OpenSans-OFL.txt'), ('Noto Sans', 'NotoSans-OFL.txt'), ('Ubuntu', 'Ubuntu-UFL.txt'),
      ('Quicksand', 'Quicksand-OFL.txt'), ('Titillium Web', 'TitilliumWeb-OFL.txt'), ('Comfortaa', 'Comfortaa-OFL.txt'), ('Michroma', 'Michroma-OFL.txt'),
    ]) {
      try {
        yield LicenseEntryWithLineBreaks([pkg], await rootBundle.loadString('assets/fonts/licenses/$file'));
      } catch (_) {}
    }
  });
  // Windows: eine Instanz, Infobereich, Autostart (vor allem anderen – ein zweiter Start endet hier)
  try {
    await DesktopTray.instance.init(args);
  } catch (_) {
    // ohne Infobereich läuft Angaro trotzdem
  }
  // iPad als eigene Plattform in der Versionsübersicht (Admin)
  if (Platform.isIOS) {
    final views = PlatformDispatcher.instance.views;
    if (views.isNotEmpty) {
      final v = views.first;
      if ((v.physicalSize / v.devicePixelRatio).shortestSide >= 600) CloudApi.clientPlatform = 'ipados';
    }
  }
  applySystemLanguage();
  WidgetsBinding.instance.addObserver(LanguageObserver());
  final env = await MailEnvironment.open(worker: true);
  loadLanguagePreference(env.service.store);
  AppRuntime.env = env;
  MailNotifications.instance.store = env.service.store;
  await MailNotifications.instance.init();
  unawaited(registerBackgroundSync().catchError((_) {}));

  // Selbstheilung: Fehler melden statt still zu scheitern (die App läuft weiter)
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    previous?.call(details);
    unawaited(AppRuntime.env.cloud.reportError('${details.exceptionAsString()}', detail: _errorDetail(details)));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    if (!isTransientNetworkError(error)) unawaited(AppRuntime.env.cloud.reportError('$error', detail: stack.toString()));
    return true; // behandelt – kein Absturz
  };
  await HomeWidgets.init();
  await AppRuntime.start(env);

  // Desktop: zusätzlich alle 2 Minuten den Posteingang prüfen – falls IDLE still hängt
  // (Firewall, Energiesparen), kommen neue Mails trotzdem als Benachrichtigung.
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    Timer.periodic(const Duration(minutes: 2), (_) {
      final service = AppRuntime.env.service;
      for (final a in service.store.accounts()) {
        final inbox = service.store.folderByRole(a.id, FolderRole.inbox);
        if (inbox == null) continue;
        unawaited(service.syncFolder(a.id, inbox.path).then(
            (_) => MailNotifications.instance.lastCheck = (at: DateTime.now(), error: null),
            onError: (Object e) => MailNotifications.instance.lastCheck = (at: DateTime.now(), error: '$e')));
      }
    });
  }
  // Download-Apps (Windows, Mac von angaro.io): auf neue veröffentlichte Version prüfen
  UpdateCheck.instance.start();

  final launched = await MailNotifications.instance.launchRef();
  if (launched != null) unawaited(AppRuntime.controller.openFromNotification(launched));
  MailNotifications.instance.taps.listen((ref) {
    // Windows: Fenster aus dem Infobereich holen
    if (DesktopTray.supported) unawaited(DesktopTray.instance.show());
    unawaited(AppRuntime.controller.openFromNotification(ref));
  });
  // Push (Firebase): angetippte Meldungen öffnen
  PushNotifications.instance.opens.listen((ref) => unawaited(AppRuntime.controller.openFromNotification(ref)));
  // Langes Drücken aufs App-Symbol (iPhone/iPad, Android): „Neue E-Mail“
  if (Platform.isIOS || Platform.isAndroid) {
    const actions = QuickActions();
    unawaited(actions.initialize((type) {
      if (type != 'compose') return;
      // beim Kaltstart: warten, bis die Oberfläche steht
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        final ctx = AngaroApp.navigatorKey.currentContext;
        if (ctx != null && AppRuntime.controller.accounts.isNotEmpty) ComposerScreen.open(ctx);
      });
    }));
    unawaited(actions.setShortcutItems([ShortcutItem(type: 'compose', localizedTitle: tr('Neue E-Mail'))]));
  }
  MailNotifications.instance.birthdayTaps.listen((id) {
    final contact = AppRuntime.env.data.contact(id);
    final ctx = AngaroApp.navigatorKey.currentContext;
    if (contact != null && ctx != null) ContactPage.open(ctx, contact);
  });
  // Termin-Erinnerung angetippt: Kalender öffnen
  MailNotifications.instance.eventTaps.listen((_) {
    final ctx = AngaroApp.navigatorKey.currentContext;
    if (ctx == null) return;
    if (MediaQuery.sizeOf(ctx).width >= 1100) {
      AppRuntime.controller.setPage('calendar');
    } else {
      unawaited(CalendarScreen.open(ctx));
    }
  });
  // „Glückwunsch senden“ in der Geburtstags-Erinnerung: Auswahl Mail/WhatsApp/Nachricht wie in der App
  void greet(String id) {
    final contact = AppRuntime.env.data.contact(id);
    final ctx = AngaroApp.navigatorKey.currentContext;
    if (contact != null && ctx != null) unawaited(congratulate(ctx, contact));
  }
  MailNotifications.instance.birthdayGreets.listen(greet);
  // Schutz-Bericht angetippt: eigenes Fenster mit den Zahlen der Woche
  void report(String payload) {
    final ctx = AngaroApp.navigatorKey.currentContext;
    if (ctx != null) unawaited(WeeklyReportScreen.open(ctx, payload: payload));
  }
  MailNotifications.instance.reportTaps.listen(report);
  unawaited(MailNotifications.instance.launchReport().then((p) {
    if (p != null) Future<void>.delayed(const Duration(milliseconds: 600), () => report(p));
  }));
  unawaited(MailNotifications.instance.launchBirthdayGreet().then((id) {
    if (id != null) Future<void>.delayed(const Duration(milliseconds: 600), () => greet(id));
  }));
}



/// Fehlerbericht kompakt: zuerst Ort und auslösendes Widget, dann die eigenen Frames (ohne Flutter-Innereien),
/// zuletzt der Anfang des Stacks. Vorher schnitt die Grenze von 4000 Zeichen nur Flutter-Frames ab – woher der
/// Fehler kam, stand nie im Bericht.
String _errorDetail(FlutterErrorDetails d) {
  final out = StringBuffer();
  if (d.context != null) out.writeln('Ort: ${d.context!.toDescription()}');
  if (d.library != null) out.writeln('Bibliothek: ${d.library}');
  try {
    for (final info in d.informationCollector?.call() ?? const <DiagnosticsNode>[]) {
      final t = info.toString().trim();
      if (t.isNotEmpty) out.writeln(t.length > 600 ? '${t.substring(0, 600)}…' : t);
    }
  } catch (_) {}
  final lines = (d.stack?.toString() ?? '').split('\n').where((l) => l.trim().isNotEmpty).toList();
  final own = lines.where((l) => !l.contains('package:flutter/') && !l.contains('dart:')).take(40).toList();
  if (own.isNotEmpty) out..writeln('-- eigene Frames --')..writeln(own.join('\n'));
  out..writeln('-- Stack --')..writeln(lines.take(14).join('\n'));
  return out.toString();
}
