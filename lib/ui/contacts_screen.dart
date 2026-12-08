import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show FixedExtentScrollController;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'contact_import.dart';
import 'composer_screen.dart';
import 'format.dart';
import 'pro_screen.dart';
import 'kit.dart';
import 'style.dart';
import '../l10n/dates.dart';
import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'wheel_picker.dart';
import 'message_view.dart' show mailRoute;


String birthdayLabel(UpcomingBirthday b) {
  final when = switch (b.daysAway) {
    0 => tr('heute'),
    1 => tr('morgen'),
    _ => tr('in {daysAway} Tagen', {'daysAway': b.daysAway}),
  };
  return b.age == null ? tr('Geburtstag {when}', {'when': when}) : tr('wird {when} {age} Jahre', {'when': when, 'age': b.age});
}

/// Glückwunsch-Mail vorbereiten.
/// Glückwunsch schicken – per Mail, WhatsApp oder Nachricht (SMS/iMessage), oder Text kopieren.
Future<void> congratulate(BuildContext context, Contact c) async {
  final name = c.firstName.isEmpty ? c.displayName : c.firstName;
  final text = tr('Alles Liebe zum Geburtstag, {v}! 🎉', {'v': name});
  final phone = c.phones.isEmpty ? null : c.phones.first;
  final mobile = Platform.isIOS || Platform.isAndroid;
  // WhatsApp braucht die internationale Nummer (+43…); ohne Vorwahl wählt man den Kontakt in WhatsApp
  String? intl(String p) {
    final t = p.replaceAll(RegExp(r'[^0-9+]'), '');
    if (t.startsWith('+')) return t.substring(1);
    if (t.startsWith('00')) return t.substring(2);
    return null;
  }

  Future<void> open(Uri u) async {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Konnte nicht geöffnet werden'))));
    }
  }

  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(tr('{v} gratulieren', {'v': c.displayName}), style: Theme.of(ctx).textTheme.titleMedium),
        ),
        ListTile(leading: const Icon(Icons.mail_outline_rounded), title: Text(tr('Per E-Mail')),
            subtitle: c.emails.isEmpty ? null : Text(c.emails.first), onTap: () => Navigator.pop(ctx, 'mail')),
        // WhatsApp und SMS nur auf Handy/Tablet – am Mac und unter Windows nicht
        if (mobile) ...[
          ListTile(leading: const Icon(Icons.chat_outlined), title: const Text('WhatsApp'),
              subtitle: phone == null ? null : Text(phone), onTap: () => Navigator.pop(ctx, 'whatsapp')),
          ListTile(leading: const Icon(Icons.sms_outlined), title: Text(tr('Per Nachricht')),
              subtitle: phone == null ? null : Text(phone), onTap: () => Navigator.pop(ctx, 'sms')),
        ],
        ListTile(leading: const Icon(Icons.copy_rounded), title: Text(tr('Text kopieren')), onTap: () => Navigator.pop(ctx, 'copy')),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'mail':
      await ComposerScreen.open(
        context,
        prefillTo: c.emails.isEmpty ? const [] : [Address(c.emails.first, c.displayName)],
        prefillSubject: tr('Alles Gute zum Geburtstag!'),
        prefillBody: tr('Liebe/r {v},\n\nalles Liebe zum Geburtstag! ', {'v': name}),
      );
    case 'whatsapp':
      final n = phone == null ? null : intl(phone);
      await open(Uri.parse('https://wa.me/${n ?? ''}?text=${Uri.encodeComponent(text)}'));
    case 'sms':
      final to = phone?.replaceAll(RegExp(r'[^0-9+]'), '') ?? '';
      // iOS/macOS erwarten „&body=“, Android „?body=“
      final sep = Platform.isIOS || Platform.isMacOS ? '&' : '?';
      await open(Uri.parse('sms:$to${sep}body=${Uri.encodeComponent(text)}'));
    case 'copy':
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Kopiert'))));
  }
}

