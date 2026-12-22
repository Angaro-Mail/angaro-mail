import 'dart:convert';
import 'dart:async';

import 'contacts.dart';
import 'extensions.dart';
import 'mail_service.dart';
import 'mail_store.dart';

/// Bequemer Zugriff auf die abgeglichenen Nutzerdaten (Adressbuch, Vorlagen,
/// Signaturen, geplante Mails, Design). Gespeichert in [MailStore.docs].
class UserData {
  UserData(this.store);

  final MailStore store;

  // ---------------------------------------------------------- Kontakte

  /// Aktive Kontakte (ohne Papierkorb)
  List<Contact> contacts() =>
      [for (final (id, j) in store.docs('contacts')) if (j['deletedAt'] == null) Contact.fromJson(id, j)]
        ..sort((a, b) => a.sortKey.compareTo(b.sortKey));

  /// Papierkorb: gelöschte Kontakte der letzten 30 Tage (ältere werden hier endgültig entfernt)
  List<Contact> trashedContacts({DateTime? now}) {
    final limit = (now ?? DateTime.now()).subtract(const Duration(days: 30));
    final out = <Contact>[];
    for (final (id, j) in store.docs('contacts')) {
      if (j['deletedAt'] == null) continue;
      final c = Contact.fromJson(id, j);
      if (c.deletedAt!.isBefore(limit)) {
        store.deleteDoc('contacts', id);
      } else {
        out.add(c);
      }
    }
    return out..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
  }

  Contact? contact(String id) {
    final j = store.doc('contacts', id);
    return j == null ? null : Contact.fromJson(id, j);
  }

  Contact? contactForEmail(String email) {
    final id = store.contactIdForEmail(email);
    return id == null ? null : contact(id);
  }

  void saveContact(Contact c) => store.putDoc('contacts', c.id, c.copyWith().toJson());
  /// In den Papierkorb (30 Tage wiederherstellbar)
  void deleteContact(String id) {
    final c = contact(id);
    if (c == null) return;
    saveContact(c.copyWith(deletedAt: DateTime.now()));
  }

  void restoreContact(String id) {
    final c = contact(id);
    if (c != null) saveContact(c.copyWith(restore: true));
  }

  /// Endgültig löschen (aus dem Papierkorb)
  void purgeContact(String id) => store.deleteDoc('contacts', id);

  /// Eigene Visitenkarte: welcher Kontakt bin ich (settings/my_card, gleich im Webmailer)
  String? get myCardId => store.doc('settings', 'my_card')?['id'] as String?;
  set myCardId(String? id) => store.putDoc('settings', 'my_card', {'id': id});

  // Kontakt-Gruppen: gewähltes Symbol je Gruppe und ausgeblendete Vorschläge (settings/contact_groups, gleich im Webmailer).
  // Schlüssel sind die Gruppennamen in Kleinbuchstaben.
  Map<String, Object?> get _groups => store.doc('settings', 'contact_groups') ?? const {};

  String? groupIcon(String name) => (_groups['icons'] as Map?)?[name.toLowerCase()] as String?;

  Set<String> get hiddenGroupSuggestions => {for (final x in (_groups['hidden'] as List?) ?? const []) '$x'};

