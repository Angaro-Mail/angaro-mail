import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show FixedExtentScrollController;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:angaro_core/angaro_core.dart';

import '../app.dart';
import '../state/app_controller.dart';
import 'contact_detail.dart';
import 'contact_groups.dart';
import 'contact_import.dart';
import 'composer_screen.dart';
import 'format.dart';
import 'pro_screen.dart';
import 'kit.dart';
import 'style.dart';
import '../l10n/dates.dart';
import '../l10n/tr.dart';
import '../services/errors.dart';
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

/// Zweite Zeile im Hinweis: „hat heute Geburtstag“ oder „wird morgen 36 Jahre“
String birthdayLine(UpcomingBirthday b) {
  final when = switch (b.daysAway) {
    0 => tr('heute'),
    1 => tr('morgen'),
    _ => tr('in {daysAway} Tagen', {'daysAway': b.daysAway}),
  };
  return b.age == null ? tr('hat {when} Geburtstag', {'when': when}) : tr('wird {when} {age} Jahre', {'when': when, 'age': b.age});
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
    // breit: neuer Kontakt als Fenster über den Kontakten (wie „Neuer Termin“, Webmailer gleich)
    if (host != null && contact == null && contactWindows(context)) return showContactWindow(context, const ContactEditScreen(window: true), editor: true);
    if (host != null) return host.onOpen(contact, isNew: contact == null);
    // vorhandene Kontakte erst ansehen (Bearbeiten oben), neue direkt im Formular
    return contact == null ? ContactEditScreen.open(context) : ContactPage.open(context, contact);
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
  int _tab = 0; // 0 Kontakte (alle) · 1 Gruppen · 2 Geburtstage
  String _group = ''; // Gruppe als Filter ('' = alle)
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
    bool hit(Contact x) => q.isEmpty || x.searchText.contains(q);
    // Kontakte ohne reine Geburtstagseinträge; Geburtstage = alle mit Geburtstag, nach dem nächsten Termin
    final birthdayView = _tab == 2;
    final byFirst = c.store.kvGet('contacts.sort') == 'first';
    String key(Contact x) => (byFirst ? (x.firstName.isNotEmpty ? x.firstName : x.displayName) : x.sortKey).toLowerCase();
    final groups = <String>{for (final x in c.contacts) ...x.tags}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (_group.isNotEmpty && !groups.contains(_group)) _group = '';
    // Kontakte-Liste ohne reine Geburtstagseinträge (nur Name + Geburtstag)
    final list = c.contacts.where((x) => !x.isBirthdayOnly && hit(x) && (_group.isEmpty || x.tags.contains(_group))).toList();
    if (byFirst) list.sort((a, b) => key(a).compareTo(key(b)));
    final allBirthdays = Birthdays.upcoming(c.contacts.where(hit), days: 366);
    final favorites = list.where((x) => x.favorite).toList();

    return AngaroBackdrop(child: Scaffold(
      backgroundColor: Colors.transparent,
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
        SafeArea(bottom: false, child: ColumnHead(
          title: tr('Kontakte'),
          leading: widget.embedded ? null : ColumnHead.back(context),
          busy: c.settingsDoc('contact_sync')['on'] == true && c.contactSyncBusy,
          actions: [
          // Mit dem Adressbuch des Mail-Kontos abgleichen (nur wenn in den Kontoeinstellungen eingeschaltet)
          if (c.settingsDoc('contact_sync')['on'] == true && !c.contactSyncBusy)
            RoundIconButton(
              tooltip: tr('Mit Mail-Konto abgleichen'),
              icon: Icons.sync_rounded,
              onPressed: c.contactSyncBusy
                  ? null
                  : () async {
                      String? note;
                      try {
                        final r = await c.syncContacts(force: true);
                        if (r != null) note = tr('{a} übernommen, {b} hochgeladen, {c} gelöscht', {'a': r.fromBook, 'b': r.toBook, 'c': r.removed});
                      } catch (e) {
                        note = friendlyError(e);
                      }
                      if (note != null && context.mounted) showBottomNote(context, note);
                    },
            ),
          // Eigene digitale Visitenkarte (QR-Code)
          RoundIconButton(
            tooltip: tr('Meine Visitenkarte'),
            icon: Icons.qr_code_2_rounded,
            onPressed: () => openContactsPage(context, const MyCardScreen()),
          ),
          if (c.contacts.isNotEmpty)
            RoundIconButton(
              tooltip: tr('Kontakte aufräumen'),
              icon: Icons.cleaning_services_outlined,
              onPressed: () async {
                if (!c.isPro) {
                  await ProScreen.open(context);
                  return;
                }
                if (!context.mounted) return;
                await openContactsPage(context, const ContactsCleanupScreen(), maxWidth: 760);
              },
            ),
          // Papierkorb: gelöschte Kontakte 30 Tage wiederherstellbar
          if (c.data.trashedContacts().isNotEmpty)
            RoundIconButton(
              tooltip: tr('Papierkorb'),
              icon: Icons.restore_from_trash_outlined,
              onPressed: () => openContactsPage(context, const ContactsTrashScreen()),
            ),
          if (!c.cloud.isSignedIn)
            Tooltip(message: tr('Nur auf diesem Gerät – mit Angaro-Konto überall'), child: Icon(Icons.cloud_off_rounded, color: AngaroColors.of(context).sub)),
          ],
        )),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
          child: SearchPill(hint: tr('Kontakte durchsuchen'), onChanged: (v) => setState(() => _query = v)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Segmented<int>(
            expand: true,
            items: [(0, tr('Kontakte')), (1, tr('Gruppen')), (2, tr('Geburtstage'))],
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
                icon: btnIcon(context, const Icon(Icons.contacts_outlined, size: 18)),
                label: Text(tr('Aus Adressbuch importieren')),
              ),
            OutlinedButton.icon(
              onPressed: () => ContactImportScreen.startFile(context),
              icon: btnIcon(context, const Icon(Icons.upload_file_rounded, size: 18)),
              label: Text(tr('vCard importieren (.vcf)')),
            ),
          ]),
        ),
        if (_tab == 1) ...[
          const SizedBox(height: 8),
          ContactGroupsView(
            contacts: c.contacts.where(hit).toList(),
            iconOf: c.data.groupIcon,
            hidden: c.data.hiddenGroupSuggestions,
            onOpen: (g) async {
              await ContactGroupPage.open(context, g);
              if (mounted) setState(() {});
            },
            onNew: (name) async {
              String? n = name;
              if (n == null) {
                final r = await askNewGroup(context);
                if (r == null || !context.mounted) return;
                n = r.$1;
                c.data.setGroupIcon(n, r.$2 == groupIconFor(n) ? null : r.$2);
              }
              await ContactGroupPage.open(context, n, pick: true);
              if (mounted) setState(() {});
            },
          ),
        ] else if (birthdayView) ...[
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
          for (final x in favorites) _ContactTile(contact: x, lastFirst: !byFirst),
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
        for (final x in list) _ContactTile(contact: x, lastFirst: !byFirst),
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
  const _ContactTile({required this.contact, this.lastFirst = false});

  final Contact contact;

  /// Sortiert nach Nachname: „Nachname Vorname“ anzeigen
  final bool lastFirst;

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
            Text(lastFirst && contact.firstName.isNotEmpty && contact.lastName.isNotEmpty ? '${contact.lastName} ${contact.firstName}' : contact.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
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
  const ContactEditScreen({super.key, this.contact, this.prefill, this.onDone, this.window = false});

  /// als Fenster (breit): ✕ oben, Abbrechen/Sichern unten fest und gleich breit
  final bool window;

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
  late final TextEditingController _department;
  late final TextEditingController _position;
  late final List<_Row> _emails;
  late final List<_Row> _phones;
  late final List<_AdrRow> _addresses;
  late final TextEditingController _notes;
  late List<String> _tags;
  Birthday? _birthday;
  Birthday? _anniversary;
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
    _department = TextEditingController(text: c?.department ?? '');
    _position = TextEditingController(text: c?.position ?? '');
    _emails = c == null
        ? [_Row(p?.email ?? '', '')]
        : [for (var i = 0; i < c.emails.length; i++) _Row(c.emails[i], c.emailLabel(i))];
    if (_emails.isEmpty) _emails.add(_Row('', ''));
    _phones = c == null || c.phones.isEmpty ? [_Row('', 'mobile')] : [for (var i = 0; i < c.phones.length; i++) _Row(c.phones[i], c.phoneLabel(i))];
    _addresses = [for (final a in c?.addresses ?? const <PostalAddress>[]) _AdrRow(a)];
    _notes = TextEditingController(text: c?.notes ?? '');
    _tags = [...?c?.tags];
    _birthday = c?.birthday;
    _anniversary = c?.anniversary;
    _favorite = c?.favorite ?? false;
    _photo = c?.photo;
    _initial = _sig;
  }

  /// Stand beim Öffnen – „Sichern“ erscheint erst, wenn sich etwas geändert hat
  late final String _initial;
  String get _sig => [
        _first.text.trim(), _last.text.trim(), _company.text.trim(), _department.text.trim(), _position.text.trim(), _notes.text.trim(),
        for (final r in [..._emails, ..._phones]) '${r.label}=${r.ctrl.text.trim()}',
        '#${_emails.length}/${_phones.length}',
        for (final a in _addresses) a.value.toJson().toString(),
        _tags.join('|'), _birthday?.toJson().toString(), _anniversary?.toJson().toString(), '$_favorite', _photo?.length, _photo?.hashCode,
      ].join('\u0001');

  /// Geändert? Neu (auch vorausgefüllt, z. B. „Zu Kontakten“): sobald etwas drinsteht
  bool get _dirty => widget.contact == null
      ? [_first, _last, _company, ..._emails.map((r) => r.ctrl), ..._phones.map((r) => r.ctrl)].any((x) => x.text.trim().isNotEmpty) || _birthday != null
      : _sig != _initial;

  /// alle Textfelder – bei jeder Eingabe neu prüfen
  Listenable get _fields => Listenable.merge([
        _first, _last, _company, _department, _position, _notes,
        for (final r in [..._emails, ..._phones]) r.ctrl,
        for (final a in _addresses) ...[a.street, a.zip, a.city, a.region, a.country],
      ]);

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
    for (final x in [_first, _last, _company, _department, _position, _notes]) {
      x.dispose();
    }
    for (final r in [..._emails, ..._phones]) {
      r.ctrl.dispose();
    }
    for (final a in _addresses) {
      a.dispose();
    }
    super.dispose();
  }

  /// Zeilen mit Inhalt → (Werte, Bezeichnungen); mehrere Adressen in einem Feld (Komma, Strichpunkt) werden aufgeteilt
  (List<String>, List<String>) _values(List<_Row> rows, {bool split = false}) {
    final v = <String>[], l = <String>[];
    for (final r in rows) {
      for (final x in (split ? r.ctrl.text.split(RegExp(r'[\n,;]')) : [r.ctrl.text])) {
        if (x.trim().isEmpty || v.contains(x.trim())) continue;
        v.add(x.trim());
        l.add(r.label);
      }
    }
    return (v, l);
  }

  Future<void> _save() async {
    final data = AppScope.read(context).data;
    final base = widget.contact ?? Contact();
    final (emails, emailLabels) = _values(_emails, split: true);
    final (phones, phoneLabels) = _values(_phones);
    final addresses = [for (final a in _addresses) if (!a.value.isEmpty) a.value];
    final company = _company.text.trim(), notes = _notes.text.trim();
    // Nur Name + Geburtstag → nur Geburtstagsliste; mit weiteren Angaben in beiden Listen – automatisch, ohne Rückfrage
    final birthdayOnly = Contact.onlyNameAndBirthday(birthday: _birthday, emails: emails, phones: phones, company: company, notes: notes, photo: _photo, addresses: addresses) &&
        _position.text.trim().isEmpty && _department.text.trim().isEmpty;
    if (!mounted) return;
    data.saveContact(Contact(
      id: base.id,
      firstName: _first.text.trim(),
      lastName: _last.text.trim(),
      company: company,
      department: _department.text.trim(),
      position: _position.text.trim(),
      emails: emails,
      phones: phones,
      emailLabels: emailLabels,
      phoneLabels: phoneLabels,
      addresses: addresses,
      birthday: _birthday,
      anniversary: _anniversary,
      notes: notes,
      tags: _tags,
      favorite: _favorite,
      photo: _photo,
      birthdayOnly: birthdayOnly,
      dav: widget.contact?.dav,
    ));
    _close();
  }

  Future<void> _pickBirthday() async {
    final r = await showDialog<Birthday?>(context: context, builder: (_) => _BirthdayDialog(initial: _birthday));
    if (r != null) setState(() => _birthday = r.day == 0 ? null : r);
  }

  Future<void> _pickAnniversary() async {
    final r = await showDialog<Birthday?>(context: context, builder: (_) => _BirthdayDialog(initial: _anniversary, title: tr('Jahrestag')));
    if (r != null) setState(() => _anniversary = r.day == 0 ? null : r);
  }

  /// Neue Gruppe eintippen oder vorhandene wählen
  Future<void> _addTag() async {
    final known = <String>{for (final c in AppScope.read(context).contacts) ...c.tags}..removeAll(_tags);
    final ctrl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Gruppe hinzufügen')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(labelText: tr('Name der Gruppe'), hintText: tr('z. B. Familie, Team')),
              onSubmitted: (v) => Navigator.pop(ctx, v)),
          if (known.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final t in known) ActionChip(label: Text(t), onPressed: () => Navigator.pop(ctx, t))]),
          ],
        ]),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('Hinzufügen'))),
        ])],
      ),
    );
    final t = r?.trim() ?? '';
    if (t.isNotEmpty && !_tags.any((x) => x.toLowerCase() == t.toLowerCase())) setState(() => _tags = [..._tags, t]);
  }

  /// Bezeichnung wählen (feste oder eigene)
  Future<String?> _pickLabel(List<String> keys, String current, String Function(String) name) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        for (final k in keys) ListTile(title: Text(name(k)), trailing: k == current ? const Icon(Icons.check_rounded) : null, onTap: () => Navigator.pop(ctx, k)),
        ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('Eigene Bezeichnung …')), onTap: () => Navigator.pop(ctx, '\u0000')),
      ])),
    );
    if (r != '\u0000' || !mounted) return r;
    final ctrl = TextEditingController(text: keys.contains(current) ? '' : current);
    final own = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Eigene Bezeichnung …')),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 30, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('Übernehmen'))),
        ])],
      ),
    );
    return own?.trim().isEmpty ?? true ? null : own!.trim();
  }

  /// Liste von E-Mail-Adressen oder Telefonnummern mit Bezeichnung je Zeile
  Widget _rows(List<_Row> rows, {required bool phone}) {
    final keys = phone ? ContactLabels.phone : ContactLabels.email;
    String name(String k) => phone ? phoneLabelName(k) : emailLabelName(k);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final r in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          // Bezeichnung genau so hoch wie das Eingabefeld daneben
          child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // Bezeichnung (Privat, Geschäftlich, Firma, Mobil …)
            SizedBox(
              width: 128,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    backgroundColor: Theme.of(context).inputDecorationTheme.fillColor,
                    side: BorderSide(color: AngaroColors.of(context).border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: () async {
                  final l = await _pickLabel(keys, r.label, name);
                  if (l != null) setState(() => r.label = l);
                },
                // gleiche Schrift wie die Felder: leer grauer Platzhalter, sonst kleiner Feldname oben und Wert darunter
                child: Row(children: [
                  Expanded(
                    child: r.label.isEmpty
                        ? Text(tr('Bezeichnung'), maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: AngaroColors.of(context).sub))
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                            Text(tr('Bezeichnung'), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AngaroColors.of(context).sub)),
                            Text(name(r.label), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: AngaroColors.of(context).text)),
                          ]),
                  ),
                  Icon(Icons.expand_more_rounded, size: 18, color: AngaroColors.of(context).sub),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: r.ctrl,
                keyboardType: phone ? TextInputType.phone : TextInputType.emailAddress,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: phone ? tr('Telefon') : tr('E-Mail'),
                  prefixIcon: Icon(phone ? Icons.phone_outlined : Icons.alternate_email),
                ),
              ),
            ),
            if (rows.length > 1)
              IconButton(tooltip: tr('Entfernen'), icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() {
                    rows.remove(r);
                    r.ctrl.dispose();
                  })),
          ])),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => rows.add(_Row('', phone ? (rows.isEmpty ? 'mobile' : 'work') : (rows.isEmpty ? 'home' : 'work')))),
          icon: btnIcon(context, const Icon(Icons.add_rounded, size: 18)),
          label: Text(phone ? tr('Telefonnummer hinzufügen') : tr('E-Mail-Adresse hinzufügen')),
        ),
      ),
    ]);
  }

  /// Postadressen (Privat, Firma …)
  Widget _addressBlock() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final a in _addresses)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AngaroColors.of(context).border)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(Icons.place_outlined, size: 20, color: AngaroColors.of(context).sub),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () async {
                    final l = await _pickLabel(ContactLabels.address, a.label, addressLabelName);
                    if (l != null) setState(() => a.label = l);
                  },
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(a.label.isEmpty ? tr('Bezeichnung') : addressLabelName(a.label), style: const TextStyle(fontWeight: FontWeight.w700)),
                    const Icon(Icons.expand_more_rounded, size: 18),
                  ]),
                ),
                const Spacer(),
                IconButton(tooltip: tr('Entfernen'), icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() {
                      _addresses.remove(a);
                      a.dispose();
                    })),
              ]),
              TextField(controller: a.street, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Straße und Hausnummer'))),
              const SizedBox(height: 10),
              Row(children: [
                SizedBox(width: 110, child: TextField(controller: a.zip, decoration: InputDecoration(labelText: tr('PLZ')))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: a.city, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Ort')))),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: TextField(controller: a.region, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Bundesland')))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: a.country, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: tr('Land')))),
              ]),
            ]),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _addresses.add(_AdrRow(PostalAddress(label: _addresses.any((x) => x.label == 'home') ? 'work' : 'home')))),
            icon: btnIcon(context, const Icon(Icons.add_location_alt_outlined, size: 18)),
            label: Text(tr('Adresse hinzufügen')),
          ),
        ),
      ]);

  /// Datumsfeld wie die anderen Felder (Geburtstag, Jahrestag)
  Widget _dateField({required IconData icon, required String empty, required Birthday? value, required VoidCallback onTap, required VoidCallback onClear, String? hint}) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: InputDecorator(
          isEmpty: value == null,
          decoration: InputDecoration(
            labelText: value == null ? empty : null,
            prefixIcon: Icon(icon),
            suffixIcon: value == null ? null : IconButton(icon: const Icon(Icons.close), onPressed: onClear),
          ),
          child: value == null
              ? null
              : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(birthdayDate(value)),
                  if (hint != null) ...[
                    const SizedBox(height: 2),
                    Text(hint, style: TextStyle(fontSize: 12.5, color: AngaroColors.of(context).sub)),
                  ],
                ]),
        ),
      );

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
        automaticallyImplyLeading: widget.onDone == null && !widget.window,
        // im Lesebereich bzw. aus der Ansicht: Schließen ohne Sichern
        leading: widget.window ? null : widget.onDone == null ? null : IconButton(tooltip: tr('Abbrechen'), icon: const Icon(Icons.close_rounded), onPressed: widget.onDone),
        centerTitle: widget.window ? true : null,
        title: Text(existing == null ? tr('Neuer Kontakt') : tr('Kontakt')),
        actions: [
          IconButton(
            tooltip: _favorite ? tr('Kein Favorit') : tr('Favorit'),
            icon: Icon(_favorite ? Icons.star_rounded : Icons.star_outline_rounded),
            onPressed: () => setState(() => _favorite = !_favorite),
          ),
          // QR-Code und Löschen im Menü – so bleibt der Titel lesbar
          if (existing != null)
            PopupMenuButton<String>(
              tooltip: tr('Weitere'),
              icon: const Icon(Icons.more_horiz_rounded),
              onSelected: (v) {
                if (v == 'qr') showContactQr(context, existing);
                if (v == 'del') {
                  AppScope.read(context).data.deleteContact(existing.id);
                  _close();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'qr', child: Row(children: [const Icon(Icons.qr_code_2_rounded, size: 20), const SizedBox(width: 12), Text(tr('QR-Code'))])),
                PopupMenuItem(value: 'del', child: Row(children: [const Icon(Icons.delete_outline, size: 20, color: Color(0xFFB3412E)), const SizedBox(width: 12), Text(tr('Löschen'), style: const TextStyle(color: Color(0xFFB3412E)))])),
              ],
            ),
          // nur bei Änderungen (im Fenster steht „Sichern“ unten)
          if (!widget.window) ListenableBuilder(
            listenable: _fields,
            builder: (ctx, child) => !_dirty
                ? const SizedBox(width: 8)
                : Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilledButton(onPressed: _save, child: Text(tr('Sichern'))),
                  ),
          ),
        ],
      ),
      // im Fenster: Abbrechen und Sichern unten fest, gleich breit (wie „Neuer Termin“ und Webmailer)
      bottomNavigationBar: !widget.window
          ? null
          : ListenableBuilder(
              listenable: _fields,
              builder: (ctx, _) => SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: AngaroColors.of(ctx).border))),
                  child: Row(children: [
                    Expanded(child: OutlinedButton(onPressed: _close, child: Text(tr('Abbrechen')))),
                    const SizedBox(width: 10),
                    Expanded(child: FilledButton(onPressed: _dirty ? _save : null, child: Text(tr('Sichern')))),
                  ]),
                ),
              ),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            // Eigenes Bild: erscheint statt Initialen bzw. Firmenlogo bei allen Mails dieses Kontakts
            Center(
              child: Column(children: [
                MouseRegion(cursor: SystemMouseCursors.click, child: GestureDetector(
                  onTap: _pickPhoto,
                  child: Stack(clipBehavior: Clip.none, children: [
                    _photo != null && Contact.photoBytes(_photo) != null
                        ? ClipOval(child: Image.memory(Contact.photoBytes(_photo)!, width: 88, height: 88, fit: BoxFit.cover, gaplessPlayback: true))
                        : SenderAvatar(
                            Address(_emails.map((r) => r.ctrl.text.trim()).where((e) => e.isNotEmpty).firstOrNull ?? existing?.id ?? 'neu',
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
                )),
                const SizedBox(height: 6),
                const SizedBox(height: 6),
                // Bild wählen über das Kamera-Symbol am Bild; hier nur noch Entfernen
                if (_photo != null) TextButton(onPressed: () => setState(() => _photo = null), child: Text(tr('Bild entfernen'))),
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
            Row(children: [
              Expanded(child: TextField(controller: _department, decoration: InputDecoration(labelText: tr('Abteilung')))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: _position, decoration: InputDecoration(labelText: tr('Position')))),
            ]),
            const SizedBox(height: 16),
            _rows(_emails, phone: false),
            const SizedBox(height: 4),
            _rows(_phones, phone: true),
            const SizedBox(height: 4),
            _addressBlock(),
            const SizedBox(height: 8),
            // Geburtstag: gleiches Aussehen wie die Textfelder darüber (weiß, Rand, Symbol links)
            _dateField(icon: Icons.cake_outlined, empty: tr('Geburtstag hinzufügen'), value: _birthday, onTap: _pickBirthday,
                onClear: () => setState(() => _birthday = null), hint: tr('Erinnerung am Tag um 9:00 Uhr')),
            const SizedBox(height: 12),
            // Jahrestag nur bei Bedarf: erst „Datum hinzufügen“, dann erscheint das Feld
            if (_anniversary != null)
              _dateField(icon: Icons.favorite_border_rounded, empty: tr('Jahrestag hinzufügen'), value: _anniversary, onTap: _pickAnniversary,
                  onClear: () => setState(() => _anniversary = null))
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(onPressed: _pickAnniversary, icon: btnIcon(context, const Icon(Icons.add_rounded, size: 18)), label: Text(tr('Datum hinzufügen'))),
              ),
            const SizedBox(height: 12),
            // Gruppen (Familie, Team …) – beim Schreiben als Verteiler wählbar
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Icon(Icons.group_outlined, size: 20, color: AngaroColors.of(context).sub),
              for (final t in _tags) InputChip(label: Text(t), onDeleted: () => setState(() => _tags = [..._tags]..remove(t))),
              ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: Text(tr('Gruppe hinzufügen')), onPressed: _addTag),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _notes, minLines: 2, maxLines: 6, decoration: InputDecoration(labelText: tr('Notizen'))),
          ]),
        ),
      ),
    ));
  }
}

