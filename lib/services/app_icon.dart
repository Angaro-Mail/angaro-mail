import 'dart:io';

import 'package:flutter/services.dart';

/// App-Symbole: Standard für alle, Gold, Nacht und Lila mit Angaro Pro –
/// iPhone/iPad als zusätzliches App-Symbol, am Mac im Dock.
class AppIcon {
  AppIcon._();

  static const _ch = MethodChannel('angaro/app_icon');
  static String? _applied;

  /// Auswahl: standard, glossy (Glanz), gold, night, violet
  static const variants = ['standard', 'glossy', 'gold', 'night', 'violet'];
  static const _ios = {'glossy': 'AppIconGlossy', 'gold': 'AppIconGold', 'night': 'AppIconNight', 'violet': 'AppIconViolet'};
  static const _mac = {'glossy': 'assets/brand/icon-rounded-glossy.png', 'gold': 'assets/brand/icon-rounded-gold.png', 'night': 'assets/brand/icon-rounded-night.png', 'violet': 'assets/brand/icon-rounded-violet.png'};
  static const preview = {
    'standard': 'assets/brand/icon-a-160.png',
    'glossy': 'assets/brand/icon-glossy-160.png',
    'gold': 'assets/brand/icon-gold-160.png',
    'night': 'assets/brand/icon-night-160.png',
    'violet': 'assets/brand/icon-violet-160.png',
  };

  static bool get supported => Platform.isIOS || Platform.isMacOS;

  /// Setzt das Symbol nur bei einer Änderung (iOS meldet jeden Wechsel mit einem Hinweis).
  /// Liefert null bei Erfolg, sonst den Grund (z. B. Symbol fehlt in dieser App-Version).
  static Future<String?> apply(String variant) async {
    if (!supported || _applied == variant) return null;
    // Mac: normales Symbol ist ohnehin aktiv, solange nichts gesetzt wurde
    if (_applied == null && variant == 'standard' && Platform.isMacOS) {
      _applied = variant;
      return null;
    }
    _applied = variant;
    try {
      if (Platform.isMacOS) {
        final asset = _mac[variant];
        final png = asset == null ? null : (await rootBundle.load(asset)).buffer.asUint8List();
        await _ch.invokeMethod('set', {'png': png});
      } else {
        final ok = await _ch.invokeMethod('set', {'name': _ios[variant]});
        if (ok == false) throw PlatformException(code: 'icon');
      }
      return null;
    } on PlatformException catch (e) {
      _applied = null;
      return e.message ?? e.code;
    } catch (e) {
      _applied = null;
      return '$e';
    }
  }
}
