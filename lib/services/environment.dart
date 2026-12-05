import 'dart:io';

import 'package:angaro_core/angaro_core.dart';

import 'profiles.dart';
import 'secure_credentials.dart';

/// Baut Mail-Dienst und Angaro Cloud mit plattformgerechten Pfaden auf.
/// Wird von der App und vom Hintergrund-Abruf (eigener Isolate) genutzt.
class MailEnvironment {
  MailEnvironment._(this.service, this.cloud, this.data, this.profile, this.profiles);

  final MailService service;
  final CloudService cloud;
  final UserData data;

  /// Aktives Profil (Angaro-Konto-ID oder [Profiles.local]) und die Profilverwaltung
  final String profile;
  final Profiles profiles;

  /// Server-Adresse, änderbar per `--dart-define=ANGARO_CLOUD_URL=…`.
  static const cloudUrl = String.fromEnvironment('ANGARO_CLOUD_URL', defaultValue: CloudApi.defaultUrl);

  /// Öffnet das aktive Profil (oder [profile]). Beim ersten Start mit Profilen wird die bisherige
  /// Datenbank dem angemeldeten Konto zugeordnet.
  /// [worker]: Abgleich mit dem Mailserver in einem eigenen Isolate (App im Vordergrund) –
  /// der Hintergrund-Abruf läuft ohnehin schon in einem eigenen Isolate und braucht das nicht.
  static Future<MailEnvironment> open({String? profile, bool worker = false}) async {
    final profiles = await Profiles.load();
    final secrets = SecureCredentialStore();
    if (!profiles.migrated) {
      profiles.migrate(signedInUser: await secrets.read('angaro.cloud.user'), signedInEmail: await secrets.read('angaro.cloud.email'));
    }
    final p = profile ?? profiles.active;
    // ohne Anmeldung nie Daten eines Angaro-Kontos zeigen (Altbestand, Wechsel vor den Profilen)
    if (p == Profiles.local) profiles.sanitizeLocal();
    final store = MailStore.open(profiles.dbPath(p));
    final cloud = CloudService(store: store, secrets: secrets, deviceName: deviceName, baseUrl: cloudUrl)..profileMode = true;
    await cloud.restore();
    // Sitzung gehört zu einem anderen Profil (z. B. App beim Wechsel beendet): ins richtige Profil gehen
    if (profile == null && cloud.isSignedIn && cloud.userId != null && cloud.userId != p) {
      store.close();
      profiles.setActive(cloud.userId!, email: cloud.email);
      return open(profile: cloud.userId, worker: worker);
    }
    if (profile == null && !cloud.isSignedIn && p != Profiles.local) {
      store.close();
      profiles.setActive(Profiles.local);
      return open(profile: Profiles.local, worker: worker);
    }
    final service = MailService(store: store, credentials: secrets);
    if (worker) {
      try {
        service.worker = await SyncWorker.spawn(dbPath: profiles.dbPath(p), main: service);
      } catch (_) {
        // ohne eigenen Isolate geht es weiter wie bisher (Abgleich im Oberflächen-Thread)
      }
    }
    cloud.mail = service; // Mail-Konten über das Angaro-Konto abgleichen
    return MailEnvironment._(service, cloud, UserData(store), p, profiles);
  }

  /// Umgebung schließen (vor dem Wechsel in ein anderes Profil)
  Future<void> close() async {
    await service.stopWatching().catchError((_) {});
    await service.worker?.dispose();
    service.worker = null;
    await cloud.dispose();
    service.store.close();
  }

  /// Anzeigename des Geräts in der Geräteliste.
  static String get deviceName {
    final host = Platform.localHostname;
    if (Platform.isIOS) return 'iPhone/iPad';
    if (Platform.isAndroid) return 'Android';
    if (Platform.isMacOS) return 'Mac ($host)';
    if (Platform.isWindows) return 'Windows ($host)';
    return host;
  }

  static bool get isMobile => Platform.isIOS || Platform.isAndroid;
}