/// Papierkorb der Kontakte: wiederherstellen oder endgültig löschen (nach 30 Tagen automatisch)
class ContactsTrashScreen extends StatefulWidget {
  const ContactsTrashScreen({super.key});

  @override
  State<ContactsTrashScreen> createState() => _ContactsTrashScreenState();
}

class _ContactsTrashScreenState extends State<ContactsTrashScreen> {
  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final list = c.data.trashedContacts();
    final k = AngaroColors.of(context);
    return AngaroBackdrop(child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: Text(tr('Papierkorb')), actions: [
        if (list.isNotEmpty)
          TextButton(
            onPressed: () => setState(() {
              for (final x in list) {
                c.data.purgeContact(x.id);
              }
            }),
            child: Text(tr('Papierkorb leeren')),
          ),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
          child: Text(tr('Gelöschte Kontakte bleiben 30 Tage hier und werden dann endgültig entfernt.'), style: TextStyle(color: k.sub, fontSize: 13)),
        ),
        if (list.isEmpty) Padding(padding: const EdgeInsets.all(32), child: Text(tr('Der Papierkorb ist leer.'), textAlign: TextAlign.center, style: TextStyle(color: k.sub))),
        for (final x in list)
          ListCard(
            margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              SenderAvatar(Address(x.emails.firstOrNull ?? x.id, x.displayName), radius: 18, photo: Contact.photoBytes(x.photo)),
              const SizedBox(width: 12),
              Expanded(child: Text(x.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: k.text))),
              TextButton(onPressed: () => setState(() => c.data.restoreContact(x.id)), child: Text(tr('Wiederherstellen'))),
              IconButton(tooltip: tr('Endgültig löschen'), icon: const Icon(Icons.delete_forever_outlined), onPressed: () => setState(() => c.data.purgeContact(x.id))),
            ]),
          ),
      ]),
    ));
  }
}

