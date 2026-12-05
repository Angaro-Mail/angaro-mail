import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

/// Bilder in HTML-Mails: einmal geladene Bilder bleiben als Bytes im Speicher (bis 40 MB), unabhängig
/// vom Bild-Cache von Flutter. iOS leert diesen beim Wechsel in den Hintergrund – danach lud jede Mail
/// ihre Bilder neu aus dem Netz, mit Ladekreis statt Bild: die Bilder „blinkten“.
class MailImage extends ImageProvider<MailImage> {
  const MailImage(this.url);

  final String url;

  static final _bytes = LinkedHashMap<String, Uint8List>();
  static int _total = 0;
  static const _limit = 40 * 1024 * 1024;

  static bool isCached(String? url) => url != null && _bytes.containsKey(url);

  static void _remember(String url, Uint8List b) {
    if (b.length > 8 * 1024 * 1024) return; // einzelne Riesenbilder nicht festhalten
    _bytes[url] = b;
    _total += b.length;
    while (_total > _limit && _bytes.isNotEmpty) {
      final first = _bytes.keys.first;
      _total -= _bytes.remove(first)!.length;
    }
  }

  static final _http = HttpClient()..connectionTimeout = const Duration(seconds: 20);

  @override
  Future<MailImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(MailImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    var b = _bytes[url];
    if (b != null) {
      // zuletzt benutzt → ans Ende
      _bytes.remove(url);
      _bytes[url] = b;
    } else {
      final req = await _http.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        throw NetworkImageLoadException(statusCode: res.statusCode, uri: Uri.parse(url));
      }
      b = await consolidateHttpClientResponseBytes(res);
      if (b.isEmpty) throw StateError('Leeres Bild: $url');
      _remember(url, b);
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(b));
  }

  @override
  bool operator ==(Object other) => other is MailImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// HTML-Mails: Bilder über [MailImage] und ohne Lücke beim Neuladen (altes Bild bleibt stehen)
class MailWidgetFactory extends WidgetFactory {
  @override
  ImageProvider? imageProviderFromNetwork(String url) => url.isEmpty ? null : MailImage(url);

  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final w = super.buildImageWidget(tree, src);
    if (w is! Image) return w;
    return Image(
      image: w.image,
      // Bild lädt nicht (Format, 404): nichts zeigen statt rotem ❌ (wie Browser mit alt-losem Bild)
      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
      loadingBuilder: w.loadingBuilder,
      excludeFromSemantics: w.excludeFromSemantics,
      fit: w.fit,
      semanticLabel: w.semanticLabel,
      gaplessPlayback: true,
    );
  }
}
