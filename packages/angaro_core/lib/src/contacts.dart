import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Bezeichnungen für E-Mail-Adressen, Telefonnummern und Postadressen. Feste Schlüssel werden übersetzt angezeigt,
/// alles andere ist eine eigene Bezeichnung und erscheint wie eingegeben.
class ContactLabels {
  ContactLabels._();
  static const email = ['home', 'work', 'school', 'icloud', 'other'];
  static const phone = ['mobile', 'iphone', 'watch', 'home', 'work', 'school', 'main', 'other'];
  static const address = ['home', 'work', 'school', 'other'];

  /// vCard-TYPE → Schlüssel
  static String fromVcf(String params, {bool phone = false}) {
    final p = params.toUpperCase();
    if (phone && p.contains('FAX')) return 'fax';
    if (phone && p.contains('IPHONE')) return 'iphone';
    if (phone && (p.contains('CELL') || p.contains('MOBILE'))) return 'mobile';
    if (phone && p.contains('MAIN')) return 'main';
    if (p.contains('WORK')) return 'work';
    if (p.contains('HOME')) return 'home';
    return '';
  }

  /// Schlüssel → vCard-TYPE (nur Standardtypen; andere Bezeichnungen gehen als X-ABLabel, siehe [abLabel])
  static String toVcf(String label, {bool phone = false}) => switch (label) {
        'home' => 'HOME',
        'work' || 'company' => 'WORK',
        'mobile' => 'CELL',
        'fax' => 'FAX',
        'iphone' when phone => 'IPHONE',
        'main' when phone => 'MAIN',
        _ => phone ? 'VOICE' : 'INTERNET',
      };

  /// Bezeichnung → X-ABLabel (Apple-Schreibweise) für alles, was kein Standardtyp ist – gleich wie web/lib/vcard.ts
  static String abLabel(String l) {
    if (l.isEmpty) return '';
    const fixed = {'other': r'_$!<Other>!$_', 'school': r'_$!<School>!$_', 'icloud': 'iCloud', 'watch': 'Apple Watch'};
    if (fixed.containsKey(l)) return fixed[l]!;
    return const ['home', 'work', 'company', 'mobile', 'fax', 'iphone', 'main'].contains(l) ? '' : l;
  }

  /// X-ABLabel → Bezeichnung
  static String fromAbLabel(String v) {
    final m = RegExp(r'^_\$!<(.+)>!\$_$').firstMatch(v.trim());
    final k = (m != null ? m.group(1)! : v).trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    const map = {'other': 'other', 'school': 'school', 'icloud': 'icloud', 'applewatch': 'watch', 'watch': 'watch', 'home': 'home', 'work': 'work', 'mobile': 'mobile', 'iphone': 'iphone', 'main': 'main'};
    final t = v.trim();
    return map[k] ?? (t.length > 30 ? t.substring(0, 30) : t);
  }
}

/// Postadresse (privat, Firma …)
class PostalAddress {
  const PostalAddress({this.label = '', this.street = '', this.zip = '', this.city = '', this.region = '', this.country = ''});

  final String label;
  final String street;
  final String zip;
  final String city;
  final String region;
  final String country;

  bool get isEmpty => [street, zip, city, region, country].every((s) => s.trim().isEmpty);

  /// Mehrzeilig für die Anzeige
  String get text => [street.trim(), '${zip.trim()} ${city.trim()}'.trim(), region.trim(), country.trim()].where((s) => s.isNotEmpty).join('\n');

  Map<String, Object?> toJson() => {'label': label, 'street': street, 'zip': zip, 'city': city, 'region': region, 'country': country};

  factory PostalAddress.fromJson(Map<String, Object?> j) => PostalAddress(
        label: j['label'] as String? ?? '',
        street: j['street'] as String? ?? '',
        zip: j['zip'] as String? ?? '',
        city: j['city'] as String? ?? '',
        region: j['region'] as String? ?? '',
        country: j['country'] as String? ?? '',
      );

  @override
  bool operator ==(Object other) =>
      other is PostalAddress && other.label == label && other.street == street && other.zip == zip && other.city == city && other.region == region && other.country == country;

  @override
  int get hashCode => Object.hash(label, street, zip, city, region, country);
}

/// Ein Eintrag im Angaro-Adressbuch (wird verschlüsselt abgeglichen).
class Contact {
  Contact({
    String? id,
    this.firstName = '',
    this.lastName = '',
    this.company = '',
    this.emails = const [],
    this.phones = const [],
    this.emailLabels = const [],
    this.phoneLabels = const [],
    this.addresses = const [],
    this.department = '',
    this.position = '',
    this.birthday,
    this.anniversary,
    this.notes = '',
    this.tags = const [],
    this.favorite = false,
    this.photo,
    this.birthdayOnly = false,
    this.deletedAt,
    this.dav,
    DateTime? modifiedAt,
  })  : id = id ?? newUuid(),
        modifiedAt = modifiedAt ?? DateTime.now();

  final String id;
  final String firstName;
  final String lastName;
  final String company;
  final List<String> emails;
  final List<String> phones;

  /// Bezeichnung je E-Mail-Adresse bzw. Telefonnummer (gleiche Reihenfolge; '' = ohne)
  final List<String> emailLabels;
  final List<String> phoneLabels;

  /// Postadressen (privat, Firma …)
  final List<PostalAddress> addresses;
  final String department;
  final String position;
  final Birthday? birthday;

  /// Jahrestag (z. B. Hochzeitstag) – Jahr optional
  final Birthday? anniversary;
  final String notes;

