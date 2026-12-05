import 'dart:convert';

/// Paketverfolgung: Sendungsnummer und Versanddienst aus Versandmails erkennen und den Link zur
/// Sendungsverfolgung des Versanddienstes bauen. Erkannt wird zuerst über Verfolgungs-Links in der Mail
/// (am zuverlässigsten), dann über typische Nummernformate – ohne Link nur in Mails mit Versand-Bezug.
/// Es wird nichts an Dritte geschickt – der Link öffnet erst beim Antippen die Seite des Versanddienstes.
class Parcel {
  const Parcel({required this.carrier, required this.number, required this.url});

  /// Anzeigename des Versanddienstes (z. B. „DHL“, „Österreichische Post“)
  final String carrier;
  final String number;
  final String url;

  @override
  bool operator ==(Object other) => other is Parcel && other.carrier == carrier && other.number == number;
  @override
  int get hashCode => Object.hash(carrier, number);
}

class Parcels {
  Parcels._();

  static String _dhl(String n) => 'https://www.dhl.de/de/privatkunden/pakete-empfangen/verfolgen.html?piececode=$n';
  static String _post(String n) => 'https://www.post.at/s/sendungsdetails?snr=$n';
  static String _dpd(String n) => 'https://tracking.dpd.de/status/de_DE/parcel/$n';
  // DPD Österreich: österreichische Pakete findet dpd.de nicht
  static String _dpdAt(String n) => 'https://www.mydpd.at/?f=parcel.load&p=$n';
  static String _gls(String n) => 'https://gls-group.com/track/$n';
  static String _ups(String n) => 'https://www.ups.com/track?tracknum=$n';
  static String _hermes(String n) => 'https://www.myhermes.de/empfangen/sendungsverfolgung/sendungsinformation#$n';
  static String _fedex(String n) => 'https://www.fedex.com/fedextrack/?trknbr=$n';
  static String _swiss(String n) => 'https://service.post.ch/ekp-web/ui/entry/search/$n';
  static String _amazonTba(String n) => 'https://track.amazon.com/tracking/$n';

  // Amazon: Versandmails verlinken die Lieferverfolgung mit der Bestellnummer (oft URL-kodiert in einem Weiterleitungs-Link)
  static final _amazonLink = RegExp(
      r'amazon\.(de|at|com|co\.uk|fr|it|es|nl|pl|se|com\.be|com\.tr)/[^"\s<>]*?(?:progress-tracker|ship-track)[^"\s<>]*?orderI[dD]=(\d{3}-\d{7}-\d{7})',
      caseSensitive: false);
  // Amazon Logistics: TBA + 12 Ziffern
  static final _amazonTbaNr = RegExp(r'\bTBA\d{12}\b');

  /// Verfolgungs-Links bekannter Versanddienste: Muster mit der Nummer → (Name, Verfolgungs-Link)
  static final _links = <(RegExp, String, String Function(String))>[
    (RegExp(r'dhl\.(?:de|com|at)[^"\s]*?(?:piececode|idc|tracking-id|trackingnumber|AWB)=([A-Z0-9]{8,35})', caseSensitive: false), 'DHL', _dhl),
    (RegExp(r'post\.at/[^"\s]*?(?:snr|sendungsnummer)=([A-Z0-9]{8,35})', caseSensitive: false), 'Österreichische Post', _post),
    (RegExp(r'dpd\.at/[^"\s]*?(?:parcel/|parcelNumber=|query=|pknr=|[?&]p=)([0-9]{10,28})', caseSensitive: false), 'DPD', _dpdAt),
    (RegExp(r'dpd\.(?:de|com)/[^"\s]*?(?:parcel/|parcelNumber=|query=|pknr=)([0-9]{10,28})', caseSensitive: false), 'DPD', _dpd),
    (RegExp(r'gls-(?:group|pakete)\.(?:eu|com|de|at)/[^"\s]*?(?:match=|track/|txtRefNo=)([A-Z0-9]{8,20})', caseSensitive: false), 'GLS', _gls),
    (RegExp(r'ups\.com/[^"\s]*?(?:tracknum|InquiryNumber1|trackNums)=(1Z[0-9A-Z]{16})', caseSensitive: false), 'UPS', _ups),
    (RegExp(r'(?:myhermes|hermesworld)\.[a-z.]+/[^"\s]*?(?:#|shipmentID=|sendungsnummer=)([A-Z0-9]{10,22})', caseSensitive: false), 'Hermes', _hermes),
    (RegExp(r'fedex\.com/[^"\s]*?(?:trknbr|tracknumbers)=([0-9]{12,15})', caseSensitive: false), 'FedEx', _fedex),
    (RegExp(r'post\.ch/[^"\s]*?(?:search/|formattedParcelCodes=)([A-Z0-9.]{10,30})', caseSensitive: false), 'Schweizerische Post', _swiss),
  ];