/// Eine Zeile im Editor: Wert + Bezeichnung
class _Row {
  _Row(String text, this.label) : ctrl = TextEditingController(text: text);
  final TextEditingController ctrl;
  String label;
}

/// Eine Postadresse im Editor
class _AdrRow {
  _AdrRow(PostalAddress a)
      : label = a.label,
        street = TextEditingController(text: a.street),
        zip = TextEditingController(text: a.zip),
        city = TextEditingController(text: a.city),
        region = TextEditingController(text: a.region),
        country = TextEditingController(text: a.country);
  String label;
  final TextEditingController street, zip, city, region, country;
  PostalAddress get value => PostalAddress(label: label, street: street.text.trim(), zip: zip.text.trim(), city: city.text.trim(), region: region.text.trim(), country: country.text.trim());
  void dispose() {
    for (final c in [street, zip, city, region, country]) {
      c.dispose();
    }
  }
}

/// Anzeigenamen der Bezeichnungen (eigene Bezeichnungen wie eingegeben)
String _labelName(String k) => switch (k) {
      'home' => tr('Privat'),
      'work' => tr('Arbeit'),
      'school' => tr('Schule'),
      'icloud' => 'iCloud',
      'iphone' => 'iPhone',
      'watch' => 'Apple Watch',
      'main' => tr('Standard'),
      'mobile' => tr('Mobil'),
      'company' => tr('Firma'),
      'fax' => tr('Fax'),
      'other' => tr('Andere'),
      _ => k,
    };