  /// Gruppen (Familie, Team …) – auch als Verteiler beim Schreiben
  final List<String> tags;
  final bool favorite;

  /// Eigenes Bild (Foto bzw. Firmenlogo) als data:-URL, klein (≈128 px). Hat Vorrang vor
  /// automatisch geladenen Logos und wird mit dem Kontakt Ende-zu-Ende-verschlüsselt abgeglichen.
  final String? photo;

  /// Nur für die Geburtstagserinnerung gespeichert (Liste „Geburtstage“, nicht „Kontakte“)
  final bool birthdayOnly;

  /// Im Papierkorb seit (null = aktiv). Nach 30 Tagen endgültig gelöscht.
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// Abgleich mit dem Adressbuch des Mail-Kontos (CardDAV, im Webmailer) – unverändert mitführen
  final Map<String, Object?>? dav;

  String emailLabel(int i) => i < emailLabels.length ? emailLabels[i] : '';
  String phoneLabel(int i) => i < phoneLabels.length ? phoneLabels[i] : '';

  /// Nur Geburtstagsliste, nicht in den Kontakten: automatisch, wenn außer Name (und Gruppen) nur der Geburtstag
  /// eingetragen ist (Wunsch des Inhabers, Dezember 2026). Mit weiteren Angaben in beiden Listen, ohne Geburtstag nur Kontakte.
  /// Das gespeicherte Feld [birthdayOnly] zählt nicht mehr.
  bool get isBirthdayOnly =>
      onlyNameAndBirthday(birthday: birthday, emails: emails, phones: phones, company: company, notes: notes, photo: photo, addresses: addresses) &&
      position.trim().isEmpty && department.trim().isEmpty;

  /// Nur Name und Geburtstag eingegeben → eindeutig ein Geburtstag
  static bool onlyNameAndBirthday({required Birthday? birthday, required List<String> emails, required List<String> phones,
          required String company, required String notes, String? photo, List<PostalAddress> addresses = const []}) =>
      birthday != null && emails.isEmpty && phones.isEmpty && company.trim().isEmpty && notes.trim().isEmpty && photo == null && addresses.isEmpty;
  final DateTime modifiedAt;

  /// Bilddaten aus [photo] (oder null)
  static Uint8List? photoBytes(String? photo) {
    if (photo == null) return null;
    final i = photo.indexOf('base64,');
    if (!photo.startsWith('data:image/') || i < 0) return null;
    try {
      return base64Decode(photo.substring(i + 7));
    } catch (_) {
      return null;
    }
  }

  String get displayName {
    final n = '$firstName $lastName'.trim();
    if (n.isNotEmpty) return n;
    if (company.isNotEmpty) return company;
    return emails.isNotEmpty ? emails.first : '(ohne Namen)';
  }

  String get sortKey => (lastName.isNotEmpty ? lastName : displayName).toLowerCase();

  /// Alles, was die Suche durchsucht
  String get searchText => [
        firstName, lastName, company, department, position, notes, ...emails, ...phones, ...tags,
        for (final a in addresses) a.text,
      ].join(' ').toLowerCase();

  Contact copyWith({
    String? firstName,
    String? lastName,
    String? company,
    List<String>? emails,
    List<String>? phones,
    List<String>? emailLabels,
    List<String>? phoneLabels,
    List<PostalAddress>? addresses,
    String? department,
    String? position,
    Birthday? birthday,
    bool clearBirthday = false,
    Birthday? anniversary,
    bool clearAnniversary = false,
    String? notes,
    List<String>? tags,
    bool? favorite,
    String? photo,
    bool clearPhoto = false,
    bool? birthdayOnly,
    DateTime? deletedAt,
    bool restore = false,
  }) =>
      Contact(
        id: id,
        firstName: firstName ?? this.firstName,
        lastName: lastName ?? this.lastName,
        company: company ?? this.company,
        emails: emails ?? this.emails,
        phones: phones ?? this.phones,
        emailLabels: emailLabels ?? this.emailLabels,
        phoneLabels: phoneLabels ?? this.phoneLabels,
        addresses: addresses ?? this.addresses,
        department: department ?? this.department,
        position: position ?? this.position,
        birthday: clearBirthday ? null : (birthday ?? this.birthday),
        anniversary: clearAnniversary ? null : (anniversary ?? this.anniversary),
        notes: notes ?? this.notes,
        tags: tags ?? this.tags,
        favorite: favorite ?? this.favorite,
        photo: clearPhoto ? null : (photo ?? this.photo),
        birthdayOnly: birthdayOnly ?? this.birthdayOnly,
        deletedAt: restore ? null : (deletedAt ?? this.deletedAt),
        dav: dav,
      );

  Map<String, Object?> toJson() => {
        'firstName': firstName,
        'lastName': lastName,
        'company': company,
        'emails': emails,
        'phones': phones,
        if (emailLabels.any((l) => l.isNotEmpty)) 'emailLabels': emailLabels,
        if (phoneLabels.any((l) => l.isNotEmpty)) 'phoneLabels': phoneLabels,
        if (addresses.isNotEmpty) 'addresses': [for (final a in addresses) a.toJson()],
        if (department.isNotEmpty) 'department': department,
        if (position.isNotEmpty) 'position': position,
        'birthday': birthday?.toJson(),
        if (anniversary != null) 'anniversary': anniversary!.toJson(),
        'notes': notes,
        if (tags.isNotEmpty) 'tags': tags,
        'favorite': favorite,
        if (photo != null) 'photo': photo,
        if (birthdayOnly) 'birthdayOnly': true,
        if (deletedAt != null) 'deletedAt': deletedAt!.millisecondsSinceEpoch,
        if (dav != null) 'dav': dav,
        'modifiedAt': modifiedAt.millisecondsSinceEpoch,
      };