  void _putGroups({Map<String, String>? icons, Set<String>? hidden}) => store.putDoc('settings', 'contact_groups', {
        'icons': icons ?? {for (final e in ((_groups['icons'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
        'hidden': (hidden ?? hiddenGroupSuggestions).toList()..sort(),
      });

  Map<String, String> get _icons => {for (final e in ((_groups['icons'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};

  /// Symbol setzen (null = automatisch nach dem Namen); macht einen ausgeblendeten Vorschlag wieder sichtbar
  void setGroupIcon(String name, String? icon) {
    final m = _icons;
    icon == null ? m.remove(name.toLowerCase()) : m[name.toLowerCase()] = icon;
    _putGroups(icons: m, hidden: hiddenGroupSuggestions..remove(name.toLowerCase()));
  }

  /// Umbenannt: Symbol wandert mit
  void renameGroupMeta(String from, String to) {
    final m = _icons;
    final v = m.remove(from.toLowerCase());
    if (v != null) m[to.toLowerCase()] = v;
    _putGroups(icons: m);
  }

  /// Aufgelöst: Symbol weg, gleichnamiger Vorschlag wird nicht mehr angezeigt
  void dissolveGroupMeta(String name) {
    final m = _icons..remove(name.toLowerCase());
    _putGroups(icons: m, hidden: hiddenGroupSuggestions..add(name.toLowerCase()));
  }

  /// Ausgeblendete Vorschläge wieder anzeigen
  void restoreGroupSuggestions() => _putGroups(hidden: {});

  List<UpcomingBirthday> upcomingBirthdays({int days = 30, DateTime? now}) =>
      Birthdays.upcoming(contacts(), days: days, now: now);

  // ----------------------------------------------------------- Vorlagen

  List<MailTemplate> templates() =>
      [for (final (id, j) in store.docs('templates')) MailTemplate.fromJson(id, j)]
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  void saveTemplate(MailTemplate t) => store.putDoc('templates', t.id, t.toJson());
  void deleteTemplate(String id) => store.deleteDoc('templates', id);

  // --------------------------------------------------------- Signaturen

  List<Signature> signatures({String? accountEmail}) => [
        for (final (id, j) in store.docs('signatures'))
          if (accountEmail == null || j['accountEmail'] == null || j['accountEmail'] == accountEmail)
            Signature.fromJson(id, j),
      ];

  void saveSignature(Signature s) => store.putDoc('signatures', s.id, s.toJson());
  void deleteSignature(String id) => store.deleteDoc('signatures', id);

  // ------------------------------------------------------ Geplante Mails

  List<ScheduledMail> scheduled() =>
      [for (final (id, j) in store.docs('scheduled')) ScheduledMail.fromJson(id, j)]
        ..sort((a, b) => a.sendAt.compareTo(b.sendAt));

  void schedule(ScheduledMail m) => store.putDoc('scheduled', m.id, m.toJson());
  void cancelScheduled(String id) => store.deleteDoc('scheduled', id);

  // ------------------------------------------------------------- Design

  // Farbwelt und Schrift gelten entweder auf allen Geräten (verschlüsselt abgeglichen) oder nur auf diesem
  // Gerät ('design.local': {"colors": {...}, "font": "..."} – vorhandene Teile überschreiben den Abgleich).
  static const _localKey = 'design.local';

  Map<String, Object?> _local() {
    try {
      return (jsonDecode(store.kvGet(_localKey) ?? '{}') as Map).cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  void _setLocal(Map<String, Object?> m) => store.kvSet(_localKey, m.isEmpty ? null : jsonEncode(m));

  AppearanceSettings syncedAppearance() {
    final j = store.doc('settings', 'appearance');
    return j == null ? const AppearanceSettings() : AppearanceSettings.fromJson(j);
  }

  bool get colorsLocal => _local()['colors'] is Map;
  bool get fontLocal => _local()['font'] is String;

  /// Wirksames Design auf diesem Gerät
  AppearanceSettings appearance() {
    final s = syncedAppearance();
    final l = _local();
    final c = l['colors'] is Map ? AppearanceSettings.fromJson((l['colors'] as Map).cast<String, Object?>()) : s;
    final font = l['font'] is String && AppearanceSettings.fonts.containsKey(l['font']) ? l['font']! as String : s.font;
    return AppearanceSettings(palette: c.palette, pureBlack: c.pureBlack, accent: c.accent, side: c.side, font: font, mid: c.mid, right: c.right, glow: c.glow, compact: s.compact, threads: s.threads, calm: s.calm);
  }

  /// Speichert dort, wo der jeweilige Teil gerade gilt (dieses Gerät oder alle)
  void setAppearance(AppearanceSettings a) {
    final l = _local();
    final s = syncedAppearance();
    final colorsHere = l['colors'] is Map, fontHere = l['font'] is String;
    if (colorsHere) l['colors'] = {'palette': a.palette, 'pureBlack': a.pureBlack, if (a.accent != null) 'accent': a.accent, if (a.side != null) 'side': a.side, if (a.mid != null) 'mid': a.mid, if (a.right != null) 'right': a.right, if (a.glow != null) 'glow': a.glow};
    if (fontHere) l['font'] = a.font;
    if (colorsHere || fontHere) _setLocal(l);
    final next = AppearanceSettings(
      palette: colorsHere ? s.palette : a.palette,
      pureBlack: colorsHere ? s.pureBlack : a.pureBlack,
      accent: colorsHere ? s.accent : a.accent,
      side: colorsHere ? s.side : a.side,
      font: fontHere ? s.font : a.font,
      mid: colorsHere ? s.mid : a.mid,
      right: colorsHere ? s.right : a.right,
      // Hintergrund-Verlauf (Design → Hintergrund) gehört zu den Farben
      glow: colorsHere ? s.glow : a.glow,
      // Kompakte Mail-Liste gilt für alle Geräte
      compact: a.compact,
      threads: a.threads,
      // Stil „Ruhig“ gilt für alle Geräte
      calm: a.calm,
    );
    if (jsonEncode(next.toJson()) != jsonEncode(s.toJson())) store.putDoc('settings', 'appearance', next.toJson());
  }

  /// „Nur auf diesem Gerät“: an = jetziger Stand bleibt hier, Änderungen gehen nicht mehr an andere Geräte;
  /// aus = jetziger Stand gilt ab sofort für alle Geräte.
  void setDesignScope({bool? colorsLocal, bool? fontLocal}) {
    final cur = appearance();
    final l = _local();
    if (colorsLocal != null) {
      if (colorsLocal) {
        l['colors'] = {'palette': cur.palette, 'pureBlack': cur.pureBlack, if (cur.accent != null) 'accent': cur.accent, if (cur.side != null) 'side': cur.side, if (cur.mid != null) 'mid': cur.mid, if (cur.right != null) 'right': cur.right, if (cur.glow != null) 'glow': cur.glow};
      } else {
        l.remove('colors');
      }
    }
    if (fontLocal != null) {
      if (fontLocal) {
        l['font'] = cur.font;
      } else {
        l.remove('font');
      }
    }
    _setLocal(l);
    setAppearance(cur);
  }
}

/// Versendet fällige geplante Mails. Mit Angaro-Konto übernimmt genau ein
/// Gerät jede Mail ([claim]); ohne Konto sendet dieses Gerät selbst.
class ScheduledSender {
  ScheduledSender(this.service, this.data, {this.claim});

  final MailService service;
  final UserData data;
  final Future<bool> Function(String id)? claim;
  bool _running = false;

  /// Liefert die Anzahl gesendeter Mails.
  Future<int> sendDue({DateTime? now}) async {
    if (_running) return 0;
    _running = true;
    var sent = 0;
    try {
      final t = now ?? DateTime.now();
      for (final m in data.scheduled()) {
        if (m.sendAt.isAfter(t)) continue;
        if (m.serverId != null) continue; // sendet der Push-Dienst
        final account = data.store.accountByEmail(m.accountEmail);
        if (account == null) continue; // ein anderes Gerät mit dem Konto sendet
        if (claim != null && !await claim!(m.id)) continue;
        try {
          await service.send(m.message.withAccount(account.id));
          data.cancelScheduled(m.id);
          sent++;
        } catch (_) {
          // nächster Versuch beim nächsten Durchlauf
        }
      }
    } finally {
      _running = false;
    }
    return sent;
  }
}
