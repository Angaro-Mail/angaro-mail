import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show SHA256Digest;

/// Freigegebene Profilbilder anderer Angaro-Nutzer (je Absenderadresse, freiwillig).
/// Die öffentliche Liste enthält nur Kennungen (Hash der Adresse) – Bilder werden nur für Absender
/// geholt, die darin stehen; die Cloud erfährt so nicht, von wem man Mails bekommt.
class SharedAvatars {
  SharedAvatars._();
  static final instance = SharedAvatars._();

  /// Angaro Cloud (wird von der App gesetzt)
  String baseUrl = 'https://cloud.angaro.io';

  /// Ändert sich, sobald ein Bild geladen ist – Anzeigen bauen sich dann neu auf
  final changes = StreamController<void>.broadcast();

  Map<String, int>? _index;
  DateTime _indexAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void>? _loadingIndex;
  final _hashes = <String, String>{};
  final _images = <String, Uint8List?>{}; // Hash → Bild (null = nicht vorhanden)
  final _loading = <String>{};

  static String hashOf(String email) {
    final d = SHA256Digest().process(Uint8List.fromList(utf8.encode(email.trim().toLowerCase())));
    return d.map((b) => b.toRadixString(16).padLeft(2, '0')).join().substring(0, 32);
  }

  /// Bild sofort, falls schon geladen; sonst null (und im Hintergrund laden, falls freigegeben)
  Uint8List? cached(String email) {
    final h = _hashes.putIfAbsent(email.trim().toLowerCase(), () => hashOf(email));
    if (DateTime.now().difference(_indexAt) > const Duration(minutes: 15)) unawaited(_refreshIndex());
    final idx = _index;
    if (idx == null || !idx.containsKey(h)) return null;
    final key = '$h:${idx[h]}';
    if (_images.containsKey(key)) return _images[key];
    if (_loading.add(key)) unawaited(_loadImage(h, key));
    return null;
  }

  /// Nach einer eigenen Änderung die Liste neu holen
  void reset() {
    _indexAt = DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(_refreshIndex());
  }

  Future<void> _refreshIndex() => _loadingIndex ??= () async {
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
        try {
          final res = await (await client.getUrl(Uri.parse('$baseUrl/v1/public/avatars'))).close().timeout(const Duration(seconds: 15));
          if (res.statusCode == 200) {
            final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, Object?>;
            _index = {
              for (final e in ((j['avatars'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toInt(),
            };
            _indexAt = DateTime.now();
            changes.add(null);
          }
        } catch (_) {
          _indexAt = DateTime.now().subtract(const Duration(minutes: 10)); // in 5 Min. erneut
        } finally {
          client.close(force: true);
          _loadingIndex = null;
        }
      }();

  Future<void> _loadImage(String hash, String key) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await client.getUrl(Uri.parse('$baseUrl/v1/public/avatars/$hash'))).close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        _images[key] = null;
        return;
      }
      final b = BytesBuilder();
      await for (final chunk in res) {
        b.add(chunk);
        if (b.length > 300000) {
          _images[key] = null;
          return;
        }
      }
      _images[key] = b.takeBytes();
      changes.add(null);
    } catch (_) {
      // beim nächsten Mal erneut
    } finally {
      client.close(force: true);
      _loading.remove(key);
    }
  }
}