  static final _shipping = RegExp(
      r'versand|versendet|verschickt|unterwegs|zustell|sendung|paket|lieferung|shipped|shipping|dispatch|delivery|delivered|tracking|parcel|package|spedi|expédi|livraison|colis|envío|enviado|entrega|encomenda|wysyłk|przesyłk|zásilk|kargo|verzonden|bezorg|leverans|forsendelse|levering|посилк|відправ|доставк',
      caseSensitive: false);
  static final _ups1z = RegExp(r'\b1Z[0-9A-Z]{16}\b');
  static final _dhlJjd = RegExp(r'\bJJD\d{18,20}\b');
  static final _dhl00340 = RegExp(r'\b00340\d{15}\b');
  // Weltpost-Format (z. B. RR123456789AT): Ländercode am Ende bestimmt den Versanddienst
  static final _upu = RegExp(r'\b([A-Z]{2})(\d{9})(AT|DE|CH)\b');
  // „Sendungsnummer: 123…“ – Nummer neben einem Schlüsselwort; Versanddienst aus Absender bzw. Text
  static final _keyed = RegExp(
      r'(?:sendungs(?:nummer|nr\.?)|tracking[- ]?(?:nummer|number|nr\.?|id|code)|paketnummer|paket-nr\.?|sendungscode|numéro de suivi|numero di (?:tracciamento|spedizione)|número de seguimiento|track(?:ing)?[- ]?no\.?|numer przesyłki|takip numarası|forsendelsesnummer|kollinummer|zendingnummer|trackingnummer)\s*[:#]?\s*([A-Z0-9]{10,28})\b',
      caseSensitive: false);

  // Link-Texte wie „Sendungsverfolgung“ in allen Sprachen – der Link führt direkt zur Verfolgung
  static final _trackLabel = RegExp(
      r'sendungsverfolgung|sendung verfolgen|verfolgen sie ihre? (?:paket|sendung|bestellung|lieferung)|paket verfolgen|lieferung verfolgen|bestellung verfolgen|zur sendungsverfolgung|track (?:your |my )?(?:package|parcel|shipment|order|delivery)|tracking (?:link|page)|^\s*track(?:ing)?\s*$|suivre (?:mon |votre )?(?:colis|commande|envoi)|suivi (?:du |de )?colis|traccia (?:il )?(?:pacco|ordine|spedizione)|segui (?:il )?pacco|seguimiento|seguir (?:el )?(?:pedido|envío|paquete)|rastrear|acompanhar (?:a )?encomenda|śledź (?:przesyłkę|paczkę)|śledzenie przesyłki|kargo(?:mu)? takip|kargonu takip|volg (?:je |uw )?(?:pakket|zending|bestelling)|track & trace|spåra (?:paket|försändelse|leverans)|spor (?:pakke|forsendelse)|sledovat zásilku|sledování zásilky|відстежити (?:посилку|замовлення)',
      caseSensitive: false);
  static final _anchor = RegExp(r'<a\b[^>]*?href\s*=\s*["\x27](https?://[^"\x27\s>]+)["\x27][^>]*>([\s\S]{0,400}?)</a>', caseSensitive: false);

  // Versanddienst aus der Adresse eines Verfolgungs-Links
  static const _hosts = <(String, String)>[
    ('dhl.', 'DHL'), ('deutschepost.', 'Deutsche Post'), ('post.at', 'Österreichische Post'), ('dpd.', 'DPD'), ('gls-', 'GLS'),
    ('gls.', 'GLS'), ('ups.com', 'UPS'), ('hermes', 'Hermes'), ('fedex.', 'FedEx'), ('post.ch', 'Schweizerische Post'),
    ('amazon.', 'Amazon'), ('postnl.', 'PostNL'), ('laposte.', 'La Poste'), ('colissimo.', 'Colissimo'), ('chronopost.', 'Chronopost'),
    ('poste.it', 'Poste Italiane'), ('brt.it', 'BRT'), ('correos.', 'Correos'), ('ctt.pt', 'CTT'), ('inpost.', 'InPost'),
    ('tnt.', 'TNT'), ('royalmail.', 'Royal Mail'), ('evri.', 'Evri'), ('postnord.', 'PostNord'), ('bring.', 'Bring'),
    ('ppl.cz', 'PPL'), ('postaonline.cz', 'Česká pošta'), ('novaposhta.', 'Nova Poshta'), ('yurticikargo.', 'Yurtiçi Kargo'), ('arascargo.', 'Aras Kargo'),
  ];

