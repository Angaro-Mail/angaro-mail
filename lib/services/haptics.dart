import 'package:flutter/services.dart';

/// Kurze Vibration am Handy für Rückmeldungen (Mail gesendet, aktualisiert, erledigt …).
/// Auf Mac/Windows tut HapticFeedback nichts.
class Haptics {
  Haptics._();

  /// Aktion geglückt (gesendet, erledigt, gelöscht)
  static void success() => HapticFeedback.mediumImpact();

  /// leichter Tipp (aktualisieren, umschalten)
  static void tap() => HapticFeedback.lightImpact();

  /// Auswahl geändert (Schalter, Segmente)
  static void select() => HapticFeedback.selectionClick();

  /// etwas ging schief
  static void error() => HapticFeedback.heavyImpact();
}
