// Verlauf eines Kontakts: Notizen mit Datum und Uhrzeit, abgelegte Mails und gemeinsame Termine (Angaro-Kalender).
// Gespeichert in der Sammlung „contact_log“ (Ende-zu-Ende verschlüsselt abgeglichen) – gleich im Webmailer
// (web/lib/contact-log.ts). Von Mails wird nur ein Verweis gemerkt (Betreff, Absender, Zeitpunkt, Konto/Ordner/UID,
// Message-ID), keine Kopie – ist die Mail gelöscht, bleibt der Eintrag mit Betreff stehen.
import 'dart:math';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart' show AppScope;
import '../calendar/calendar_data.dart' show CalendarRepo;
import '../l10n/tr.dart';
import '../services/errors.dart';
import '../state/app_controller.dart';
import 'contact_detail.dart' show ContactPage;
import 'format.dart';
import 'message_view.dart' show MessageScreen, mailRoute;
import 'style.dart';

const contactLogCollection = 'contact_log';

class ContactLogEntry {
  ContactLogEntry(this.id, this.data);

  final String id;
  final Map<String, Object?> data;

  String get contact => data['contact'] as String? ?? '';
  String get kind => data['kind'] as String? ?? 'note';
  int get at => (data['at'] as num?)?.toInt() ?? 0;
  String get text => data['text'] as String? ?? '';
  Map<String, Object?>? get mail => (data['mail'] as Map?)?.cast<String, Object?>();
}

String _newId() => 'cl-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 30).toRadixString(36)}';

List<ContactLogEntry> contactLogFor(MailStore store, String contactId) => [
      for (final (id, d) in store.docs(contactLogCollection))
        if (d['contact'] == contactId) ContactLogEntry(id, d),
    ];

void addContactNote(MailStore store, String contactId, String text) {
  final now = DateTime.now().millisecondsSinceEpoch;
  store.putDoc(contactLogCollection, _newId(), {'contact': contactId, 'kind': 'note', 'at': now, 'text': text.trim(), 'updated': now});
}

/// Mail bei einem oder mehreren Kontakten ablegen
void logMailToContacts(MailStore store, Iterable<String> contactIds, MessageSummary m, String accountEmail, String note) {
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final id in contactIds) {
    store.putDoc(contactLogCollection, _newId(), {
      'contact': id,
      'kind': 'mail',
      'at': m.date.millisecondsSinceEpoch,
      'text': note.trim(),
      'updated': now,
      'mail': {
        'subject': m.subject,
        'from': m.from.email,
        'fromName': m.from.name ?? '',
        'account': accountEmail,
        'folder': m.folderPath,
        'uid': m.uid,
        if (m.messageId != null) 'messageId': m.messageId,
      },
    });
  }
}

/// Reiter „Verlauf“ in der Kontaktansicht
class ContactLogView extends StatefulWidget {
  const ContactLogView({super.key, required this.contact});

  final Contact contact;

  @override
  State<ContactLogView> createState() => _ContactLogViewState();
}