  static String? _hostCarrier(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    for (final (h, name) in _hosts) {
      if (host.contains(h)) return name;
    }
    return null;
  }

  /// Nummer aus dem Link (Abfrage oder Pfad): 10–35 Zeichen mit mindestens 6 Ziffern
  static String _numberIn(String url) {
    final u = Uri.decodeFull(url);
    for (final m in RegExp(r'[A-Z0-9]{10,35}', caseSensitive: false).allMatches(u.contains('?') ? u.substring(u.indexOf('?')) + u : u)) {
      final n = m[0]!.toUpperCase();
      if (RegExp(r'\d{6}').hasMatch(n) && !RegExp(r'^\d{13}$').hasMatch(n) || RegExp(r'^(?:1Z|JJD|TBA|00340)').hasMatch(n)) return n;
    }
    return '';
  }

  /// Sendungen in einer Mail (höchstens 3). [text] = Klartext, [html] = HTML der Mail, [from] = Absender.
  static List<Parcel> detect({String? subject, String? text, String? html, String? from}) {
    final out = <Parcel>[];
    void add(Parcel p) {
      if (!out.any((o) => o.number == p.number) && out.length < 3) out.add(p);
    }

    final src = html ?? '';
    // &amp; in Links wie & behandeln (sonst greifen Muster wie „&p=“ nicht)
    final scan = _unwrap(src.length > 300000 ? src.substring(0, 300000) : src).replaceAll('&amp;', '&');
    for (final (re, name, url) in _links) {
      for (final m in re.allMatches(scan)) {
        final n = m[1]!.toUpperCase();
        add(Parcel(carrier: name, number: n, url: url(n)));
      }
    }
    final decoded = scan.replaceAll('%3D', '=').replaceAll('%3d', '=').replaceAll('%26', '&').replaceAll('%2F', '/').replaceAll('%2f', '/').replaceAll('%3F', '?').replaceAll('%3f', '?');
    for (final m in _amazonLink.allMatches(decoded)) {
      final n = m[2]!;
      add(Parcel(carrier: 'Amazon', number: n, url: 'https://www.amazon.${m[1]!.toLowerCase()}/gp/your-account/order-details?orderID=$n'));
    }
    final body = [subject ?? '', text ?? (src.isEmpty ? '' : _strip(scan))].join('\n');
    final t = body.length > 60000 ? body.substring(0, 60000) : body;
    // Direkter Link zum Versanddienst mit Nummer: eindeutig
    if (out.isNotEmpty) return out;
    // Nummern nur in Versandmails suchen (sonst Fehltreffer in Rechnungen u. Ä.) – danach hat der Verfolgungs-Link aus der Mail Vorrang
    if (!_shipping.hasMatch(t)) {
      final l = _labelLink(scan, from, t, null);
      return l == null ? out : [l];
    }
    for (final m in _ups1z.allMatches(t)) {
      add(Parcel(carrier: 'UPS', number: m[0]!, url: _ups(m[0]!)));
    }
    for (final m in [..._dhlJjd.allMatches(t), ..._dhl00340.allMatches(t)]) {
      add(Parcel(carrier: 'DHL', number: m[0]!, url: _dhl(m[0]!)));
    }
    for (final m in _amazonTbaNr.allMatches(t)) {
      add(Parcel(carrier: 'Amazon', number: m[0]!, url: _amazonTba(m[0]!)));
    }
    for (final m in _upu.allMatches(t)) {
      final n = m[0]!;
      final c = m[3]!;
      add(c == 'AT'
          ? Parcel(carrier: 'Österreichische Post', number: n, url: _post(n))
          : c == 'CH'
              ? Parcel(carrier: 'Schweizerische Post', number: n, url: _swiss(n))
              : Parcel(carrier: 'DHL', number: n, url: _dhl(n)));
    }
    if (out.isEmpty) {
      final carrier = _carrierHint('${from ?? ''} $t');
      if (carrier != null) {
        for (final m in _keyed.allMatches(t)) {
          final n = m[1]!.toUpperCase();
          // ohne Ziffernfolge (z. B. „TRACKINGNUMMER“) ist es keine Nummer
          if (!RegExp(r'\d{6}').hasMatch(n)) continue;
          add(Parcel(carrier: carrier.$1, number: n, url: carrier.$2(n)));
        }
      }
    }
    // Der Link „Sendungsverfolgung“ (oder die verlinkte Nummer) aus der Mail hat Vorrang vor erratenen Nummern:
    // z. B. ein DHL-Paket, das die Österreichische Post zustellt
    final l = _labelLink(scan, from, t, out.isEmpty ? null : out.first);
    return l == null ? out : [l];
  }

