import 'dart:convert';
import 'dart:io';

import 'package:angaro_core/angaro_core.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'format.dart';
import 'kit.dart';
import 'contacts_screen.dart' show squarePng;
import 'dialog_actions.dart';

/// Kontakte aus dem Adressbuch von iPhone, iPad oder Android übernehmen.
///
/// Übernommen wird, wer eine E-Mail-Adresse (→ „Kontakte“) oder einen Geburtstag (→ „Geburtstage“) hat –
/// mit beidem erscheint der Kontakt in beiden Listen. Vorhandene Kontakte (gleicher Name oder gleiche
/// Adresse) werden ergänzt statt doppelt angelegt.
class ContactImportScreen extends StatefulWidget {
  const ContactImportScreen({super.key, this.preset});

  /// Kontakte aus einer vCard-Datei (.vcf) statt aus dem Adressbuch
  final List<ImportedContact>? preset;

  static bool get supported => Platform.isIOS || Platform.isAndroid;

  /// vCard-Datei (.vcf) wählen – auf allen Geräten. Doppelte (in der Datei und mit vorhandenen Kontakten) werden
  /// zusammengeführt; man sieht vorher, was neu ist und was vorhandene Kontakte ergänzt.
  static Future<void> startFile(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    List<ImportedContact> found;
    try {
      final files = await FilePicker.pickFiles(dialogTitle: tr('vCard-Datei wählen'), type: FileType.custom, allowedExtensions: ['vcf', 'vcard']);
      if (files.isEmpty) return;
      final f = files.first;
      final bytes = await f.readAsBytes();
      found = VcfImport.parse(utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Die Datei konnte nicht gelesen werden.'))));
      return;
    }
    if (found.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(tr('In der Datei wurden keine Kontakte gefunden.'))));
      return;
    }
    if (!context.mounted) return;
    final n = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => ContactImportScreen(preset: found)));
    if (n != null && n > 0 && context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(tr('{n} Kontakte übernommen', {'n': n}))));
    }
  }

  /// Erklärt kurz, fragt dann das System um Erlaubnis und öffnet die Auswahl.
  static Future<void> start(BuildContext context) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        icon: const Icon(Icons.contacts_outlined),
        title: Text(textAlign: TextAlign.center, tr('Aus Adressbuch importieren')),
        content: Text(tr('Angaro übernimmt Kontakte mit E-Mail-Adresse oder Geburtstag – mit Namen, Firma, allen Telefonnummern, Adressen, Jahrestag und Bild. Einträge nur mit Telefonnummer ergänzen vorhandene Kontakte mit gleichem Namen. Du wählst danach aus, welche übernommen werden. Vorhandene Kontakte werden ergänzt, nicht doppelt angelegt.')),
        actions: [DialogActions(children: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Weiter'))),
        ])],
      ),
    );
    if (go != true || !context.mounted) return;
    final n = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => const ContactImportScreen()));
    if (n != null && n > 0 && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{n} Kontakte übernommen', {'n': n}))));
    }
  }

  @override
  State<ContactImportScreen> createState() => _ContactImportScreenState();
}

enum _Phase { loading, denied, ready }

