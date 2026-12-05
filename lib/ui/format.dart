import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../l10n/dates.dart';
import '../l10n/tr.dart';

DateWords get _w => dateWords[Tr.lang] ?? dateWords['en']!;

String _two(int v) => v.toString().padLeft(2, '0');
String _month(int m) => _w.months[m - 1];
String monthName(int m) => _w.monthsLong[m - 1];
String _wd(DateTime d) => _w.weekdays[d.weekday - 1];

/// „3. Okt.“ / „Oct 3“ / „3 ott“ – je Sprache
String dayMonth(DateTime d) {
  final w = _w;
  if (!w.dayFirst) return '${_month(d.month)} ${d.day}';
  return '${d.day}${w.dot ? '.' : ''} ${_month(d.month)}';
}

/// „Freitag, 30. Oktober“ / „Friday, October 30“ / „venerdì 30 ottobre“
String longDay(DateTime d) {
  final w = _w;
  final wd = w.weekdaysLong[d.weekday - 1];
  if (!w.dayFirst) return '$wd, ${monthName(d.month)} ${d.day}';
  return '$wd, ${d.day}${w.dot ? '.' : ''} ${monthName(d.month)}';
}

/// „3. Okt. 2026“ / „Oct 3, 2026“ – für Verlauf und Ablaufdaten
String dateLong(DateTime d) => _w.dayFirst ? '${dayMonth(d)} ${d.year}' : '${dayMonth(d)}, ${d.year}';

/// „3. Okt. 2026, 14:05“
String dateTimeLong(DateTime d) => '${dateLong(d)}, ${clockTime(d)}';

/// Zahlen-Datum je Sprache (03.10.24, 10/03/24, 2024-10-03 …)
String numericDate(DateTime d) {
  final w = _w;
  final y = '${d.year % 100}'.padLeft(2, '0');
  return switch (w.numeric) {
    'mdy' => '${_two(d.month)}${w.sep}${_two(d.day)}${w.sep}$y',
    'ymd' => '${d.year}${w.sep}${_two(d.month)}${w.sep}${_two(d.day)}',
    _ => '${_two(d.day)}${w.sep}${_two(d.month)}${w.sep}$y',
  };
}

/// Kompakte Datumsangabe für Listen: 14:05 · Gestern · Mo · 3. Okt. · 03.10.24
String shortDate(DateTime d, {DateTime? now}) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '${_two(d.hour)}:${_two(d.minute)}';
  if (diff == 1) return tr('Gestern');
  if (diff > 1 && diff < 7) return _wd(d);
  if (d.year == now.year) return dayMonth(d);
  return numericDate(d);
}

/// „heute um 18:00“, „morgen um 08:00“, „am Sa., 09:00“, „am 2. Nov., 08:00“
String snoozeLabel(DateTime d, {bool short = false, DateTime? now}) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
  final time = '${_two(d.hour)}:${_two(d.minute)}';
  final args = {'time': time, 'day': _wd(d), 'date': dayMonth(d)};
  if (diff == 0) return short ? tr('Heute {time}', args) : tr('heute um {time}', args);
  if (diff == 1) return short ? tr('Morgen {time}', args) : tr('morgen um {time}', args);
  if (diff < 7) return short ? tr('{day}. {time}', args) : tr('am {day}., {time}', args);
  return short ? dayMonth(d) : tr('am {date}, {time}', args);
}

/// "seit heute", "seit gestern", "seit 4 Tagen"
String waitingLabel(int days) => switch (days) {
      <= 0 => tr('seit heute'),
      1 => tr('seit gestern'),
      _ => tr('seit {n} Tagen', {'n': days}),
    };

IconData categoryIcon(MailCategory c) => switch (c) {
      MailCategory.people => Icons.people_alt_outlined,
      MailCategory.updates => Icons.receipt_long_outlined,
      MailCategory.newsletter => Icons.newspaper_outlined,
    };

/// Leerer Betreff → „(kein Betreff)“
String subjectOf(String subject) => subject.trim().isEmpty ? tr('(kein Betreff)') : subject;

String longDate(DateTime d) =>
    '${_wd(d)}, ${dayMonth(d)} ${d.year}, ${_two(d.hour)}:${_two(d.minute)}';