  static List<String> _strings(Object? v) => [for (final x in (v as List? ?? const [])) if (x is String) x];

  factory Contact.fromJson(String id, Map<String, Object?> j) => Contact(
        id: id,
        firstName: j['firstName'] as String? ?? '',
        lastName: j['lastName'] as String? ?? '',
        company: j['company'] as String? ?? '',
        emails: _strings(j['emails']),
        phones: _strings(j['phones']),
        emailLabels: _strings(j['emailLabels']),
        phoneLabels: _strings(j['phoneLabels']),
        addresses: [for (final a in (j['addresses'] as List? ?? const [])) if (a is Map) PostalAddress.fromJson(a.cast())],
        department: j['department'] as String? ?? '',
        position: j['position'] as String? ?? '',
        birthday: j['birthday'] == null ? null : Birthday.fromJson(j['birthday'] as Map<String, Object?>),
        anniversary: j['anniversary'] is Map ? Birthday.fromJson((j['anniversary'] as Map).cast()) : null,
        notes: j['notes'] as String? ?? '',
        tags: _strings(j['tags']),
        favorite: j['favorite'] as bool? ?? false,
        birthdayOnly: j['birthdayOnly'] == true,
        photo: j['photo'] is String && (j['photo'] as String).startsWith('data:image/') ? j['photo'] as String : null,
        deletedAt: j['deletedAt'] is int ? DateTime.fromMillisecondsSinceEpoch(j['deletedAt'] as int) : null,
        dav: j['dav'] is Map ? (j['dav'] as Map).cast<String, Object?>() : null,
        modifiedAt: j['modifiedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(j['modifiedAt'] as int),
      );
}

/// Geburtstag – das Jahr ist optional.
class Birthday {
  const Birthday(this.day, this.month, [this.year]);

  final int day;
  final int month;
  final int? year;

  Map<String, Object?> toJson() => {'day': day, 'month': month, 'year': year};

  factory Birthday.fromJson(Map<String, Object?> j) =>
      Birthday(j['day']! as int, j['month']! as int, j['year'] as int?);

  /// Nächstes Vorkommen ab [from] (heute zählt). 29. Februar → 28. in Nicht-Schaltjahren.
  DateTime nextOccurrence(DateTime from) {
    final today = DateTime(from.year, from.month, from.day);
    DateTime inYear(int y) {
      final leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
      final d = (month == 2 && day == 29 && !leap) ? 28 : day;
      return DateTime(y, month, d);
    }

    final thisYear = inYear(today.year);
    return thisYear.isBefore(today) ? inYear(today.year + 1) : thisYear;
  }

  /// Alter am nächsten Geburtstag (falls das Jahr bekannt ist).
  int? ageOn(DateTime date) => year == null ? null : date.year - year!;

  @override
  String toString() => year == null ? '$day.$month.' : '$day.$month.$year';
}

class UpcomingBirthday {
  const UpcomingBirthday(this.contact, this.date, this.daysAway, this.age);

  final Contact contact;
  final DateTime date;
  final int daysAway;
  final int? age;

  bool get isToday => daysAway == 0;
}

class Birthdays {
  Birthdays._();

