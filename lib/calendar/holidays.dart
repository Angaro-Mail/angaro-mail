// Gesetzliche Feiertage – wie im Webmailer (lib/cal/holidays.ts), ohne Server und ohne Liste aus dem Netz.
// Türkei: Ramazan-/Kurban Bayramı aus einer Tabelle (Umm al-Qura, kann um einen Tag abweichen).

const holidayCountries = ['AT', 'DE', 'CH', 'LI', 'IT', 'FR', 'ES', 'BR', 'NL', 'PL', 'TR', 'UA', 'CZ', 'SE', 'DK'];

const deStates = <String, String>{
  'BW': 'Baden-Württemberg', 'BY': 'Bayern', 'BE': 'Berlin', 'BB': 'Brandenburg', 'HB': 'Bremen', 'HH': 'Hamburg', 'HE': 'Hessen',
  'MV': 'Mecklenburg-Vorpommern', 'NI': 'Niedersachsen', 'NW': 'Nordrhein-Westfalen', 'RP': 'Rheinland-Pfalz', 'SL': 'Saarland',
  'SN': 'Sachsen', 'ST': 'Sachsen-Anhalt', 'SH': 'Schleswig-Holstein', 'TH': 'Thüringen',
};

/// Ostersonntag (gregorianisch)
DateTime easter(int year) {
  final a = year % 19, b = year ~/ 100, c = year % 100, d = b ~/ 4, e = b % 4;
  final f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3, h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31, day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime(year, month, day);
}

/// Orthodoxes Ostern (1900–2099)
DateTime orthodoxEaster(int year) {
  final a = year % 4, b = year % 7, c = year % 19, d = (19 * c + 15) % 30, e = (2 * a + 4 * b - d + 34) % 7;
  final month = (d + e + 114) ~/ 31, day = ((d + e + 114) % 31) + 1;
  return DateTime(year, month, day + 13);
}

String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// Erster Tag von Ramazan- (3 Tage) und Kurban Bayramı (4 Tage)
const _ramazan = {2025: (3, 30), 2026: (3, 20), 2027: (3, 9), 2028: (2, 26), 2029: (2, 14), 2030: (2, 4), 2031: (1, 24), 2032: (1, 14)};
const _kurban = {2025: (6, 6), 2026: (5, 27), 2027: (5, 16), 2028: (5, 5), 2029: (4, 24), 2030: (4, 13), 2031: (4, 2), 2032: (3, 22)};

/// Erster Wochentag `dow` (1 = Mo … 7 = So) ab dem Datum
DateTime _weekdayFrom(int year, int m, int d, int dow) {
  var x = DateTime(year, m, d);
  while (x.weekday != dow) {
    x = DateTime(x.year, x.month, x.day + 1);
  }
  return x;
}