/// Breite Fenster (Mac, Windows, iPad quer): Kontakte in der Mittelspalte, Details rechts –
/// wie im Webmailer. Die Startseite stellt diesen Rahmen bereit.
class ContactsHost extends InheritedWidget {
  const ContactsHost({super.key, required this.onOpen, required super.child});

  /// Kontakt rechts zeigen (null + isNew = neuer Kontakt)
  final void Function(Contact? contact, {bool isNew}) onOpen;

  static ContactsHost? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ContactsHost>();

  /// Öffnen im Lesebereich, sonst als eigene Seite (Handy)
  static Future<void> openContact(BuildContext context, {Contact? contact}) async {
    final host = maybeOf(context);
    if (host != null) return host.onOpen(contact, isNew: contact == null);
    return ContactEditScreen.open(context, contact: contact);
  }

  @override
  bool updateShouldNotify(ContactsHost old) => old.onOpen != onOpen;
}

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key, this.embedded = false});

  /// In der Mittelspalte der Startseite (ohne Zurück)
  final bool embedded;

  /// Breites Fenster: Kontakte in der Mittelspalte (wie im Webmailer), sonst eigene Seite
  static Future<void> open(BuildContext context) async {
    if (MediaQuery.sizeOf(context).width >= 1100) {
      AppScope.read(context).setPage('contacts');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ContactsScreen()));
  }

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  String _query = '';
  int _tab = 0; // 0 Alle · 1 Kontakte · 2 Geburtstage
  final _fab = FabScrollState();

  @override
  void dispose() {
    _fab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final q = _query.toLowerCase();
    bool hit(Contact x) => q.isEmpty || '${x.displayName} ${x.company} ${x.emails.join()}'.toLowerCase().contains(q);
    // Kontakte ohne reine Geburtstagseinträge; Geburtstage = alle mit Geburtstag, nach dem nächsten Termin
    final birthdayView = _tab == 2;
    final byFirst = c.store.kvGet('contacts.sort') == 'first';
    String key(Contact x) => (byFirst ? (x.firstName.isNotEmpty ? x.firstName : x.displayName) : x.sortKey).toLowerCase();
    final list = c.contacts.where((x) => (_tab == 0 || !x.isBirthdayOnly) && hit(x)).toList();
    if (byFirst) list.sort((a, b) => key(a).compareTo(key(b)));
    final allBirthdays = Birthdays.upcoming(c.contacts.where(hit), days: 366);
    final favorites = list.where((x) => x.favorite).toList();

    return AngaroBackdrop(child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        title: Text(tr('Kontakte')),
        actions: [
          if (c.contacts.isNotEmpty)
            IconButton(
              tooltip: tr('Kontakte aufräumen'),
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: () async {
                if (!c.isPro) {
                  await ProScreen.open(context);
                  return;
                }
                if (!context.mounted) return;
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ContactsCleanupScreen()));
              },
            ),
          if (!c.cloud.isSignedIn)
            Padding(
              padding: EdgeInsets.only(right: 8),
              child: Tooltip(message: tr('Nur auf diesem Gerät – mit Angaro-Konto überall'), child: Icon(Icons.cloud_off_rounded)),
            ),
        ],
      ),
      // beim Scrollen nur das Symbol (wie „Schreiben“)
      floatingActionButton: ValueListenableBuilder<bool>(
        valueListenable: _fab,
        builder: (context, small, _) => ShrinkFab(
          small: small,
          onPressed: () => ContactsHost.openContact(context),
          icon: birthdayView ? Icons.cake_outlined : Icons.person_add_alt_1_rounded,
          label: birthdayView ? tr('Neuer Geburtstag') : tr('Neuer Kontakt'),
        ),
      ),
      // Suche und Filter fest oben (wie im Posteingang) – nur die Liste darunter scrollt
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: SearchPill(hint: tr('Kontakte durchsuchen'), onChanged: (v) => setState(() => _query = v)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Segmented<int>(
            expand: true,
            items: [(0, tr('Alle')), (1, tr('Kontakte')), (2, tr('Geburtstage'))],
            value: _tab,
            onChanged: (v) => setState(() => _tab = v),
          ),
        ),
        Expanded(child: NotificationListener<ScrollNotification>(
        onNotification: _fab.onScroll,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 96), children: [
        // Import für alle Ansichten: Adressbuch (iPhone, iPad, Android) und vCard-Datei (alle Geräte) –
        // mit E-Mail → Kontakte, mit Geburtstag → Geburtstage; Doppelte werden zusammengeführt
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            if (ContactImportScreen.supported)
              OutlinedButton.icon(
                onPressed: () => ContactImportScreen.start(context),
                icon: const Icon(Icons.contacts_outlined, size: 18),
                label: Text(tr('Aus Adressbuch importieren')),
              ),
            OutlinedButton.icon(
              onPressed: () => ContactImportScreen.startFile(context),
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: Text(tr('vCard importieren (.vcf)')),
            ),
          ]),
        ),
        if (birthdayView) ...[
          _Section(q.isEmpty ? tr('Alle ({length})', {'length': allBirthdays.length}) : tr('Treffer')),
          if (allBirthdays.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(tr('Noch keine Geburtstage. Tippe auf „Neuer Geburtstag“ – Name und Datum genügen.'),
                  textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          for (final b in allBirthdays) _BirthdayTile(b: b),
        ] else ...[
        if (favorites.isNotEmpty) ...[
          _Section(tr('Favoriten')),
          for (final x in favorites) _ContactTile(contact: x),
        ],
        Row(children: [
          Expanded(child: _Section(q.isEmpty ? tr('Alle ({length})', {'length': list.length}) : tr('Treffer'))),
          // Sortieren nach Nachname oder Vorname (wird gemerkt)
          Padding(
            padding: const EdgeInsets.only(top: 8, right: 4),
            child: PopupMenuButton<bool>(
              tooltip: tr('Sortieren nach'),
              onSelected: (v) => setState(() => c.store.kvSet('contacts.sort', v ? 'first' : 'last')),
              itemBuilder: (_) => [
                CheckedPopupMenuItem(value: false, checked: !byFirst, child: Text(tr('Nachname'))),
                CheckedPopupMenuItem(value: true, checked: byFirst, child: Text(tr('Vorname'))),
              ],
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.sort_rounded, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(byFirst ? tr('Vorname') : tr('Nachname'),
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
          ),
        ]),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              c.contacts.isEmpty
                  ? tr('Noch keine Kontakte. Füge Personen hinzu oder tippe in einer Mail auf den Absender.')
                  : tr('Keine Treffer'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
        for (final x in list) _ContactTile(contact: x),
        ],
      ]),
      )),
      ]),
    ));
  }
}