  /// Geburtstage in den nächsten [days] Tagen, nächster zuerst.
  static List<UpcomingBirthday> upcoming(Iterable<Contact> contacts, {DateTime? now, int days = 30}) {
    final from = now ?? DateTime.now();
    final today = DateTime(from.year, from.month, from.day);
    final list = <UpcomingBirthday>[];
    for (final c in contacts) {
      final b = c.birthday;
      if (b == null) continue;
      final next = b.nextOccurrence(today);
      // Tage über Kalenderdaten zählen (Sommerzeit-sicher).
      final away = DateTime.utc(next.year, next.month, next.day)
          .difference(DateTime.utc(today.year, today.month, today.day))
          .inDays;
      if (away <= days) list.add(UpcomingBirthday(c, next, away, b.ageOn(next)));
    }
    list.sort((a, b) => a.daysAway.compareTo(b.daysAway));
    return list;
  }
}

final _rnd = Random.secure();

/// Zufällige UUID v4.
String newUuid() {
  final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String hex(int i) => b[i].toRadixString(16).padLeft(2, '0');
  final h = [for (var i = 0; i < 16; i++) hex(i)].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Ein Geburtstag aus dem Adressbuch des Geräts (iPhone/Android) – nur Name, Adressen zum Abgleich, Datum.
class ImportedBirthday {
  const ImportedBirthday({required this.firstName, required this.lastName, this.emails = const [], required this.birthday});

  final String firstName;
  final String lastName;
  final List<String> emails;
  final Birthday birthday;

  String get displayName => '$firstName $lastName'.trim();
}

/// Ergebnis des Abgleichs: neue Geburtstage, ergänzte Kontakte, schon vorhandene.
class BirthdayImport {
  const BirthdayImport({required this.create, required this.update, required this.existing});

  final List<Contact> create;
  final List<Contact> update;
  final List<ImportedBirthday> existing;

  int get count => create.length + update.length;

  static String _key(String first, String last) => '$first $last'.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Wer schon in Angaro ist (gleicher Name oder gleiche Adresse), wird übersprungen –
  /// fehlt dort der Geburtstag, wird er ergänzt. Neue werden reine Geburtstage (nur Name + Datum).
  static BirthdayImport plan(List<Contact> contacts, Iterable<ImportedBirthday> found) {
    final create = <Contact>[], update = <String, Contact>{}, existing = <ImportedBirthday>[];
    final seen = <String>{};
    for (final f in found) {
      final key = _key(f.firstName, f.lastName);
      if (key.isEmpty || !seen.add(key)) continue;
      final mails = f.emails.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();
      Contact? match;
      for (final c in contacts) {
        final named = key == _key(c.firstName, c.lastName);
        if (named || c.emails.any((e) => mails.contains(e.toLowerCase()))) {
          match = update[c.id] ?? c;
          break;
        }
      }
      if (match == null) {
        create.add(Contact(firstName: f.firstName.trim(), lastName: f.lastName.trim(), birthday: f.birthday, birthdayOnly: true));
      } else if (match.birthday == null) {
        update[match.id] = match.copyWith(birthday: f.birthday);
      } else {
        existing.add(f);
      }
    }
    return BirthdayImport(create: create, update: update.values.toList(), existing: existing);
  }
}

/// Kontakt aus dem Adressbuch des Geräts (iPhone, iPad, Android)
class ImportedContact {
  const ImportedContact({
    required this.firstName,
    required this.lastName,
    this.company = '',
    this.emails = const [],
    this.phones = const [],
    this.birthday,
    this.photo,
    this.emailLabels = const [],
    this.phoneLabels = const [],
    this.addresses = const [],
    this.department = '',
    this.position = '',
    this.anniversary,
    this.notes = '',
    this.tags = const [],
  });

  final String firstName;
  final String lastName;
  final String company;
  final List<String> emails;
  final List<String> phones;
  final Birthday? birthday;
  final String? photo; // data:image/png;base64,…
  final List<String> emailLabels;
  final List<String> phoneLabels;
  final List<PostalAddress> addresses;
  final String department;
  final String position;
  final Birthday? anniversary;
  final String notes;
  final List<String> tags;

  bool get hasEmail => emails.any((e) => e.trim().isNotEmpty);

  /// Nur Einträge mit E-Mail (→ „Kontakte“) oder Geburtstag (→ „Geburtstage“) sind für Angaro nützlich
  bool get useful => hasEmail || birthday != null;
}

/// vCard-Dateien (.vcf, Version 2.1/3.0/4.0 – iPhone, Android, Outlook, Google, Thunderbird) lesen.
/// Ergebnis geht durch [ContactImport.plan]: Doppelte (in der Datei und mit vorhandenen Kontakten) werden zusammengeführt.
class VcfImport {
  static String _unfold(String s) {
    final lines = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final out = <String>[];
    for (final line in lines) {
      // vCard 2.1: weicher Umbruch „=“ am Zeilenende in quoted-printable-Feldern
      if (out.isNotEmpty && out.last.endsWith('=') && RegExp('ENCODING=QUOTED-PRINTABLE', caseSensitive: false).hasMatch(out.last.split(':').first)) {
        out[out.length - 1] = out.last.substring(0, out.last.length - 1) + line.replaceFirst(RegExp(r'^[ \t]'), '');
      } else if (out.isNotEmpty && (line.startsWith(' ') || line.startsWith('\t'))) {
        out[out.length - 1] += line.substring(1); // gefaltete Zeile
      } else {
        out.add(line);
      }
    }
    return out.join('\n');
  }

  static String _qp(String s) {
    final bytes = <int>[];
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '=' && i + 3 <= s.length && RegExp(r'^[0-9A-Fa-f]{2}$').hasMatch(s.substring(i + 1, i + 3))) {
        bytes.add(int.parse(s.substring(i + 1, i + 3), radix: 16));
        i += 2;
      } else {
        bytes.addAll(utf8.encode(s[i]));
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _esc(String s) => s.replaceAll(RegExp(r'\\n', caseSensitive: false), '\n').replaceAllMapped(RegExp(r'\\([,;\\])'), (m) => m[1]!);

  static Birthday? _birthday(String v) {
    final s = v.trim();
    Birthday? ok(int d, int m, int? y) => d >= 1 && d <= 31 && m >= 1 && m <= 12 && (y == null || (y > 1800 && y < 2100)) ? Birthday(d, m, y) : null;
    var m = RegExp(r'^(\d{4})-?(\d{2})-?(\d{2})').firstMatch(s);
    if (m != null) return ok(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!) <= 1604 ? null : int.parse(m[1]!));
    m = RegExp(r'^--(\d{2})-?(\d{2})$').firstMatch(s);
    if (m != null) return ok(int.parse(m[2]!), int.parse(m[1]!), null);
    m = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})?$').firstMatch(s);
    if (m != null) return ok(int.parse(m[1]!), int.parse(m[2]!), m[3] == null ? null : int.parse(m[3]!));
    return null;
  }

