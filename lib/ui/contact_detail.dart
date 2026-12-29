// Kontakt ansehen (nur lesen): großes Bild, Name, Schnellaktionen und Angaben in Karten – Bearbeiten über die
// Schaltfläche oben. Neue Kontakte öffnen weiter direkt das Formular.
import 'dart:io' show Platform;

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/tr.dart';
import 'composer_screen.dart' show ComposerScreen;
import '../app.dart' show AppScope;
import 'contact_log.dart' show ContactLogView;
import 'contacts_screen.dart' show ContactEditScreen, contactWindows, showContactWindow, addressLabelName, birthdayDate, emailLabelName, phoneLabelName, showContactQr;
import 'format.dart';
import 'kit.dart' show AngaroBackdrop, IconTile;
import 'message_view.dart' show mailRoute;
import 'style.dart';

class ContactDetailView extends StatelessWidget {
  const ContactDetailView({super.key, required this.contact, required this.onEdit, this.onFavorite, this.menu, this.today});

  final Contact contact;
  final VoidCallback onEdit;
  final VoidCallback? onFavorite;

  /// Weitere Einträge oben rechts (QR-Code, Löschen)
  final Widget? menu;

  /// Für Vorschau/Tests: „heute“ (Alter, Tage bis zum Geburtstag)
  final DateTime? today;

  static bool get _mobile => !const bool.fromEnvironment('FLUTTER_TEST') && (Platform.isIOS || Platform.isAndroid);