class _ContactLogViewState extends State<ContactLogView> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _add(AppController c) {
    final v = _note.text.trim();
    if (v.isEmpty) return;
    addContactNote(c.store, widget.contact.id, v);
    _note.clear();
    setState(() {});
  }

  Future<void> _edit(AppController c, ContactLogEntry e) async {
    final ctl = TextEditingController(text: e.text);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, e.kind == 'mail' ? tr('Notiz zur Mail') : tr('Notiz bearbeiten')),
        content: TextField(controller: ctl, autofocus: true, minLines: 2, maxLines: 8),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, '\u0000del'),
            child: Text(e.kind == 'mail' ? tr('Aus dem Verlauf entfernen') : tr('Löschen'), style: const TextStyle(color: Color(0xFFB3412E))),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(tr('Speichern'))),
        ],
      ),
    );
    ctl.dispose();
    if (r == null) return;
    if (r == '\u0000del' || (e.kind == 'note' && r.trim().isEmpty)) {
      c.store.deleteDoc(contactLogCollection, e.id);
    } else {
      c.store.putDoc(contactLogCollection, e.id, {...e.data, 'text': r.trim(), 'updated': DateTime.now().millisecondsSinceEpoch});
    }
    if (mounted) setState(() {});
  }

  void _openMail(AppController c, Map<String, Object?> m) {
    final acc = c.allAccounts.where((x) => x.email.toLowerCase() == (m['account'] as String? ?? '').toLowerCase()).firstOrNull;
    final folder = m['folder'] as String?;
    final uid = (m['uid'] as num?)?.toInt();
    MessageRef? ref;
    if (acc != null && folder != null && uid != null && c.store.message(MessageRef(acc.id, folder, uid)) != null) {
      ref = MessageRef(acc.id, folder, uid);
    } else if (acc != null && folder != null && m['messageId'] is String) {
      ref = c.store.messageByMessageId(acc.id, folder, m['messageId'] as String)?.ref;
    }
    if (ref == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText('E502'))));
      return;
    }
    c.open(ref);
    Navigator.of(context).push(mailRoute(MessageScreen(messageRef: ref)));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final emails = {for (final e in widget.contact.emails) e.toLowerCase()};
    final now = DateTime.now();
    // Einträge: Notizen, Mails und gemeinsame Termine (Angaro-Kalender, letztes Jahr bis 60 Tage voraus)
    final items = <(int, Widget)>[
      for (final e in contactLogFor(c.store, widget.contact.id)) (e.at, _entry(c, k, e)),
    ];
    if (emails.isNotEmpty) {
      final from = now.subtract(const Duration(days: 365)).millisecondsSinceEpoch, to = now.add(const Duration(days: 60)).millisecondsSinceEpoch;
      for (final (_, ev) in CalendarRepo(c).angaroEvents()) {
        if (ev.start < from || ev.start > to) continue;
        final people = [if (ev.organizer != null) ev.organizer!.email, for (final a in ev.attendees) a.email].map((x) => x.toLowerCase());
        if (!people.any(emails.contains)) continue;
        final s = DateTime.fromMillisecondsSinceEpoch(ev.start), e = DateTime.fromMillisecondsSinceEpoch(ev.end);
        items.add((ev.start, _tile(k,
            color: const Color(0xFF2E9E6A),
            icon: Icons.event_rounded,
            meta: ev.allDay ? tr('Termin · ganztägig') : '${tr('Termin')} · ${clockTime(s)}–${clockTime(e)}',
            title: ev.summary.trim().isEmpty ? tr('(ohne Titel)') : ev.summary)));
      }
    }
    items.sort((a, b) => b.$1.compareTo(a.$1));

    final out = <Widget>[
      Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(16), border: Border.all(color: k.border)),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _note,
              minLines: 1,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: tr('Notiz hinzufügen …'), border: InputBorder.none, isDense: true),
              onSubmitted: (_) => _add(c),
            ),
          ),
          IconButton.filled(tooltip: tr('Notiz hinzufügen'), onPressed: () => _add(c), icon: const Icon(Icons.add_rounded)),
        ]),
      ),
    ];
    if (items.isEmpty) {
      out.add(Padding(
        padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
        child: Text(tr('Noch nichts im Verlauf. Notizen erscheinen hier mit Datum und Uhrzeit – Mails legst du über „Zum Kontakt ablegen“ in der Mail ab.'),
            textAlign: TextAlign.center, style: TextStyle(color: k.sub, height: 1.4)),
      ));
    }
    String? day;
    for (final (at, w) in items) {
      final d = DateTime.fromMillisecondsSinceEpoch(at);
      final key = '${d.year}-${d.month}-${d.day}';
      if (key != day) {
        day = key;
        final today = DateTime(now.year, now.month, now.day);
        final dd = DateTime(d.year, d.month, d.day);
        final label = dd == today ? tr('Heute') : dd == today.subtract(const Duration(days: 1)) ? tr('Gestern') : d.year == now.year ? dayMonth(d) : dateLong(d);
        out.add(Padding(
          padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
          child: Text(label.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: k.sub)),
        ));
      }
      out.add(w);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }

  Widget _entry(AppController c, AngaroColors k, ContactLogEntry e) {
    final t = DateTime.fromMillisecondsSinceEpoch(e.at);
    final m = e.mail;
    if (e.kind == 'mail' && m != null) {
      final from = (m['fromName'] as String? ?? '').trim().isNotEmpty ? m['fromName'] as String : m['from'] as String? ?? '';
      return _tile(k,
          color: k.accent,
          icon: Icons.mail_outline_rounded,
          meta: '${tr('Mail abgelegt')} · ${clockTime(t)}${from.isEmpty ? '' : ' · $from'}',
          title: subjectOf(m['subject'] as String? ?? ''),
          body: e.text.isEmpty ? null : e.text,
          onTap: () => _openMail(c, m),
          onLong: () => _edit(c, e));
    }
    return _tile(k, color: const Color(0xFFFF7A18), icon: Icons.edit_note_rounded, meta: '${tr('Notiz')} · ${clockTime(t)}', body: e.text, onTap: () => _edit(c, e));
  }

  Widget _tile(AngaroColors k, {required Color color, required IconData icon, required String meta, String? title, String? body, VoidCallback? onTap, VoidCallback? onLong}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: k.pane,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            onLongPress: onLong,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: k.border)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  child: Icon(icon, size: 16, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(meta, style: TextStyle(fontSize: 12, color: k.sub)),
                    if (title != null)
                      Padding(padding: const EdgeInsets.only(top: 3), child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: k.text))),
                    if (body != null && body.isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 3), child: Text(body, style: TextStyle(fontSize: 14.5, height: 1.35, color: k.text))),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// Einträge „Mail abgelegt“ zu dieser Mail (gleiches Konto, Ordner+UID oder Message-ID)
