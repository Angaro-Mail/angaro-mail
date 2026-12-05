import 'dart:async';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';
import 'package:windows_single_instance/windows_single_instance.dart';

import 'share_inbox.dart';

import '../l10n/language.dart';
import '../l10n/tr.dart';
import 'win_attention.dart';

/// Windows (Einstellungen → Design → Fenster): „Statt Schließen minimieren“ lässt Angaro im
/// Infobereich (neben der Uhr) weiterlaufen, „Mit Windows starten“ startet es dort beim Hochfahren –
/// so kommen neue Mails sofort als Benachrichtigung (wie bei Outlook oder Thunderbird).
/// Echtes Push gäbe es nur mit einem Store-Paket (MSIX).
class DesktopTray with TrayListener, WindowListener {
  DesktopTray._();
  static final instance = DesktopTray._();

  static bool get supported => Platform.isWindows;

  /// Start mit `--hidden` (Autostart): nur im Infobereich, ohne Fenster
  static const hiddenArg = '--hidden';
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _runName = 'Angaro Mail';

  bool _quitting = false;
  bool _trayShown = false;
  bool _startHidden = false;

  /// Beim Autostart (versteckt) gleich als inaktiv gelten
  bool get startedHidden => _startHidden;

  /// Für die Einstellungen (wird in main gesetzt)
  MailStore? store;

  /// Fenster aktiv (im Vordergrund) oder nicht – versteckt/minimiert/im Hintergrund meldet Angaro
  /// neue Mails. Wichtig: Verstecken ändert den App-Zustand von Flutter nicht, daher selbst melden.
  void Function(bool active)? onActive;
  static const _kTray = 'win.trayOnClose';

  /// „Statt Schließen minimieren“ (aus, bis man es einschaltet)
  bool get trayOnClose => store?.kvGet(_kTray) == 'true';

  Future<void> setTrayOnClose(bool on) async {
    store?.kvSet(_kTray, on ? 'true' : 'false');
    await _syncTray();
    // ohne Infobereich ergibt ein versteckter Autostart keinen Sinn
    if (!on && await autostartEnabled() == true) await setAutostart(false);
  }

  /// Vor runApp: nur eine Angaro-Instanz (ein zweiter Start holt das Fenster nach vorn),
  /// Fenster bei Autostart verstecken, Schließen abfangen.
  Future<void> init(List<String> args) async {
    if (!supported) return;
    ShareInbox.setInitialArgs(args);
    await WindowsSingleInstance.ensureSingleInstance(args, 'angaro_mail_single', onSecondWindow: (second) {
      unawaited(show());
      // „Senden an › Angaro Mail“, während Angaro schon läuft
      ShareInbox.onSecondStart(second);
    });
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    if (args.contains(hiddenArg)) {
      // Das Fenster erscheint nach dem ersten Bild – dann gleich wieder verstecken
      _startHidden = true;
      unawaited(Future<void>.delayed(const Duration(milliseconds: 50), () => windowManager.hide()));
      unawaited(Future<void>.delayed(const Duration(milliseconds: 800), () => windowManager.hide()));
    }
    trayManager.addListener(this);
    appLanguage.addListener(() => unawaited(relabel()));
  }

  /// Symbol im Infobereich nur, solange „Statt Schließen minimieren“ an ist
  Future<void> _syncTray() async {
    if (!supported) return;
    if (trayOnClose && !_trayShown) {
      await trayManager.setIcon('assets/brand/tray.ico');
      await trayManager.setToolTip('Angaro Mail');
      await _menu();
      _trayShown = true;
    } else if (!trayOnClose && _trayShown) {
      await trayManager.destroy();
      _trayShown = false;
    }
  }

  /// Nach dem Öffnen des Speichers (Einstellungen sind dann lesbar)
  Future<void> attach(MailStore s) async {
    store = s;
    if (supported) await _syncTray();
  }

  Future<void> _menu() => trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'open', label: tr('Angaro öffnen')),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: tr('Beenden')),
      ]));

  /// Nach einem Sprachwechsel neu beschriften
  Future<void> relabel() async {
    if (supported && _trayShown) await _menu();
  }

  /// Tatsächlicher Zustand des Fensters (statt mitgeschriebener Ereignisse): sichtbar,
  /// nicht minimiert und mit Fokus
  Future<bool> windowActive() async {
    try {
      return await windowManager.isVisible() && !await windowManager.isMinimized() && await windowManager.isFocused();
    } catch (_) {
      return false;
    }
  }

  /// Neue Mails, während das Fenster weg war: Symbol im Infobereich mit rotem Punkt, Taskleiste blinkt
  int _unseen = 0;

  Future<void> attention(int count) async {
    if (!supported) return;
    flashTaskbar();
    _unseen += count;
    if (!_trayShown) return;
    try {
      await trayManager.setIcon('assets/brand/tray-new.ico');
      await trayManager.setToolTip('Angaro Mail – ${tr('{length} neue E-Mails', {'length': _unseen})}');
    } catch (_) {}
  }

  Future<void> _clearAttention() async {
    if (_unseen == 0) return;
    _unseen = 0;
    if (!_trayShown) return;
    try {
      await trayManager.setIcon('assets/brand/tray.ico');
      await trayManager.setToolTip('Angaro Mail');
    } catch (_) {}
  }

  Future<void> show() async {
    onActive?.call(true);
    unawaited(_clearAttention());
    await windowManager.show();
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.focus();
  }

  Future<void> quit() async {
    _quitting = true;
    if (_trayShown) await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  // ------------------------------------------------------------------ Autostart (Registry „Run“)

  /// true/false – oder null, wenn noch nie eingestellt
  Future<bool?> autostartEnabled() async {
    if (!supported) return false;
    final r = await Process.run('reg', ['query', _runKey, '/v', _runName]);
    if (r.exitCode == 0) return true;
    final asked = await Process.run('reg', ['query', r'HKCU\Software\Angaro Mail', '/v', 'AutostartSet']);
    return asked.exitCode == 0 ? false : null;
  }

  Future<void> setAutostart(bool on) async {
    if (!supported) return;
    if (on) {
      await Process.run('reg', ['add', _runKey, '/v', _runName, '/t', 'REG_SZ', '/d', '"${Platform.resolvedExecutable}" $hiddenArg', '/f']);
    } else {
      await Process.run('reg', ['delete', _runKey, '/v', _runName, '/f']);
    }
    // merken, dass der Nutzer (oder der erste Start) entschieden hat
    await Process.run('reg', ['add', r'HKCU\Software\Angaro Mail', '/v', 'AutostartSet', '/t', 'REG_DWORD', '/d', '1', '/f']);
  }

  // ------------------------------------------------------------------ Ereignisse

  @override
  void onWindowClose() {
    if (_quitting) return;
    // „Statt Schließen minimieren“: nur das Fenster verschwinden lassen, Angaro läuft im Infobereich weiter
    if (trayOnClose) {
      onActive?.call(false);
      unawaited(windowManager.hide());
    } else {
      unawaited(quit());
    }
  }

  @override
  void onWindowFocus() {
    onActive?.call(true);
    unawaited(_clearAttention());
  }

  @override
  void onWindowBlur() => onActive?.call(false);

  @override
  void onWindowMinimize() => onActive?.call(false);

  @override
  void onTrayIconMouseDown() => unawaited(show());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        unawaited(show());
      case 'quit':
        unawaited(quit());
    }
  }
}
