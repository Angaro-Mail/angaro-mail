import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'purchases.dart';

/// Neue Version verfügbar?
/// - Download-Apps (Windows, Mac-Download von angaro.io): angaro.io nach der zuletzt veröffentlichten Version fragen.
/// - iPhone/iPad/Mac aus dem App Store: Version im App Store (Apple-Suche nach der Bundle-ID).
/// - Android: Googles In-App-Update (lädt direkt in der App, ohne Umweg über den Play Store).
/// Testbuilds (nicht veröffentlicht) tauchen nirgends auf.
class UpdateCheck {
  UpdateCheck._();
  static final instance = UpdateCheck._();

  /// Neuere veröffentlichte Version (Versionsnummer, bei Android evtl. leer) oder null.
  final available = ValueNotifier<String?>(null);
  Timer? _timer;
  String? _storeUrl;
  int? _code;

  /// Merkt sich, für welche Version der Hinweis weggewischt wurde (kommt erst bei der nächsten wieder)
  String get dismissKey => _code != null ? 'build:$_code' : 'v:${available.value ?? ''}';

  static const _update = MethodChannel('angaro/update');

  static String? get platform => Platform.isWindows
      ? 'windows'
      : Platform.isLinux
          ? 'linux'
          : Platform.isMacOS && PurchaseService.direct
          ? 'mac'
          : null;

  static Uri get downloadUrl => Uri.parse('https://angaro.io/download/$platform');

  void start() {
    if (kIsWeb || _timer != null) return;
    if (platform == null && !Platform.isIOS && !Platform.isMacOS && !Platform.isAndroid) return;
    unawaited(_check());
    _timer = Timer.periodic(const Duration(hours: 6), (_) => _check());
  }

  /// Schaltfläche „Aktualisieren“
  Future<void> open() async {
    if (platform != null) {
      await launchUrl(downloadUrl, mode: LaunchMode.externalApplication);
    } else if (Platform.isAndroid) {
      await _update.invokeMethod<void>('start').catchError((_) {});
    } else if (_storeUrl != null) {
      await launchUrl(Uri.parse(_storeUrl!), mode: LaunchMode.externalApplication);
    }
  }

  /// 1.0.52 > 1.0.51
  static bool newer(String a, String b) {
    final x = a.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final y = b.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    for (var i = 0; i < 4; i++) {
      final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d > 0;
    }
    return false;
  }

  Future<void> _check() async {
    if (platform != null) return _checkDownload();
    if (Platform.isAndroid) {
      try {
        final code = await _update.invokeMethod<int>('check');
        if (code != null && code > AngaroVersion.build) {
          _code = code;
          available.value = '';
        }
      } catch (_) {/* ohne Google Play o. ä. */}
      return;
    }
    // App Store: gleiche Bundle-ID für iPhone, iPad und Mac
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final entity = Platform.isMacOS ? '&entity=macSoftware' : '';
      final req = await client.getUrl(Uri.parse('https://itunes.apple.com/lookup?bundleId=io.angaro.angaro&country=at$entity'));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final r = (j['results'] as List?)?.cast<Map<String, dynamic>>().firstOrNull;
      final v = r?['version'] as String?;
      if (v == null) return;
      _storeUrl = r?['trackViewUrl'] as String?;
      if (newer(v, AngaroVersion.current)) available.value = v;
    } catch (_) {
      // offline o. ä. – beim nächsten Mal
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _checkDownload() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse('https://angaro.io/api/downloads'));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return;
      final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final p = j[platform];
      if (p is! Map) return;
      final build = (p['build'] as num?)?.toInt() ?? 0;
      if (build > AngaroVersion.build) available.value = (p['version'] as String?) ?? '';
    } catch (_) {
      // offline o. ä. – beim nächsten Mal
    } finally {
      client.close(force: true);
    }
  }
}