/// Zeile in „Geburtstage“: Datum, Alter, in wie vielen Tagen – und Gratulieren
class _BirthdayTile extends StatelessWidget {
  const _BirthdayTile({required this.b});

  final UpcomingBirthday b;

  @override
  Widget build(BuildContext context) {
    final x = b.contact;
    final email = x.emails.isEmpty ? '' : x.emails.first;
    final k = AngaroColors.of(context);
    return ListCard(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      selected: b.daysAway <= 1,
      onTap: () => ContactsHost.openContact(context, contact: x),
      child: Row(children: [
        SenderAvatar(Address(email.isEmpty ? x.id : email, x.displayName), radius: 18, photo: Contact.photoBytes(x.photo)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(x.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: k.text)),
            Text('${dayMonth(b.date)} · ${birthdayLabel(b)}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: k.sub)),
          ]),
        ),
        // Gratulieren nur am Geburtstag selbst
        if (b.isToday)
          IconButton(tooltip: tr('Gratulieren'), icon: const Text('🎂', style: TextStyle(fontSize: 20)), onPressed: () => congratulate(context, x))
        else
          const IconTile(Icons.cake_outlined, size: 28),
      ]),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AngaroColors.of(context).text)),
      );
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({required this.contact});

  final Contact contact;

  @override
  Widget build(BuildContext context) {
    final email = contact.emails.isEmpty ? '' : contact.emails.first;
    final sub = [if (contact.company.isNotEmpty) contact.company, if (email.isNotEmpty) email].join(' · ');
    final k = AngaroColors.of(context);
    return ListCard(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      onTap: () => ContactsHost.openContact(context, contact: contact),
      child: Row(children: [
        // eigenes Kontaktbild auch ohne Mail-Adresse (Einstellung „Kontaktbilder anzeigen“)
        SenderAvatar(Address(email.isEmpty ? contact.id : email, contact.displayName),
            radius: 18, photo: Contact.photoBytes(contact.photo)),
        const SizedBox(width: 12),
        Expanded(
          // ohne zweite Zeile keine leere Unterzeile – sonst sitzt der Name über der Mitte des Bilds
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(contact.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: k.text)),
            if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.sub)),
          ]),
        ),
        if (contact.birthday != null) const IconTile(Icons.cake_outlined, size: 28),
      ]),
    );
  }
}