  /// Link mit Text wie „Sendungsverfolgung“ oder die verlinkte Sendungsnummer.
  /// Dienst: aus der Link-Adresse, sonst aus der Absender-Domain (z. B. post.at), sonst aus der erkannten Nummer bzw. dem Text.
  static Parcel? _labelLink(String scan, String? from, String t, Parcel? guess) {
    final domain = RegExp(r'@([\w.-]+)').firstMatch(from ?? '')?[1];
    final sender = domain == null ? null : _hostCarrier('https://$domain');
    for (final m in _anchor.allMatches(scan)) {
      final label = _strip(m[2]!).trim();
      var url = m[1]!.replaceAll('&amp;', '&');
      final target = RegExp(r'<a href="([^"]+)">').firstMatch(_unwrap(url).substring(url.length));
      if (target != null) url = target[1]!;
      final host = _hostCarrier(url);
      final isNumber = RegExp(r'^[A-Z0-9]{10,35}$', caseSensitive: false).hasMatch(label) &&
          RegExp(r'\d{6}').hasMatch(label) &&
          (host != null || sender != null);
      if (label.isEmpty || label.length > 60 || !(isNumber || _trackLabel.hasMatch(label))) continue;
      final carrier = host ?? sender ?? guess?.carrier ?? _carrierHint('${from ?? ''} $t')?.$1 ?? '';
      var n = isNumber ? label.toUpperCase() : (host != null ? _numberIn(url) : '');
      if (n.isEmpty) n = guess?.number ?? '';
      if (n.isEmpty) {
        final k = _keyed.firstMatch(t);
        if (k != null && RegExp(r'\d{6}').hasMatch(k[1]!)) n = k[1]!.toUpperCase();
      }
      return Parcel(carrier: carrier, number: n, url: url);
    }
    return null;
  }

  // Österreich: Absender mit .at oder Hinweis auf dpd.at
  static bool _at(String l) => l.contains('dpd.at') || RegExp(r'^\S*@\S+\.at\b').hasMatch(l.trim());

  /// Versanddienst aus Absender oder Text erraten (nur für Nummern neben einem Schlüsselwort)
  static (String, String Function(String))? _carrierHint(String s) {
    final l = s.toLowerCase();
    if (RegExp(r'\bdhl\b').hasMatch(l)) return ('DHL', _dhl);
    if (l.contains('post.at') || l.contains('österreichische post') || l.contains('oesterreichische post')) return ('Österreichische Post', _post);
    if (RegExp(r'\bdpd\b').hasMatch(l)) return ('DPD', _at(l) ? _dpdAt : _dpd);
    if (RegExp(r'\bgls\b').hasMatch(l)) return ('GLS', _gls);
    if (RegExp(r'\bhermes\b').hasMatch(l)) return ('Hermes', _hermes);
    if (RegExp(r'\bups\b').hasMatch(l)) return ('UPS', _ups);
    if (RegExp(r'\bfedex\b').hasMatch(l)) return ('FedEx', _fedex);
    if (l.contains('post.ch') || l.contains('schweizerische post')) return ('Schweizerische Post', _swiss);
    return null;
  }

  /// Weiterleitungs-Links von Newsletter-Diensten (z. B. Mailjet) tragen das Ziel Base64-kodiert im Pfad
  /// („aHR0c…“ = „http…“): das Ziel wird als eigener Link angehängt, damit die Muster es finden.
  static String _unwrap(String html) {
    final extra = StringBuffer();
    for (final m in RegExp(r'aHR0c[A-Za-z0-9_\-+/]{12,}={0,2}').allMatches(html)) {
      try {
        final raw = m[0]!.replaceAll('-', '+').replaceAll('_', '/');
        final target = utf8.decode(base64.decode(base64.normalize(raw)), allowMalformed: true);
        if (RegExp(r'^https?://[^\s"<>]+$').hasMatch(target)) extra.write('<a href="$target">→</a>');
      } catch (_) {}
    }
    return extra.isEmpty ? html : '$html$extra';
  }

  static String _strip(String html) => html
      .replaceAll(RegExp(r'<(style|script)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
}
