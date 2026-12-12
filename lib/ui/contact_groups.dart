// Kontakt-Gruppen (Familie, Freunde, Kollegen …): Übersicht als Karten, Gruppenseite mit Personen,
// „Personen hinzufügen“, „An Gruppe schreiben“, Umbenennen und Auflösen.
// Gespeichert wird wie bisher als Gruppe am Kontakt (Feld `tags`) – gleich in Apps und Webmailer.
import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart' show AppScope;
import '../l10n/tr.dart';
import 'composer_screen.dart' show ComposerScreen;
import 'contacts_screen.dart' show ContactsHost;
import 'format.dart';
import 'kit.dart' show AngaroBackdrop;
import 'style.dart';

/// Vorschläge, solange es sie noch nicht gibt
List<String> groupSuggestions() => [tr('Familie'), tr('Freunde'), tr('Kollegen')];

/// Symbol und Farbe je Gruppe – bekannte Namen in allen Sprachen, sonst nach dem Namen gestreut
(IconData, Color) groupLook(String name) {
  final n = name.toLowerCase();
  bool any(List<String> w) => w.any(n.contains);
  if (any(['famil', 'rodzin', 'aile', 'родин', 'rodin', 'gezin'])) return (Icons.home_rounded, const Color(0xFFE07B28));
  if (any(['freund', 'friend', 'amic', 'ami', 'amig', 'vrien', 'przyjac', 'arkada', 'друз', 'přát', 'vän', 'venn'])) return (Icons.favorite_rounded, const Color(0xFFD6336C));
  if (any(['koll', 'colleg', 'collèg', 'compañ', 'coleg', 'współ', 'iş arka', 'колег', 'team', 'arbeit', 'work', 'büro'])) return (Icons.work_rounded, const Color(0xFF3D6FD8));
  if (any(['kund', 'client', 'customer', 'klient', 'müşteri'])) return (Icons.storefront_rounded, const Color(0xFF2E9E6B));
  if (any(['verein', 'club', 'sport', 'klub'])) return (Icons.sports_soccer_rounded, const Color(0xFF14A3A3));
  const palette = [Color(0xFF7A4FD0), Color(0xFF2E9E6B), Color(0xFF14A3A3), Color(0xFFB4632C), Color(0xFF5B6BD6), Color(0xFFB517E0)];
  return (Icons.group_rounded, palette[n.codeUnits.fold<int>(0, (a, b) => a + b) % palette.length]);
}

/// Übersicht: vorhandene Gruppen als Karten (mit Bildern der ersten Personen), darunter Vorschläge und „Neue Gruppe“
class ContactGroupsView extends StatelessWidget {
  const ContactGroupsView({super.key, required this.contacts, required this.onOpen, required this.onNew});

  final List<Contact> contacts;
  final ValueChanged<String> onOpen;

  /// Neue Gruppe (Name vorgegeben bei Vorschlägen)
  final ValueChanged<String?> onNew;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final groups = <String, List<Contact>>{};
    for (final c in contacts) {
      for (final t in c.tags) {
        (groups[t] ??= []).add(c);
      }
    }
    final names = groups.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final suggest = groupSuggestions().where((s) => !names.any((n) => n.toLowerCase() == s.toLowerCase())).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (names.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: Text(tr('Ordne Personen in Gruppen – so findest du sie schneller und schreibst allen auf einmal.'),
              style: TextStyle(color: k.sub, fontSize: 14)),
        ),
      LayoutBuilder(builder: (context, box) => GridView.count(
        crossAxisCount: box.maxWidth >= 560 ? 3 : 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.25,
        children: [
          for (final g in names) _GroupCard(name: g, members: groups[g]!, onTap: () => onOpen(g)),
          for (final s in suggest) _GroupCard(name: s, members: const [], suggestion: true, onTap: () => onNew(s)),
          _NewCard(onTap: () => onNew(null)),
        ],
      )),
    ]);
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.name, required this.members, required this.onTap, this.suggestion = false});

  final String name;
  final List<Contact> members;
  final VoidCallback onTap;
  final bool suggestion;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final (icon, color) = groupLook(name);
    return Material(
      color: suggestion ? k.pane.withValues(alpha: .55) : Color.alphaBlend(color.withValues(alpha: .10), k.pane),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: suggestion ? k.border : color.withValues(alpha: .25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: suggestion ? color.withValues(alpha: .12) : color, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, size: 21, color: suggestion ? color : Colors.white),
              ),
              const Spacer(),
              if (!suggestion) _Faces(members: members),
            ]),
            const Spacer(),
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: k.text)),
            const SizedBox(height: 2),
            Text(
              suggestion ? tr('+ Gruppe anlegen') : (members.length == 1 ? tr('1 Person') : tr('{n} Personen', {'n': members.length})),
              style: TextStyle(fontSize: 13, color: suggestion ? color : k.sub, fontWeight: suggestion ? FontWeight.w700 : FontWeight.w500),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bis zu drei überlappende Bilder der Personen
class _Faces extends StatelessWidget {
  const _Faces({required this.members});

  final List<Contact> members;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final show = members.take(3).toList();
    return SizedBox(
      width: 22.0 * show.length + 8,
      height: 30,
      child: Stack(children: [
        for (var i = 0; i < show.length; i++)
          Positioned(
            left: i * 22.0,
            child: Container(
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: k.pane, width: 2)),
              child: SenderAvatar(Address(show[i].emails.firstOrNull ?? show[i].id, show[i].displayName),
                  radius: 13, photo: Contact.photoBytes(show[i].photo)),
            ),
          ),
      ]),
    );
  }
}

