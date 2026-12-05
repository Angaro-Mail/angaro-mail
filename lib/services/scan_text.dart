import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// E-Mail-Adressen mit der Kamera erfassen (Schreiben: An, Cc, Bcc).
/// Kamera-Streifen am unteren Rand: iPhone/iPad Live Text (VisionKit, sonst Foto + Vision), Android CameraX + ML Kit.
/// Sobald eine Adresse erkannt ist, kommt sie zurück – ohne Tippen.
/// Die Erkennung läuft auf dem Gerät – siehe AppDelegate.swift / MainActivity.kt („angaro/scan_text“).
class ScanText {
  static const _channel = MethodChannel('angaro/scan_text');

  static bool get available => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Erkannter Text oder null (abgebrochen, nicht verfügbar)
  /// [title], [hint], [auto]: Texte im Kamera-Streifen (Titel, Hinweis, „Wird automatisch übernommen“)
  static Future<String?> scan({String title = '', String hint = '', String auto = ''}) async {
    if (!available) return null;
    try {
      return await _channel.invokeMethod<String>('scan', {'title': title, 'hint': hint, 'auto': auto});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Adressen aus erkanntem Text – auch wenn die Texterkennung Leerzeichen um @ oder Punkte setzt
  static List<String> emailsIn(String text) {
    final t = text.replaceAll(RegExp(r'\s*@\s*'), '@').replaceAll(RegExp(r'(?<=@[^\s]*)\s*\.\s*(?=[A-Za-z])'), '.');
    final out = <String>[];
    for (final m in RegExp(r"[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}").allMatches(t)) {
      final e = m[0]!.replaceAll(RegExp(r'^[._-]+|[._-]+$'), '').toLowerCase();
      if (!out.contains(e)) out.add(e);
    }
    return out;
  }
}
