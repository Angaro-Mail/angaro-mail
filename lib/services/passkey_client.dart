import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:flutter/foundation.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';

/// Passkeys über den Systemdialog (iOS/macOS: AuthenticationServices, Android: Credential Manager).
///
/// Angaro braucht die PRF-Erweiterung (entsperrt den Datenschlüssel). Die gibt es ab iOS 18,
/// macOS 15 und mit dem Google Passwortmanager bzw. aktuellen Passwortmanagern unter Android.
/// Windows liefert über die Plugin-Schnittstelle (noch) kein PRF-Ergebnis – dort bleibt es beim Passwort.
class AppPasskeyClient implements PasskeyClient {
  AppPasskeyClient();

  final _auth = PasskeyAuthenticator();

  /// iPhone/iPad/Mac sind über Associated Domains (webcredentials:angaro.io) mit angaro.io verknüpft.
  /// Android folgt mit der Veröffentlichung (assetlinks.json braucht den SHA-256 des Play-Schlüssels).
  static bool get platformSupported => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  /// Gerätename für die Liste im Konto, z. B. „iPhone“ oder „Mac“
  static String get deviceLabel {
    if (Platform.isIOS) return 'iPhone/iPad';
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isAndroid) return 'Android';
    return Platform.operatingSystem;
  }

  static Map<String, dynamic> _json(Map<String, Object?> m) => (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();

  static Map<String, dynamic> _withPrf(Map<String, Object?> options, String salt) => _json(options)
    ..['extensions'] = {
      'prf': {
        'eval': {'first': salt},
      },
    };

  static String? _prfOf(Map<String?, Object?>? ext) {
    final prf = ext?['prf'];
    if (prf is! Map) return null;
    final results = prf['results'];
    if (results is! Map) return null;
    final first = results['first'];
    return first is String && first.isNotEmpty ? first : null;
  }

  Future<T> _guard<T>(Future<T> Function() f) async {
    if (!platformSupported) throw PasskeyException('unsupported');
    try {
      return await f();
    } on PasskeyAuthCancelledException {
      throw PasskeyException('cancelled');
    } on NoCredentialsAvailableException {
      throw PasskeyException('none');
    } on DomainNotAssociatedException catch (e) {
      throw PasskeyException('domain', e.message);
    } on DeviceNotSupportedException {
      throw PasskeyException('unsupported');
    } on PasskeyUnsupportedException catch (e) {
      throw PasskeyException('unsupported', e.message);
    } on PasskeyException {
      rethrow;
    } catch (e) {
      throw PasskeyException('failed', '$e');
    }
  }

  @override
  Future<PasskeyResult> create(Map<String, Object?> options, String prfSalt) => _guard(() async {
        final r = await _auth.register(RegisterRequestType.fromJson(_withPrf(options, prfSalt)));
        return (response: r.toJson().cast<String, Object?>(), prf: _prfOf(r.clientExtensionResults));
      });

  @override
  Future<PasskeyResult> get(Map<String, Object?> options, String prfSalt, {String? credentialId}) => _guard(() async {
        final o = _withPrf(options, prfSalt);
        final id = credentialId;
        if (id != null) {
          o['allowCredentials'] = [
            {'type': 'public-key', 'id': id},
          ];
        }
        // false: auch Passkeys von einem anderen Gerät (QR-Code) anbieten
        final r = await _auth.authenticate(AuthenticateRequestType.fromJson(o, preferImmediatelyAvailableCredentials: credentialId != null));
        return (response: r.toJson().cast<String, Object?>(), prf: _prfOf(r.clientExtensionResults));
      });
}