/// Neuer oder bestehender Kontakt.
class ContactEditScreen extends StatefulWidget {
  const ContactEditScreen({super.key, this.contact, this.prefill, this.onDone});

  final Contact? contact;

  /// Im Lesebereich der Startseite: nach Sichern/Löschen schließen statt Seite zurück
  final VoidCallback? onDone;

  /// Für "Zu Kontakten hinzufügen" aus einer Mail.
  final Address? prefill;

  static Future<void> open(BuildContext context, {Contact? contact, Address? prefill}) => Navigator.of(context)
      // wie beim Öffnen einer Mail: kurz einblenden mit leichtem Heranzoomen, Wischen vom linken Rand schließt
      .push(mailRoute(ContactEditScreen(contact: contact, prefill: prefill)));

  @override
  State<ContactEditScreen> createState() => _ContactEditScreenState();
}

class _ContactEditScreenState extends State<ContactEditScreen> {
  late final TextEditingController _first;
  late final TextEditingController _last;
  late final TextEditingController _company;
  late final TextEditingController _emails;
  late final TextEditingController _phones;
  late final TextEditingController _notes;
  Birthday? _birthday;
  bool _favorite = false;
  String? _photo;

  @override
  void initState() {
    super.initState();
    final c = widget.contact;
    final p = widget.prefill;
    final names = (p?.name ?? '').trim().split(RegExp(r'\s+'));
    _first = TextEditingController(text: c?.firstName ?? (names.isEmpty ? '' : names.first));
    _last = TextEditingController(text: c?.lastName ?? (names.length > 1 ? names.sublist(1).join(' ') : ''));
    _company = TextEditingController(text: c?.company ?? '');
    _emails = TextEditingController(text: c?.emails.join('\n') ?? p?.email ?? '');
    _phones = TextEditingController(text: c?.phones.join('\n') ?? '');
    _notes = TextEditingController(text: c?.notes ?? '');
    _birthday = c?.birthday;
    _favorite = c?.favorite ?? false;
    _photo = c?.photo;
  }