class _ContactImportScreenState extends State<ContactImportScreen> {
  _Phase _phase = _Phase.loading;
  ContactImport? _plan;
  final _off = <String>{}; // abgewählte Einträge (Kontakt-ID)

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.preset != null) return _loadPreset(widget.preset!);
    if (!await fc.FlutterContacts.requestPermission(readonly: true)) {
      if (mounted) setState(() => _phase = _Phase.denied);
      return;
    }
    final all = await fc.FlutterContacts.getContacts(withProperties: true, withThumbnail: true);
    final found = <ImportedContact>[];
    for (final c in all) {
      Birthday? birthday, anniversary;
      for (final e in c.events) {
        if (e.month < 1 || e.month > 12 || e.day < 1 || e.day > 31) continue;
        final d = Birthday(e.day, e.month, e.year != null && e.year! > 1800 ? e.year : null);
        if (e.label == fc.EventLabel.birthday) {
          birthday ??= d;
        } else if (e.label == fc.EventLabel.anniversary) {
          anniversary ??= d;
        }
      }
      final emails = <String>[], emailLabels = <String>[];
      for (final m in c.emails) {
        if (m.address.trim().isEmpty) continue;
        emails.add(m.address.trim());
        emailLabels.add(switch (m.label) {
          fc.EmailLabel.home => 'home',
          fc.EmailLabel.work => 'work',
          fc.EmailLabel.custom => m.customLabel.trim(),
          fc.EmailLabel.other => 'other',
          _ => '',
        });
      }
      final phones = <String>[], phoneLabels = <String>[];
      for (final p in c.phones) {
        if (p.number.trim().isEmpty) continue;
        phones.add(p.number.trim());
        phoneLabels.add(switch (p.label) {
          fc.PhoneLabel.mobile || fc.PhoneLabel.iPhone || fc.PhoneLabel.workMobile => 'mobile',
          fc.PhoneLabel.home => 'home',
          fc.PhoneLabel.work => 'work',
          fc.PhoneLabel.companyMain => 'company',
          fc.PhoneLabel.faxHome || fc.PhoneLabel.faxWork || fc.PhoneLabel.faxOther => 'fax',
          fc.PhoneLabel.custom => p.customLabel.trim(),
          fc.PhoneLabel.other => 'other',
          _ => '',
        });
      }
      final addresses = [
        for (final a in c.addresses)
          PostalAddress(
            label: switch (a.label) { fc.AddressLabel.home => 'home', fc.AddressLabel.work => 'work', fc.AddressLabel.custom => a.customLabel.trim(), _ => 'other' },
            street: a.street.trim(), zip: a.postalCode.trim(), city: a.city.trim(), region: a.state.trim(), country: a.country.trim(),
          ),
      ].where((a) => !a.isEmpty).toList();
      final org = c.organizations.isEmpty ? null : c.organizations.first;
      var first = c.name.first.trim(), last = c.name.last.trim();
      final company = c.organizations.isEmpty ? '' : c.organizations.first.company.trim();
      if (first.isEmpty && last.isEmpty && company.isEmpty) first = c.displayName.trim();
      String? photo;
      final pic = c.photoOrThumbnail;
      if (pic != null && pic.isNotEmpty) {
        try {
          photo = 'data:image/png;base64,${base64Encode(await squarePng(pic, 256))}';
        } catch (_) {}
      }
      found.add(ImportedContact(
        firstName: first,
        lastName: last,
        company: company,
        emails: emails,
        phones: phones,
        emailLabels: emailLabels,
        phoneLabels: phoneLabels,
        addresses: addresses,
        department: org?.department.trim() ?? '',
        position: org?.title.trim() ?? '',
        birthday: birthday,
        anniversary: anniversary,
        notes: c.notes.isEmpty ? '' : c.notes.first.note.trim(),
        photo: photo,
      ));
    }
    if (!mounted) return;
    setState(() {
      _plan = ContactImport.plan(AppScope.read(context).contacts, found);
      _phase = _Phase.ready;
    });
  }

  /// vCard: Fotos aus der Datei quadratisch verkleinern (wie beim Adressbuch), dann abgleichen
  Future<void> _loadPreset(List<ImportedContact> list) async {
    final found = <ImportedContact>[];
    for (final f in list) {
      String? photo;
      final p = f.photo;
      if (p != null && p.contains('base64,')) {
        try {
          photo = 'data:image/png;base64,${base64Encode(await squarePng(base64Decode(p.substring(p.indexOf('base64,') + 7)), 256))}';
        } catch (_) {}
      }
      found.add(ImportedContact(firstName: f.firstName, lastName: f.lastName, company: f.company, emails: f.emails,
          phones: f.phones, birthday: f.birthday, photo: photo, emailLabels: f.emailLabels, phoneLabels: f.phoneLabels,
          addresses: f.addresses, department: f.department, position: f.position, anniversary: f.anniversary, notes: f.notes, tags: f.tags));
    }
    if (!mounted) return;
    setState(() {
      _plan = ContactImport.plan(AppScope.read(context).contacts, found);
      _phase = _Phase.ready;
    });
  }

  List<Contact> get _items => [...?_plan?.create, ...?_plan?.update]
    ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));

  void _save() {
    final data = AppScope.read(context).data;
    var n = 0;
    for (final c in _items) {
      if (_off.contains(c.id)) continue;
      data.saveContact(c);
      n++;
    }
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _items;
    final chosen = items.where((c) => !_off.contains(c.id)).length;
    final updates = {for (final c in _plan?.update ?? const <Contact>[]) c.id};
    Widget body;
    switch (_phase) {
      case _Phase.loading:
        body = const Center(child: CircularProgressIndicator());
      case _Phase.denied:
        body = _Message(
          icon: Icons.lock_outline_rounded,
          text: tr('Kein Zugriff auf das Adressbuch. Erlaube Angaro den Zugriff auf Kontakte in den Einstellungen deines Geräts.'),
          // iOS fragt nur einmal – danach nur noch in den Einstellungen änderbar
          action: Platform.isIOS
              ? FilledButton(onPressed: () => launchUrl(Uri.parse('app-settings:')), child: Text(tr('Einstellungen öffnen')))
              : FilledButton(onPressed: () { setState(() => _phase = _Phase.loading); _load(); }, child: Text(tr('Erneut versuchen'))),
        );
      case _Phase.ready when items.isEmpty:
        body = _Message(
          icon: Icons.contacts_outlined,
          text: (_plan?.existing ?? 0) > 0
              ? (widget.preset != null ? tr('Alle Kontakte aus der Datei sind schon in Angaro.') : tr('Alle Kontakte aus deinem Adressbuch sind schon in Angaro.'))
              : (widget.preset != null ? tr('In der Datei gibt es keine Kontakte mit E-Mail-Adresse oder Geburtstag.') : tr('Im Adressbuch gibt es keine Kontakte mit E-Mail-Adresse oder Geburtstag.')),
        );
      case _Phase.ready:
        body = ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 96), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(children: [
              Expanded(
                child: Text(
                  (_plan?.existing ?? 0) > 0
                      ? tr('{n} gefunden · {m} schon in Angaro', {'n': items.length, 'm': _plan!.existing})
                      : tr('{n} gefunden', {'n': items.length}),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => chosen == items.length ? _off.addAll(items.map((c) => c.id)) : _off.clear()),
                child: Text(chosen == items.length ? tr('Keine') : tr('Alle')),
              ),
            ]),
          ),
          for (final c in items)
            CheckboxListTile(
              value: !_off.contains(c.id),
              onChanged: (v) => setState(() => v == true ? _off.remove(c.id) : _off.add(c.id)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              title: Text(c.displayName),
              subtitle: Text(
                [
                  if (c.emails.isNotEmpty) c.emails.first,
                  if (c.birthday != null)
                    '🎂 ${dayMonth(DateTime(2000, c.birthday!.month, c.birthday!.day))}${c.birthday!.year == null ? '' : ' ${c.birthday!.year}'}',
                  if (updates.contains(c.id)) tr('ergänzt den Kontakt'),
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ]);
    }
    return AngaroBackdrop(child: Scaffold(backgroundColor: Colors.transparent, appBar: AppBar(title: Text(widget.preset != null ? tr('vCard importieren') : tr('Aus Adressbuch importieren'))),
      body: body,
      floatingActionButton: _phase == _Phase.ready && items.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: chosen == 0 ? null : _save,
              icon: const Icon(Icons.download_done_rounded),
              label: Text(tr('{n} übernehmen', {'n': chosen})),
            )
          : null,
    ));
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ]),
        ),
      );
}
