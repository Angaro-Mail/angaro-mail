import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:workmanager/workmanager.dart';

import '../l10n/language.dart';
import 'environment.dart';
import 'event_reminders.dart';
import 'notifications.dart';
import 'push.dart';

const backgroundTaskName = 'io.angaro.angaro.sync';

/// Einstiegspunkt für den Hintergrund-Isolate (Android WorkManager,
/// iOS Background Fetch). Synchronisiert alle Konten und meldet neue Mails.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    applySystemLanguage();
    try {
      final env = await MailEnvironment.open();
      MailNotifications.instance.store = env.service.store;
      await MailNotifications.instance.init(requestPermission: false);
      await PushNotifications.instance.loadCached(); // mit Push keine doppelten Hinweise
      // Neue Mails von Personen und fällige "Später"-Erinnerungen melden.
      final pending = <Future<void>>[];
      final sub = env.service.newMail.listen((r) => pending.add(MailNotifications.instance
          .showNewMail(r, env.service.store.account(r.accountId))));
      await env.service.syncAll();
      env.service.wakeSnoozes();
      // Angaro Cloud abgleichen und fällige geplante Mails senden.
      try {
        await env.cloud.sync();
      } catch (_) {}
      await ScheduledSender(env.service, env.data, claim: env.cloud.claimScheduled).sendDue();
      // Termin-Erinnerungen aus der gemerkten Liste nachplanen (höchstens 24 auf einmal geplant)
      try {
        await EventReminders(MailNotifications.instance.plugin).scheduleFrom(EventReminders.decode(env.service.store.kvGet(EventReminders.kvKey)));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sub.cancel();
      await Future.wait(pending);
      await env.service.dispose();
      env.service.store.close();
      return true;
    } catch (_) {
      return false; // Workmanager versucht es später erneut
    }
  });
}

/// Registriert den periodischen Abruf (nur Android/iOS – am Desktop läuft
/// die App im Hintergrund weiter und nutzt IMAP IDLE).
Future<void> registerBackgroundSync() async {
  if (!(Platform.isAndroid || Platform.isIOS)) return;
  await Workmanager().initialize(backgroundDispatcher);
  if (Platform.isAndroid) {
    await Workmanager().registerPeriodicTask(
      backgroundTaskName,
      backgroundTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } else {
    // iOS entscheidet selbst, wann (und ob) der Abruf läuft.
    await Workmanager().registerPeriodicTask(
      backgroundTaskName,
      backgroundTaskName,
      frequency: const Duration(minutes: 15),
    );
  }
}