  /// Alle Karten der Datei; Fotos (Base64) als data:-URL in [ImportedContact.photo] (die App verkleinert sie)
  static List<ImportedContact> parse(String text) {
    final out = <ImportedContact>[];
    final cards = _unfold(text).split(RegExp('BEGIN:VCARD', caseSensitive: false)).skip(1);
    for (final card in cards) {
      var first = '', last = '', fn = '', company = '', department = '', position = '', notes = '';
      final emails = <String>[], phones = <String>[], emailLabels = <String>[], phoneLabels = <String>[], tags = <String>[];
      final addresses = <PostalAddress>[];
      Birthday? birthday, anniversary;
      String? photo;
      // Apple-Gruppen: „item1.TEL…“ + „item1.X-ABLabel:…“ → Bezeichnung des Felds
      final groups = <String, (String, int)>{};
      final abLater = <(String, String)>[];
      // Apple-Datumsfelder „itemN.X-ABDATE“ – Bezeichnung „Anniversary“ = Jahrestag
      final dates = <String, String>{};
      for (final raw in card.split('\n')) {
        final i = raw.indexOf(':');
        if (i < 0) continue;
        final head = raw.substring(0, i);
        var value = raw.substring(i + 1).trim();
        final parts = head.split(';');
        final grp = RegExp(r'^(item\d+)\.', caseSensitive: false).firstMatch(parts.first)?.group(1)?.toLowerCase();
        final name = parts.first.replaceFirst(RegExp(r'^item\d+\.', caseSensitive: false), '').toUpperCase();
        if (name == 'X-ABLABEL') {
          if (grp != null) abLater.add((grp, _esc(value)));
          continue;
        }
        if (grp != null && name == 'X-ABDATE') {
          dates[grp] = value;
          continue;
        }
        if (grp != null && name == 'EMAIL') groups[grp] = ('e', emails.length);
        if (grp != null && name == 'TEL') groups[grp] = ('t', phones.length);
        if (grp != null && name == 'ADR') groups[grp] = ('a', addresses.length);
        final params = parts.skip(1).join(';').toUpperCase();
        if (params.contains('ENCODING=QUOTED-PRINTABLE')) value = _qp(value);
        switch (name) {
          case 'N':
            final n = value.split(';').map(_esc).toList();
            last = n.isNotEmpty ? n[0].trim() : '';
            first = n.length > 1 ? n[1].trim() : '';
          case 'FN':
            fn = _esc(value).trim();
          case 'EMAIL':
            final e = _esc(value).replaceFirst(RegExp('^mailto:', caseSensitive: false), '').trim().toLowerCase();
            if (e.contains('@') && !emails.contains(e)) {
              emails.add(e);
              emailLabels.add(ContactLabels.fromVcf(params));
            }
          case 'TEL':
            final t = _esc(value).replaceFirst(RegExp('^tel:', caseSensitive: false), '').trim();
            if (t.isNotEmpty && !phones.contains(t)) {
              phones.add(t);
              phoneLabels.add(ContactLabels.fromVcf(params, phone: true));
            }
          case 'ADR':
            // Postfach;erweitert;Straße;Ort;Region;PLZ;Land
            final a = value.split(RegExp(r'(?<!\\);')).map(_esc).toList();
            String at(int i) => i < a.length ? a[i].trim() : '';
            final adr = PostalAddress(label: ContactLabels.fromVcf(params), street: [at(2), at(1)].where((x) => x.isNotEmpty).join(', '),
                city: at(3), region: at(4), zip: at(5), country: at(6));
            if (!adr.isEmpty) addresses.add(adr);
          case 'ORG':
            final o = value.split(';');
            company = _esc(o.first).trim();
            if (o.length > 1) department = _esc(o[1]).trim();
          case 'TITLE':
            position = _esc(value).trim();
          case 'NOTE':
            notes = _esc(value).trim();
          case 'CATEGORIES':
            for (final t in value.split(',').map(_esc).map((x) => x.trim())) {
              if (t.isNotEmpty && !tags.contains(t)) tags.add(t);
            }
          case 'ANNIVERSARY':
          case 'X-ANNIVERSARY':
            anniversary = _birthday(value);
          case 'BDAY':
            birthday = _birthday(value);
          case 'PHOTO':
            // 3.0/2.1: ENCODING=b/BASE64;TYPE=JPEG – 4.0: data:image/jpeg;base64,…
            if (value.startsWith('data:image/')) {
              photo = value;
            } else if ((params.contains('ENCODING=B') || params.contains('BASE64')) && value.length > 20) {
              final type = params.contains('PNG') ? 'png' : 'jpeg';
              photo = 'data:image/$type;base64,${value.replaceAll(RegExp(r'\s'), '')}';
            }
        }
      }
      for (final (g, v) in abLater) {
        // Apple-Jahrestag hat Vorrang (bleibt aktuell, wenn er in Apple Kontakte geändert wird)
        if (dates.containsKey(g) && RegExp(r'^_\$!<Anniversary>!\$_$|^(jahrestag|anniversary)$', caseSensitive: false).hasMatch(v.trim())) {
          anniversary = _birthday(dates[g]!) ?? anniversary;
          continue;
        }
        final f = groups[g];
        if (f == null) continue;
        final lbl = ContactLabels.fromAbLabel(v);
        if (f.$1 == 'e' && f.$2 < emailLabels.length) emailLabels[f.$2] = lbl;
        if (f.$1 == 't' && f.$2 < phoneLabels.length) phoneLabels[f.$2] = lbl;
        if (f.$1 == 'a' && f.$2 < addresses.length) {
          final a = addresses[f.$2];
          addresses[f.$2] = PostalAddress(label: lbl, street: a.street, zip: a.zip, city: a.city, region: a.region, country: a.country);
        }
      }
      if (first.isEmpty && last.isEmpty && fn.isNotEmpty) {
        final p = fn.split(RegExp(r'\s+'));
        last = p.length > 1 ? p.removeLast() : '';
        first = p.join(' ');
      }
      if (first.isEmpty && last.isEmpty && company.isEmpty && emails.isEmpty) continue;
      out.add(ImportedContact(firstName: first, lastName: last, company: company, emails: emails, phones: phones, birthday: birthday, photo: photo,
          emailLabels: emailLabels, phoneLabels: phoneLabels, addresses: addresses, department: department, position: position,
          anniversary: anniversary, notes: notes, tags: tags.where((t) => t.toLowerCase() != 'favoriten' && t.toLowerCase() != 'favorites').toList()));
    }
    return out;
  }
}

