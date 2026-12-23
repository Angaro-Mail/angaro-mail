import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:angaro_core/angaro_core.dart';

import '../l10n/tr.dart';
import '../ui/pin_dialog.dart';
import '../ui/style.dart' show btnIcon;

/// App-Sperre (aus bis zum Einschalten): PIN oder Face ID / Touch ID beim Öffnen und nach
/// 30 Sekunden im Hintergrund. Gilt nur für dieses Gerät (gespeichert lokal, nur der Prüfwert).
class AppLock extends ChangeNotifier {
  AppLock(this._store) {
    locked = enabled;
  }

  final MailStore _store;
  bool locked = false;
  DateTime? _background;

  static bool get biometricsAvailable => Platform.isIOS || Platform.isMacOS;

  VaultPin? get pin {
    final raw = _store.kvGet('lock.pin');
    if (raw == null) return null;
    try {
      return VaultPin.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }

  bool get enabled => _store.kvGet('lock.enabled') == '1' && pin != null;
  bool get useBiometrics => biometricsAvailable && _store.kvGet('lock.bio') != '0';

  void enable(String newPin) {
    _store.kvSet('lock.pin', jsonEncode(VaultPin.create(newPin).toJson()));
    _store.kvSet('lock.enabled', '1');
    notifyListeners();
  }

  void disable() {
    _store.kvSet('lock.enabled', null);
    _store.kvSet('lock.pin', null);
    locked = false;
    notifyListeners();
  }

  void setBiometrics(bool on) {
    _store.kvSet('lock.bio', on ? null : '0');
    notifyListeners();
  }

  bool check(String p) => pin?.check(p) ?? false;

  void unlock() {
    locked = false;
    notifyListeners();
  }

  void paused() => _background ??= DateTime.now();

  void resumed() {
    final bg = _background;
    _background = null;
    if (enabled && bg != null && DateTime.now().difference(bg) > const Duration(seconds: 30)) {
      locked = true;
      notifyListeners();
    }
  }

  Future<bool> biometric() async {
    if (!useBiometrics) return false;
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return false;
      return await auth.authenticate(localizedReason: tr('Angaro ist gesperrt'));
    } catch (_) {
      return false;
    }
  }
}

/// Legt die Sperre über die ganze App, solange sie gesperrt ist.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.lock, required this.child});

  final AppLock lock;
  final Widget child;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  final _appKey = GlobalKey();

  final _pin = TextEditingController();
  String? _error;
  int _fails = 0;
  bool _trying = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.lock.addListener(_changed);
    if (widget.lock.locked) WidgetsBinding.instance.addPostFrameCallback((_) => _bioSoon());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.lock.removeListener(_changed);
    _pin.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (widget.lock.locked) _bioSoon();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) widget.lock.paused();
    if (state == AppLifecycleState.resumed) {
      widget.lock.resumed();
      // Face ID erst, wenn die App wirklich im Vordergrund ist – davor lehnt iOS die Abfrage still ab
      if (widget.lock.locked) _bioSoon();
    }
  }

  /// Face ID kurz nach dem Aktivwerden anstoßen (beim Start und nach der Rückkehr aus dem Hintergrund).
  void _bioSoon() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return; // kommt mit „resumed“
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (mounted && widget.lock.locked && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) _bio();
    });
  }

  Future<void> _bio() async {
    if (_trying || !widget.lock.useBiometrics) return;
    _trying = true;
    final ok = await widget.lock.biometric();
    _trying = false;
    if (ok) widget.lock.unlock();
  }

  void _submit() {
    if (widget.lock.check(_pin.text)) {
      _pin.clear();
      setState(() => _error = null);
      widget.lock.unlock();
    } else {
      _pin.clear();
      HapticFeedback.heavyImpact();
      setState(() {
        _error = tr('Falsche PIN');
        _fails++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Immer derselbe Aufbau (Stack + Offstage): wechselt er beim Sperren/Entsperren, baut Flutter die
    // ganze App neu auf – die geöffnete Mail lädt dann neu und ihre Bilder blinken
    final app = Offstage(key: _appKey, offstage: widget.lock.locked, child: widget.child);
    if (!widget.lock.locked) return Stack(fit: StackFit.expand, children: [app]);
    final scheme = Theme.of(context).colorScheme;
    return Stack(fit: StackFit.expand, children: [
      // App im Hintergrund nicht lesbar
      app,
      // Die Sperre liegt über dem Navigator und hätte sonst kein Overlay – Tippen ins PIN-Feld
      // (Textauswahl-Griffe) stürzte mit „Null check operator used on a null value“ ab.
      Positioned.fill(
        child: Overlay.wrap(child: Material(
          color: scheme.surface,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Image.asset('assets/brand/mark.png', width: 84, errorBuilder: (_, __, ___) => const Icon(Icons.lock_rounded, size: 56)),
                    const SizedBox(height: 18),
                    Text(tr('Angaro ist gesperrt'), style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 18),
                    Shake(
                      trigger: _fails,
                      child: PinField(controller: _pin, hint: tr('PIN eingeben'), autofocus: !widget.lock.useBiometrics, onDone: _submit),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_error!, style: const TextStyle(color: Color(0xFFB4412B), fontWeight: FontWeight.w600)),
                      ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _submit,
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        child: Text(tr('Entsperren')),
                      ),
                    ),
                    if (widget.lock.useBiometrics) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(onPressed: _bio, icon: btnIcon(context, const Icon(Icons.face_rounded)), label: Text(tr('Mit Face ID / Touch ID entsperren'))),
                    ],
                  ]),
                ),
              ),
            ),
          ),
        )),
      ),
    ]);
  }
}