/// Feiertage eines Jahres: Tag (JJJJ-MM-TT) → Name in der Landessprache
Map<String, String> holidays(String country, int year, [String? region]) {
  final out = <String, String>{};
  final e = easter(year);
  void fix(int m, int d, String name) => out[dayKey(DateTime(year, m, d))] = name;
  void rel(int days, String name) => out[dayKey(DateTime(e.year, e.month, e.day + days))] = name;
  bool de(List<String> states) => region != null && states.contains(region);
  switch (country) {
    case 'AT':
      fix(1, 1, 'Neujahr'); fix(1, 6, 'Heilige Drei Könige'); rel(1, 'Ostermontag'); fix(5, 1, 'Staatsfeiertag');
      rel(39, 'Christi Himmelfahrt'); rel(50, 'Pfingstmontag'); rel(60, 'Fronleichnam'); fix(8, 15, 'Mariä Himmelfahrt');
      fix(10, 26, 'Nationalfeiertag'); fix(11, 1, 'Allerheiligen'); fix(12, 8, 'Mariä Empfängnis'); fix(12, 25, 'Christtag'); fix(12, 26, 'Stefanitag');
    case 'DE':
      fix(1, 1, 'Neujahr');
      if (de(['BW', 'BY', 'ST'])) fix(1, 6, 'Heilige Drei Könige');
      if (de(['BE', 'MV'])) fix(3, 8, 'Internationaler Frauentag');
      rel(-2, 'Karfreitag');
      if (de(['BB'])) rel(0, 'Ostersonntag');
      rel(1, 'Ostermontag'); fix(5, 1, 'Tag der Arbeit'); rel(39, 'Christi Himmelfahrt');
      if (de(['BB'])) rel(49, 'Pfingstsonntag');
      rel(50, 'Pfingstmontag');
      if (de(['BW', 'BY', 'HE', 'NW', 'RP', 'SL'])) rel(60, 'Fronleichnam');
      if (de(['SL', 'BY'])) fix(8, 15, 'Mariä Himmelfahrt');
      if (de(['TH'])) fix(9, 20, 'Weltkindertag');
      fix(10, 3, 'Tag der Deutschen Einheit');
      if (de(['BB', 'HB', 'HH', 'MV', 'NI', 'SN', 'ST', 'SH', 'TH'])) fix(10, 31, 'Reformationstag');
      if (de(['BW', 'BY', 'NW', 'RP', 'SL'])) fix(11, 1, 'Allerheiligen');
      if (de(['SN'])) {
        // Buß- und Bettag: Mittwoch vor dem 23. November
        var d = DateTime(year, 11, 22);
        while (d.weekday != DateTime.wednesday) {
          d = DateTime(d.year, d.month, d.day - 1);
        }
        out[dayKey(d)] = 'Buß- und Bettag';
      }
      fix(12, 25, '1. Weihnachtstag'); fix(12, 26, '2. Weihnachtstag');
    case 'CH':
      fix(1, 1, 'Neujahr'); fix(1, 2, 'Berchtoldstag'); rel(-2, 'Karfreitag'); rel(1, 'Ostermontag'); rel(39, 'Auffahrt');
      rel(50, 'Pfingstmontag'); fix(8, 1, 'Bundesfeiertag'); fix(12, 25, 'Weihnachten'); fix(12, 26, 'Stephanstag');
    case 'LI':
      fix(1, 1, 'Neujahr'); fix(1, 6, 'Heilige Drei Könige'); fix(2, 2, 'Mariä Lichtmess'); fix(3, 19, 'Josefstag');
      rel(1, 'Ostermontag'); fix(5, 1, 'Tag der Arbeit'); rel(39, 'Auffahrt'); rel(50, 'Pfingstmontag'); rel(60, 'Fronleichnam');
      fix(8, 15, 'Staatsfeiertag'); fix(9, 8, 'Mariä Geburt'); fix(11, 1, 'Allerheiligen'); fix(12, 8, 'Mariä Empfängnis');
      fix(12, 25, 'Weihnachten'); fix(12, 26, 'Stephanstag');
    case 'IT':
      fix(1, 1, 'Capodanno'); fix(1, 6, 'Epifania'); rel(0, 'Pasqua'); rel(1, 'Lunedì dell’Angelo'); fix(4, 25, 'Festa della Liberazione');
      fix(5, 1, 'Festa del Lavoro'); fix(6, 2, 'Festa della Repubblica'); fix(8, 15, 'Ferragosto'); fix(11, 1, 'Ognissanti');
      fix(12, 8, 'Immacolata Concezione'); fix(12, 25, 'Natale'); fix(12, 26, 'Santo Stefano');
    case 'FR':
      fix(1, 1, 'Jour de l’an'); rel(1, 'Lundi de Pâques'); fix(5, 1, 'Fête du Travail'); fix(5, 8, 'Victoire 1945');
      rel(39, 'Ascension'); rel(50, 'Lundi de Pentecôte'); fix(7, 14, 'Fête nationale'); fix(8, 15, 'Assomption');
      fix(11, 1, 'Toussaint'); fix(11, 11, 'Armistice 1918'); fix(12, 25, 'Noël');
    case 'ES':
      fix(1, 1, 'Año Nuevo'); fix(1, 6, 'Epifanía del Señor'); rel(-2, 'Viernes Santo'); fix(5, 1, 'Fiesta del Trabajo');
      fix(8, 15, 'Asunción de la Virgen'); fix(10, 12, 'Fiesta Nacional de España'); fix(11, 1, 'Todos los Santos');
      fix(12, 6, 'Día de la Constitución'); fix(12, 8, 'Inmaculada Concepción'); fix(12, 25, 'Navidad');
    case 'BR':
      fix(1, 1, 'Confraternização Universal'); rel(-48, 'Carnaval'); rel(-47, 'Carnaval'); rel(-2, 'Sexta-feira Santa');
      fix(4, 21, 'Tiradentes'); fix(5, 1, 'Dia do Trabalho'); rel(60, 'Corpus Christi'); fix(9, 7, 'Independência do Brasil');
      fix(10, 12, 'Nossa Senhora Aparecida'); fix(11, 2, 'Finados'); fix(11, 15, 'Proclamação da República');
      fix(11, 20, 'Dia da Consciência Negra'); fix(12, 25, 'Natal');
    case 'NL': {
      fix(1, 1, 'Nieuwjaarsdag'); rel(-2, 'Goede Vrijdag'); rel(0, 'Eerste Paasdag'); rel(1, 'Tweede Paasdag');
      final kd = DateTime(year, 4, 27);
      out[dayKey(kd.weekday == DateTime.sunday ? DateTime(year, 4, 26) : kd)] = 'Koningsdag';
      fix(5, 5, 'Bevrijdingsdag'); rel(39, 'Hemelvaartsdag'); rel(49, 'Eerste Pinksterdag'); rel(50, 'Tweede Pinksterdag');
      fix(12, 25, 'Eerste Kerstdag'); fix(12, 26, 'Tweede Kerstdag');
      }
    case 'PL':
      fix(1, 1, 'Nowy Rok'); fix(1, 6, 'Święto Trzech Króli'); rel(0, 'Wielkanoc'); rel(1, 'Poniedziałek Wielkanocny');
      fix(5, 1, 'Święto Pracy'); fix(5, 3, 'Święto Konstytucji 3 Maja'); rel(49, 'Zielone Świątki'); rel(60, 'Boże Ciało');
      fix(8, 15, 'Wniebowzięcie NMP'); fix(11, 1, 'Wszystkich Świętych'); fix(11, 11, 'Narodowe Święto Niepodległości');
      if (year >= 2025) fix(12, 24, 'Wigilia');
      fix(12, 25, 'Boże Narodzenie'); fix(12, 26, 'Drugi dzień Bożego Narodzenia');
    case 'TR':
      fix(1, 1, 'Yılbaşı'); fix(4, 23, 'Ulusal Egemenlik ve Çocuk Bayramı'); fix(5, 1, 'Emek ve Dayanışma Günü');
      fix(5, 19, 'Atatürk’ü Anma, Gençlik ve Spor Bayramı'); fix(7, 15, 'Demokrasi ve Millî Birlik Günü');
      fix(8, 30, 'Zafer Bayramı'); fix(10, 29, 'Cumhuriyet Bayramı');
      if (_ramazan[year] case (final m, final d)) {
        for (var i = 0; i < 3; i++) {
          out[dayKey(DateTime(year, m, d + i))] = 'Ramazan Bayramı';
        }
      }
      if (_kurban[year] case (final m, final d)) {
        for (var i = 0; i < 4; i++) {
          out[dayKey(DateTime(year, m, d + i))] = 'Kurban Bayramı';
        }
      }
    case 'UA': {
      final o = orthodoxEaster(year);
      void orel(int days, String name) => out[dayKey(DateTime(o.year, o.month, o.day + days))] = name;
      fix(1, 1, 'Новий рік'); fix(3, 8, 'Міжнародний жіночий день'); orel(0, 'Великдень'); fix(5, 1, 'День праці');
      fix(5, 8, 'День пам’яті та перемоги'); orel(49, 'Трійця'); fix(6, 28, 'День Конституції');
      fix(7, 15, 'День Української Державності'); fix(8, 24, 'День Незалежності'); fix(10, 1, 'День захисників і захисниць');
      fix(12, 25, 'Різдво Христове');
      }
    case 'CZ':
      fix(1, 1, 'Nový rok'); rel(-2, 'Velký pátek'); rel(1, 'Velikonoční pondělí'); fix(5, 1, 'Svátek práce');
      fix(5, 8, 'Den vítězství'); fix(7, 5, 'Den Cyrila a Metoděje'); fix(7, 6, 'Den upálení mistra Jana Husa');
      fix(9, 28, 'Den české státnosti'); fix(10, 28, 'Den vzniku Československa'); fix(11, 17, 'Den boje za svobodu a demokracii');
      fix(12, 24, 'Štědrý den'); fix(12, 25, '1. svátek vánoční'); fix(12, 26, '2. svátek vánoční');
    case 'SE': {
      fix(1, 1, 'Nyårsdagen'); fix(1, 6, 'Trettondedag jul'); rel(-2, 'Långfredagen'); rel(0, 'Påskdagen'); rel(1, 'Annandag påsk');
      fix(5, 1, 'Första maj'); rel(39, 'Kristi himmelsfärds dag'); rel(49, 'Pingstdagen'); fix(6, 6, 'Sveriges nationaldag');
      final mid = _weekdayFrom(year, 6, 20, DateTime.saturday);
      out[dayKey(DateTime(year, mid.month, mid.day - 1))] = 'Midsommarafton';
      out[dayKey(mid)] = 'Midsommardagen';
      out[dayKey(_weekdayFrom(year, 10, 31, DateTime.saturday))] = 'Alla helgons dag';
      fix(12, 24, 'Julafton'); fix(12, 25, 'Juldagen'); fix(12, 26, 'Annandag jul'); fix(12, 31, 'Nyårsafton');
      }
    case 'DK':
      fix(1, 1, 'Nytårsdag'); rel(-3, 'Skærtorsdag'); rel(-2, 'Langfredag'); rel(0, 'Påskedag'); rel(1, '2. påskedag');
      if (year < 2024) rel(26, 'Store bededag');
      rel(39, 'Kristi himmelfartsdag'); rel(49, 'Pinsedag'); rel(50, '2. pinsedag'); fix(6, 5, 'Grundlovsdag');
      fix(12, 24, 'Juleaften'); fix(12, 25, 'Juledag'); fix(12, 26, '2. juledag');
  }
  return out;
}

/// Feiertage für einen Zeitraum (über Jahresgrenzen hinweg)
Map<String, String> holidaysBetween(String? country, DateTime from, DateTime to, [String? region]) {
  final out = <String, String>{};
  if (country == null || country.isEmpty) return out;
  for (var y = from.year; y <= to.year; y++) {
    out.addAll(holidays(country, y, region));
  }
  return out;
}

/// Land aus Systemsprache (de_AT → AT) oder App-Sprache raten
String? guessCountry(String lang, String? systemCountry) {
  final r = systemCountry?.toUpperCase();
  if (r != null && holidayCountries.contains(r)) return r;
  return const {'de': 'DE', 'it': 'IT', 'fr': 'FR', 'es': 'ES', 'pt': 'BR', 'nl': 'NL', 'pl': 'PL', 'tr': 'TR', 'uk': 'UA', 'cs': 'CZ', 'sv': 'SE', 'da': 'DK'}[lang];
}
