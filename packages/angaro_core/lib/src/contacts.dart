import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Ein Eintrag im Angaro-Adressbuch (wird verschlüsselt abgeglichen).
class Contact {
  Contact({
    String? id,
    this.firstName = '',
    this.lastName = '',
    this.company = '',
    this.emails = const [],
    this.phones = const [],
    this.birthday,
    this.notes = '',
    this.favorite = false,
    this.photo,
    this.birthdayOnly = false,
    DateTime? modifiedAt,
  })  : id = id ?? newUuid(),
        modifiedAt = modifiedAt ?? DateTime.now();

  final String id;
  final String firstName;
  final String lastName;
  final String company;
  final List<String> emails;
  final List<String> phones;
  final Birthday? birthday;
  final String notes;
  final bool favorite;

  /// Eigenes Bild (Foto bzw. Firmenlogo) als data:-URL, klein (≈128 px). Hat Vorrang vor
  /// automatisch geladenen Logos und wird mit dem Kontakt Ende-zu-Ende-verschlüsselt abgeglichen.
  final String? photo;

  /// Nur für die Geburtstagserinnerung gespeichert (Liste „Geburtstage“, nicht „Kontakte“)
  final bool birthdayOnly;

  /// Gehört zu den Geburtstagen statt zu den Kontakten: ausdrücklich so gespeichert – oder nur
  /// Name + Geburtstag ohne Adresse, Telefon und Firma (ältere Einträge).
  bool get isBirthdayOnly =>
      birthday != null && (birthdayOnly || (emails.isEmpty && phones.isEmpty && company.trim().isEmpty));

  /// Nur Name und Geburtstag eingegeben → eindeutig ein Geburtstag
  static bool onlyNameAndBirthday({required Birthday? birthday, required List<String> emails, required List<String> phones,
          required String company, required String notes, String? photo}) =>
      birthday != null && emails.isEmpty && phones.isEmpty && company.trim().isEmpty && notes.trim().isEmpty && photo == null;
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

  Contact copyWith({
    String? firstName,
    String? lastName,
    String? company,
    List<String>? emails,
    List<String>? phones,
    Birthday? birthday,
    bool clearBirthday = false,
    String? notes,
    bool? favorite,
    String? photo,
    bool clearPhoto = false,
    bool? birthdayOnly,
  }) =>
      Contact(
        id: id,
        firstName: firstName ?? this.firstName,
        lastName: lastName ?? this.lastName,
        company: company ?? this.company,
        emails: emails ?? this.emails,
        phones: phones ?? this.phones,
        birthday: clearBirthday ? null : (birthday ?? this.birthday),
        notes: notes ?? this.notes,
        favorite: favorite ?? this.favorite,
        photo: clearPhoto ? null : (photo ?? this.photo),
        birthdayOnly: birthdayOnly ?? this.birthdayOnly,
      );

  Map<String, Object?> toJson() => {
        'firstName': firstName,
        'lastName': lastName,
        'company': company,
        'emails': emails,
        'phones': phones,
        'birthday': birthday?.toJson(),
        'notes': notes,
        'favorite': favorite,
        if (photo != null) 'photo': photo,
        if (birthdayOnly) 'birthdayOnly': true,
        'modifiedAt': modifiedAt.millisecondsSinceEpoch,
      };