/// Abgleich des Adressbuchs mit Angaro: neue Kontakte, ergänzte vorhandene, schon vollständig vorhandene.
class ContactImport {
  const ContactImport({required this.create, required this.update, required this.existing});

  final List<Contact> create;
  final List<Contact> update;
  final int existing;

  static String _key(String first, String last) => '$first $last'.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  static Contact _of(ImportedContact f) {
    final emails = <String>[], emailLabels = <String>[], phones = <String>[], phoneLabels = <String>[];
    for (var i = 0; i < f.emails.length; i++) {
      if (f.emails[i].trim().isEmpty) continue;
      emails.add(f.emails[i].trim());
      emailLabels.add(i < f.emailLabels.length ? f.emailLabels[i] : '');
    }
    for (var i = 0; i < f.phones.length; i++) {
      if (f.phones[i].trim().isEmpty) continue;
      phones.add(f.phones[i].trim());
      phoneLabels.add(i < f.phoneLabels.length ? f.phoneLabels[i] : '');
    }
    return Contact(
      firstName: f.firstName.trim(),
      lastName: f.lastName.trim(),
      company: f.company.trim(),
      emails: emails,
      phones: phones,
      emailLabels: emailLabels,
      phoneLabels: phoneLabels,
      addresses: f.addresses,
      department: f.department,
      position: f.position,
      birthday: f.birthday,
      anniversary: f.anniversary,
      notes: f.notes,
      tags: f.tags,
      photo: f.photo,
      birthdayOnly: !f.hasEmail,
    );
  }

  /// [merged] mit der ID von [keep] (beim Zusammenführen kann sonst die ID des neuen Eintrags gewinnen)
  static Contact _withId(Contact keep, Contact merged) => Contact.fromJson(keep.id, merged.toJson());

  static bool _same(Contact a, Contact b) =>
      a.firstName == b.firstName && a.lastName == b.lastName && a.company == b.company &&
      a.emails.join('\n') == b.emails.join('\n') && a.phones.join('\n') == b.phones.join('\n') &&
      a.birthday?.day == b.birthday?.day && a.birthday?.month == b.birthday?.month && a.birthday?.year == b.birthday?.year &&
      a.photo == b.photo && a.birthdayOnly == b.birthdayOnly &&
      a.emailLabels.join('\n') == b.emailLabels.join('\n') && a.phoneLabels.join('\n') == b.phoneLabels.join('\n') &&
      a.addresses.length == b.addresses.length && [for (var i = 0; i < a.addresses.length; i++) a.addresses[i] == b.addresses[i]].every((x) => x) &&
      a.department == b.department && a.position == b.position && a.notes == b.notes && a.tags.join('\n') == b.tags.join('\n') &&
      a.anniversary?.day == b.anniversary?.day && a.anniversary?.month == b.anniversary?.month && a.anniversary?.year == b.anniversary?.year;

  /// Gleicher Name oder gleiche E-Mail = derselbe Kontakt → Angaben ergänzen statt doppelt anlegen.
  /// Neu angelegt werden nur Einträge mit E-Mail oder Geburtstag; Einträge nur mit Telefonnummer oder Adresse
  /// ergänzen aber einen vorhandenen Kontakt mit gleichem Namen (alle Nummern und Adressen werden übernommen).
  static ContactImport plan(List<Contact> contacts, Iterable<ImportedContact> found) {
    // Adressbuch selbst kann doppelte Einträge haben → erst dort zusammenfassen
    final incoming = <Contact>[];
    final extraOnly = <String>{}; // IDs ohne E-Mail und Geburtstag: nur zum Ergänzen
    for (final f in found) {
      final extra = !f.useful && (f.phones.any((p) => p.trim().isNotEmpty) || f.addresses.isNotEmpty || f.anniversary != null);
      if (!f.useful && !extra || _key(f.firstName, f.lastName).isEmpty && !f.hasEmail) continue;
      final c = _of(f);
      if (extra) extraOnly.add(c.id);
      final mails = c.emails.map((e) => e.toLowerCase()).toSet();
      final i = incoming.indexWhere((x) =>
          (_key(x.firstName, x.lastName).isNotEmpty && _key(x.firstName, x.lastName) == _key(c.firstName, c.lastName)) ||
          x.emails.any((e) => mails.contains(e.toLowerCase())));
      if (i < 0) {
        incoming.add(c);
      } else {
        final both = extraOnly.contains(incoming[i].id) && extraOnly.contains(c.id);
        incoming[i] = _withId(incoming[i], ContactDuplicates.merge([incoming[i], c]));
        if (!both) extraOnly.remove(incoming[i].id);
      }
    }
    final create = <Contact>[], update = <String, Contact>{};
    var existing = 0;
    for (final c in incoming) {
      final key = _key(c.firstName, c.lastName);
      final mails = c.emails.map((e) => e.toLowerCase()).toSet();
      Contact? match;
      for (final x in contacts) {
        if ((key.isNotEmpty && key == _key(x.firstName, x.lastName)) || x.emails.any((e) => mails.contains(e.toLowerCase()))) {
          match = update[x.id] ?? x;
          break;
        }
      }
      if (match == null) {
        if (!extraOnly.contains(c.id)) create.add(c);
        continue;
      }
      final merged = _withId(match, ContactDuplicates.merge([match, c]));
      // Name und Notizen in Angaro haben Vorrang; nichts geht verloren
      final next = merged.copyWith(
        firstName: match.firstName.isNotEmpty ? match.firstName : merged.firstName,
        lastName: match.lastName.isNotEmpty ? match.lastName : merged.lastName,
        notes: match.notes,
        photo: match.photo ?? merged.photo,
      );
      // Nur anbieten, wenn wirklich etwas dazukommt: neue E-Mail, Telefonnummer, Adresse, Geburtstag oder Jahrestag,
      // Firma oder Position (ein in Angaro entferntes Bild allein lässt den Kontakt nicht wieder auftauchen)
      final have = match.emails.map((e) => e.toLowerCase()).toSet();
      String pk(String p) => ContactDuplicates._phone(p).isEmpty ? p.trim() : ContactDuplicates._phone(p);
      final havePhones = match.phones.map(pk).toSet();
      final haveAdr = match.addresses.map((a) => a.text.toLowerCase()).toSet();
      final gains = c.emails.any((e) => !have.contains(e.toLowerCase())) ||
          c.phones.any((p) => p.trim().isNotEmpty && !havePhones.contains(pk(p))) ||
          c.addresses.any((a) => !haveAdr.contains(a.text.toLowerCase())) ||
          (match.birthday == null && c.birthday != null) ||
          (match.anniversary == null && c.anniversary != null) ||
          (match.company.isEmpty && c.company.isNotEmpty) ||
          (match.position.isEmpty && c.position.isNotEmpty);
      if (!gains || _same(next, match)) {
        existing++;
      } else {
        update[match.id] = next;
      }
    }
    return ContactImport(create: create, update: update.values.toList(), existing: existing);
  }
}