class _NewCard extends StatelessWidget {
  const _NewCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: k.accent.withValues(alpha: .45), width: 1.4)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.add_circle_outline_rounded, size: 30, color: k.accent),
          const SizedBox(height: 6),
          Text(tr('Neue Gruppe'), style: TextStyle(fontWeight: FontWeight.w800, color: k.accent)),
        ]),
      ),
    );
  }
}

/// Inhalt der Gruppenseite (rein darstellend – auch für die Vorschau)
class ContactGroupBody extends StatelessWidget {
  const ContactGroupBody({
    super.key,
    required this.name,
    required this.members,
    required this.onAdd,
    required this.onWrite,
    required this.onOpen,
    required this.onRemove,
  });

  final String name;
  final List<Contact> members;
  final VoidCallback onAdd, onWrite;
  final ValueChanged<Contact> onOpen, onRemove;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final (icon, color) = groupLook(name);
    final withMail = members.where((m) => m.emails.isNotEmpty).length;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, Color.lerp(color, k.strong, .55)!]),
        ),
        child: Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .18), borderRadius: BorderRadius.circular(16)),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white)),
              Text(members.length == 1 ? tr('1 Person') : tr('{n} Personen', {'n': members.length}),
                  style: TextStyle(color: Colors.white.withValues(alpha: .85))),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.person_add_alt_1_rounded, size: 18), label: Text(tr('Hinzufügen')))),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: withMail == 0 ? null : onWrite,
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text(tr('An alle schreiben')),
          ),
        ),
      ]),
      const SizedBox(height: 14),
      if (members.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(tr('Noch niemand in dieser Gruppe.'), textAlign: TextAlign.center, style: TextStyle(color: k.sub)),
        )
      else
        Material(
          color: k.pane,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: k.border)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (var i = 0; i < members.length; i++) ...[
              if (i > 0) Divider(height: 1, indent: 62, color: k.border),
              ListTile(
                onTap: () => onOpen(members[i]),
                leading: SenderAvatar(Address(members[i].emails.firstOrNull ?? members[i].id, members[i].displayName),
                    radius: 18, photo: Contact.photoBytes(members[i].photo)),
                title: Text(members[i].displayName, style: TextStyle(fontWeight: FontWeight.w700, color: k.text)),
                subtitle: Text(members[i].emails.firstOrNull ?? members[i].phones.firstOrNull ?? '',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.sub, fontSize: 13)),
                trailing: IconButton(
                  tooltip: tr('Aus Gruppe entfernen'),
                  icon: Icon(Icons.remove_circle_outline_rounded, color: k.sub),
                  onPressed: () => onRemove(members[i]),
                ),
              ),
            ],
          ]),
        ),
    ]);
  }
}

/// Gruppenseite: liest die Personen live, Änderungen werden sofort gespeichert
class ContactGroupPage extends StatefulWidget {
  const ContactGroupPage({super.key, required this.name, this.startWithPicker = false});

  final String name;

  /// neu angelegte Gruppe: gleich „Personen hinzufügen“ öffnen
  final bool startWithPicker;

  static Future<void> open(BuildContext context, String name, {bool pick = false}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ContactGroupPage(name: name, startWithPicker: pick)));

  @override
  State<ContactGroupPage> createState() => _ContactGroupPageState();
}

class _ContactGroupPageState extends State<ContactGroupPage> {
  late String _name = widget.name;

