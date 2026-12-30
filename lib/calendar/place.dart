// Ort, Karte und Wetter für Termine – über angaro.io (OpenStreetMap, Open-Meteo), ohne Schlüssel.
// Die fremden Dienste sehen nur angaro.io, nie das Gerät.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/tr.dart';
import '../ui/style.dart';

const _base = 'https://angaro.io/api/place';

class Place {
  const Place(this.label, this.lat, this.lon);

  final String label;
  final double lat;
  final double lon;
}

class Weather {
  const Weather(this.temp, this.code);

  final int temp;
  final int code;

  /// WMO-Wettercode → Symbol (wie im Webmailer)
  String get icon {
    if (code == 0) return '☀️';
    if (code <= 2) return '⛅';
    if (code == 3) return '☁️';
    if (code == 45 || code == 48) return '🌫️';
    if (code >= 51 && code <= 57) return '🌦️';
    if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return '🌧️';
    if ((code >= 71 && code <= 77) || code == 85 || code == 86) return '🌨️';
    if (code >= 95) return '⛈️';
    return '☁️';
  }
}

/// Ort sieht wie ein Link aus (Online-Termin) → keine Karte
bool isLinkLocation(String s) => RegExp(r'^(https?://|www\.)', caseSensitive: false).hasMatch(s.trim());

class PlaceService {
  PlaceService._();

  static final _geo = <String, Future<List<Place>>>{};
  static final _wx = <String, Future<Weather?>>{};

  static Future<Object?> _get(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Orte zu einem Text (höchstens 5)
  static Future<List<Place>> search(String q) {
    final t = q.trim();
    if (t.length < 2 || isLinkLocation(t)) return Future.value(const []);
    final key = '${Tr.lang}|${t.toLowerCase()}';
    final f = _geo[key] ??= _get(Uri.parse('$_base?q=${Uri.encodeQueryComponent(t)}&lang=${Tr.lang}')).then((j) => [
          if (j is List)
            for (final x in j)
              if (x is Map && x['lat'] is num && x['lon'] is num)
                Place('${x['label']}', (x['lat'] as num).toDouble(), (x['lon'] as num).toDouble()),
        ]);
    // Fehler nicht dauerhaft merken
    f.then((v) {
      if (v.isEmpty) _geo.remove(key);
    });
    return f;
  }

  /// Wetter zum Zeitpunkt [at] (nur in den nächsten gut 15 Tagen)
  static Future<Weather?> weather(Place p, DateTime at) {
    final now = DateTime.now();
    if (at.isBefore(now.subtract(const Duration(hours: 3))) || at.isAfter(now.add(const Duration(days: 15)))) {
      return Future.value(null);
    }
    final key = '${p.lat.toStringAsFixed(2)},${p.lon.toStringAsFixed(2)},${at.millisecondsSinceEpoch ~/ 3600000}';
    return _wx[key] ??= _get(Uri.parse('$_base?weather=1&lat=${p.lat}&lon=${p.lon}&at=${at.millisecondsSinceEpoch}')).then((j) =>
        j is Map && j['temp'] is num && j['code'] is num ? Weather((j['temp'] as num).round(), (j['code'] as num).toInt()) : null);
  }

  /// In der Karten-App öffnen (Apple Karten am iPhone/Mac, sonst Google Maps im Browser bzw. der App)
  static Future<void> openMaps(Place p, String label) {
    final q = Uri.encodeQueryComponent(label);
    final url = Platform.isIOS || Platform.isMacOS
        ? 'https://maps.apple.com/?q=$q&ll=${p.lat},${p.lon}'
        : 'https://www.google.com/maps/search/?api=1&query=${p.lat},${p.lon}';
    return launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

/// Kleine Karte (OpenStreetMap-Kacheln über angaro.io) mit Markierung in der Mitte; Tippen öffnet Karten.
class PlaceMap extends StatelessWidget {
  const PlaceMap({super.key, required this.place, required this.label, this.height = 150});

  final Place place;
  final String label;
  final double height;

  static const _z = 15, _tile = 256.0;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    final n = math.pow(2, _z).toDouble();
    final xf = (place.lon + 180) / 360 * n;
    final r = place.lat * math.pi / 180;
    final yf = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : 320.0;
      // Pixel des Ortes in der Welt; sichtbarer Ausschnitt mittig darum
      final px = xf * _tile, py = yf * _tile;
      final left = px - w / 2, top = py - height / 2;
      final x0 = (left / _tile).floor(), x1 = ((left + w) / _tile).floor();
      final y0 = (top / _tile).floor(), y1 = ((top + height) / _tile).floor();
      return Semantics(
        button: true,
        label: tr('In Karten öffnen'),
        child: MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
          onTap: () => PlaceService.openMaps(place, label),
          child: Container(
            height: height,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: a.border), color: a.chip),
            child: Stack(children: [
              for (var x = x0; x <= x1; x++)
                for (var y = y0; y <= y1; y++)
                  Positioned(
                    left: x * _tile - left,
                    top: y * _tile - top,
                    width: _tile,
                    height: _tile,
                    child: Image.network('$_base?tile=$_z/${x % n.toInt()}/$y',
                        fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox()),
                  ),
              // Markierung
              Positioned(
                left: w / 2 - 15,
                top: height / 2 - 36,
                child: Icon(Icons.location_on_rounded, size: 36, color: a.accent, shadows: const [Shadow(blurRadius: 6, color: Colors.black38)]),
              ),
              // Pflicht-Hinweis der Kartendaten
              Positioned(
                right: 4,
                bottom: 3,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .8), borderRadius: BorderRadius.circular(4)),
                  child: const Text('© OpenStreetMap', style: TextStyle(fontSize: 9, color: Color(0xFF333333))),
                ),
              ),
            ]),
          ),
        )),
      );
    });
  }
}

