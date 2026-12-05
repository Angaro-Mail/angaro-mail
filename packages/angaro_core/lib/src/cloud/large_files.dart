// Große Anhänge (Angaro Pro) – wie im Webmailer (web/lib/files.ts): Datei auf dem Gerät mit
// AES-256-GCM verschlüsseln und in Teilen direkt in den Speicher (Hetzner) hochladen.
// Der Schlüssel steht nur im Link nach „#“ und erreicht nie einen Server.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'cloud_service.dart';
import 'crypto.dart';

class SharedFile {
  const SharedFile({required this.id, required this.name, required this.size, required this.link, required this.expiresAt});

  final String id;
  final String name;
  final int size;
  final String link;
  final DateTime expiresAt;
}

class LargeFiles {
  /// Klartext je Teil (wie im Webmailer)
  static const part = 16 * 1024 * 1024;
  static final _nameIv = Uint8List.fromList([255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0]);

  static Uint8List _ivOf(int i) {
    final iv = Uint8List(12);
    ByteData.sublistView(iv).setUint32(8, i);
    return iv;
  }

  static Uint8List _gcm(Uint8List key, Uint8List iv, Uint8List plain) {
    final c = GCMBlockCipher(AESEngine())..init(true, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
    return c.process(plain);
  }

  static String _b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  /// Hochladen; [onProgress] 0–1. Liefert Link und Ablaufdatum.
  static Future<SharedFile> upload(CloudService cloud, File file, String lang, {String? mimeType, void Function(double p)? onProgress}) async {
    final size = await file.length();
    final name = file.uri.pathSegments.last;
    final raw = AngaroCrypto.randomBytes(32);
    final nameEnc = _b64u(_gcm(raw, _nameIv, Uint8List.fromList(utf8.encode(jsonEncode({'n': name, 't': mimeType ?? 'application/octet-stream'})))));
    final start = await cloud.api.post('/v1/files', {'size': size, 'partSize': part, 'nameEnc': nameEnc});
    final id = start['id']! as String;
    final urls = (start['urls']! as List).cast<String>();
    final etags = List<String?>.filled(urls.length, null);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final raf = await file.open();
    var done = 0;
    try {
      for (var i = 0; i < urls.length; i++) {
        await raf.setPosition(i * part);
        final plain = await raf.read(math.min(part, size - i * part));
        final ct = _gcm(raw, _ivOf(i), plain);
        for (var attempt = 0;; attempt++) {
          try {
            final req = await client.putUrl(Uri.parse(urls[i]));
            req.contentLength = ct.length;
            req.add(ct);
            final res = await req.close();
            await res.drain<void>();
            if (res.statusCode >= 300) throw HttpException('Speicher: ${res.statusCode}');
            final tag = res.headers.value('etag');
            if (tag == null) throw const HttpException('Speicher liefert keine ETag');
            etags[i] = tag;
            break;
          } catch (_) {
            if (attempt >= 2) rethrow;
            await Future<void>.delayed(Duration(seconds: attempt + 1));
          }
        }
        done += plain.length;
        onProgress?.call(size == 0 ? 1 : done / size);
      }
    } finally {
      await raf.close();
      client.close();
    }
    await cloud.api.post('/v1/files/$id/complete', {'etags': etags});
    final key = _b64u(raw);
    final link = 'https://angaro.io/$lang/f/$id#$key';
    final expires = DateTime.fromMillisecondsSinceEpoch((start['expiresAt'] as num).toInt());
    // Eigene Liste „Geteilte Dateien“ (verschlüsselt abgeglichen, wie im Webmailer)
    cloud.store.putDoc('shared_files', id, {
      'id': id, 'name': name, 'size': size, 'key': key, 'link': link,
      'expiresAt': expires.millisecondsSinceEpoch, 'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
    return SharedFile(id: id, name: name, size: size, link: link, expiresAt: expires);
  }
}