String emailLabelName(String k) => _labelName(k);
String phoneLabelName(String k) => _labelName(k);
String addressLabelName(String k) => _labelName(k);

/// Datum eines Geburtstags/Jahrestags in der Sprache der App
String birthdayDate(Birthday b) {
  final w = dateWords[Tr.lang];
  final dm = w?.dayFirst ?? false ? '${b.day}${w!.dot ? '.' : ''} ${monthName(b.month)}' : '${monthName(b.month)} ${b.day}';
  return b.year == null ? dm : '$dm ${b.year}';
}

/// Tag + Monat Pflicht, Jahr optional (viele kennen das Jahr nicht).
class _BirthdayDialog extends StatefulWidget {
  const _BirthdayDialog({this.initial, this.title});

  final Birthday? initial;

  /// Überschrift (Standard „Geburtstag“)
  final String? title;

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
    return AlertDialog(actionsAlignment: MainAxisAlignment.center,
      title: Text(textAlign: TextAlign.center, widget.title ?? tr('Geburtstag')),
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

/// QR-Code eines Kontakts (vCard) – mit der Kamera scannen speichert ihn als Kontakt
class ContactQr extends StatelessWidget {
  const ContactQr({super.key, required this.contact, this.size = 220});

  final Contact contact;
  final double size;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: QrImageView(data: VcfExport.write(contact, compact: true), size: size, backgroundColor: Colors.white, errorCorrectionLevel: QrErrorCorrectLevel.M),
        ),
        const SizedBox(height: 8),
        Text(tr('Mit der Kamera scannen, um den Kontakt zu speichern.'), textAlign: TextAlign.center, style: TextStyle(color: AngaroColors.of(context).sub, fontSize: 12.5)),
      ]);
}

