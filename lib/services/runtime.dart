import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'birthday_reminders.dart';
import 'event_reminders.dart';
import 'desktop_tray.dart';
import 'environment.dart';
import 'errors.dart';
import 'home_widgets.dart';
import 'notifications.dart';
import 'profiles.dart';
import 'push.dart';
import 'weekly_report.dart';

/// Laufende Umgebung eines Profils (Angaro-Konto) – beim An- und Abmelden wird sie gewechselt:
/// alte Oberfläche schließen, Profil-Datenbank wechseln, neu aufbauen. So sieht man immer nur
/// die Daten des angemeldeten Kontos, und nichts wandert zwischen Profilen.
class AppRuntime {
  static late MailEnvironment env;
  static late AppController controller;
  static StreamSubscription<List<MessageRef>>? _retracted;
  static bool switching = false;

  /// An-/Abmelden läuft gerade über die Oberfläche (Dialoge) – die Sicherung unten wartet dann
  static int userFlow = 0;

  /// Sicherung: Die Sitzung gehört nie zu einem fremden Profil. Wurde angemeldet, ohne dass ins Profil
  /// dieses Kontos gewechselt wurde (Bildschirm geschlossen, Fehler unterwegs), wird hier gewechselt;
  /// nach dem Abmelden (nicht „vom Server abgemeldet“) zurück ins lokale Profil.
  static void _guard() {
    if (switching || userFlow > 0) return;
    final cl = controller.cloud;
    final target = cl.isSignedIn ? cl.userId : (controller.sessionLost ? null : Profiles.local);
    if (target == null || target == env.profile) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (switching || userFlow > 0) return;
      final now = controller.cloud.isSignedIn ? controller.cloud.userId : (controller.sessionLost ? null : Profiles.local);
      if (now == target && env.profile != target) unawaited(switchTo(target, email: controller.cloud.email));
    });
  }

  static Future<void> start(MailEnvironment e) async {
    env = e;
    final store = e.service.store;
    unawaited(DesktopTray.instance.attach(store).catchError((Object _) {}));
    MailNotifications.instance.store = store;
    controller = AppController(
      e.service,
      cloud: e.cloud,
      data: e.data,
      birthdays: BirthdayReminders(MailNotifications.instance.plugin),
      events: EventReminders(MailNotifications.instance.plugin),
      weekly: WeeklyReport(MailNotifications.instance.plugin),
    );
    controller.addListener(_guard);
    // Server verlangt Löschen der Gerätedaten (verlorenes Gerät): Profil dieses Kontos entfernen
    controller.onWipeRequested = () => unawaited(wipeProfile(e.profile));
    // Windows: versteckt/minimiert/im Hintergrund → neue Mails melden
    DesktopTray.instance.onActive = controller.setFocused;
    if (DesktopTray.instance.startedHidden) controller.setFocused(false);
    runApp(AngaroApp(key: ValueKey('profile-${e.profile}'), controller: controller));

    // Push per IMAP IDLE, solange die App läuft, plus erster Abgleich.
    MailNotifications.instance.onError = (m, st) => unawaited(e.cloud.reportError(m, detail: st.toString()));
    // Netz kurz weg (Timeout, Funkloch) ist kein Fehler: die Überwachung verbindet sich von selbst neu
    e.service.onWatchError = (err, st) {
      if (!isTransientNetworkError(err) && !isMailAuthFailure(err)) unawaited(e.cloud.reportError('Postfach-Überwachung: $err', detail: st.toString()));
    };
    e.service.startWatching();
    unawaited(controller.refresh(silent: true));
    // Widgets und Uhr sofort auf das neue Profil umstellen (sonst stünden noch Mails des vorigen Kontos da)
    HomeWidgets.mailChanged(controller, now: true);
    unawaited(HomeWidgets.calendarChanged(controller, force: true));
    unawaited(controller.syncCloud());
    // gelöscht/verschoben/gelesen (hier, auf anderen Geräten, im Webmailer) → Meldung entfernen
    await _retracted?.cancel();
    _retracted = store.retracted.listen((refs) => unawaited(PushNotifications.instance.retract(refs)));
    unawaited(PushNotifications.instance.start(e.cloud));
  }

  /// In ein anderes Profil wechseln. [profile]: Angaro-Konto-ID (nach dem Anmelden) oder [Profiles.local]
  /// (nach dem Abmelden). [adopt]: das lokale Profil (Gerät lief ohne Angaro-Konto) wird zu diesem Konto.
  static Future<void> switchTo(String profile, {String? email, bool adopt = false}) async {
    if (switching) return;
    switching = true;
    try {
      // Oberfläche zuerst abbauen (nichts greift mehr auf die alte Umgebung zu), dann schließen
      runApp(const _Switching());
      await WidgetsBinding.instance.endOfFrame;
      // Mitteilungen des bisherigen Kontos aus der Mitteilungszentrale entfernen
      await MailNotifications.instance.clear().catchError((Object _) {});
      final old = env;
      controller.dispose();
      await old.close();
      if (adopt) old.profiles.adoptLocal(profile);
      old.profiles.setActive(profile, email: email);
      final next = await MailEnvironment.open(profile: profile, worker: true);
      await start(next);
      if (next.cloud.isSignedIn) {
        await next.cloud.startProfile(adopt: adopt).catchError((Object _) {});
        unawaited(controller.syncCloud());
      }
    } finally {
      switching = false;
    }
  }

  /// Alle Daten vom Gerät löschen: alle Profile (auch ohne Angaro-Konto) samt Mail-Passwörtern.
  /// Vorher abmelden ([AppController.logoutCloud]).
  static Future<void> wipeEverything() async {
    if (switching) return;
    switching = true;
    try {
      runApp(const _Switching());
      await WidgetsBinding.instance.endOfFrame;
      await MailNotifications.instance.clear().catchError((Object _) {});
      final old = env;
      controller.dispose();
      await old.close();
      await old.profiles.wipeAll();
      await start(await MailEnvironment.open(profile: Profiles.local, worker: true));
    } finally {
      switching = false;
    }
  }

  /// Ein Profil (Angaro-Konto) vom Gerät entfernen – z. B. nach dem Löschen des Kontos oder beim
  /// Abmelden mit „Daten von diesem Gerät entfernen“. Danach ist das lokale Profil aktiv.
  static Future<void> wipeProfile(String profile) async {
    if (env.profile == profile) await switchTo(Profiles.local);
    await env.profiles.wipe(profile);
  }
}

class _Switching extends StatelessWidget {
  const _Switching();

  @override
  Widget build(BuildContext context) => const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
}
