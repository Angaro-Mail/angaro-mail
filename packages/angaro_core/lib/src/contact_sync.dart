// Kontakte mit dem Adressbuch des Mail-Kontos abgleichen (CardDAV, beide Richtungen) – gleich wie im Webmailer
// (web/lib/contact-sync.ts + contact-sync-run.ts). Die Adressbuch-Zugriffe laufen über angaro.io/api/cal (cards, cardput, delete).
import 'dart:async';
import 'dart:convert';

import 'contacts.dart';
import 'mail_store.dart';

/// Karte im Adressbuch
class RemoteCard {
  const RemoteCard(this.href, this.etag, this.vcf);
  final String href;
  final String? etag;
  final String vcf;

  static RemoteCard? fromJson(Object? j) {
    if (j is! Map || j['href'] is! String || j['vcf'] is! String) return null;
    return RemoteCard(j['href'] as String, j['etag'] as String?, j['vcf'] as String);
  }
}

class ContactPut {
  ContactPut(this.contact, this.href, this.etag, [this.vcf]);
  final Contact contact;
  final String? href;
  final String? etag;

  /// Bisherige Karte (für [ContactSync.mergeCard])
  final String? vcf;
}

class ContactRemove {
  ContactRemove(this.contact, this.href, this.etag);
  final Contact contact;
  final String href;
  final String? etag;
}

class ContactSyncPlan {
  /// Kontakte mit neuen Angaben aus dem Adressbuch (Kontakt mit neuem `dav`)
  final save = <Contact>[];

  /// Im Adressbuch gelöscht → in den Papierkorb
  final trash = <Contact>[];

  /// Hochladen (neu: ohne href)
  final put = <ContactPut>[];

  /// Im Adressbuch löschen (in Angaro gelöscht)
  final remove = <ContactRemove>[];

  /// Unverändert, aber mit alter Prüfsumme → auf Fassung 2 umstellen
  final upgrade = <Contact>[];
}

class ContactSync {
  ContactSync._();