  /// Bild wählen → quadratisch zuschneiden, auf 160 px verkleinern (PNG, als data:-URL im Kontakt)
  Future<void> _pickPhoto() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final files = await FilePicker.pickFiles(dialogTitle: tr('Bild wählen'), type: FileType.image);
      if (files.isEmpty) return;
      final png = await squarePng(await files.first.readAsBytes(), 160);
      if (mounted) setState(() => _photo = 'data:image/png;base64,${base64Encode(png)}');
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Das Bild konnte nicht geladen werden.'))));
    }
  }

  static Future<Uint8List> squarePngOf(Uint8List bytes, int n) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final src = (await codec.getNextFrame()).image;
    final side = src.width < src.height ? src.width : src.height;
    final rect = Rect.fromLTWH((src.width - side) / 2, (src.height - side) / 2, side.toDouble(), side.toDouble());
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImageRect(src, rect, Rect.fromLTWH(0, 0, n.toDouble(), n.toDouble()),
        Paint()..filterQuality = FilterQuality.high);
    final out = await rec.endRecording().toImage(n, n);
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    src.dispose();
    out.dispose();
    return data!.buffer.asUint8List();
  }

  @override
  void dispose() {
    for (final x in [_first, _last, _company, _emails, _phones, _notes]) {
      x.dispose();
    }
    super.dispose();
  }

  List<String> _lines(TextEditingController t) =>
      t.text.split(RegExp(r'[\n,;]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  Future<void> _save() async {
    final data = AppScope.read(context).data;
    final base = widget.contact ?? Contact();
    final emails = _lines(_emails), phones = _lines(_phones);
    final company = _company.text.trim(), notes = _notes.text.trim();
    // Nur Name + Geburtstag → eindeutig ein Geburtstag. Mit weiteren Angaben fragen –
    // bei neuen Einträgen und wenn der Geburtstag gerade erst dazukam.
    var birthdayOnly = false;
    if (_birthday != null) {
      if (Contact.onlyNameAndBirthday(birthday: _birthday, emails: emails, phones: phones, company: company, notes: notes, photo: _photo)) {
        birthdayOnly = true;
      } else if (widget.contact == null || widget.contact!.birthday == null) {
        final r = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Wie speichern?')),
            content: Text(tr('Als Kontakt erscheint der Eintrag unter „Kontakte“ und bei Mails. Als Geburtstag nur unter „Geburtstage“ – zur Erinnerung.')),
            actions: [DialogActions(children: [
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Nur als Geburtstag'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Als Kontakt'))),
            ])],
          ),
        );
        if (r == null) return;
        birthdayOnly = r;
      } else {
        birthdayOnly = widget.contact!.birthdayOnly;
      }
    }
    if (!mounted) return;
    data.saveContact(Contact(
      id: base.id,
      firstName: _first.text.trim(),
      lastName: _last.text.trim(),
      company: company,
      emails: emails,
      phones: phones,
      birthday: _birthday,
      notes: notes,
      favorite: _favorite,
      photo: _photo,
      birthdayOnly: birthdayOnly,
    ));
    _close();
  }

  Future<void> _pickBirthday() async {
    final r = await showDialog<Birthday?>(context: context, builder: (_) => _BirthdayDialog(initial: _birthday));
    if (r != null) setState(() => _birthday = r.day == 0 ? null : r);
  }

  void _close() {
    final done = widget.onDone;
    if (done != null) {
      done();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.contact;
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(
        automaticallyImplyLeading: widget.onDone == null,
        title: Text(existing == null ? tr('Neuer Kontakt') : tr('Kontakt')),
        actions: [
          IconButton(
            tooltip: _favorite ? tr('Kein Favorit') : tr('Favorit'),
            icon: Icon(_favorite ? Icons.star_rounded : Icons.star_outline_rounded),
            onPressed: () => setState(() => _favorite = !_favorite),
          ),
          if (existing != null)
            IconButton(
              tooltip: tr('Löschen'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                AppScope.read(context).data.deleteContact(existing.id);
                _close();
              },
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: _save, child: Text(tr('Sichern'))),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            // Eigenes Bild: erscheint statt Initialen bzw. Firmenlogo bei allen Mails dieses Kontakts
            Center(
              child: Column(children: [
                GestureDetector(
                  onTap: _pickPhoto,
                  child: Stack(clipBehavior: Clip.none, children: [
                    _photo != null && Contact.photoBytes(_photo) != null
                        ? ClipOval(child: Image.memory(Contact.photoBytes(_photo)!, width: 88, height: 88, fit: BoxFit.cover, gaplessPlayback: true))
                        : SenderAvatar(
                            Address(_lines(_emails).firstOrNull ?? existing?.id ?? 'neu',
                                '${_first.text} ${_last.text}'.trim().isNotEmpty ? '${_first.text} ${_last.text}'.trim() : _company.text),
                            radius: 44),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AngaroColors.of(context).accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: AngaroColors.of(context).bg, width: 2),
                        ),
                        child: const Icon(Icons.photo_camera_outlined, size: 16, color: Colors.white),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 6),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  TextButton(onPressed: _pickPhoto, child: Text(_photo == null ? tr('Bild hinzufügen') : tr('Bild ändern'))),
                  if (_photo != null)
                    TextButton(onPressed: () => setState(() => _photo = null), child: Text(tr('Bild entfernen'))),
                ]),
                Text(tr('Erscheint bei allen Mails dieses Kontakts – statt Initialen oder Firmenlogo.'),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: AngaroColors.of(context).sub)),
              ]),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: TextField(controller: _first, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Vorname')))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _last, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Nachname')))),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _company, decoration: InputDecoration(labelText: tr('Firma'), prefixIcon: Icon(Icons.business_outlined))),
            const SizedBox(height: 12),
            TextField(
              controller: _emails,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: tr('E-Mail (eine pro Zeile)'), prefixIcon: Icon(Icons.alternate_email)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phones,
              minLines: 1,
              maxLines: 4,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: tr('Telefon (eine pro Zeile)'), prefixIcon: Icon(Icons.phone_outlined)),
            ),
            const SizedBox(height: 12),
            // Geburtstag: gleiches Aussehen wie die Textfelder darüber (weiß, Rand, Symbol links)
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _pickBirthday,
              child: InputDecorator(
                isEmpty: _birthday == null,
                decoration: InputDecoration(
                  labelText: _birthday == null ? tr('Geburtstag hinzufügen') : null,
                  prefixIcon: const Icon(Icons.cake_outlined),
                  suffixIcon: _birthday == null
                      ? null
                      : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _birthday = null)),
                ),
                child: _birthday == null
                    ? null
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text('${dateWords[Tr.lang]?.dayFirst ?? false ? '${_birthday!.day}${dateWords[Tr.lang]!.dot ? '.' : ''} ${monthName(_birthday!.month)}' : '${monthName(_birthday!.month)} ${_birthday!.day}'}${_birthday!.year == null ? '' : ' ${_birthday!.year}'}'),
                        const SizedBox(height: 2),
                        Text(tr('Erinnerung am Tag um 9:00 Uhr'), style: TextStyle(fontSize: 12.5, color: AngaroColors.of(context).sub)),
                      ]),
              ),
            ),
            const SizedBox(height: 12),
            TextField(controller: _notes, minLines: 2, maxLines: 6, decoration: InputDecoration(labelText: tr('Notizen'))),
          ]),
        ),
      ),
    ));
  }
}