/// „Mi, 4. Nov. 2026“ (Kopf einer Mail, wie im Webmailer)
String dayWithYear(DateTime d) => '${_wd(d)}, ${dayMonth(d)} ${d.year}';

/// Kurzer Wochentag (0 = Montag)
String weekdayShort(int i) => _w.weekdays[i];

/// „November 2026“
String monthYear(DateTime d) => '${monthName(d.month)} ${d.year}';

/// „16:16“
String clockTime(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

String fileSize(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return tr('{v} KB', {'v': (bytes / 1024).toStringAsFixed(0)});
  if (bytes < 1024 * 1024 * 1024) return tr('{v} MB', {'v': (bytes / 1024 / 1024).toStringAsFixed(1)});
  return tr('{v} GB', {'v': (bytes / 1024 / 1024 / 1024).toStringAsFixed(1)});
}

/// Ebene eines Ordners für die Einrückung: „INBOX.Urlaub“ ist ein Hauptordner,
/// „INBOX.Urlaub.Curacao“ sein Unterordner (wie im Webmailer).
int folderDepth(String path) {
  final sep = path.contains('/') ? '/' : '.';
  final n = sep.allMatches(path).length;
  return path.toUpperCase().startsWith('INBOX$sep') ? n - 1 : n;
}

IconData folderIcon(FolderRole role) => switch (role) {
      FolderRole.inbox => Icons.inbox_outlined,
      FolderRole.sent => Icons.send_outlined,
      FolderRole.drafts => Icons.edit_note_outlined,
      FolderRole.trash => Icons.delete_outline,
      FolderRole.junk => Icons.report_gmailerrorred_outlined,
      FolderRole.archive => Icons.archive_outlined,
      FolderRole.other => Icons.folder_outlined,
    };

/// Avatar (abgerundetes Quadrat) mit Initialen und stabiler Farbe je Absender.
/// Runder Absender wie im Webmailer: Firmenlogo (über angaro.io/api/logo, ohne Kontakt zur fremden Seite)
/// oder farbige Initialen. Private Mail-Anbieter (Gmail, GMX …) bekommen kein Logo.
class SenderAvatar extends StatelessWidget {
  const SenderAvatar(this.address, {super.key, this.radius = 20, this.icon, this.photo, this.noLogo = false});

  /// Safety Check gelb/rot: kein Firmenlogo und kein fremdes Profilbild – gefälschte Mails tragen oft das echte Logo
  final bool noLogo;

  final Address address;

  /// Bild direkt aus dem Kontakt (auch ohne Mail-Adresse), z. B. in der Kontaktliste
  final Uint8List? photo;
  final double radius;

  /// Statt Initialen ein Symbol
  final IconData? icon;

  static const _palette = [
    Color(0xFF2E4A6B), Color(0xFFB4632C), Color(0xFF7A6A3A), Color(0xFF3D7A63),
    Color(0xFF8A4A6E), Color(0xFF5A5F9E), Color(0xFF9E4B3C), Color(0xFF4C6E8A),
  ];

  static const _freemail = {
    'gmail.com', 'googlemail.com', 'outlook.com', 'outlook.de', 'outlook.at', 'hotmail.com', 'hotmail.de', 'live.com', 'live.de',
    'live.at', 'msn.com', 'icloud.com', 'me.com', 'mac.com', 'yahoo.com', 'yahoo.de', 'ymail.com', 'aol.com', 'aol.de', 'gmx.at',
    'gmx.de', 'gmx.net', 'gmx.ch', 'gmx.com', 'web.de', 'freenet.de', 't-online.de', 'posteo.de', 'posteo.net', 'mailbox.org',
    'proton.me', 'protonmail.com', 'pm.me', 'tutanota.com', 'tuta.io', 'a1.net', 'aon.at', 'chello.at', 'kabsi.at', 'drei.at',
    'bluewin.ch', 'libero.it', 'virgilio.it', 'orange.fr', 'wanadoo.fr', 'free.fr', 'laposte.net', 'yandex.com', 'mail.ru',
    'zoho.com', 'fastmail.com', 'hey.com', 'arcor.de', 'online.de',
  };

  /// Firmen-Domain einer Adresse (ebay@members.ebay.de → ebay.de) oder null
  // Einmal übersetzte Muster – beim Scrollen baut jede neue Zeile ein Kontaktbild
  static final _reHost = RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$');
  static final _reSld = RegExp(r'\.(co|or|gv|ac|com|net|org|gov|edu|ne)\.[a-z]{2}$');
  static final _reWords = RegExp(r'[\s@._-]+');
  static final _reLetter = RegExp(r'\p{L}|\p{N}', unicode: true);

  static String? logoDomain(String email) {
    final host = email.split('@').last.trim().toLowerCase();
    if (!email.contains('@') || !_reHost.hasMatch(host)) return null;
    final parts = host.split('.');
    final keep = _reSld.hasMatch(host) ? 3 : 2;
    final domain = parts.sublist(parts.length - keep.clamp(1, parts.length)).join('.');
    if (_freemail.contains(domain) || _freemail.contains(host)) return null;
    return domain;
  }

  @override
  Widget build(BuildContext context) {
    final label = address.label.trim();
    final words = label.split(_reWords).where((w) => w.isNotEmpty).toList();
    // Erster Buchstabe je Wort (Emoji und Zeichen ohne Buchstaben überspringen)
    final letters = [
      for (final w in words)
        if (_reLetter.firstMatch(w) case final m?) m.group(0)!,
    ];
    final initials = letters.isEmpty ? '?' : letters.take(2).join().toUpperCase();
    // Eigener, über App-Starts stabiler Hash (String.hashCode ist das nicht garantiert).
    final hash = address.email.toLowerCase().codeUnits.fold<int>(7, (h, c) => (h * 31 + c) & 0x7fffffff);
    final color = _palette[hash % _palette.length];
    final size = radius * 2;
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: icon != null
          ? Icon(icon, color: Colors.white, size: radius)
          : Text(initials,
              style: TextStyle(color: Colors.white, fontSize: radius * 0.72, fontWeight: FontWeight.w700, letterSpacing: .3)),
    );
    final email = address.email.toLowerCase();
    // Eigenes Bild aus den Kontakten hat Vorrang vor allem anderen (auch vor Firmenlogos)
    final scope = AppScope.maybeRead(context);
    final photosOn = scope?.showContactPhotos ?? true;
    if (icon == null && photosOn && photo != null && photo!.isNotEmpty) {
      return _Ring(
          size: size,
          child: Image.memory(photo!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: (size * 3).round(),
              errorBuilder: (_, __, ___) => fallback));
    }
    if (icon == null && photosOn) {
      if (scope?.contactPhoto(email) case final photo?) {
        return _Ring(
            size: size,
            child: Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: (size * 3).round(),
                errorBuilder: (_, __, ___) => fallback));
      }
    }
    if (noLogo) return fallback;
    // Freigegebenes Profilbild eines anderen Angaro-Nutzers (nach dem Kontaktbild, vor Logos)
    if (icon == null) {
      if (SharedAvatars.instance.cached(email) case final shared?) {
        return _Ring(
            size: size,
            child: Image.memory(shared, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: (size * 3).round(),
                errorBuilder: (_, __, ___) => fallback));
      }
    }
    // Mails von Angaro: immer unser „A“
    if (email.endsWith('@angaro.io') || email.endsWith('.angaro.io')) {
      return _Ring(size: size, child: Image.asset('assets/brand/angaro-avatar.png', fit: BoxFit.cover));
    }
    final domain = icon == null && (AppScope.maybeRead(context)?.showLogos ?? true) ? logoDomain(email) : null;
    if (domain == null) return fallback;
    return _Logo(domain: domain, size: size, fallback: fallback);
  }
}

