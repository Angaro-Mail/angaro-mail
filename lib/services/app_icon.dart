import 'dart:io';

import 'package:flutter/services.dart';

/// App-Symbole (Dezember 2026): Standard (A auf Weiß) für alle, Violett, Blau, Türkis, Grün und Orange mit Angaro Pro –
/// iPhone/iPad als zusätzliches App-Symbol, am Mac im Dock.
class AppIcon {
  AppIcon._();

  static const _ch = MethodChannel('angaro/app_icon');
  static String? _applied;

  /// Auswahl (alte Werte wie gold/night/glossy fallen auf standard zurück)
  static const variants = ['standard', 'violet', 'blue', 'turquoise', 'green', 'orange'];
  static const _ios = {'violet': 'AppIconViolet', 'blue': 'AppIconBlue', 'turquoise': 'AppIconTurquoise', 'green': 'AppIconGreen', 'orange': 'AppIconOrange'};
  static const _mac = {
    'violet': 'assets/brand/icon-rounded-violet.png',
    'blue': 'assets/brand/icon-rounded-blue.png',
    'turquoise': 'assets/brand/icon-rounded-turquoise.png',
    'green': 'assets/brand/icon-rounded-green.png',
    'orange': 'assets/brand/icon-rounded-orange.png',
  };
  static const preview = {
    'standard': 'assets/brand/icon-a-160.png',
    'violet': 'assets/brand/icon-violet-160.png',
    'blue': 'assets/brand/icon-blue-160.png',
    'turquoise': 'assets/brand/icon-turquoise-160.png',
    'green': 'assets/brand/icon-green-160.png',
    'orange': 'assets/brand/icon-orange-160.png',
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