/// Tag + Monat Pflicht, Jahr optional (viele kennen das Jahr nicht).
class _BirthdayDialog extends StatefulWidget {
  const _BirthdayDialog({this.initial});

  final Birthday? initial;

  @override
  State<_BirthdayDialog> createState() => _BirthdayDialogState();
}

class _BirthdayDialogState extends State<_BirthdayDialog> {
  late int _day = widget.initial?.day ?? 1;
  late int _month = widget.initial?.month ?? 1;
  // Jahr: oben „–“ (unbekannt), darunter vom aktuellen Jahr abwärts
  final _years = [for (var y = DateTime.now().year; y >= 1900; y--) y];
  late int _yearIndex = widget.initial?.year == null ? 0 : (_years.indexOf(widget.initial!.year!) + 1).clamp(0, _years.length);
  late final _dayCtl = FixedExtentScrollController(initialItem: _day - 1);
  late final _monthCtl = FixedExtentScrollController(initialItem: _month - 1);
  late final _yearCtl = FixedExtentScrollController(initialItem: _yearIndex);

  @override
  void dispose() {
    _dayCtl.dispose();
    _monthCtl.dispose();
    _yearCtl.dispose();
    super.dispose();
  }

  int get _maxDay => const [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][_month - 1];

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return AlertDialog(
      title: Text(tr('Geburtstag')),
      content: SizedBox(
        width: 320,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          WheelPicker(columns: [
            WheelColumn(
              label: tr('Tag'),
              items: [for (var d = 1; d <= _maxDay; d++) '$d'],
              index: _day - 1,
              controller: _dayCtl,
              onChanged: (i) => setState(() => _day = i + 1),
            ),
            WheelColumn(
              label: tr('Monat'),
              flex: 3,
              items: [for (var m = 1; m <= 12; m++) monthName(m)],
              index: _month - 1,
              controller: _monthCtl,
              onChanged: (i) => setState(() {
                _month = i + 1;
                // z. B. 31. → Februar: auf den letzten Tag des Monats
                if (_day > _maxDay) {
                  _day = _maxDay;
                  _dayCtl.jumpToItem(_day - 1);
                }
              }),
            ),
            WheelColumn(
              label: tr('Jahr'),
              flex: 2,
              items: ['–', for (final y in _years) '$y'],
              index: _yearIndex,
              controller: _yearCtl,
              onChanged: (i) => setState(() => _yearIndex = i),
            ),
          ]),
          const SizedBox(height: 8),
          Text(tr('Jahr unbekannt? Ganz nach oben auf „–“ drehen.'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: k.sub)),
        ]),
      ),
      actions: [DialogActions(children: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton(
          onPressed: () => Navigator.pop(context, Birthday(_day, _month, _yearIndex == 0 ? null : _years[_yearIndex - 1])),
          child: Text(tr('Übernehmen'))),
      ])],
    );
  }
}