/// Lädt das Logo; zu kleine Bilder (Platzhalter des Servers) oder Fehler → Initialen.
/// Wie im Browser: auch SVG (BIMI-Logos, z. B. DHL) und ICO; einmal je Domain geladen.
class _Logo extends StatefulWidget {
  const _Logo({required this.domain, required this.size, required this.fallback});

  final String domain;
  final double size;
  final Widget fallback;

  static final _cache = <String, Future<_LogoData?>>{};

  /// Schon geladene Logos – sofort (im selben Frame) zeichnen. Ein FutureBuilder zeigt beim
  /// Neuaufbau einer Zeile (Scrollen) sonst einen Frame lang die Initialen → Logos blinken.
  static final _done = <String, _LogoData?>{};

  static Future<_LogoData?> load(String domain) => _cache.putIfAbsent(domain, () async {
        // Zuerst aus dem Speicher des Geräts (schnell, ohne Netz), sonst laden und für später ablegen
        final cached = await _readDisk(domain);
        _LogoData? d;
        if (cached != null) {
          d = cached.$1;
        } else {
          final r = await _limit(() => _fetch(domain));
          d = r == null ? null : await _toLogo(r);
          // „kein Logo“ nur speichern, wenn der Server geantwortet hat (nicht bei fehlendem Netz)
          if (r != null || _answered.contains(domain)) unawaited(_writeDisk(domain, r));
        }
        _done[domain] = d;
        return d;
      });