List<ContactLogEntry> logEntriesOfMail(MailStore store, MessageSummary m, String accountEmail) {
  final acc = accountEmail.toLowerCase();
  return [
    for (final (id, d) in store.docs(contactLogCollection))
      if (d['kind'] == 'mail' && d['mail'] is Map)
        if (((d['mail'] as Map)['account'] as String? ?? '').toLowerCase() == acc)
          if (((d['mail'] as Map)['folder'] == m.folderPath && ((d['mail'] as Map)['uid'] as num?)?.toInt() == m.uid) ||
              (m.messageId != null && (d['mail'] as Map)['messageId'] == m.messageId))
            ContactLogEntry(id, d),
  ];
}

/// „Zum Kontakt ablegen“ aus der Mail: Absender und weitere Beteiligte vorgeschlagen, anderer Kontakt wählbar
Future<void> showLogMailSheet(BuildContext context, MessageSummary m) async {
  final c = AppScope.read(context);
  final own = {for (final a in c.allAccounts) a.email.toLowerCase()};
  final accEmail = c.account(m.accountId)?.email ?? '';
  final people = [m.from, ...m.to, ...m.cc].map((a) => a.email.toLowerCase()).where((e) => e.isNotEmpty && !own.contains(e)).toList();
  final suggested = <Contact>[];
  for (final e in people) {
    for (final ct in c.contacts) {
      if (!ct.isDeleted && ct.emails.any((x) => x.toLowerCase() == e) && !suggested.contains(ct)) suggested.add(ct);
    }
  }
  final existing = logEntriesOfMail(c.store, m, accEmail);
  final already = [for (final e in existing) ...c.contacts.where((x) => x.id == e.contact)];
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _LogMailSheet(message: m, accountEmail: accEmail, suggested: [...already, ...suggested.where((x) => !already.contains(x))], existing: existing),
  );
}

class _LogMailSheet extends StatefulWidget {
  const _LogMailSheet({required this.message, required this.accountEmail, required this.suggested, this.existing = const []});

  final MessageSummary message;
  final String accountEmail;
  final List<Contact> suggested;

  /// schon zugeordnet – Abhaken entfernt den Eintrag aus dem Verlauf
  final List<ContactLogEntry> existing;

  @override
  State<_LogMailSheet> createState() => _LogMailSheetState();
}