Future<void> showContactQr(BuildContext context, Contact c) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
      title: Text(textAlign: TextAlign.center, displayNameOf(c)),
      content: ContactQr(contact: c),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Schließen'))),
      ],
    ),
  );
}

String displayNameOf(Contact c) {
  final n = '${c.firstName} ${c.lastName}'.trim();
  return n.isNotEmpty ? n : (c.company.isNotEmpty ? c.company : (c.emails.firstOrNull ?? ''));
}

/// Eigene digitale Visitenkarte: Kontakt wählen, QR-Code zeigen
class MyCardScreen extends StatelessWidget {
  const MyCardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final a = AngaroColors.of(context);
    final list = c.contacts.where((x) => !x.isBirthdayOnly || x.id == c.data.myCardId).toList()..sort((x, y) => displayNameOf(x).toLowerCase().compareTo(displayNameOf(y).toLowerCase()));
    final me = list.where((x) => x.id == c.data.myCardId).firstOrNull;
    return AngaroBackdrop(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: Text(tr('Meine Visitenkarte'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('Deine digitale Visitenkarte – andere scannen den QR-Code mit der Kamera und speichern dich direkt als Kontakt.'), style: TextStyle(color: a.sub, fontSize: 13.5, height: 1.4)),
        const SizedBox(height: 14),
        AngaroSelect<String>(
          value: me?.id,
          label: tr('Als meine Visitenkarte verwenden'),
          items: [for (final x in list) SelectItem(x.id, x.emails.isEmpty ? displayNameOf(x) : '${displayNameOf(x)} · ${x.emails.first}')],
          onChanged: (v) {
            c.data.myCardId = v;
            c.dataChanged();
          },
        ),
        const SizedBox(height: 18),
        if (me == null)
          Text(tr('Lege einen Kontakt mit deinen eigenen Angaben an und wähle dort „Als meine Visitenkarte verwenden“.'), style: TextStyle(color: a.sub))
        else
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ListCard(
                child: Column(children: [
                  Text(displayNameOf(me), style: serif(19, color: a.text, weight: FontWeight.w800)),
                  if (me.position.isNotEmpty || me.company.isNotEmpty)
                    Text([me.position, me.company].where((s) => s.isNotEmpty).join(' · '), style: TextStyle(color: a.sub)),
                  if (me.emails.isNotEmpty) Text(me.emails.first, style: TextStyle(color: a.sub)),
                  if (me.phones.isNotEmpty) Text(me.phones.first, style: TextStyle(color: a.sub)),
                  const SizedBox(height: 14),
                  ContactQr(contact: me),
                ]),
              ),
            ),
          ),
      ]),
    ));
  }
}



