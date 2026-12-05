import 'dart:async';

import '../state/app_controller.dart';

/// Die Dynamic-Island-Anzeige (Live-Aktivität) wurde entfernt: iOS startet sie bei geschlossener App
/// nur zusammen mit einer zusätzlichen Meldung. Hier wird nur noch einmalig beim Push-Dienst abgemeldet,
/// falls sie in einer älteren Version eingeschaltet war (die laufende Anzeige beendet AppDelegate.swift).
class LiveActivity {
  LiveActivity._();

  static const _onKey = 'live.on';
  static bool _done = false;

  static void retire(AppController c) {
    if (_done) return;
    _done = true;
    if (c.store.kvGet(_onKey) == null) return;
    for (final k in const [_onKey, 'live.token', 'live.startToken', 'live.started']) {
      c.store.kvSet(k, null);
    }
    if (!c.cloud.isSignedIn) return;
    unawaited(c.cloud.reportLiveActivity(token: null).then((_) {}, onError: (_) {}));
  }
}
