import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// Graustufenbild (Helligkeit 0–255) – mehr braucht das QR-Lesen nicht
class GrayImage {
  GrayImage(this.width, this.height, this.data);
  final int width;
  final int height;
  final Uint8List data;

  factory GrayImage.from(img.Image image) {
    final out = Uint8List(image.width * image.height);
    var i = 0;
    for (final p in image) {
      out[i++] = (p.luminanceNormalized * 255).round().clamp(0, 255);
    }
    return GrayImage(image.width, image.height, out);
  }

  /// Ausschnitt kopieren
  GrayImage crop(int x, int y, int w, int h) {
    final out = Uint8List(w * h);
    for (var r = 0; r < h; r++) {
      out.setRange(r * w, (r + 1) * w, data, (y + r) * width + x);
    }
    return GrayImage(w, h, out);
  }

  /// Auf eine sinnvolle Größe bringen: kleine Bilder (1 Punkt je Modul) vergrößern, große verkleinern
  GrayImage fit() {
    final side = math.max(width, height);
    final k = side < 400 ? math.min(8, 400 ~/ side).clamp(1, 8) : 1;
    final s = side * k > 1600 ? 1600 / (side * k) : 1.0;
    final f = k * s;
    if (f == 1) return this;
    final w = math.max(1, (width * f).round()), h = math.max(1, (height * f).round());
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final sy = math.min(height - 1, y ~/ f);
      for (var x = 0; x < w; x++) {
        out[y * w + x] = data[sy * width + math.min(width - 1, x ~/ f)];
      }
    }
    return GrayImage(w, h, out);
  }
}

class _GraySource extends LuminanceSource {
  _GraySource(this.image) : super(image.width, image.height);
  final GrayImage image;

  @override
  Int8List getRow(int y, Int8List? row) {
    final r = (row == null || row.length < width) ? Int8List(width) : row;
    for (var x = 0; x < width; x++) {
      r[x] = image.data[y * width + x];
    }
    return r;
  }

  @override
  Int8List getMatrix() => Int8List.fromList(image.data);
}

