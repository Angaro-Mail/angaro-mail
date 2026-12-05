import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:angaro_core/angaro_core.dart';

import 'tr.dart';

/// Aktuelle Sprache der App – Änderungen bauen die Oberfläche neu auf.
final appLanguage = ValueNotifier<String>(Tr.lang);

/// Setzt die Sprache für App-Texte ([tr]) und Kern-Texte ([CoreText]).
/// Deutsch für alle `de`-Locales, sonst Englisch.
void applyLanguage(String languageCode) {
  final lang = Tr.resolve(languageCode);
  Tr.lang = lang;
  CoreText.current = CoreText.forLanguage(lang);
  appLanguage.value = lang;
}

/// Übernimmt die Systemsprache – vor dem ersten Text aufrufen
/// (auch im Hintergrund-Isolate).
void applySystemLanguage() => applyLanguage(PlatformDispatcher.instance.locale.languageCode);

/// Name jeder Sprache in ihr selbst (Sprachmenü wie auf angaro.io).
const languageNames = <String, String>{
  'de': 'Deutsch', 'en': 'English', 'it': 'Italiano', 'fr': 'Français', 'es': 'Español', 'pt': 'Português',
  'nl': 'Nederlands', 'pl': 'Polski', 'tr': 'Türkçe', 'uk': 'Українська', 'cs': 'Čeština', 'sv': 'Svenska', 'da': 'Dansk',
};

/// Flagge je Sprache (wie im Sprachmenü des Webmailers)
const languageFlags = <String, String>{
  'de': '🇩🇪', 'en': '🇬🇧', 'it': '🇮🇹', 'fr': '🇫🇷', 'es': '🇪🇸', 'pt': '🇧🇷', 'nl': '🇳🇱',
  'pl': '🇵🇱', 'tr': '🇹🇷', 'uk': '🇺🇦', 'cs': '🇨🇿', 'sv': '🇸🇪', 'da': '🇩🇰',
};

const _kLang = 'ui.lang';

/// Selbst gewählte Sprache (null = Systemsprache)
String? manualLanguage;

/// Gespeicherte Wahl beim Start übernehmen.
void loadLanguagePreference(MailStore store) {
  final v = store.kvGet(_kLang);
  manualLanguage = (v == null || v.isEmpty) ? null : v;
  if (manualLanguage != null) applyLanguage(manualLanguage!);
}

/// Sprache wählen (Seitenleiste) – null = wieder der Systemsprache folgen.
void setLanguagePreference(MailStore store, String? code) {
  store.kvSet(_kLang, code);
  manualLanguage = code;
  applyLanguage(code ?? PlatformDispatcher.instance.locale.languageCode);
}

/// Folgt Sprachwechseln im System, während die App läuft (außer bei eigener Wahl).
class LanguageObserver with WidgetsBindingObserver {
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (manualLanguage != null) return;
    if (locales != null && locales.isNotEmpty) applyLanguage(locales.first.languageCode);
  }
}