/// Doppelte Kontakte: gleiche E-Mail, gleiche Telefonnummer oder gleicher voller Name → eine Gruppe.
class ContactDuplicates {
  /// „&#13;“/„&#10;“ aus älteren iCloud-Abgleichen im Webmailer entfernen (gleich wie contact-dupes.ts)
  static String _clean(String s) =>
      s.replaceAll(RegExp(r'&#(?:13|x0d)(?![\da-f]);?', caseSensitive: false), '').replaceAll(RegExp(r'&#(?:10|x0a)(?![\da-f]);?', caseSensitive: false), '\n').trim();

  static String _phone(String p) {
    final d = _clean(p).replaceAll(RegExp(r'\D'), '');
    return d.length < 6 ? '' : d.substring(max(0, d.length - 9)); // +43 664 … und 0664 … gleich
  }

  static String _name(Contact c) {
    final n = '${c.firstName} ${c.lastName}'.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return n.length < 3 ? '' : n;
  }

  /// Gruppen mit mindestens zwei Einträgen (Reihenfolge wie in [all])
  static List<List<Contact>> find(List<Contact> all) {
    final parent = List<int>.generate(all.length, (i) => i);
    int root(int i) {
      while (parent[i] != i) {
        parent[i] = parent[parent[i]];
        i = parent[i];
      }
      return i;
    }

    final owner = <String, int>{};
    for (var i = 0; i < all.length; i++) {
      final c = all[i];
      final keys = {
        for (final e in c.emails) if (_clean(e).isNotEmpty) 'e:${_clean(e).toLowerCase()}',
        for (final p in c.phones) if (_phone(p).isNotEmpty) 'p:${_phone(p)}',
        if (_name(c).isNotEmpty) 'n:${_name(c)}',
      };
      for (final k in keys) {
        final o = owner[k];
        if (o == null) {
          owner[k] = i;
        } else {
          final a = root(o), b = root(i);
          if (a != b) parent[b] = a;
        }
      }
    }
    final groups = <int, List<Contact>>{};
    for (var i = 0; i < all.length; i++) {
      groups.putIfAbsent(root(i), () => []).add(all[i]);
    }
    return groups.values.where((g) => g.length > 1).toList();
  }

  static int _score(Contact c) =>
      (c.firstName.isNotEmpty ? 2 : 0) + (c.lastName.isNotEmpty ? 2 : 0) + (c.company.isNotEmpty ? 1 : 0) +
      c.emails.length + c.phones.length + (c.birthday != null ? 2 : 0) + (c.photo != null ? 2 : 0) +
      (c.notes.isNotEmpty ? 1 : 0) + (c.birthdayOnly ? -3 : 0);