/// QR-Codes in Bildern und PDFs lesen (Safety Check gegen „Quishing“) – lokal auf dem Gerät, in einem Isolate.
/// Gleicher Ablauf wie im Webmailer: web/lib/qr.ts und web/lib/pdf-scan.ts
class QrScan {
  static bool isImage(String mime, String name, int? size) =>
      (size ?? 0) <= 5000000 &&
      (RegExp(r'^image/(png|jpe?g|gif|webp|bmp)$', caseSensitive: false).hasMatch(mime) ||
          RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false).hasMatch(name));

  /// Externe Bilder einer HTML-Mail (ohne Zählpixel), höchstens [max] – wie remoteImages in web/lib/qr.ts
  static List<String> remoteImages(String? html, {int max = 4}) {
    if (html == null) return const [];
    final out = <String>[];
    for (final m in RegExp(r'<img\b[^>]*>', caseSensitive: false).allMatches(html)) {
      final tag = m.group(0)!;
      final src = RegExp(r'''\ssrc\s*=\s*["']?(https?://[^"'\s>]+)''', caseSensitive: false).firstMatch(tag)?.group(1)?.replaceAll('&amp;', '&');
      if (src == null || out.contains(src)) continue;
      final w = int.tryParse(RegExp(r'''\swidth\s*=\s*["']?(\d+)''', caseSensitive: false).firstMatch(tag)?.group(1) ?? '');
      final h = int.tryParse(RegExp(r'''\sheight\s*=\s*["']?(\d+)''', caseSensitive: false).firstMatch(tag)?.group(1) ?? '');
      if ((w != null && w < 40) || (h != null && h < 40)) continue; // Zählpixel, Abstandhalter, Symbole
      out.add(src);
      if (out.length >= max) break;
    }
    return out;
  }

  static bool isPdf(String mime, String name, int? size) =>
      (size ?? 0) <= 15000000 && (mime.toLowerCase() == 'application/pdf' || name.toLowerCase().endsWith('.pdf'));

  /// QR-Codes in Bildern und PDFs, Links in PDFs – alles in einem Isolate
  /// [html]: HTML der Mail – QR-Codes, die als Tabelle gezeichnet sind ([tableImages])
  static Future<({List<String> qr, List<String> pdfLinks})> scan({List<Uint8List> images = const [], List<Uint8List> pdfs = const [], String? html}) {
    final table = html != null && mayHaveTable(html) ? html : null;
    return images.isEmpty && pdfs.isEmpty && table == null
        ? Future.value((qr: const <String>[], pdfLinks: const <String>[]))
        : compute(_scanAll, (images.take(8).toList(), pdfs.take(4).toList(), table));
  }

  static ({List<String> qr, List<String> pdfLinks}) _scanAll((List<Uint8List>, List<Uint8List>, String?) input) {
    final qr = decodeAll(input.$1);
    if (input.$3 != null) {
      for (final g in tableImages(input.$3!)) {
        for (final t in decodeGray(g)) {
          if (!qr.contains(t)) qr.add(t);
        }
      }
    }
    final links = <String>[];
    for (final p in input.$2) {
      final r = scanPdf(p);
      for (final u in r.uris) {
        if (!links.contains(u)) links.add(u);
      }
      for (final g in r.images) {
        for (final t in decodeGray(g)) {
          if (!qr.contains(t)) qr.add(t);
        }
      }
    }
    return (qr: qr, pdfLinks: links);
  }

  // ---------------------------------------------------------------- QR als HTML-Tabelle
  // Gleich wie web/lib/qr-table.ts (gemeinsamer Fall web/test/fixtures/qr/table.html)

  /// Schnelltest: ohne viele Zeilen und Zellen gar nicht erst suchen
  static bool mayHaveTable(String html) =>
      html.length <= 3000000 && RegExp(r'<tr\b', caseSensitive: false).allMatches(html).length >= 21 && RegExp(r'<td\b', caseSensitive: false).allMatches(html).length >= 120;

  /// true = dunkel, false = hell, null = keine Farbe erkannt
  static bool? darkColor(String v) {
    final s = v.trim().toLowerCase();
    const named = {'black': true, 'white': false, 'transparent': false, 'none': false};
    if (named.containsKey(s)) return named[s];
    bool lum(int r, int g, int b) => 0.299 * r + 0.587 * g + 0.114 * b < 128;
    var m = RegExp(r'^#([0-9a-f]{3})$').firstMatch(s);
    if (m != null) {
      final c = m.group(1)!.split('').map((x) => int.parse('$x$x', radix: 16)).toList();
      return lum(c[0], c[1], c[2]);
    }
    m = RegExp(r'^#([0-9a-f]{6})(?:[0-9a-f]{2})?$').firstMatch(s);
    if (m != null) {
      final h = m.group(1)!;
      return lum(int.parse(h.substring(0, 2), radix: 16), int.parse(h.substring(2, 4), radix: 16), int.parse(h.substring(4, 6), radix: 16));
    }
    m = RegExp(r'^rgba?\(\s*(\d+)[\s,]+(\d+)[\s,]+(\d+)').firstMatch(s);
    if (m != null) return lum(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
    return null;
  }

  static bool _cellDark(String attrs) {
    final bg = RegExp(r'''\bbgcolor\s*=\s*["']?([^"'\s>]+)''', caseSensitive: false).firstMatch(attrs)?.group(1);
    final style = RegExp(r'''\bstyle\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false).firstMatch(attrs);
    final css = style == null ? '' : (style.group(1) ?? style.group(2) ?? '');
    final fromCss = RegExp(r'background(?:-color)?\s*:\s*([^;]+)', caseSensitive: false).firstMatch(css)?.group(1)?.trim().split(RegExp(r'\s+')).first;
    for (final c in [fromCss, bg]) {
      if (c == null) continue;
      final d = darkColor(c);
      if (d != null) return d;
    }
    return false;
  }

  /// Innerste Tabellen mit mindestens 21×21 Zellen als Bild (4 px je Modul, Ruhezone 4 Module), höchstens [max]
  static List<GrayImage> tableImages(String html, {int max = 3}) {
    final out = <GrayImage>[];
    if (!mayHaveTable(html)) return out;
    for (final t in RegExp(r'<table\b[^>]*>((?:(?!<table\b)[\s\S])*?)</table>', caseSensitive: false).allMatches(html)) {
      final rows = <List<bool>>[];
      for (final tr in t.group(1)!.split(RegExp(r'<tr\b[^>]*>', caseSensitive: false)).skip(1)) {
        final row = <bool>[];
        for (final c in RegExp(r'<t[dh]\b([^>]*)>', caseSensitive: false).allMatches(tr)) {
          final span = (int.tryParse(RegExp(r'''\bcolspan\s*=\s*["']?(\d+)''', caseSensitive: false).firstMatch(c.group(1)!)?.group(1) ?? '1') ?? 1).clamp(1, 200);
          final d = _cellDark(c.group(1)!);
          for (var i = 0; i < span; i++) {
            row.add(d);
          }
        }
        if (row.isNotEmpty) rows.add(row);
      }
      final cols = rows.fold<int>(0, (a, r) => math.max(a, r.length));
      if (rows.length < 21 || cols < 21 || rows.length > 200 || cols > 200) continue;
      final dark = rows.fold<int>(0, (n, r) => n + r.where((d) => d).length);
      final share = dark / (rows.length * cols);
      if (share < 0.2 || share > 0.8) continue;
      const k = 4, pad = 4 * k;
      final width = cols * k + pad * 2, height = rows.length * k + pad * 2;
      final data = Uint8List(width * height)..fillRange(0, width * height, 255);
      for (var y = 0; y < rows.length; y++) {
        for (var x = 0; x < rows[y].length; x++) {
          if (!rows[y][x]) continue;
          for (var yy = 0; yy < k; yy++) {
            final o = (pad + y * k + yy) * width + pad + x * k;
            data.fillRange(o, o + k, 0);
          }
        }
      }
      out.add(GrayImage(width, height, data));
      if (out.length >= max) break;
    }
    return out;
  }

  /// Inhalte aller QR-Codes in Bilddateien (PNG, JPG …)
  @visibleForTesting
  static List<String> decodeAll(List<Uint8List> images) {
    final out = <String>[];
    for (final bytes in images) {
      img.Image? image;
      try {
        image = img.decodeImage(bytes);
      } catch (_) {/* kaputt */}
      if (image == null) continue;
      for (final t in decodeGray(GrayImage.from(image))) {
        if (!out.contains(t)) out.add(t);
      }
    }
    return out;
  }

  /// Alle QR-Codes in einem Bild (höchstens 4): ganzes Bild, dann Hälften und – ohne Fund – Viertel
  static List<String> decodeGray(GrayImage g0) {
    final g = g0.fit();
    final out = _decodeRepeated(g);
    final w = g.width, h = g.height, hw = (w * 0.55).ceil(), hh = (h * 0.55).ceil();
    final tiles = <List<int>>[
      [0, 0, hw, h], [w - hw, 0, hw, h], [0, 0, w, hh], [0, h - hh, w, hh],
      if (out.isEmpty) ...[[0, 0, hw, hh], [w - hw, 0, hw, hh], [0, h - hh, hw, hh], [w - hw, h - hh, hw, hh]],
    ];
    for (final t in tiles) {
      if (t[2] < 21 || t[3] < 21) continue;
      for (final s in _decodeRepeated(g.crop(t[0], t[1], t[2], t[3]), quick: true)) {
        if (!out.contains(s)) out.add(s);
      }
      if (out.length >= 4) break;
    }
    return out;
  }

  /// Nach jedem Fund die Fläche des Codes weiß übermalen und erneut suchen
  static List<String> _decodeRepeated(GrayImage g, {bool quick = false}) {
    final out = <String>[];
    final work = GrayImage(g.width, g.height, Uint8List.fromList(g.data));
    for (var n = 0; n < 4; n++) {
      final r = _decodeOnce(work, quick: quick);
      if (r == null) break;
      if (!out.contains(r.text)) out.add(r.text);
      final pts = r.resultPoints;
      if (pts.length < 3) break;
      final xs = pts.map((p) => p.x), ys = pts.map((p) => p.y);
      final minX = xs.reduce(math.min), maxX = xs.reduce(math.max), minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
      // Punkte sind die Mitten der Suchmuster – großzügig erweitern
      final pad = math.max(8.0, math.max(maxX - minX, maxY - minY) * 0.35);
      final x0 = math.max(0, (minX - pad).floor()), x1 = math.min(work.width, (maxX + pad).ceil());
      final y0 = math.max(0, (minY - pad).floor()), y1 = math.min(work.height, (maxY + pad).ceil());
      if (x1 <= x0 || y1 <= y0) break;
      for (var y = y0; y < y1; y++) {
        work.data.fillRange(y * work.width + x0, y * work.width + x1, 255);
      }
    }
    return out;
  }

  /// quick: für Ausschnitte nur ein Versuch (Hybrid, nicht invertiert) – spart auf dem Handy Zeit
  static Result? _decodeOnce(GrayImage g, {bool quick = false}) {
    final source = _GraySource(g);
    for (final s in quick ? [source] : [source, source.invert()]) {
      for (final bitmap in quick ? [BinaryBitmap(HybridBinarizer(s))] : [BinaryBitmap(HybridBinarizer(s)), BinaryBitmap(GlobalHistogramBinarizer(s))]) {
        try {
          return QRCodeReader().decode(bitmap, hints: DecodeHints()..put(DecodeHintType.tryHarder));
        } catch (_) {/* kein QR-Code */}
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- PDF

  static List<String> _urisIn(String text) => [
        for (final m in RegExp(r'/URI\s*\(((?:\\.|[^\\)])*)\)').allMatches(text)) _unescape(m.group(1)!).trim(),
      ].where((u) => RegExp(r'^https?://', caseSensitive: false).hasMatch(u)).toList();

  static String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\([nrtbf()\\]|[0-7]{1,3})'), (m) {
        final c = m.group(1)!;
        if (RegExp(r'^[0-7]').hasMatch(c)) return String.fromCharCode(int.parse(c, radix: 8));
        return const {'n': '\n', 'r': '\r', 't': '\t', 'b': '\b', 'f': '\f'}[c] ?? c;
      });

  static Uint8List? _inflate(Uint8List data) {
    for (final raw in [false, true]) {
      try {
        return Uint8List.fromList(ZLibDecoder(raw: raw).convert(data));
      } catch (_) {/* anderes Format */}
    }
    return null;
  }

  static int? _num(String dict, String key) => int.tryParse(RegExp('/$key\\s+(-?\\d+)').firstMatch(dict)?.group(1) ?? '');

  static List<String> _filters(String dict) {
    final m = RegExp(r'/Filter\s*(\[[^\]]*\]|/\w+)').firstMatch(dict);
    return m == null ? const [] : RegExp(r'/(\w+)').allMatches(m.group(1)!).map((x) => x.group(1)!).toList();
  }

  /// PNG-Prädiktoren (Predictor ≥ 10) rückgängig machen
  @visibleForTesting
  static Uint8List? unpredict(Uint8List data, int colors, int bpc, int columns) {
    final bpp = math.max(1, (colors * bpc / 8).ceil());
    final row = (colors * bpc * columns / 8).ceil();
    final rows = data.length ~/ (row + 1);
    if (rows == 0) return null;
    final out = Uint8List(rows * row);
    for (var y = 0; y < rows; y++) {
      final f = data[y * (row + 1)];
      final src = y * (row + 1) + 1, dst = y * row;
      for (var x = 0; x < row; x++) {
        final raw = data[src + x];
        final a = x >= bpp ? out[dst + x - bpp] : 0;
        final b = y > 0 ? out[dst - row + x] : 0;
        final c = x >= bpp && y > 0 ? out[dst - row + x - bpp] : 0;
        var v = raw;
        if (f == 1) {
          v = raw + a;
        } else if (f == 2) {
          v = raw + b;
        } else if (f == 3) {
          v = raw + ((a + b) >> 1);
        } else if (f == 4) {
          final p = a + b - c, pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
          v = raw + (pa <= pb && pa <= pc ? a : (pb <= pc ? b : c));
        }
        out[dst + x] = v & 0xff;
      }
    }
    return out;
  }

  static Uint8List? _decodeStream(_PdfObj o, {int colors = 1, int bpc = 8, int columns = 1}) {
    final s = o.stream;
    if (s == null) return null;
    final f = _filters(o.dict);
    if (f.isEmpty) return s;
    if (f.length != 1 || (f[0] != 'FlateDecode' && f[0] != 'Fl')) return null;
    final raw = _inflate(s);
    if (raw == null) return null;
    final parms = RegExp(r'/DecodeParms\s*<<([^>]*)>>').firstMatch(o.dict)?.group(1) ?? '';
    final pred = _num(parms, 'Predictor') ?? 1;
    if (pred >= 10) return unpredict(raw, _num(parms, 'Colors') ?? colors, _num(parms, 'BitsPerComponent') ?? bpc, _num(parms, 'Columns') ?? columns);
    return pred == 1 ? raw : null;
  }

  static final _ref = RegExp(r'^(\d+)\s+\d+\s+R');

  static _Space? _icc(String dict) => switch (_num(dict, 'N')) { 1 => const _Space('gray', 1), 3 => const _Space('rgb', 3), 4 => const _Space('cmyk', 4), _ => null };

  static _Space? _colorSpace(String spec0, Map<int, _PdfObj> objs, [int depth = 0]) {
    final spec = spec0.trim();
    if (depth > 4) return null;
    final ref = _ref.firstMatch(spec);
    if (ref != null) {
      final o = objs[int.parse(ref.group(1)!)];
      if (o == null) return null;
      return o.stream != null ? _icc(o.dict) : _colorSpace(o.dict, objs, depth + 1);
    }
    if (RegExp(r'^/(DeviceGray|CalGray|G)\b').hasMatch(spec)) return const _Space('gray', 1);
    if (RegExp(r'^/(DeviceRGB|CalRGB|RGB)\b').hasMatch(spec)) return const _Space('rgb', 3);
    if (RegExp(r'^/(DeviceCMYK|CMYK)\b').hasMatch(spec)) return const _Space('cmyk', 4);
    if (!spec.startsWith('[')) return null;
    final inner = spec.substring(1).trim();
    if (inner.startsWith('/ICCBased')) {
      final r = _ref.firstMatch(inner.replaceFirst(RegExp(r'^/ICCBased\s*'), ''));
      final o = r == null ? null : objs[int.parse(r.group(1)!)];
      return o == null ? null : _icc(o.dict);
    }
    if (RegExp(r'^/(Indexed|I)\b').hasMatch(inner)) {
      final rest = inner.replaceFirst(RegExp(r'^/(Indexed|I)\s*'), '');
      final m = RegExp(r'^(/\w+|\[[^\]]*\]|\d+\s+\d+\s+R)\s*(\d+)\s*').firstMatch(rest);
      if (m == null) return null;
      final base = _colorSpace(m.group(1)!, objs, depth + 1);
      if (base == null || base.palette != null) return null;
      final hival = int.parse(m.group(2)!);
      final tail = rest.substring(m.end);
      Uint8List? palette;
      final hex = RegExp(r'^<([0-9a-fA-F\s]*)>').firstMatch(tail);
      final lit = RegExp(r'^\(((?:\\.|[^\\)])*)\)').firstMatch(tail);
      final pref = _ref.firstMatch(tail);
      if (hex != null) {
        final h = hex.group(1)!.replaceAll(RegExp(r'\s+'), '');
        palette = Uint8List.fromList([for (var i = 0; i + 1 < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
      } else if (lit != null) {
        palette = Uint8List.fromList(_unescape(lit.group(1)!).codeUnits.map((c) => c & 0xff).toList());
      } else if (pref != null) {
        final o = objs[int.parse(pref.group(1)!)];
        palette = o == null ? null : _decodeStream(o);
      }
      if (palette == null || palette.length < (hival + 1) * base.n) return null;
      return _Space(base.kind, base.n, palette);
    }
    return _colorSpace(inner, objs, depth + 1);
  }

  static String? _value(String dict, String key) {
    final i = dict.indexOf(RegExp('/$key\\b'));
    if (i < 0) return null;
    final rest = dict.substring(i + key.length + 1).trimLeft();
    if (rest.startsWith('[')) {
      var depth = 0;
      for (var j = 0; j < rest.length; j++) {
        if (rest[j] == '[') depth++;
        if (rest[j] == ']' && --depth == 0) return rest.substring(0, j + 1);
      }
      return null;
    }
    return RegExp(r'^(\d+\s+\d+\s+R|/[^\s/<>\[\]()]+)').firstMatch(rest)?.group(1);
  }

  static int _sample(Uint8List d, int rowStart, int i, int bpc) {
    if (bpc == 8) return d[rowStart + i];
    final bit = i * bpc, byte = d[rowStart + (bit >> 3)], shift = 8 - bpc - (bit & 7);
    return (byte >> shift) & ((1 << bpc) - 1);
  }

  static double _lum(String kind, List<double> v) => switch (kind) {
        'gray' => v[0],
        'rgb' => (v[0] * 299 + v[1] * 587 + v[2] * 114) / 1000,
        _ => 255 - math.min(255, (v[0] * 299 + v[1] * 587 + v[2] * 114) / 1000 + v[3]),
      };

  static GrayImage? _toGray(Uint8List data, int w, int h, int bpc, _Space sp) {
    final comps = sp.palette != null ? 1 : sp.n;
    final row = (w * comps * bpc / 8).ceil();
    if (data.length < row * h) return null;
    final max = (1 << bpc) - 1;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        double g;
        final pal = sp.palette;
        if (pal != null) {
          final o = _sample(data, y * row, x, bpc) * sp.n;
          g = o + sp.n <= pal.length ? _lum(sp.kind, [for (var c = 0; c < sp.n; c++) pal[o + c].toDouble()]) : 0;
        } else {
          g = _lum(sp.kind, [for (var c = 0; c < comps; c++) _sample(data, y * row, x * comps + c, bpc) * 255 / max]);
        }
        out[y * w + x] = g.round().clamp(0, 255);
      }
    }
    return GrayImage(w, h, out);
  }

  static GrayImage? _image(_PdfObj o, Map<int, _PdfObj> objs) {
    final w = _num(o.dict, 'Width') ?? 0, h = _num(o.dict, 'Height') ?? 0;
    final s = o.stream;
    if (w < 21 || h < 21 || w * h > 12000000 || s == null) return null;
    final f = _filters(o.dict);
    if (f.length == 1 && (f[0] == 'DCTDecode' || f[0] == 'DCT')) {
      final j = img.decodeJpg(s);
      return j == null ? null : GrayImage.from(j);
    }
    final mask = RegExp(r'/ImageMask\s+true').hasMatch(o.dict);
    final bpc = mask ? 1 : (_num(o.dict, 'BitsPerComponent') ?? 8);
    if (![1, 2, 4, 8].contains(bpc)) return null;
    final cs = _value(o.dict, 'ColorSpace');
    final sp = mask ? const _Space('gray', 1) : (cs == null ? null : _colorSpace(cs, objs));
    if (sp == null) return null;
    final data = _decodeStream(o, colors: sp.palette != null ? 1 : sp.n, bpc: bpc, columns: w);
    return data == null ? null : _toGray(data, w, h, bpc, sp);
  }

  static Map<int, _PdfObj> _objects(String text, Uint8List bytes) {
    final map = <int, _PdfObj>{};
    final re = RegExp(r'(\d+)\s+\d+\s+obj\b');
    var pos = 0;
    while (true) {
      final it = re.allMatches(text, pos).iterator;
      if (!it.moveNext()) break;
      final m = it.current;
      final start = m.end;
      final s = text.indexOf('stream', start), e = text.indexOf('endobj', start);
      if (e < 0) break;
      final id = int.parse(m.group(1)!);
      if (s >= 0 && s < e && RegExp(r'^stream\r?\n').hasMatch(text.substring(s, math.min(text.length, s + 8)))) {
        final dict = text.substring(start, s);
        final dataStart = s + (text[s + 6] == '\r' ? 8 : 7);
        final len = RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)').firstMatch(dict);
        var end = len == null ? -1 : dataStart + int.parse(len.group(1)!);
        if (end < dataStart || end > text.length || !RegExp(r'^\s*endstream').hasMatch(text.substring(end, math.min(text.length, end + 20)))) {
          end = text.indexOf('endstream', dataStart);
        }
        if (end < 0) break;
        map[id] = _PdfObj(dict, Uint8List.sublistView(bytes, dataStart, end));
        pos = math.max(end, start);
      } else {
        map[id] = _PdfObj(text.substring(start, e));
        pos = e;
      }
    }
    return map;
  }

  /// Links und Bilder aus einer PDF (wie scanPdf in web/lib/pdf-scan.ts)
  @visibleForTesting
  static ({List<String> uris, List<GrayImage> images}) scanPdf(Uint8List bytes) {
    if (bytes.length < 5 || latin1.decode(bytes.sublist(0, 5)) != '%PDF-') return (uris: const [], images: const []);
    final text = latin1.decode(bytes.length > 15000000 ? bytes.sublist(0, 15000000) : bytes);
    if (RegExp(r'/Encrypt\s').hasMatch(text)) return (uris: const [], images: const []);
    final uris = <String>{..._urisIn(text)};
    final objs = _objects(text, bytes);
    // Objekt-Streams: Link-Anmerkungen und Farbräume neuerer PDFs
    var inflated = 0;
    for (final o in objs.values.toList()) {
      if (o.stream == null || !RegExp(r'/Type\s*/ObjStm').hasMatch(o.dict) || inflated >= 20) continue;
      inflated++;
      final raw = _decodeStream(o);
      if (raw == null) continue;
      final t = latin1.decode(raw);
      uris.addAll(_urisIn(t));
      final n = _num(o.dict, 'N') ?? 0, first = _num(o.dict, 'First') ?? 0;
      if (first > t.length) continue;
      final head = t.substring(0, first).trim().split(RegExp(r'\s+')).map((x) => int.tryParse(x) ?? 0).toList();
      for (var i = 0; i < n && i * 2 + 1 < head.length; i++) {
        final from = first + head[i * 2 + 1];
        final to = i + 1 < n && i * 2 + 3 < head.length ? first + head[i * 2 + 3] : t.length;
        if (from > to || to > t.length) continue;
        objs.putIfAbsent(head[i * 2], () => _PdfObj(t.substring(from, to)));
      }
    }
    final images = <GrayImage>[];
    for (final o in objs.values) {
      if (images.length >= 6) break;
      if (o.stream != null && RegExp(r'/Subtype\s*/Image').hasMatch(o.dict)) {
        try {
          final g = _image(o, objs);
          if (g != null) images.add(g);
        } catch (_) {/* Bild unlesbar */}
      }
    }
    return (uris: uris.take(30).toList(), images: images);
  }
}

class _PdfObj {
  _PdfObj(this.dict, [this.stream]);
  final String dict;
  final Uint8List? stream;
}

class _Space {
  const _Space(this.kind, this.n, [this.palette]);
  final String kind;
  final int n;
  final Uint8List? palette;
}