class _LogMailSheetState extends State<_LogMailSheet> {
  late final List<Contact> _list = [...widget.suggested];
  late final Set<String> _on = widget.existing.isNotEmpty
      ? {for (final e in widget.existing) e.contact}
      : {if (widget.suggested.isNotEmpty) widget.suggested.first.id};
  late final _note = TextEditingController(text: widget.existing.firstOrNull?.text ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickOther() async {
    final c = AppScope.read(context);
    final q = ValueNotifier('');
    final all = c.contacts.where((x) => !x.isDeleted).toList()..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    final picked = await showDialog<Contact>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Kontakt wählen')),
        content: SizedBox(
          width: 420,
          height: 420,
          child: Column(children: [
            TextField(autofocus: true, decoration: InputDecoration(hintText: tr('Suchen'), prefixIcon: const Icon(Icons.search_rounded)), onChanged: (v) => q.value = v.toLowerCase()),
            const SizedBox(height: 8),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: q,
                builder: (_, s, __) {
                  final l = s.isEmpty ? all : all.where((x) => x.displayName.toLowerCase().contains(s) || x.emails.any((e) => e.toLowerCase().contains(s))).toList();
                  return ListView.builder(
                    itemCount: l.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      title: Text(l[i].displayName),
                      subtitle: l[i].emails.isEmpty ? null : Text(l[i].emails.first),
                      onTap: () => Navigator.pop(ctx, l[i]),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen')))],
      ),
    );
    q.dispose();
    if (picked == null || !mounted) return;
    setState(() {
      if (!_list.any((x) => x.id == picked.id)) _list.add(picked);
      _on.add(picked.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final c = AppScope.read(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Zum Kontakt ablegen'), style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: k.text)),
        const SizedBox(height: 4),
        Text(tr('Die Mail erscheint im Verlauf des Kontakts – mit Datum, Uhrzeit und Betreff.'), style: TextStyle(color: k.sub, height: 1.35)),
        const SizedBox(height: 10),
        if (_list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(tr('Keine der beteiligten Personen ist als Kontakt gespeichert.'), style: TextStyle(color: k.sub)),
          ),
        for (final ct in _list)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.trailing,
            value: _on.contains(ct.id),
            title: Text(ct.displayName),
            subtitle: ct.emails.isEmpty ? null : Text(ct.emails.first, style: TextStyle(color: k.sub)),
            onChanged: (v) => setState(() => v == true ? _on.add(ct.id) : _on.remove(ct.id)),
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_search_outlined),
          title: Text(tr('Anderen Kontakt wählen …')),
          onTap: _pickOther,
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _note,
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: tr('Notiz dazu (optional) …')),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _on.isEmpty && widget.existing.isEmpty
              ? null
              : () {
                  // neu angehakt → ablegen; abgehakt → aus dem Verlauf; bleibt → Notiz aktualisieren
                  final had = {for (final e in widget.existing) e.contact};
                  final add = _on.where((id) => !had.contains(id)).toList();
                  if (add.isNotEmpty) logMailToContacts(c.store, add, widget.message, widget.accountEmail, _note.text);
                  for (final e in widget.existing) {
                    if (!_on.contains(e.contact)) {
                      c.store.deleteDoc(contactLogCollection, e.id);
                    } else if (e.text != _note.text.trim()) {
                      c.store.putDoc(contactLogCollection, e.id, {...e.data, 'text': _note.text.trim(), 'updated': DateTime.now().millisecondsSinceEpoch});
                    }
                  }
                  final n = _on.length;
                  Navigator.pop(context);
                  if (n > 0) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(n == 1 ? tr('Beim Kontakt abgelegt') : tr('Bei {count} Kontakten abgelegt', {'count': n}))));
                  }
                },
          child: Text(tr('Ablegen')),
        ),
      ]),
    );
  }
}

/// Unter dem Kopf einer Mail: bei welchen Kontakten sie abgelegt ist
class LoggedAtChips extends StatelessWidget {
  const LoggedAtChips({super.key, required this.message, required this.accountEmail});

  final MessageSummary message;
  final String accountEmail;

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final acc = accountEmail.toLowerCase();
    final seen = <String>{};
    final chips = <Widget>[];
    for (final (_, d) in c.store.docs(contactLogCollection)) {
      final e = ContactLogEntry('', d);
      final m = e.mail;
      if (e.kind != 'mail' || m == null || (m['account'] as String? ?? '').toLowerCase() != acc) continue;
      final same = (m['folder'] == message.folderPath && (m['uid'] as num?)?.toInt() == message.uid) ||
          (message.messageId != null && m['messageId'] == message.messageId);
      if (!same || !seen.add(e.contact)) continue;
      final ct = c.contacts.where((x) => x.id == e.contact && !x.isDeleted).firstOrNull;
      if (ct == null) continue;
      final name = ct.displayName;
      final ini = name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).map((w) => w[0]).take(2).join().toUpperCase();
      chips.add(Material(
        color: k.accent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(99),
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: () => ContactPage.open(context, ct),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: k.accent, shape: BoxShape.circle),
                child: Text(ini, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(tr('Abgelegt bei {name}', {'name': name}),
                    overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: k.accent)),
              ),
            ]),
          ),
        ),
      ));
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 6, runSpacing: 6, children: chips));
  }
}