  Future<void> _open(BuildContext context, Uri u) async {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Konnte nicht geöffnet werden'))));
    }
  }

  void _mail(BuildContext context, String to) =>
      ComposerScreen.open(context, prefillTo: [Address(to, contact.displayName)]);
  void _call(BuildContext context, String n) => _open(context, Uri.parse('tel:${n.replaceAll(RegExp(r'[^0-9+]'), '')}'));
  void _sms(BuildContext context, String n) => _open(context, Uri.parse('sms:${n.replaceAll(RegExp(r'[^0-9+]'), '')}'));
  void _map(BuildContext context, PostalAddress a) {
    final q = Uri.encodeComponent(a.text.replaceAll('\n', ', '));
    _open(context, Uri.parse(Platform.isIOS || Platform.isMacOS ? 'https://maps.apple.com/?q=$q' : 'https://www.google.com/maps/search/?api=1&query=$q'));
  }

  void _copy(BuildContext context, String v) {
    Clipboard.setData(ClipboardData(text: v));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Kopiert'))));
  }

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final c = contact;
    final now = today ?? DateTime.now();
    final sub = [if (c.position.isNotEmpty) c.position, if (c.department.isNotEmpty) c.department, if (c.company.isNotEmpty) c.company].join(' · ');
    final firstMail = c.emails.firstOrNull, firstPhone = c.phones.firstOrNull, firstAdr = c.addresses.firstOrNull;

    String? until(Birthday b) {
      var next = DateTime(now.year, b.month, b.day);
      final d0 = DateTime(now.year, now.month, now.day);
      if (next.isBefore(d0)) next = DateTime(now.year + 1, b.month, b.day);
      final days = next.difference(d0).inDays;
      final age = b.ageOn(next);
      final when = switch (days) { 0 => tr('heute'), 1 => tr('morgen'), _ => tr('in {daysAway} Tagen', {'daysAway': days}) };
      return age == null ? when : tr('wird {when} {age} Jahre', {'when': when, 'age': age});
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        actions: [
          if (onFavorite != null)
            IconButton(
              tooltip: c.favorite ? tr('Kein Favorit') : tr('Favorit'),
              icon: Icon(c.favorite ? Icons.star_rounded : Icons.star_outline_rounded, color: c.favorite ? const Color(0xFFE5A50A) : null),
              onPressed: onFavorite,
            ),
          if (menu != null) menu!,
          Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton.tonal(onPressed: onEdit, child: Text(tr('Bearbeiten')))),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            // Kopf im Angaro-Stil: dunkle Spaltenfarbe → Akzent, Bild mit Ring, Aktionen als Glas-Kreise
            Container(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(k.calm ? 14 : 26),
                // Ruhig: einfarbig (gedämpftes Akzent-Violett)
                color: k.calm ? k.calmHero : null,
                gradient: k.calm ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [k.strong, Color.lerp(k.strong, k.accent, 0.85)!]),
              ),
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2)),
                  child: c.photo != null && Contact.photoBytes(c.photo) != null
                      ? ClipOval(child: Image.memory(Contact.photoBytes(c.photo)!, width: 80, height: 80, fit: BoxFit.cover))
                      : SenderAvatar(Address(firstMail ?? c.id, c.displayName), radius: 40),
                ),
                const SizedBox(height: 12),
                Text(c.displayName, textAlign: TextAlign.center,
                    style: serif(23, color: Colors.white, weight: FontWeight.w800)),
                if (sub.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.78))),
                  ),
                if (c.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
                      for (final t in c.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(99)),
                          child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                        ),
                    ]),
                  ),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (final (icon, label, on) in [
                    if (firstMail != null) (Icons.mail_outline_rounded, tr('E-Mail'), () => _mail(context, firstMail)),
                    if (firstPhone != null) (Icons.call_outlined, tr('Anrufen'), () => _call(context, firstPhone)),
                    if (firstPhone != null && (_mobile || today != null)) (Icons.sms_outlined, tr('Nachricht'), () => _sms(context, firstPhone)),
                    if (firstAdr != null) (Icons.map_outlined, tr('Karte'), () => _map(context, firstAdr)),
                  ])
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: _Action(icon: icon, label: label, onTap: on)),
                ]),
              ]),
            ),
            _DetailTabs(log: ContactLogView(contact: c), details: [
            if (c.emails.isNotEmpty || c.phones.isNotEmpty) ...[
              _Head(tr('Erreichbar')),
              _Card(children: [
                for (var i = 0; i < c.emails.length; i++)
                  _Line(
                    icon: Icons.alternate_email_rounded,
                    label: c.emailLabel(i).isEmpty ? tr('E-Mail') : emailLabelName(c.emailLabel(i)),
                    value: c.emails[i],
                    onTap: () => _mail(context, c.emails[i]),
                    onLong: () => _copy(context, c.emails[i]),
                  ),
                for (var i = 0; i < c.phones.length; i++)
                  _Line(
                    icon: c.phoneLabel(i) == 'mobile' ? Icons.smartphone_rounded : c.phoneLabel(i) == 'fax' ? Icons.fax_outlined : Icons.call_outlined,
                    label: c.phoneLabel(i).isEmpty ? tr('Telefon') : phoneLabelName(c.phoneLabel(i)),
                    value: c.phones[i],
                    onTap: () => _call(context, c.phones[i]),
                    onLong: () => _copy(context, c.phones[i]),
                    trailing: (_mobile || today != null) && c.phoneLabel(i) != 'fax'
                        ? IconButton(tooltip: tr('Nachricht'), icon: Icon(Icons.sms_outlined, size: 20, color: k.sub), onPressed: () => _sms(context, c.phones[i]))
                        : null,
                  ),
              ]),
            ],
            if (c.addresses.isNotEmpty) ...[
              _Head(tr('Adressen')),
              _Card(children: [
                for (final a in c.addresses)
                  _Line(
                    icon: a.label == 'work' ? Icons.business_outlined : Icons.home_outlined,
                    label: addressLabelName(a.label),
                    value: a.text,
                    onTap: () => _map(context, a),
                    onLong: () => _copy(context, a.text),
                    trailing: Padding(padding: const EdgeInsets.only(right: 10), child: Icon(Icons.chevron_right_rounded, color: k.sub)),
                  ),
              ]),
            ],
            if (c.birthday != null || c.anniversary != null) ...[
              _Head(tr('Termine')),
              _Card(children: [
                if (c.birthday != null)
                  _Line(icon: Icons.cake_outlined, label: tr('Geburtstag'), value: birthdayDate(c.birthday!), note: until(c.birthday!)),
                if (c.anniversary != null)
                  _Line(icon: Icons.favorite_border_rounded, label: tr('Jahrestag'), value: birthdayDate(c.anniversary!)),
              ]),
            ],
            if (c.notes.trim().isNotEmpty) ...[
              _Head(tr('Notizen')),
              _Card(children: [_Line(icon: Icons.notes_rounded, label: '', value: c.notes.trim(), onLong: () => _copy(context, c.notes.trim()))]),
            ],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// „Details / Verlauf“ unter dem Kopf der Kontaktansicht
class _DetailTabs extends StatefulWidget {
  const _DetailTabs({required this.details, required this.log});

  final List<Widget> details;
  final Widget log;

  @override
  State<_DetailTabs> createState() => _DetailTabsState();
}

class _DetailTabsState extends State<_DetailTabs> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    Widget tab(int i, String label) => Expanded(
          child: Material(
            color: _tab == i ? k.accent : k.pane,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _tab = i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(label, textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: _tab == i ? Colors.white : k.sub)),
              ),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      Row(children: [tab(0, tr('Details')), const SizedBox(width: 8), tab(1, tr('Verlauf'))]),
      if (_tab == 0) ...widget.details else ...[const SizedBox(height: 12), widget.log],
    ]);
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AngaroColors.of(context).calm
      // Ruhig: schlichte Text-Schaltfläche ohne Symbol-Kreis
      ? InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.white.withValues(alpha: .35))),
            child: Text(label, maxLines: 1, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
        )
      : InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.16), border: Border.all(color: Colors.white.withValues(alpha: 0.28))),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
            const SizedBox(height: 5),
            Text(label, maxLines: 1, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.9))),
          ]),
        ),
      );
}