  /// Kurze Prüfsumme (FNV-1a über UTF-16, wie hashText in contact-sync.ts)
  static String hashText(String s) {
    var h = 0x811c9dc5;
    for (final u in s.codeUnits) {
      h ^= u;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  /// Abgeglichene Angaben in fester Reihenfolge (= canonOf im Webmailer)
  static List<Object?> canonOf(Contact c) {
    List<String> at(List<String> l, int n) => [for (var i = 0; i < n; i++) i < l.length ? l[i] : ''];
    List<int>? day(Birthday? b) => b == null ? null : [b.day, b.month, b.year ?? 0];
    return [
      c.firstName, c.lastName, c.company, c.department, c.position,
      c.emails, at(c.emailLabels, c.emails.length), c.phones, at(c.phoneLabels, c.phones.length),
      [for (final a in c.addresses) [a.label, a.street, a.zip, a.city, a.region, a.country]],
      day(c.birthday), day(c.anniversary), c.notes, c.tags,
    ];
  }

  /// Prüfsumme Fassung 2 („2:…“) – gemeinsame Fälle web/test/contact-hash-vectors.json
  static String hashOf(Contact c) => '2:${hashText(jsonEncode(canonOf(c)))}';

  /// vCard eines Kontakts (ohne Bild)
  static String cardOf(Contact c) => VcfExport.write(c);

  static const _own = {
    'BEGIN', 'END', 'VERSION', 'UID', 'N', 'FN', 'ORG', 'TITLE', 'EMAIL', 'TEL', 'ADR', 'BDAY', 'ANNIVERSARY', 'X-ANNIVERSARY', 'NOTE',
    'CATEGORIES', 'REV', 'PRODID',
  };
  static final _anniv = RegExp(r'^_\$!<Anniversary>!\$_$', caseSensitive: false);

  /// Eigene vCard mit den Feldern der Karte im Adressbuch zusammenführen, die Angaro nicht kennt (Bild, Spitzname, Webseiten …)
  static String mergeCard(String ours, String? remote) {
    if (remote == null || remote.isEmpty) return ours;
    final lines = remote
        .replaceAll(RegExp(r'\r\n[ \t]'), '')
        .replaceAll(RegExp(r'\n[ \t]'), '')
        .split(RegExp(r'\r?\n'))
        .where((l) => l.trim().isNotEmpty)
        .toList();
    (String?, String) nameOf(String l) {
      final i = l.indexOf(':');
      final head = (i < 0 ? '' : l.substring(0, i)).split(';').first;
      final g = RegExp(r'^([^.]+)\.').firstMatch(head)?.group(1)?.toLowerCase();
      return (g, head.replaceFirst(RegExp(r'^[^.]+\.'), '').toUpperCase());
    }

    final ownGroups = <String>{};
    for (final l in lines) {
      final (g, name) = nameOf(l);
      if (g == null) continue;
      if (_own.contains(name)) ownGroups.add(g);
      if (name == 'X-ABLABEL' && _anniv.hasMatch(l.substring(l.indexOf(':') + 1).trim())) ownGroups.add(g);
    }
    final keep = <String>[];
    final rename = <String, String>{};
    for (final l in lines) {
      final (g, name) = nameOf(l);
      if (!l.contains(':') || _own.contains(name) || (g != null && ownGroups.contains(g))) continue;
      if (g == null) {
        keep.add(l);
        continue;
      }
      final n = rename.putIfAbsent(g, () => 'keep${rename.length + 1}');
      keep.add('$n${l.substring(g.length)}');
    }
    if (keep.isEmpty) return ours;
    final end = ours.lastIndexOf('END:VCARD');
    return '${ours.substring(0, end)}${keep.join('\r\n')}\r\n${ours.substring(end)}';
  }

  /// UID einer vCard
  static String? uidOf(String vcf) {
    final m = RegExp(r'(?:^|\n)UID(?:;[^:\n]*)?:([^\r\n]+)', caseSensitive: false).firstMatch(vcf.replaceAll(RegExp(r'\r\n[ \t]'), ''));
    return m?.group(1)?.trim().replaceFirst(RegExp('^urn:uuid:', caseSensitive: false), '');
  }

  static Map<String, Object?> dav(String book, String href, String? etag, String hash) => {'book': book, 'href': href, 'etag': etag, 'hash': hash};

  /// Kontakt aus einer Karte (behält ID, Bild und Favorit eines vorhandenen Kontakts)
  static Contact? contactFrom(RemoteCard card, String book, {required String id, Contact? base}) {
    final list = VcfImport.parse(card.vcf);
    if (list.isEmpty) return null;
    final p = list.first;
    final c = Contact(
      id: id, firstName: p.firstName, lastName: p.lastName, company: p.company, emails: p.emails, phones: p.phones,
      emailLabels: p.emailLabels, phoneLabels: p.phoneLabels, addresses: p.addresses, department: p.department, position: p.position,
      birthday: p.birthday, anniversary: p.anniversary, notes: p.notes, tags: p.tags,
      favorite: base?.favorite ?? false, photo: base?.photo,
    );
    return withDav(c, dav(book, card.href, card.etag, hashOf(c)));
  }

  static Contact withDav(Contact c, Map<String, Object?>? dav) {
    final j = c.toJson()..remove('dav');
    if (dav != null) j['dav'] = dav;
    return Contact.fromJson(c.id, j);
  }

  static bool _birthdayOnly(Contact c) =>
      c.birthday != null && c.emails.isEmpty && c.phones.isEmpty && c.company.trim().isEmpty && c.notes.trim().isEmpty && c.photo == null &&
      c.addresses.isEmpty && c.position.trim().isEmpty && c.department.trim().isEmpty;

  /// Abgleich planen (Regeln wie planSync im Webmailer). [lastSync]: Zeitpunkt des letzten Abgleichs – nur für Verknüpfungen mit
  /// alter Prüfsumme (vom Webmailer vor Fassung 2): dann gilt ein Kontakt als geändert, wenn er danach bearbeitet wurde.
  static ContactSyncPlan plan(List<Contact> local, List<RemoteCard> remote, String book, String Function() newId, {int lastSync = 0}) {
    final plan = ContactSyncPlan();
    final byHref = {for (final r in remote) r.href: r};
    final byUid = <String, RemoteCard>{};
    for (final r in remote) {
      final u = uidOf(r.vcf);
      if (u != null) byUid[u] = r;
    }
    final used = <String>{};
    for (final c in local) {
      final d = c.dav;
      final linked = d != null && d['book'] == book && d['href'] is String ? d : null;
      final r = (linked != null ? byHref[linked['href']] : null) ?? byUid[c.id];
      if (r != null) used.add(r.href);
      if (c.deletedAt != null) {
        if (r != null) plan.remove.add(ContactRemove(c, r.href, r.etag));
        continue;
      }
      if (_birthdayOnly(c)) continue;
      final hash = '${linked?['hash'] ?? ''}';
      final v2 = hash.startsWith('2:');
      final localChanged = linked == null || (v2 ? hashOf(c) != hash : c.modifiedAt.millisecondsSinceEpoch > lastSync);
      if (r == null) {
        if (linked != null && !localChanged) {
          plan.trash.add(c);
        } else {
          plan.put.add(ContactPut(c, null, null));
        }
        continue;
      }
      final remoteChanged = linked == null || linked['etag'] != r.etag || linked['href'] != r.href;
      if (linked != null && localChanged) {
        plan.put.add(ContactPut(c, r.href, r.etag, r.vcf));
      } else if (remoteChanged) {
        final next = contactFrom(r, book, id: c.id, base: c);
        if (next != null) plan.save.add(next);
      } else if (!v2) {
        plan.upgrade.add(withDav(c, {...linked, 'hash': hashOf(c)}));
      }
    }
    for (final r in remote) {
      if (used.contains(r.href)) continue;
      final uid = uidOf(r.vcf);
      final id = uid != null && RegExp(r'^[\w.@-]{1,120}$').hasMatch(uid) && !local.any((c) => c.id == uid) ? uid : newId();
      final c = contactFrom(r, book, id: id);
      if (c != null) plan.save.add(c);
    }
    return plan;
  }

  static Future<({int fromBook, int toBook, int removed})>? _running;

  /// Abgleich ausführen (nie zweimal gleichzeitig). [cal]: Aufruf von angaro.io/api/cal/`action` für das Konto aus [cfg].
  /// [cfg] = settings/contact_sync ({on, account, book, bookName, lastSync}); danach wird lastSync über [saveCfg] gesetzt.
  static Future<({int fromBook, int toBook, int removed})> run({
    required MailStore store,
    required Map<String, Object?> cfg,
    required Future<Map<String, Object?>> Function(String action, Map<String, Object?> body) cal,
    required void Function(Map<String, Object?> cfg) saveCfg,
  }) =>
      _running ??= _run(store, cfg, cal, saveCfg).whenComplete(() => _running = null);

  static Future<({int fromBook, int toBook, int removed})> _run(MailStore store, Map<String, Object?> cfg,
      Future<Map<String, Object?>> Function(String, Map<String, Object?>) cal, void Function(Map<String, Object?>) saveCfg) async {
    final book = '${cfg['book'] ?? ''}';
    if (book.isEmpty) throw StateError('no_book');
    final res = await cal('cards', {'book': book});
    final cards = (res['cards'] as List? ?? const []).map(RemoteCard.fromJson).whereType<RemoteCard>().toList();
    final local = [for (final (id, j) in store.docs('contacts')) Contact.fromJson(id, j)];
    final last = cfg['lastSync'] is num ? (cfg['lastSync'] as num).toInt() : 0;
    final p = plan(local, cards, book, newUuid, lastSync: last);
    void put(Contact c) => store.putDoc('contacts', c.id, c.toJson());
    var a = 0, b = 0, d = 0;
    for (final c in p.save) {
      put(c);
      a++;
    }
    p.upgrade.forEach(put);
    for (final c in p.trash) {
      final j = c.toJson()
        ..remove('dav')
        ..['deletedAt'] = DateTime.now().millisecondsSinceEpoch;
      store.putDoc('contacts', c.id, j);
      d++;
    }
    for (final x in p.put) {
      try {
        final r = await cal('cardput', {
          'book': book, 'uid': x.contact.id, 'vcf': mergeCard(cardOf(x.contact), x.vcf), 'href': x.href, 'etag': x.etag,
        });
        put(withDav(x.contact, dav(book, '${r['href']}', r['etag'] as String?, hashOf(x.contact))));
        b++;
      } catch (_) {
        // Konflikt oder abgelehnt – beim nächsten Abgleich erneut
      }
    }
    for (final x in p.remove) {
      try {
        await cal('delete', {'href': x.href, 'etag': x.etag});
        put(withDav(x.contact, null));
        d++;
      } catch (_) {/* später erneut */}
    }
    saveCfg({...cfg, 'lastSync': DateTime.now().millisecondsSinceEpoch});
    return (fromBook: a, toBook: b, removed: d);
  }
}
