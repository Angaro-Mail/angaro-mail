import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:angaro/services/qr_scan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

Uint8List _qrPng(String text) {
  final m = Encoder.encode(text, ErrorCorrectionLevel.m).matrix!;
  const scale = 6, pad = 24;
  final image = img.Image(width: m.width * scale + pad * 2, height: m.height * scale + pad * 2);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  for (var x = 0; x < m.width; x++) {
    for (var y = 0; y < m.height; y++) {
      if (m.get(x, y) == 1) img.fillRect(image, x1: pad + x * scale, y1: pad + y * scale, x2: pad + x * scale + scale - 1, y2: pad + y * scale + scale - 1, color: img.ColorRgb8(0, 0, 0));
    }
  }
  return img.encodePng(image);
}

void main() {
  test('QR-Code im Bild wird gelesen', () {
    expect(QrScan.decodeAll([_qrPng('https://bank-login.example.com/verify')]), ['https://bank-login.example.com/verify']);
  });
  test('QR-Code als HTML-Tabelle (gleicher Fall wie im Webmailer)', () async {
    final r = await QrScan.scan(html: File('test/fixtures/qr/table.html').readAsStringSync());
    expect(r.qr, ['https://quish-table.example.net/login']);
    final rows = List.generate(30, (i) => '<tr>${List.filled(25, '<td>$i</td>').join()}</tr>').join();
    expect(QrScan.tableImages('<table>$rows</table>'), isEmpty);
    expect(QrScan.darkColor('rgb(20, 20, 20)'), isTrue);
    expect(QrScan.darkColor('#fff'), isFalse);
  });
  test('Bild ohne QR-Code und kaputte Daten', () {
    final blank = img.encodePng(img.fill(img.Image(width: 200, height: 200), color: img.ColorRgb8(255, 255, 255)));
    expect(QrScan.decodeAll([blank, Uint8List.fromList([1, 2, 3])]), isEmpty);
  });
  test('PDF: QR-Code im Bild und Links', () async {
    final jpeg = img.encodeJpg(img.decodePng(_qrPng('https://quish.example.org/login'))!, quality: 95);
    final r = await QrScan.scan(pdfs: [_pdf(jpeg)]);
    expect(r.qr, ['https://quish.example.org/login']);
    expect(r.pdfLinks..sort(), ['http://185.1.2.3/x', 'https://evil.example.net/a(b)']);
  });

  for (final name in ['gray8.pdf', 'gray1.pdf', 'rgb-predictor.pdf', 'icc.pdf', 'indexed-objstm.pdf', 'cmyk.pdf', 'mask.pdf']) {
    test('PDF-Bild lesen: $name', () async {
      final r = await QrScan.scan(pdfs: [File('test/fixtures/qr/$name').readAsBytesSync()]);
      expect(r.qr, ['https://quish.example.org/login']);
    });
  }

  test('Zwei QR-Codes in einem Bild (PNG und PDF)', () async {
    const both = ['https://quish.example.org/login', 'https://zweiter.example.com/x'];
    expect(QrScan.decodeAll([File('test/fixtures/qr/two.png').readAsBytesSync()])..sort(), both);
    final r = await QrScan.scan(pdfs: [File('test/fixtures/qr/two.pdf').readAsBytesSync()]);
    expect(r.qr..sort(), both);
  });

  test('PNG-Prädiktor „Paeth“', () {
    expect(QrScan.unpredict(Uint8List.fromList([0, 10, 20, 4, 0, 0]), 1, 8, 2), [10, 20, 10, 20]);
  });

  test('externe Bilder ohne Zählpixel', () {
    const html = '<img src="https://t.example/p.gif" width="1" height="1"><img src="https://cdn.example/qr.png?a=1&amp;b=2" width="200">'
        '<img alt=x src=\'https://cdn.example/b.jpg\'><img src="cid:x"><img src="https://cdn.example/qr.png?a=1&amp;b=2">';
    expect(QrScan.remoteImages(html), ['https://cdn.example/qr.png?a=1&b=2', 'https://cdn.example/b.jpg']);
  });

  test('nur Bilder', () {
    expect(QrScan.isImage('image/png', 'a.png', 1000), isTrue);
    expect(QrScan.isImage('application/pdf', 'a.pdf', 1000), isFalse);
    expect(QrScan.isImage('image/jpeg', 'a.jpg', 9000000), isFalse);
  });
}

Uint8List _pdf(Uint8List jpeg) {
  final objs = zlib.encode(latin1.encode('1 0 << /A << /S /URI /URI (https://evil.example.net/a\\(b\\)) >> >>'));
  final b = BytesBuilder()
    ..add(latin1.encode('%PDF-1.7\n1 0 obj << /A << /URI (http://185.1.2.3/x) >> >> endobj\n'))
    ..add(latin1.encode('2 0 obj << /Subtype /Image /Width 400 /Height 400 /Filter /DCTDecode /Length ${jpeg.length} >>\nstream\n'))
    ..add(jpeg)
    ..add(latin1.encode('\nendstream endobj\n3 0 obj << /Type /ObjStm /Filter /FlateDecode /Length ${objs.length} >>\nstream\n'))
    ..add(objs)
    ..add(latin1.encode('\nendstream endobj\n%%EOF'));
  return b.toBytes();
}
