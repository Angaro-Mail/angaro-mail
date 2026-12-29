import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../extensions.dart' show AngaroVersion;
import '../l10n.dart';

/// Fehler von Angaro Cloud – [message] ist für Nutzer formuliert.
/// Anmeldung mit einem anderen Angaro-Konto, während auf dem Gerät noch Mail-Konten liegen.
/// Es wird nichts hochgeladen, bis die App entschieden hat ([CloudService.adoptDevice] oder Abmelden).
/// [otherEmail]: das Angaro-Konto, dem die lokalen Daten gehören (null = unbekannt, z. B. ohne Angaro-Konto eingerichtet).
class DeviceDataConflict extends CloudException {
  DeviceDataConflict(this.otherEmail) : super(409, 'device_data', 'device_data');
  final String? otherEmail;
  /// Daten gehören sicher einem anderen Angaro-Konto (dann nie übernehmen, nur entfernen)
  bool get foreign => otherEmail != null;
}

/// Etwas, das nur auf diesem Gerät liegt (nicht im Angaro-Konto) und beim Entfernen der Gerätedaten verloren ginge.
/// [kind]: unverified (E-Mail nicht bestätigt – nichts gesichert), pop3 (heruntergeladene Mails), account (Mail-Konto
/// nicht gesichert), changes (noch nicht abgeglichene Änderungen), outbox (noch nicht gesendete Mails)
class LocalOnlyItem {
  const LocalOnlyItem(this.kind, {this.label, this.count = 0});
  final String kind;
  final String? label;
  final int count;
}

class CloudException implements Exception {
  CloudException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  bool get isOffline => status == 0;
  bool get isUnauthorized => status == 401;

  /// Zwei-Faktor-Anmeldung: Server verlangt (noch einen gültigen) Code aus der Authenticator-App
  bool get needsTotp => code == 'totp_required' || code == 'totp_invalid';
  bool get needsPro => code == 'extension_required';
  /// Free-Kontingent des Monats aufgebraucht (PEYK, Später senden)
  bool get freeQuota => code == 'free_quota';

  @override
  String toString() => message;
}

/// Schlanker HTTP-Client für die Angaro-Cloud-API (dart:io, alle Plattformen).
class CloudApi {
  /// Plattform für die Versionsübersicht im Admin (die App setzt bei iPads `ipados`)
  static String clientPlatform = Platform.operatingSystem;