  /// Höchstens 3 Logos gleichzeitig aus dem Netz – sonst stauen sich beim ersten Öffnen dutzende Downloads
  static var _running = 0;
  static final _waiting = <Completer<void>>[];
  static Future<T> _limit<T>(Future<T> Function() run) async {
    if (_running >= 3) {
      final c = Completer<void>();
      _waiting.add(c);
      await c.future;
    }
    _running++;
    try {
      return await run();
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }

  /// Fertiges PNG (klein, zugeschnitten) → Bild. Das Dekodieren macht die Engine im Hintergrund.
  static Future<_LogoData?> _toLogo(_LogoBytes r) async {
    try {
      final codec = await ui.instantiateImageCodec(r.png);
      return _LogoData((await codec.getNextFrame()).image, Color(r.edge));
    } catch (_) {
      return null;
    }
  }

  // ---- Logo-Speicher auf dem Gerät: <Cache>/logos/<domain>.png + .json (Randfarbe, Zeitpunkt) ----
  // Gefundene Logos gelten 30 Tage, „kein Logo“ 7 Tage – danach wird neu geladen (Firmen ändern ihr Logo).
  static Future<Directory?>? _dir;
  static Future<Directory?> _logoDir() => _dir ??= () async {
        try {
          final base = await getApplicationCacheDirectory();
          final d = Directory('${base.path}/logos');
          await d.create(recursive: true);
          return d;
        } catch (_) {
          return null;
        }
      }();

  static final _answered = <String>{};

  static String _safe(String domain) => domain.replaceAll(RegExp(r'[^a-z0-9.-]'), '_');

  /// Treffer: (Logo oder null für „hat keines“); kein Treffer bzw. abgelaufen: null
  static Future<(_LogoData?,)?> _readDisk(String domain) async {
    try {
      final dir = await _logoDir();
      if (dir == null) return null;
      final meta = File('${dir.path}/${_safe(domain)}.json');
      if (!await meta.exists()) return null;
      final m = jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
      final at = DateTime.fromMillisecondsSinceEpoch((m['at'] as num?)?.toInt() ?? 0);
      final found = m['logo'] == true;
      // v2: SVG-Logos kommen jetzt als PNG vom Server – ältere Einträge neu laden (waren teils schwarz)
      if ((m['v'] as num?)?.toInt() != 2) return null;
      if (DateTime.now().difference(at) > Duration(days: found ? 30 : 7)) return null;
      if (!found) return (null,);
      final png = File('${dir.path}/${_safe(domain)}.png');
      if (!await png.exists()) return null;
      final d = await _toLogo(_LogoBytes(await png.readAsBytes(), (m['edge'] as num?)?.toInt() ?? 0));
      return d == null ? null : (d,);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDisk(String domain, _LogoBytes? r) async {
    try {
      final dir = await _logoDir();
      if (dir == null) return;
      final name = '${dir.path}/${_safe(domain)}';
      if (r != null) await File('$name.png').writeAsBytes(r.png, flush: true);
      await File('$name.json').writeAsString(jsonEncode({
        'v': 2,
        'at': DateTime.now().millisecondsSinceEpoch,
        'logo': r != null,
        if (r != null) 'edge': r.edge,
      }));
    } catch (_) {}
  }

  /// Die SVG-Bibliothek hängt an fehlerhafte SVGs eine zweite, unbehandelte Future (Cache-Aufräumen),
  /// die sonst als App-Fehler gemeldet würde. Hier gekapselt: Fehler landen nur beim Aufrufer.
  static Future<T> _quiet<T>(Future<T> Function() run) {
    final done = Completer<T>();
    runZonedGuarded(() {
      run().then(done.complete, onError: (Object e, StackTrace s) {
        if (!done.isCompleted) done.completeError(e, s);
      });
    }, (e, s) {
      if (!done.isCompleted) done.completeError(e, s);
    });
    return done.future;
  }

  /// Lädt das Logo und bereitet es auf. Dekodieren, Verkleinern, Zuschneiden, Randfarbe und PNG
  /// laufen in einem eigenen Isolate – der Haupt-Thread (Scrollen) bleibt frei.
  static Future<_LogoBytes?> _fetch(String domain) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse('https://angaro.io/api/logo/$domain'));
      final res = await req.close().timeout(const Duration(seconds: 15));
      _answered.add(domain); // Server hat geantwortet – „kein Logo“ darf gespeichert werden
      if (res.statusCode != 200) return null;
      final bytes = await consolidateHttpClientResponseBytes(res);
      if (bytes.length < 40) return null;
      final type = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      final head = utf8.decode(bytes.sublist(0, math.min(400, bytes.length)), allowMalformed: true).trimLeft().toLowerCase();
      final svg = type.contains('svg') || head.startsWith('<svg') || (head.startsWith('<?xml') && head.contains('<svg'));
      if (!svg) return await compute(_prepareLogo, _LogoInput(bytes: bytes));
      // SVG braucht die Grafik-Engine: einmal auf 128 px zeichnen, die Pixel dann im Isolate weiter
      final info = await _quiet(() => vg.loadPicture(SvgBytesLoader(bytes), null));
      const n = 128.0;
      final s = info.size;
      if (s.width <= 0 || s.height <= 0) return null;
      final scale = math.min(n / s.width, n / s.height);
      final rec = ui.PictureRecorder();
      Canvas(rec)
        ..translate((n - s.width * scale) / 2, (n - s.height * scale) / 2)
        ..scale(scale)
        ..drawPicture(info.picture);
      info.picture.dispose();
      final pic = await rec.endRecording().toImage(n.toInt(), n.toInt());
      final raw = await pic.toByteData(format: ui.ImageByteFormat.rawRgba);
      pic.dispose();
      if (raw == null) return null;
      return await compute(_prepareLogo, _LogoInput(rgba: raw.buffer.asUint8List(), w: n.toInt(), h: n.toInt()));
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  @override
  State<_Logo> createState() => _LogoState();
}

class _LogoBytes {
  const _LogoBytes(this.png, this.edge);
  final Uint8List png;
  final int edge; // ARGB, 0 = durchsichtig (keine eigene Fläche)
}

class _LogoInput {
  const _LogoInput({this.bytes, this.rgba, this.w = 0, this.h = 0});
  final Uint8List? bytes; // Rasterdatei (PNG, ICO, JPG …)
  final Uint8List? rgba; // bereits gezeichnete SVG-Pixel
  final int w, h;
}

/// Läuft im Isolate: dekodieren, auf max. 128 px verkleinern, leere Ränder abschneiden (quadratisch),
/// Randfarbe eckiger Logos bestimmen und als kleines PNG zurückgeben.
_LogoBytes? _prepareLogo(_LogoInput input) {
  try {
    img.Image? im;
    if (input.rgba != null) {
      im = img.Image.fromBytes(width: input.w, height: input.h, bytes: input.rgba!.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
    } else {
      final dec = img.decodeImage(input.bytes!);
      if (dec == null) return null;
      // größtes Bild einer ICO-Datei ist schon gewählt; nur das erste Bild animierter Formate
      im = dec.frames.isNotEmpty ? dec.frames.first : dec;
    }
    im = im.convert(numChannels: 4);
    if (im.width < 8) return null;
    if (im.width > 128 || im.height > 128) {
      im = im.width >= im.height
          ? img.copyResize(im, width: 128, interpolation: img.Interpolation.average)
          : img.copyResize(im, height: 128, interpolation: img.Interpolation.average);
    }
    im = _trimLogo(im);
    return _LogoBytes(img.encodePng(im, level: 3), _edgeOf(im));
  } catch (_) {
    return null;
  }
}

/// Leere Ränder (durchsichtig oder weiß) abschneiden, damit das Logo den Kreis füllt. Ergebnis quadratisch.
img.Image _trimLogo(img.Image im) {
  final w = im.width, h = im.height;
  bool empty(int x, int y) {
    final p = im.getPixel(x, y);
    final a = p.a.toInt();
    if (a < 24) return true;
    return a > 230 && p.r > 244 && p.g > 244 && p.b > 244;
  }
  var x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (empty(x, y)) continue;
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
    }
  }
  if (x1 < 0) return im;
  final bw = x1 - x0 + 1, bh = y1 - y0 + 1;
  if (bw >= w - 2 && bh >= h - 2) return im;
  final side = math.max(bw, bh);
  final out = img.Image(width: side, height: side, numChannels: 4);
  img.compositeImage(out, img.copyCrop(im, x: x0, y: y0, width: bw, height: bh),
      dstX: (side - bw) ~/ 2, dstY: (side - bh) ~/ 2, blend: img.BlendMode.direct);
  return out;
}

/// Eckiges Logo mit eigener Fläche? Dann ARGB dieser Farbe, sonst 0. Geprüft entlang der Kanten.
int _edgeOf(img.Image im) {
  final w = im.width, h = im.height;
  if (w < 4 || h < 4) return 0;
  final pts = <List<int>>[];
  List<int> at(int x, int y) {
    final p = im.getPixel(x, y);
    return [p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt()];
  }
  for (final f in [.3, .5, .7]) {
    final x = (w * f).round().clamp(0, w - 1), y = (h * f).round().clamp(0, h - 1);
    pts..add(at(x, 1))..add(at(x, h - 2))..add(at(1, y))..add(at(w - 2, y));
  }
  if (pts.any((p) => p[3] < 230)) return 0;
  final avg = [for (var k = 0; k < 3; k++) pts.fold<int>(0, (s, p) => s + p[k]) ~/ pts.length];
  if (pts.any((p) => [0, 1, 2].any((k) => (p[k] - avg[k]).abs() > 28))) return 0;
  return 0xFF000000 | (avg[0] << 16) | (avg[1] << 8) | avg[2];
}

class _LogoData {
  const _LogoData(this.image, this.edge);

