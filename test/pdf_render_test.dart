import 'dart:io';

import 'package:angaro/services/pdf_render.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  test('gezeichneter QR-Code in einer PDF (Seite rendern)', () async {
    try {
      await pdfrxInitialize();
    } catch (e) {
      markTestSkipped('pdfium nicht verfügbar: $e');
      return;
    }
    final r = await PdfRender.qrCodes([File('test/fixtures/qr/vector.pdf').readAsBytesSync()]);
    expect(r, ['https://vektor.example.org/pay']);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