  /// Einen Eintrag behalten (den vollständigsten) und alles aus den anderen hineinübernehmen
  static Contact merge(List<Contact> group) {
    final sorted = [...group]..sort((a, b) => _score(b).compareTo(_score(a)));
    final main = sorted.first;
    String pick(String Function(Contact) f) => sorted.map(f).firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
    final emails = <String>[], emailLabels = <String>[];
    for (final c in sorted) {
      for (var i = 0; i < c.emails.length; i++) {
        final e = _clean(c.emails[i]);
        final at = emails.indexWhere((x) => x.toLowerCase() == e.toLowerCase());
        if (e.isEmpty) continue;
        if (at < 0) {
          emails.add(e);
          emailLabels.add(c.emailLabel(i));
        } else if (emailLabels[at].isEmpty) {
          emailLabels[at] = c.emailLabel(i);
        }
      }
    }
    final phones = <String>[], phoneLabels = <String>[];
    final seenPhones = <String>[];
    for (final c in sorted) {
      for (var i = 0; i < c.phones.length; i++) {
        final p = _clean(c.phones[i]);
        final k = _phone(p).isEmpty ? p : _phone(p);
        if (p.trim().isEmpty) continue;
        final at = seenPhones.indexOf(k);
        if (at < 0) {
          seenPhones.add(k);
          phones.add(p.trim());
          phoneLabels.add(c.phoneLabel(i));
        } else if (phoneLabels[at].isEmpty) {
          phoneLabels[at] = c.phoneLabel(i);
        }
      }
    }
    final addresses = <PostalAddress>[];
    for (final c in sorted) {
      for (final a in c.addresses) {
        if (!addresses.any((x) => x.text.toLowerCase() == a.text.toLowerCase())) addresses.add(a);
      }
    }
    final tags = <String>[];
    for (final c in sorted) {
      for (final t in c.tags) {
        if (!tags.any((x) => x.toLowerCase() == t.toLowerCase())) tags.add(t);
      }
    }
    final notes = <String>[];
    for (final c in sorted) {
      if (c.notes.trim().isNotEmpty && !notes.contains(c.notes.trim())) notes.add(c.notes.trim());
    }
    final photo = sorted.map((c) => c.photo).firstWhere((p) => p != null, orElse: () => null);
    final birthday = sorted.map((c) => c.birthday).firstWhere((b) => b != null, orElse: () => null);
    return main.copyWith(
      firstName: pick((c) => c.firstName),
      lastName: pick((c) => c.lastName),
      company: pick((c) => c.company),
      emails: emails,
      phones: phones,
      emailLabels: emailLabels,
      phoneLabels: phoneLabels,
      addresses: addresses,
      department: pick((c) => c.department),
      position: pick((c) => c.position),
      tags: tags,
      anniversary: sorted.map((c) => c.anniversary).firstWhere((b) => b != null, orElse: () => null),
      notes: notes.join('\n\n'),
      favorite: group.any((c) => c.favorite),
      photo: photo,
      birthday: birthday,
      birthdayOnly: group.every((c) => c.birthdayOnly),
    );
  }
}

/// vCard 3.0 eines Kontakts schreiben (gleich wie der Webmailer) – z. B. für den QR-Code der Visitenkarte.
class VcfExport {
  static String _esc(String s) => s.replaceAll('\\', '\\\\').replaceAll(';', '\\;').replaceAll(',', '\\,').replaceAll(RegExp(r'\r?\n'), '\\n');
  static String _two(int n) => n.toString().padLeft(2, '0');

  /// [compact]: ohne Notizen, Gruppen und Jahrestag (kleiner QR-Code)
  static String write(Contact c, {bool compact = false}) {
    final fn = '${c.firstName} ${c.lastName}'.trim().isNotEmpty ? '${c.firstName} ${c.lastName}'.trim() : (c.company.isNotEmpty ? c.company : (c.emails.firstOrNull ?? ''));
    final l = <String>['BEGIN:VCARD', 'VERSION:3.0', 'UID:${c.id}', 'N:${_esc(c.lastName)};${_esc(c.firstName)};;;', 'FN:${_esc(fn)}'];
    if (c.company.isNotEmpty || c.department.isNotEmpty) l.add('ORG:${_esc(c.company)}${c.department.isNotEmpty ? ';${_esc(c.department)}' : ''}');
    if (c.position.isNotEmpty) l.add('TITLE:${_esc(c.position)}');
    // Standard-Bezeichnungen als TYPE, alle anderen als Apple-Gruppe „itemN.…“ + X-ABLabel (gleich wie web/lib/vcard.ts)
    var item = 0;
    void field(String prop, String types, String value, String label) {
      final ab = ContactLabels.abLabel(label);
      final t = types.isNotEmpty ? ';TYPE=$types' : '';
      if (ab.isEmpty) {
        l.add('$prop$t:$value');
        return;
      }
      item++;
      l.add('item$item.$prop$t:$value');
      l.add('item$item.X-ABLabel:${_esc(ab)}');
    }

    for (var i = 0; i < c.emails.length; i++) {
      final t = ContactLabels.toVcf(c.emailLabel(i));
      field('EMAIL', ['INTERNET', if (t != 'INTERNET') t, if (i == 0) 'PREF'].join(','), c.emails[i], c.emailLabel(i));
    }
    for (var i = 0; i < c.phones.length; i++) {
      field('TEL', ContactLabels.toVcf(c.phoneLabel(i), phone: true), _esc(c.phones[i]), c.phoneLabel(i));
    }
    for (final a in c.addresses) {
      final t = a.label == 'work' ? 'WORK' : a.label == 'home' ? 'HOME' : '';
      field('ADR', t, ';;${_esc(a.street)};${_esc(a.city)};${_esc(a.region)};${_esc(a.zip)};${_esc(a.country)}', a.label);
    }
    final b = c.birthday;
    if (b != null) l.add(b.year != null ? 'BDAY:${b.year}-${_two(b.month)}-${_two(b.day)}' : 'BDAY:--${_two(b.month)}${_two(b.day)}');
    if (!compact) {
      final a = c.anniversary;
      // Apple-Schreibweise (vCard 3.0 kennt kein ANNIVERSARY): „itemN.X-ABDATE“ + Bezeichnung „Anniversary“, ohne Jahr 1604
      if (a != null) {
        item++;
        final md = '${_two(a.month)}-${_two(a.day)}';
        l.add(a.year != null ? 'item$item.X-ABDATE;type=pref:${a.year}-$md' : 'item$item.X-ABDATE;X-APPLE-OMIT-YEAR=1604;type=pref:1604-$md');
        l.add('item$item.X-ABLabel:_\$!<Anniversary>!\$_');
      }
      if (c.notes.isNotEmpty) l.add('NOTE:${_esc(c.notes)}');
      if (c.tags.isNotEmpty) l.add('CATEGORIES:${c.tags.map(_esc).join(',')}');
    }
    l.add('END:VCARD');
    return '${l.join('\r\n')}\r\n';
  }
}
