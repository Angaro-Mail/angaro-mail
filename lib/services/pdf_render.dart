import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import 'qr_scan.dart';

/// PDF-Seiten rendern (pdfium) und nach QR-Codes absuchen – findet auch gezeichnete QR-Codes (Vektorgrafik),
/// die [QrScan.scanPdf] als Bilddatei nicht sieht. Höchstens [maxPages] Seiten je PDF, lokal auf dem Gerät.
class PdfRender {
  static bool _ready = false;

  static Future<List<String>> qrCodes(List<Uint8List> pdfs, {int maxPages = 3}) async {
    final out = <String>[];
    try {
      if (!_ready) {
        await pdfrxFlutterInitialize();
        _ready = true;
      }
    } catch (_) {
      return out; // pdfium nicht verfügbar – nur die Bild-Suche gilt
    }
    for (final bytes in pdfs.take(4)) {
      PdfDocument? doc;
      try {
        doc = await PdfDocument.openData(bytes, sourceName: 'qr-${bytes.length}');
        for (final page in doc.pages.take(maxPages)) {
          final scale = math.min(3.0, 1600 / math.max(page.width, page.height));
          final w = (page.width * scale).ceil(), h = (page.height * scale).ceil();
          final image = await page.render(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xffffffff);
          if (image == null) continue;
          // BGRA → Helligkeit
          final px = image.pixels;
          final gray = Uint8List(image.width * image.height);
          for (var i = 0, j = 0; i < gray.length; i++, j += 4) {
            gray[i] = ((px[j + 2] * 299 + px[j + 1] * 587 + px[j] * 114) ~/ 1000);
          }
          final g = GrayImage(image.width, image.height, gray);
          image.dispose();
          for (final t in await compute(QrScan.decodeGray, g)) {
            if (!out.contains(t)) out.add(t);
          }
        }
      } catch (_) {
        /* PDF unlesbar oder verschlüsselt */
      } finally {
        await doc?.dispose();
      }
    }
    return out;
  }
}