class _Head extends StatelessWidget {
  const _Head(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 20, 6, 8),
        child: Text(text.toUpperCase(),
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: AngaroColors.of(context).sub)),
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Container(
      decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(16), border: Border.all(color: k.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 60, color: k.border),
          children[i],
        ],
      ]),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.note, this.icon, this.onTap, this.onLong, this.trailing});

  final String label, value;
  final String? note;
  final IconData? icon;
  final VoidCallback? onTap, onLong;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return InkWell(
      onTap: onTap,
      onLongPress: onLong,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 10, trailing == null ? 16 : 6, 10),
        child: Row(children: [
          if (icon != null) ...[IconTile(icon!, size: 32), const SizedBox(width: 12)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value, style: TextStyle(fontSize: 15, height: 1.3, color: k.text, fontWeight: FontWeight.w600)),
              if (label.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 1), child: Text(label, style: TextStyle(fontSize: 12.5, color: k.sub))),
              if (note != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(note!, style: TextStyle(fontSize: 12.5, color: k.sub))),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}

/// Vorhandener Kontakt: erst ansehen, „Bearbeiten“ wechselt ins Formular (im Lesebereich und als eigene Seite).
class ContactPage extends StatefulWidget {
  const ContactPage({super.key, required this.id, this.onClose});

  final String id;

  /// Im Lesebereich der Startseite: schließen statt Seite zurück
  final VoidCallback? onClose;

  static Future<void> open(BuildContext context, Contact c) => Navigator.of(context).push(mailRoute(ContactPage(id: c.id)));

  @override
  State<ContactPage> createState() => _ContactPageState();
}

class _ContactPageState extends State<ContactPage> {
  bool _editing = false;

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = app.contacts.where((x) => x.id == widget.id).firstOrNull;
    if (c == null) {
      // gelöscht – Seite schließen
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _close(); });
      return const SizedBox.shrink();
    }
    if (_editing) {
      return ContactEditScreen(key: ValueKey('edit-${c.id}'), contact: c, onDone: () { if (mounted) setState(() => _editing = false); });
    }
    return AngaroBackdrop(
      child: ContactDetailView(
        key: ValueKey('view-${c.id}'),
        contact: c,
        // breit: Formular als Fenster über der Ansicht (wie im Webmailer), am Handy an Ort und Stelle
        onEdit: () => contactWindows(context)
            ? showContactWindow(context, ContactEditScreen(contact: c, window: true), editor: true)
            : setState(() => _editing = true),
        onFavorite: () => app.data.saveContact(c.copyWith(favorite: !c.favorite)),
        menu: PopupMenuButton<String>(
          tooltip: tr('Weitere'),
          icon: const Icon(Icons.more_horiz_rounded),
          onSelected: (v) {
            if (v == 'qr') showContactQr(context, c);
            if (v == 'del') app.data.deleteContact(c.id);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'qr', child: Row(children: [const Icon(Icons.qr_code_2_rounded, size: 20), const SizedBox(width: 12), Text(tr('QR-Code'))])),
            PopupMenuItem(value: 'del', child: Row(children: [const Icon(Icons.delete_outline, size: 20, color: Color(0xFFB3412E)), const SizedBox(width: 12), Text(tr('Löschen'), style: const TextStyle(color: Color(0xFFB3412E)))])),
          ],
        ),
      ),
    );
  }
}