/// Breite Fenster (iPad, Mac, Windows, Linux): Kontakt-Formular, Visitenkarte, Aufräumen und Papierkorb als Fenster
bool contactWindows(BuildContext context) => MediaQuery.sizeOf(context).width >= 900;

/// Als Fenster (breit) oder als eigene Seite (Handy)
Future<void> openContactsPage(BuildContext context, Widget page, {double maxWidth = 600}) =>
    contactWindows(context) ? showContactWindow(context, page, maxWidth: maxWidth) : Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// Fenster wie „Neuer Termin“: Farbstreifen (Theme), ✕ statt Zurück; Klick daneben schließt – nicht beim Formular
Future<void> showContactWindow(BuildContext context, Widget page, {double maxWidth = 600, bool editor = false}) => showDialog<void>(
      context: context,
      barrierDismissible: !editor,
      builder: (ctx) {
        final size = MediaQuery.sizeOf(ctx);
        return Dialog(
          insetPadding: const EdgeInsets.all(24),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: maxWidth,
            height: size.height * .88,
            // Zurück wird im Fenster zum runden ✕ (gleicher Knopf wie überall)
            child: ActionIconTheme(
              data: ActionIconThemeData(backButtonIconBuilder: Theme.of(ctx).actionIconTheme?.closeButtonIconBuilder ?? (_) => const Icon(Icons.close_rounded)),
              child: page,
            ),
          ),
        );
      },
    );