  CloudApi(this.baseUrl, {HttpClient? client}) : _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
    // Offene Verbindungen nicht lange halten: nach dem Aufwachen aus dem Hintergrund
    // sind sie oft schon tot („Bad file descriptor“, „Connection reset“)
    _client.idleTimeout = const Duration(seconds: 5);
  }

  /// Standard-Server von Angaro.
  static const defaultUrl = 'https://cloud.angaro.io';

  final String baseUrl;
  final HttpClient _client;
  String? token;

  Future<Map<String, Object?>> get(String path) => _send('GET', path);

  Future<Map<String, Object?>> post(String path, [Map<String, Object?>? body]) =>
      _send('POST', path, body ?? const {});

  Future<Map<String, Object?>> delete(String path) => _send('DELETE', path);

  Future<Map<String, Object?>> put(String path, Map<String, Object?> body) => _send('PUT', path, body);

  Future<Map<String, Object?>> patch(String path, Map<String, Object?> body) => _send('PATCH', path, body);

  /// Mail-Funktionen des Webmailer-Servers (angaro.io/api/mail/…), z. B. automatische Antworten.
  Future<Map<String, Object?>> webMail(String action, Map<String, Object?> body) =>
      _send('POST', '/api/mail/$action', body, webUrl);

  /// Kalender der Mail-Konten (CalDAV) über den Webmailer-Server (angaro.io/api/cal/…)
  Future<Map<String, Object?>> webCal(String action, Map<String, Object?> body) =>
      _send('POST', '/api/cal/$action', body, webUrl);

  /// PGP: öffentlichen Schlüssel suchen (WKD des Anbieters, keys.openpgp.org) – über den Webmailer-Server
  Future<Map<String, Object?>> pgpLookup(String email) =>
      _send('GET', '/api/pgp?email=${Uri.encodeQueryComponent(email)}', null, webUrl);

  /// PGP: eigenen öffentlichen Schlüssel auf keys.openpgp.org veröffentlichen
  Future<Map<String, Object?>> pgpPublish(String email, String armoredPublic) =>
      _send('POST', '/api/pgp', {'email': email, 'armored': armoredPublic}, webUrl);

  /// „Was ist neu“: kurze Fassung der neuesten Release Notes (öffentlich, über angaro.io)
  Future<Map<String, Object?>> whatsNew(String lang) => _send('GET', '/api/whats-new?lang=${Uri.encodeQueryComponent(lang)}', null, webUrl);

  /// Safety Check: Marke bestätigt? (BIMI-Logo mit gültigem Zertifikat) – nur die Domain wird übertragen
  Future<Map<String, Object?>> bimi(String domain) => _send('GET', '/api/bimi/${Uri.encodeComponent(domain)}', null, webUrl);

  /// Safety Check (Pro): externes Bild aus einer Mail über angaro.io laden (für QR-Codes) – der Absender erfährt nichts.
  /// Null, wenn es kein Bild ist, zu groß ist oder nicht geladen werden kann.
  Future<Uint8List?> safetyImage(String url) async {
    try {
      final req = await _client.openUrl('GET', Uri.parse('$webUrl/api/safety/image?url=${Uri.encodeQueryComponent(url)}'));
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || !(res.headers.contentType?.mimeType.startsWith('image/') ?? false)) {
        await res.drain<void>();
        return null;
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        b.add(chunk);
        if (b.length > 5000000) return null;
      }
      return b.takeBytes();
    } catch (_) {
      return null;
    }
  }

  /// Safety Check (Pro): Kurzlink über angaro.io auflösen (echtes Ziel, ohne dass der Absender das Gerät sieht).
  /// Null, wenn es nicht geht; resolved = false, wenn das Ziel verschleiert bleibt.
  Future<({String target, bool resolved, String? file})?> resolveLink(String url) async {
    try {
      final r = await _send('GET', '/api/safety/resolve?url=${Uri.encodeQueryComponent(url)}', null, webUrl);
      final t = r['target'];
      final f = r['file'];
      return t is String ? (target: t, resolved: r['resolved'] == true, file: f is String && f.isNotEmpty ? f : null) : null;
    } catch (_) {
      return null;
    }
  }

  /// Safety Check (Pro): Zielseite eines Links prüfen – fragt sie nach Passwort oder Kartendaten, gibt sie sich als Marke aus?
  /// Nur für schon verdächtige Mails aufrufen (das Öffnen kann Einmal-Links verbrauchen).
  Future<({String host, String asks, String? brand})?> checkPage(String url, String fromHost) async {
    try {
      final r = await _send('GET', '/api/safety/resolve?page=1&from=${Uri.encodeQueryComponent(fromHost)}&url=${Uri.encodeQueryComponent(url)}', null, webUrl);
      final p = r['page'];
      final t = r['target'];
      if (p is! Map || t is! String) return null;
      final host = Uri.tryParse(t)?.host ?? '';
      final asks = p['asks'];
      final brand = p['brand'];
      return asks is String && host.isNotEmpty ? (host: host, asks: asks, brand: brand is String && brand.isNotEmpty ? brand : null) : null;
    } catch (_) {
      return null;
    }
  }

  /// Safety Check (Pro): Registrierungsdatum einer Domain (RDAP über Angaro Cloud) – nur der Domainname wird gesendet
  Future<DateTime?> domainRegistered(String domain) async {
    try {
      final r = await post('/v1/safety/domain-age', {'domains': [domain]});
      final v = (r['registered'] as Map?)?[domain];
      return v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    } catch (_) {
      return null;
    }
  }

  /// DNS-TXT für die eigene Absenderprüfung (nur DKIM-Schlüssel und DMARC-Einträge). Fehler → null je Name.
  Future<Map<String, List<String>?>> dnsTxt(List<String> names) async {
    try {
      final r = await post('/v1/safety/dns-txt', {'names': names});
      final m = (r['txt'] as Map?) ?? const {};
      return {for (final n in names) n: (m[n] as List?)?.map((e) => '$e').toList()};
    } catch (_) {
      return {for (final n in names) n: null};
    }
  }

  /// Website mit Webmailer
  static const webUrl = 'https://angaro.io';

  Future<Map<String, Object?>> _send(String method, String path, [Object? body, String? base]) async {
    try {
      return await _attempt(method, path, body, base);
    } on CloudException {
      rethrow;
    } on Exception catch (e) {
      // Wiederverwendete Verbindung war schon geschlossen → einmal mit frischer Verbindung versuchen.
      // OSError (z. B. „Bad file descriptor“ beim Verbinden nach dem Aufwachen am iPad) gehört auch dazu.
      if (e is! HttpException && e is! SocketException && e is! OSError) rethrow;
      try {
        return await _attempt(method, path, body, base);
      } on IOException {
        throw CloudException(0, 'offline', CoreText.current.cloudOffline);
      } on OSError {
        throw CloudException(0, 'offline', CoreText.current.cloudOffline);
      }
    }
  }

  Future<Map<String, Object?>> _attempt(String method, String path, Object? body, String? base) async {
    try {
      final req = await _client.openUrl(method, Uri.parse('${base ?? baseUrl}$path'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      // Server antwortet (Fehler, Mails) in der Sprache der App.
      req.headers.set(HttpHeaders.acceptLanguageHeader, CoreText.current.languageCode);
      if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      // Gerät und Version (Admin → System → Versionen)
      req.headers.set('x-angaro-client', '${CloudApi.clientPlatform}/${AngaroVersion.current}+${AngaroVersion.build}');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      final text = await res.transform(utf8.decoder).join();
      final json = text.isEmpty ? <String, Object?>{} : jsonDecode(text) as Map<String, Object?>;
      if (res.statusCode >= 400) {
        throw CloudException(res.statusCode, json['error'] as String? ?? 'error',
            json['message'] as String? ?? 'Fehler ${res.statusCode}');
      }
      return json;
    } on CloudException {
      rethrow;
    } on FormatException {
      throw CloudException(502, 'bad_response', CoreText.current.cloudBadResponse);
    } on SocketException catch (e) {
      // tote Verbindung (Hintergrund) → _send versucht es noch einmal
      if (_stale(e.osError?.errorCode)) rethrow;
      throw CloudException(0, 'offline', CoreText.current.cloudOffline);
    } on OSError catch (e) {
      // Socket nach dem Hintergrund unbrauchbar (EBADF beim Verbinden) → _send versucht es noch einmal
      if (_stale(e.errorCode)) rethrow;
      throw CloudException(0, 'offline', CoreText.current.cloudOffline);
    } on TimeoutException {
      throw CloudException(0, 'offline', CoreText.current.cloudTimeout);
    } on HandshakeException {
      throw CloudException(0, 'tls', CoreText.current.cloudTls);
    }
  }

  /// EBADF (9), ECONNRESET (54 macOS/iOS, 104 Linux/Android), EPIPE (32), ENOTCONN (57/107)
  static bool _stale(int? code) => const {9, 32, 54, 57, 104, 107}.contains(code);

  void close() => _client.close(force: true);
}