  factory Contact.fromJson(String id, Map<String, Object?> j) => Contact(
        id: id,
        firstName: j['firstName'] as String? ?? '',
        lastName: j['lastName'] as String? ?? '',
        company: j['company'] as String? ?? '',
        emails: (j['emails'] as List?)?.cast<String>() ?? const [],
        phones: (j['phones'] as List?)?.cast<String>() ?? const [],
        birthday: j['birthday'] == null ? null : Birthday.fromJson(j['birthday'] as Map<String, Object?>),
        notes: j['notes'] as String? ?? '',
        favorite: j['favorite'] as bool? ?? false,
        birthdayOnly: j['birthdayOnly'] == true,
        photo: j['photo'] is String && (j['photo'] as String).startsWith('data:image/') ? j['photo'] as String : null,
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
  });

  final String firstName;
  final String lastName;
  final String company;
  final List<String> emails;
  final List<String> phones;
  final Birthday? birthday;
  final String? photo; // data:image/png;base64,…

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
      var first = '', last = '', fn = '', company = '';
      final emails = <String>[], phones = <String>[];
      Birthday? birthday;
      String? photo;
      for (final raw in card.split('\n')) {
        final i = raw.indexOf(':');
        if (i < 0) continue;
        final head = raw.substring(0, i);
        var value = raw.substring(i + 1).trim();
        final parts = head.split(';');
        final name = parts.first.replaceFirst(RegExp(r'^item\d+\.', caseSensitive: false), '').toUpperCase();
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
            if (e.contains('@') && !emails.contains(e)) emails.add(e);
          case 'TEL':
            final t = _esc(value).replaceFirst(RegExp('^tel:', caseSensitive: false), '').trim();
            if (t.isNotEmpty && !phones.contains(t)) phones.add(t);
          case 'ORG':
            company = _esc(value.split(';').first).trim();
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
      if (first.isEmpty && last.isEmpty && fn.isNotEmpty) {
        final p = fn.split(RegExp(r'\s+'));
        last = p.length > 1 ? p.removeLast() : '';
        first = p.join(' ');
      }
      if (first.isEmpty && last.isEmpty && company.isEmpty && emails.isEmpty) continue;
      out.add(ImportedContact(firstName: first, lastName: last, company: company, emails: emails, phones: phones, birthday: birthday, photo: photo));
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

  static Contact _of(ImportedContact f) => Contact(
        firstName: f.firstName.trim(),
        lastName: f.lastName.trim(),
        company: f.company.trim(),
        emails: [for (final e in f.emails) if (e.trim().isNotEmpty) e.trim()],
        phones: [for (final p in f.phones) if (p.trim().isNotEmpty) p.trim()],
        birthday: f.birthday,
        photo: f.photo,
        birthdayOnly: !f.hasEmail,
      );

  /// [merged] mit der ID von [keep] (beim Zusammenführen kann sonst die ID des neuen Eintrags gewinnen)
  static Contact _withId(Contact keep, Contact merged) => Contact(
        id: keep.id,
        firstName: merged.firstName,
        lastName: merged.lastName,
        company: merged.company,
        emails: merged.emails,
        phones: merged.phones,
        birthday: merged.birthday,
        notes: merged.notes,
        favorite: merged.favorite,
        photo: merged.photo,
        birthdayOnly: merged.birthdayOnly,
      );

  static bool _same(Contact a, Contact b) =>
      a.firstName == b.firstName && a.lastName == b.lastName && a.company == b.company &&
      a.emails.join('\n') == b.emails.join('\n') && a.phones.join('\n') == b.phones.join('\n') &&
      a.birthday?.day == b.birthday?.day && a.birthday?.month == b.birthday?.month && a.birthday?.year == b.birthday?.year &&
      a.photo == b.photo && a.birthdayOnly == b.birthdayOnly;

  /// Gleicher Name oder gleiche E-Mail = derselbe Kontakt → Angaben ergänzen statt doppelt anlegen.
  /// Einträge ohne E-Mail und ohne Geburtstag werden übersprungen.
  static ContactImport plan(List<Contact> contacts, Iterable<ImportedContact> found) {
    // Adressbuch selbst kann doppelte Einträge haben → erst dort zusammenfassen
    final incoming = <Contact>[];
    for (final f in found) {
      if (!f.useful || _key(f.firstName, f.lastName).isEmpty && !f.hasEmail) continue;
      final c = _of(f);
      final mails = c.emails.map((e) => e.toLowerCase()).toSet();
      final i = incoming.indexWhere((x) =>
          (_key(x.firstName, x.lastName).isNotEmpty && _key(x.firstName, x.lastName) == _key(c.firstName, c.lastName)) ||
          x.emails.any((e) => mails.contains(e.toLowerCase())));
      if (i < 0) {
        incoming.add(c);
      } else {
        incoming[i] = _withId(incoming[i], ContactDuplicates.merge([incoming[i], c]));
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
        create.add(c);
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
      // Nur anbieten, wenn wirklich etwas Wichtiges dazukommt (neue E-Mail oder Geburtstag) –
      // ein in Angaro entferntes Bild, eine gelöschte Nummer o. Ä. soll den Kontakt nicht wieder auftauchen lassen
      final have = match.emails.map((e) => e.toLowerCase()).toSet();
      final gains = c.emails.any((e) => !have.contains(e.toLowerCase())) || (match.birthday == null && c.birthday != null);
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
  static String _phone(String p) {
    final d = p.replaceAll(RegExp(r'\D'), '');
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
        for (final e in c.emails) if (e.trim().isNotEmpty) 'e:${e.trim().toLowerCase()}',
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
    final emails = <String>[];
    for (final c in sorted) {
      for (final e in c.emails) {
        if (e.trim().isNotEmpty && !emails.any((x) => x.toLowerCase() == e.trim().toLowerCase())) emails.add(e.trim());
      }
    }
    final phones = <String>[];
    final seenPhones = <String>{};
    for (final c in sorted) {
      for (final p in c.phones) {
        final k = _phone(p).isEmpty ? p.trim() : _phone(p);
        if (p.trim().isNotEmpty && seenPhones.add(k)) phones.add(p.trim());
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
      notes: notes.join('\n\n'),
      favorite: group.any((c) => c.favorite),
      photo: photo,
      birthday: birthday,
      birthdayOnly: group.every((c) => c.birthdayOnly),
    );
  }
}