/// Kontakte aufräumen (Pro): doppelte Einträge zusammenführen; außerdem seit 2 Jahren keine Mail ausgetauscht → entfernen oder behalten.
/// Die Suche läuft wie im Webmailer am Mailserver (Posteingang, Gesendet, Archiv).
class ContactsCleanupScreen extends StatefulWidget {
  const ContactsCleanupScreen({super.key});

  @override
  State<ContactsCleanupScreen> createState() => _ContactsCleanupScreenState();
}

class _ContactsCleanupScreenState extends State<ContactsCleanupScreen> {
  List<Contact>? _stale;
  String? _error;
  int _removed = 0;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  List<String> _keep(AppController c) => ((c.settingsDoc('contact_keep')['ids'] as List?) ?? const []).map((e) => '$e').toList();

  Future<void> _scan() async {
    final c = AppScope.read(context);
    if (!c.cloud.isSignedIn) {
      setState(() => _stale = const []);
      return;
    }
    final since = DateTime.now().subtract(const Duration(days: 730));
    final keep = _keep(c).toSet();
    // Einträge mit Geburtstag (Erinnerung) nie zum Aufräumen vorschlagen
    final candidates = c.contacts.where((x) => x.birthday == null && x.emails.isNotEmpty && x.modifiedAt.isBefore(since) && !keep.contains(x.id)).toList();
    final emails = {for (final x in candidates) for (final e in x.emails) e.toLowerCase()}.toList();
    final seen = <String>{};
    try {
      if (emails.isNotEmpty) {
        for (final a in c.accounts.where((a) => !a.isPop)) {
          final r = await c.cloud.webMail('activity', a.email, {'since': since.millisecondsSinceEpoch, 'emails': emails});
          seen.addAll(((r['seen'] as List?) ?? const []).map((e) => '$e'.toLowerCase()));
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (!mounted) return;
    setState(() => _stale = candidates.where((x) => !x.emails.any((e) => seen.contains(e.toLowerCase()))).toList());
  }

  void _remove(List<Contact> list) {
    final c = AppScope.read(context);
    for (final x in list) {
      c.data.deleteContact(x.id);
    }
    setState(() {
      _stale = [..._stale!.where((x) => !list.contains(x))];
      _removed += list.length;
    });
  }

  int _merged = 0;

  /// Gruppe zu einem Eintrag zusammenführen – nichts geht verloren (E-Mails, Nummern, Notizen werden übernommen)
  void _merge(List<List<Contact>> groups) {
    final c = AppScope.read(context);
    var n = 0;
    for (final g in groups) {
      final keep = ContactDuplicates.merge(g);
      c.data.saveContact(keep);
      for (final x in g) {
        if (x.id != keep.id) {
          c.data.deleteContact(x.id);
          n++;
        }
      }
    }
    final gone = {for (final g in groups) for (final x in g) x.id};
    setState(() {
      _merged += n;
      if (_stale != null) _stale = [..._stale!.where((x) => !gone.contains(x.id))];
    });
  }

  void _keepOne(Contact x) {
    final c = AppScope.read(context);
    c.setSettingsDoc('contact_keep', {'ids': {..._keep(c), x.id}.toList()});
    setState(() => _stale = [..._stale!.where((y) => y != x)]);
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final stale = _stale;
    final dupes = ContactDuplicates.find(AppScope.of(context).contacts);
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(title: Text(tr('Kontakte aufräumen'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text(tr('Doppelte Einträge'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(tr('Gleiche E-Mail, Telefonnummer oder gleicher Name. Beim Zusammenführen bleiben alle Angaben erhalten.'),
            style: TextStyle(color: k.sub, fontSize: 14, height: 1.4)),
        const SizedBox(height: 12),
        if (_merged > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(tr('{n} doppelte Einträge entfernt', {'n': _merged}), style: const TextStyle(color: Color(0xFF1D7A58), fontWeight: FontWeight.w600)),
          ),
        if (dupes.isEmpty) Text(tr('Keine doppelten Einträge.')),
        for (final g in dupes)
          Card(
            elevation: 0,
            color: k.chip,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: k.border)),
            child: ListTile(
              title: Text(ContactDuplicates.merge(g).displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                [tr('{n} Einträge', {'n': g.length}), ...{for (final x in g) ...x.emails.map((e) => e.toLowerCase())}].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: TextButton(onPressed: () => _merge([g]), child: Text(tr('Zusammenführen'))),
            ),
          ),
        if (dupes.length > 1) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(onPressed: () => _merge(dupes), child: Text(tr('Alle zusammenführen'))),
          ),
        ],
        const SizedBox(height: 28),
        Text(tr('Lange kein Kontakt'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(tr('Kontakte, mit denen du seit 2 Jahren keine Mails getauscht hast. Entfernen oder behalten – deine Mails bleiben unberührt.'),
            style: TextStyle(color: k.sub, fontSize: 14, height: 1.4)),
        const SizedBox(height: 14),
        if (_removed > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(tr('{n} Kontakte entfernt', {'n': _removed}), style: const TextStyle(color: Color(0xFF1D7A58), fontWeight: FontWeight.w600)),
          ),
        if (_error != null) Text(_error!, style: const TextStyle(color: Color(0xFFB4412B))),
        if (stale == null && _error == null)
          Row(children: [
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text(tr('Suche in deinen Postfächern …')),
          ]),
        if (stale != null && stale.isEmpty) Text(tr('Alle Kontakte sind aktuell.')),
        if (stale != null)
          for (final x in stale)
            Card(
              elevation: 0,
              color: k.chip,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: k.border)),
              child: ListTile(
                title: Text(x.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${x.emails.first} · ${tr('Seit über 2 Jahren kein Kontakt')}', maxLines: 2),
                trailing: Wrap(spacing: 4, children: [
                  TextButton(onPressed: () => _keepOne(x), child: Text(tr('Behalten'))),
                  TextButton(onPressed: () => _remove([x]), child: Text(tr('Entfernen'))),
                ]),
              ),
            ),
        if (stale != null && stale.length > 1) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB4412B)),
              onPressed: () => _remove(stale),
              child: Text(tr('Alle entfernen')),
            ),
          ),
        ],
      ]),
    ));
  }
}

/// Bild quadratisch zuschneiden und verkleinern (PNG) – für Kontakt- und Profilbilder
Future<Uint8List> squarePng(Uint8List bytes, int n) => _ContactEditScreenState.squarePngOf(bytes, n);