  final ui.Image image;

  /// Hintergrundfarbe eckiger Logos (transparent = keine eigene Fläche)
  final Color edge;
}

class _LogoState extends State<_Logo> {
  late Future<_LogoData?> _data = _Logo.load(widget.domain);

  @override
  void didUpdateWidget(_Logo old) {
    super.didUpdateWidget(old);
    if (old.domain != widget.domain) _data = _Logo.load(widget.domain);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_LogoData?>(
        future: _data,
        initialData: _Logo._done[widget.domain],
        builder: (context, snap) {
          final d = snap.data ?? _Logo._done[widget.domain];
          if (d == null) return widget.fallback;
          final tile = d.edge != Colors.transparent;
          return _Ring(
            size: widget.size,
            color: tile ? d.edge : Colors.white,
            border: !tile,
            // Logo füllt den Kreis: farbige Kacheln randlos, freigestellte Logos mit schmalem Rand
            child: Padding(
              padding: EdgeInsets.all(widget.size * (tile ? 0 : .14)),
              child: RawImage(image: d.image, fit: tile ? BoxFit.cover : BoxFit.contain, filterQuality: FilterQuality.medium),
            ),
          );
        },
      );
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, required this.child, this.color = Colors.white, this.border = true});

  final double size;
  final Widget child;
  final Color color;
  final bool border;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: border ? Border.all(color: const Color(0xFF13233A).withValues(alpha: .10)) : null,
        ),
        child: child,
      );
}