  @override
  void initState() {
    super.initState();
    if (widget.startWithPicker) WidgetsBinding.instance.addPostFrameCallback((_) => _add());
  }

  Future<void> _save(Contact c, List<String> tags) async => AppScope.read(context).data.saveContact(c.copyWith(tags: tags));

  Future<void> _add() async {
    final app = AppScope.read(context);
    final all = app.contacts.where((c) => !c.isBirthdayOnly || c.tags.contains(_name)).toList()
      ..sort((a, b) => a.sortKey.toLowerCase().compareTo(b.sortKey.toLowerCase()));
    final picked = await pickContacts(context, all, {for (final c in all) if (c.tags.contains(_name)) c.id}, title: _name);
    if (picked == null || !mounted) return;
    for (final c in all) {
      final inside = c.tags.contains(_name);
      if (picked.contains(c.id) && !inside) await _save(c, [...c.tags, _name]);
      if (!picked.contains(c.id) && inside) await _save(c, [...c.tags]..remove(_name));
    }
    if (mounted) setState(() {});
  }

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: _name);
    final to = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Gruppe umbenennen')),
        content: TextField(controller: ctrl, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr('Sichern'))),
        ],
      ),
    );
    if (to == null || to.isEmpty || to == _name || !mounted) return;
    for (final c in AppScope.read(context).contacts.where((c) => c.tags.contains(_name))) {
      await _save(c, [for (final t in c.tags) t == _name ? to : t].toSet().toList());
    }
    if (mounted) setState(() => _name = to);
  }

  Future<void> _dissolve() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Gruppe auflösen?')),
        content: Text(tr('Die Personen bleiben erhalten, nur die Gruppe „{name}“ wird entfernt.', {'name': _name})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Auflösen'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    for (final c in AppScope.read(context).contacts.where((c) => c.tags.contains(_name))) {
      await _save(c, [...c.tags]..remove(_name));
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final members = app.contacts.where((c) => c.tags.contains(_name)).toList()
      ..sort((a, b) => a.sortKey.toLowerCase().compareTo(b.sortKey.toLowerCase()));
    return AngaroBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(actions: [
          PopupMenuButton<String>(
            tooltip: tr('Weitere'),
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (v) => v == 'rename' ? _rename() : _dissolve(),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'rename', child: Text(tr('Gruppe umbenennen'))),
              PopupMenuItem(value: 'del', child: Text(tr('Gruppe auflösen'))),
            ],
          ),
        ]),
        body: ContactGroupBody(
          name: _name,
          members: members,
          onAdd: _add,
          onWrite: () => ComposerScreen.open(context, prefillTo: [
            for (final m in members)
              if (m.emails.isNotEmpty) Address(m.emails.first, m.displayName),
          ]),
          onOpen: (c) => ContactsHost.openContact(context, contact: c),
          onRemove: (c) => _save(c, [...c.tags]..remove(_name)),
        ),
      ),
    );
  }
}

/// Personen auswählen (Mehrfachauswahl mit Suche) – liefert die gewählten IDs oder null bei Abbruch
Future<Set<String>?> pickContacts(BuildContext context, List<Contact> all, Set<String> selected, {required String title}) =>
    showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _Picker(all: all, selected: selected, title: title),
    );

class _Picker extends StatefulWidget {
  const _Picker({required this.all, required this.selected, required this.title});

  final List<Contact> all;
  final Set<String> selected;
  final String title;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final Set<String> _sel = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final list = widget.all.where((c) => _q.isEmpty || c.searchText.contains(_q.toLowerCase())).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .85,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
          child: Row(children: [
            Expanded(child: Text(widget.title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: k.text))),
            FilledButton(onPressed: () => Navigator.pop(context, _sel), child: Text(tr('Fertig ({n})', {'n': _sel.length}))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Kontakte durchsuchen'), isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) {
              final c = list[i];
              final on = _sel.contains(c.id);
              return CheckboxListTile(
                value: on,
                onChanged: (v) => setState(() => v == true ? _sel.add(c.id) : _sel.remove(c.id)),
                secondary: SenderAvatar(Address(c.emails.firstOrNull ?? c.id, c.displayName), radius: 17, photo: Contact.photoBytes(c.photo)),
                title: Text(c.displayName, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: c.emails.isEmpty ? null : Text(c.emails.first, maxLines: 1, overflow: TextOverflow.ellipsis),
              );
            },
          ),
        ),
      ]),
    );
  }
}
