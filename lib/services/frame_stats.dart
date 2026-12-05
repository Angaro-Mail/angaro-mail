import 'package:flutter/foundation.dart';

/// Liste wird gerade gescrollt (Finger oder Schwung). Solange: blinkender Rand pausiert,
/// schweres Neuladen der Liste und Abgleich warten bis zum Ende – sonst hakt es mitten im Scrollen.
final listScrolling = ValueNotifier<bool>(false);