/// Ort eines Termins: Karte und – wenn bald – das vorhergesagte Wetter zum Beginn am Ort.
class EventPlace extends StatelessWidget {
  const EventPlace({super.key, required this.location, required this.start, this.allDay = false});

  final String location;
  final DateTime start;
  final bool allDay;

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    if (location.trim().isEmpty || isLinkLocation(location)) return const SizedBox.shrink();
    return FutureBuilder<List<Place>>(
      future: PlaceService.search(location),
      builder: (context, snap) {
        final p = snap.data?.firstOrNull;
        if (p == null) return const SizedBox.shrink();
        // ganztägig: Wetter zur Mittagszeit
        final at = allDay ? DateTime(start.year, start.month, start.day, 12) : start;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PlaceMap(place: p, label: location),
            FutureBuilder<Weather?>(
              future: PlaceService.weather(p, at),
              builder: (context, w) {
                final x = w.data;
                if (x == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Text(x.icon, style: const TextStyle(fontSize: 22)),
                    const SizedBox(width: 8),
                    Text('${x.temp} °C', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: a.text)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(allDay ? tr('Vorhersage für den Tag am Ort') : tr('Vorhersage zum Beginn am Ort'),
                          style: TextStyle(color: a.sub, fontSize: 13)),
                    ),
                  ]),
                );
              },
            ),
          ]),
        );
      },
    );
  }
}

/// Eingabe „Ort oder Link“ mit Vorschlägen aus OpenStreetMap
class PlaceField extends StatefulWidget {
  const PlaceField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  State<PlaceField> createState() => _PlaceFieldState();
}

class _PlaceFieldState extends State<PlaceField> {
  final _focus = FocusNode();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    super.dispose();
  }

  Future<Iterable<Place>> _options(TextEditingValue v) {
    _debounce?.cancel();
    final q = v.text.trim();
    if (q.length < 3 || isLinkLocation(q)) return Future.value(const []);
    final done = Completer<Iterable<Place>>();
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final r = await PlaceService.search(q);
      if (!done.isCompleted) done.complete(r);
    });
    return done.future;
  }

  @override
  Widget build(BuildContext context) {
    final a = AngaroColors.of(context);
    return RawAutocomplete<Place>(
      textEditingController: widget.controller,
      focusNode: _focus,
      displayStringForOption: (p) => p.label,
      optionsBuilder: _options,
      fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
        controller: controller,
        focusNode: focus,
        decoration: InputDecoration(prefixIcon: Icon(Icons.place_outlined, color: a.sub, size: 20)),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          color: a.pane,
          elevation: 10,
          shadowColor: Colors.black38,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: a.border)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
            child: ListView(padding: const EdgeInsets.all(6), shrinkWrap: true, children: [
              for (final p in options)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelected(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    child: Row(children: [
                      Icon(Icons.place_outlined, size: 18, color: a.accent),
                      const SizedBox(width: 8),
                      Expanded(child: Text(p.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.text, fontSize: 14))),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
