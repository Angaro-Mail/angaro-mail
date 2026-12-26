import 'dart:convert';
import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import '../state/app_controller.dart';
import 'attachment_preview.dart';
import 'format.dart';
import 'kit.dart';
import 'message_view.dart';
import 'style.dart';

/// Anhang-Bibliothek – wie im Webmailer: alle Anhänge aller Postfächer. Die Liste kommt über angaro.io
/// (nur die Struktur der Mails, keine Inhalte); Dateien lädt die App erst beim Öffnen direkt vom Mailserver.
/// Free: letzte 30 Tage, Pro: letzte 12 Monate (in Abschnitten von 60 Tagen).
class AttachmentsScreen extends StatefulWidget {
  const AttachmentsScreen({super.key, this.embedded = false, this.listWidth = 280});

  /// In den Spalten der Startseite (breit): Ordner in der mittleren, Dateien in der rechten Spalte
  final bool embedded;
  final double listWidth;

  static Future<void> open(BuildContext context) async {
    if (MediaQuery.sizeOf(context).width >= 1100) {
      AppScope.read(context).setPage('attachments');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AttachmentsScreen()));
  }

  @override
  State<AttachmentsScreen> createState() => _AttachmentsScreenState();
}

enum _Kind { pdf, images, docs, sheets, events, archives, other }

class _File {
  _File(this.acc, this.folder, this.uid, this.mid, this.date, this.who, this.subject, this.sent, this.part, this.name, this.size, this.type)
      : kind = _kindOf(name, type);
  final Account acc;
  final String folder;
  final int uid;
  final String mid;
  final DateTime date;
  final Address? who;
  final String subject;
  final bool sent;
  final String part;
  final String name;
  final int size;
  final String type;
  final _Kind kind;
  String get key => '${acc.id}|$folder|$uid|$part';
  /// Schlüssel für eigene Ordner – gleich im Webmailer (settings/attach_folders)
  String get fkey => '${acc.email.toLowerCase()}|${mid.isNotEmpty ? mid : '$folder#$uid'}|$part';
  MessageRef get ref => MessageRef(acc.id, folder, uid);
  MailAttachment get attachment => MailAttachment(fetchId: part, fileName: name, mimeType: type, size: size);
  Map<String, Object?> toJson() => {'a': acc.id, 'f': folder, 'u': uid, 'm': mid, 'd': date.millisecondsSinceEpoch, 'w': who?.email, 'wn': who?.name, 's': subject, 'x': sent, 'p': part, 'n': name, 'z': size, 't': type};
  static _File? fromJson(Map j, List<Account> accs) {
    final acc = accs.where((a) => a.id == j['a']).firstOrNull;
    if (acc == null) return null;
    final w = j['w'] as String?;
    return _File(acc, '${j['f']}', (j['u'] as num).toInt(), '${j['m'] ?? ''}', DateTime.fromMillisecondsSinceEpoch((j['d'] as num).toInt()), w == null ? null : Address(w, j['wn'] as String?),
        '${j['s'] ?? ''}', j['x'] == true, '${j['p']}', '${j['n']}', (j['z'] as num?)?.toInt() ?? 0, '${j['t'] ?? ''}');
  }
}

String _ext(String n) => n.contains('.') ? n.split('.').last.toLowerCase() : '';

_Kind _kindOf(String name, String type) {
  final e = _ext(name), t = type.toLowerCase();
  if (e == 'pdf' || t == 'application/pdf') return _Kind.pdf;
  if (t.startsWith('image/') || const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'bmp', 'svg', 'avif', 'tif', 'tiff'}.contains(e)) return _Kind.images;
  if (const {'xls', 'xlsx', 'csv', 'ods', 'numbers', 'tsv'}.contains(e)) return _Kind.sheets;
  if (const {'doc', 'docx', 'odt', 'rtf', 'txt', 'pages', 'md', 'ppt', 'pptx', 'key', 'odp'}.contains(e)) return _Kind.docs;
  if (e == 'ics' || e == 'vcs' || t == 'text/calendar') return _Kind.events;
  if (const {'zip', 'rar', '7z', 'gz', 'tar', 'tgz'}.contains(e)) return _Kind.archives;
  return _Kind.other;
}

const _kindColor = {
  _Kind.pdf: Color(0xFFE5484D), _Kind.images: Color(0xFFFF6FA5), _Kind.docs: Color(0xFF2F6FEC), _Kind.sheets: Color(0xFF16A34A),
  _Kind.events: Color(0xFFE08A00), _Kind.archives: Color(0xFF7C5CFF), _Kind.other: Color(0xFF6B7280),
};

String _kindLabel(_Kind k) => switch (k) {
      _Kind.pdf => 'PDF',
      _Kind.images => tr('Bilder'),
      _Kind.docs => tr('Dokumente'),
      _Kind.sheets => tr('Tabellen'),
      _Kind.events => tr('Termine'),
      _Kind.archives => tr('Archive'),
      _Kind.other => tr('Sonstige'),
    };

class _AttachmentsScreenState extends State<AttachmentsScreen> {
  static const _day = Duration(days: 1);
  static const _step = Duration(days: 60);
  final _files = <_File>[];
  final _seen = <String>{};
  final _thumbs = <String, Future<Uint8List?>>{};
  late final DateTime _start = DateTime.now().add(_day);
  late DateTime _until = _start;
  bool _busy = false;
  bool _started = false;
  _Kind? _kind;
  bool _sentOnly = false;
  String _q = '';
  String _sort = 'newest';
  String? _box;
  bool _narrowFiles = false; // Handy: Ordnerliste zuerst, danach die Dateien
  static const double _splitAt = 760;

  // Eigene Ordner (settings/attach_folders: {folders: [{id, name}], map: {fkey: id}}) – gleich im Webmailer
  List<({String id, String name})> _folders(AppController c) => [
        for (final f in (c.settingsDoc('attach_folders')['folders'] as List? ?? const []))
          if (f is Map && f['id'] is String && f['name'] is String) (id: f['id'] as String, name: f['name'] as String),
      ];
  Map<String, String> _map(AppController c) => {
        for (final e in ((c.settingsDoc('attach_folders')['map'] as Map?) ?? const {}).entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
  void _saveFolders(AppController c, List<({String id, String name})> folders, Map<String, String> map) => c.setSettingsDoc('attach_folders', {
        'folders': [for (final f in folders) {'id': f.id, 'name': f.name}],
        'map': map,
      });

  Future<String?> _askName(String title, [String initial = '']) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, textAlign: TextAlign.center),
        content: TextField(controller: ctl, autofocus: true, decoration: InputDecoration(hintText: tr('Name des Ordners')), onSubmitted: (v) => Navigator.pop(ctx, v)),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(tr('OK'))),
        ],
      ),
    ).then((v) => v?.trim().isEmpty ?? true ? null : v!.trim());
  }

  Future<String?> _newFolder(AppController c) async {
    final name = await _askName(tr('Neuer Ordner'));
    if (name == null) return null;
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    _saveFolders(c, [..._folders(c), (id: id, name: name.length > 60 ? name.substring(0, 60) : name)], _map(c));
    return id;
  }

  Future<void> _fileInto(_File f) async {
    final c = AppScope.read(context);
    final folders = _folders(c);
    final map = _map(c);
    final cur = map[f.fkey];
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 6), child: Text(tr('In Ordner legen'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
          for (final x in folders)
            ListTile(leading: Icon(cur == x.id ? Icons.folder_rounded : Icons.folder_outlined), title: Text(x.name), onTap: () => Navigator.pop(ctx, x.id)),
          ListTile(leading: const Icon(Icons.create_new_folder_outlined), title: Text(tr('Neuer Ordner')), onTap: () => Navigator.pop(ctx, '+')),
          if (cur != null) ListTile(leading: const Icon(Icons.folder_off_outlined), title: Text(tr('Aus dem Ordner nehmen')), onTap: () => Navigator.pop(ctx, '-')),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    var id = pick;
    if (pick == '+') {
      final n = await _newFolder(c);
      if (n == null) return;
      id = n;
    }
    final m = _map(c);
    if (id == '-') {
      m.remove(f.fkey);
    } else {
      m[f.fkey] = id;
    }
    _saveFolders(c, _folders(c), m);
    setState(() {});
  }

  /// Ziehen & Ablegen: Datei in einen Ordner legen (null = aus dem Ordner nehmen, '+' = neuer Ordner).
  Future<void> _dropInto(AppController c, _File f, String? id) async {
    var target = id;
    if (target == '+') {
      target = await _newFolder(c);
      if (target == null) return;
    }
    final m = _map(c);
    if (target == null) {
      m.remove(f.fkey);
    } else {
      m[f.fkey] = target;
    }
    _saveFolders(c, _folders(c), m);
    if (mounted) setState(() {});
  }

  Widget _dropTarget(AppController c, AngaroColors k, String? id, Widget Function(bool over) child) => DragTarget<_File>(
        onWillAcceptWithDetails: (_) => true,
        onAcceptWithDetails: (d) => _dropInto(c, d.data, id),
        builder: (ctx, cand, _) => AnimatedScale(scale: cand.isNotEmpty && !k.calm ? 1.03 : 1, duration: const Duration(milliseconds: 120), child: child(cand.isNotEmpty)),
      );

  Widget _draggable(BuildContext context, _File f, AngaroColors k, Widget child) {
    final feedback = Material(
      color: Colors.transparent,
      child: Opacity(opacity: .9, child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: k.pane, borderRadius: BorderRadius.circular(k.calm ? 6 : 12), border: Border.all(color: k.accent)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: 32, height: 32, child: _preview(f, size: 32))),
          const SizedBox(width: 8),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
      )),
    );
    final ghost = Opacity(opacity: .4, child: child);
    final desktop = {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}.contains(Theme.of(context).platform);
    return desktop
        ? Draggable<_File>(data: f, feedback: feedback, childWhenDragging: ghost, child: child)
        : LongPressDraggable<_File>(data: f, feedback: feedback, childWhenDragging: ghost, child: child);
  }

  Future<void> _renameBox(AppController c, String id) async {
    final folders = _folders(c);
    final cur = folders.where((x) => x.id == id).firstOrNull;
    final name = await _askName(tr('Umbenennen'), cur?.name ?? '');
    if (name == null) return;
    _saveFolders(c, [for (final x in folders) x.id == id ? (id: id, name: name) : x], _map(c));
    setState(() {});
  }

  Future<void> _deleteBox(AppController c, String id) async {
    final cur = _folders(c).where((x) => x.id == id).firstOrNull;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Ordner löschen'), textAlign: TextAlign.center),
        content: Text(tr('Ordner „{name}“ löschen? Die Anhänge bleiben in ihren Mails.', {'name': cur?.name ?? ''})),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Ordner löschen'))),
        ],
      ),
    );
    if (ok != true) return;
    final m = _map(c)..removeWhere((_, v) => v == id);
    _saveFolders(c, _folders(c).where((x) => x.id != id).toList(), m);
    setState(() => _box = null);
  }

  Duration get _limit => AppScope.read(context).isPro ? const Duration(days: 365) : const Duration(days: 30);
  bool get _done => _start.difference(_until) >= _limit + _day;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fromCache() ? _refreshNew() : _more());
  }

  // Zwischenspeicher auf dem Gerät (nur die Liste, keine Inhalte): sofort zeigen, danach nur Neues holen
  static const _cacheKey = 'attach.cache.v1';
  DateTime? _cacheAt;
  String _accSig(AppController c) => (c.accounts.where((a) => !a.isPop).map((a) => a.id).toList()..sort()).join(',');

  bool _fromCache() {
    final c = AppScope.read(context);
    try {
      final raw = c.store.kvGet(_cacheKey);
      if (raw == null) return false;
      final j = jsonDecode(raw) as Map;
      final at = DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt());
      if (j['accts'] != _accSig(c) || j['pro'] != c.isPro || DateTime.now().difference(at) > const Duration(days: 7)) return false;
      final accs = c.accounts.where((a) => !a.isPop).toList();
      final floor = _start.subtract(_limit + _day);
      setState(() {
        for (final x in (j['files'] as List? ?? const [])) {
          final f = x is Map ? _File.fromJson(x, accs) : null;
          if (f != null && _seen.add(f.key)) _files.add(f);
        }
        final u = DateTime.fromMillisecondsSinceEpoch((j['until'] as num).toInt());
        _until = u.isBefore(floor) ? floor : u;
        _started = true;
        _cacheAt = at;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  void _saveCache() {
    final c = AppScope.read(context);
    try {
      c.store.kvSet(_cacheKey, jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch, 'accts': _accSig(c), 'pro': c.isPro, 'until': _until.millisecondsSinceEpoch,
        'files': [for (final f in _files.take(3000)) f.toJson()],
      }));
    } catch (_) {/* egal */}
  }

  Future<void> _refreshNew() async {
    final at = _cacheAt;
    if (at == null || _busy) return;
    setState(() => _busy = true);
    final since = at.subtract(const Duration(days: 2));
    final found = await _fetch(since, _start);
    if (!mounted) return;
    setState(() {
      final keys = {for (final f in found) f.key};
      _files.removeWhere((f) => !f.date.isBefore(since) || keys.contains(f.key));
      _files.insertAll(0, found);
      _seen..clear()..addAll(_files.map((f) => f.key));
      _busy = false;
    });
    _saveCache();
  }

  Future<void> _more() async {
    if (_busy || _done) return;
    setState(() => _busy = true);
    final before = _until;
    var since = before.subtract(_step);
    final floor = _start.subtract(_limit + _day);
    if (since.isBefore(floor)) since = floor;
    final found = await _fetch(since, before);
    if (!mounted) return;
    setState(() {
      for (final f in found) {
        if (_seen.add(f.key)) _files.add(f);
      }
      _until = since;
      _busy = false;
      _started = true;
    });
    _saveCache();
    // Zeitraum ohne Treffer: gleich weiter, bis etwas da ist oder das Ende erreicht ist
    if (found.isEmpty && !_done) _more();
  }

  Future<List<_File>> _fetch(DateTime since, DateTime before) async {
    final c = AppScope.read(context);
    final accs = c.accounts.where((a) => !a.isPop).toList();
    final found = <_File>[];
    await Future.wait([
      for (final a in accs)
        c.cloud.webMail('attachments', a.email, {'since': since.millisecondsSinceEpoch, 'before': before.millisecondsSinceEpoch}).then((r) {
          for (final m in (r['mails'] as List? ?? const [])) {
            if (m is! Map) continue;
            final f = m['from'];
            final who = f is Map && f['address'] is String ? Address(f['address'] as String, (f['name'] as String?)?.isEmpty ?? true ? null : f['name'] as String) : null;
            for (final x in (m['files'] as List? ?? const [])) {
              if (x is! Map || x['embedded'] == true) continue; // Logos, Kopfbilder, Signaturen
              found.add(_File(a, '${m['folder']}', (m['uid'] as num).toInt(), '${m['mid'] ?? ''}', DateTime.fromMillisecondsSinceEpoch((m['date'] as num?)?.toInt() ?? 0), who,
                  '${m['subject'] ?? ''}', m['sent'] == true, '${x['part']}', '${x['name']}', (x['size'] as num?)?.toInt() ?? 0, '${x['type'] ?? ''}'));
            }
          }
        }).catchError((Object _) {}),
    ]);
    return found;
  }

  List<_File> get _shown {
    final s = _q.trim().toLowerCase();
    final box = _box;
    final map = box == null ? const <String, String>{} : _map(AppScope.read(context));
    final l = _files.where((f) =>
        (box == null || map[f.fkey] == box) &&
        (_kind == null || f.kind == _kind) &&
        (!_sentOnly || f.sent) &&
        (s.isEmpty || f.name.toLowerCase().contains(s) || (f.who?.label ?? '').toLowerCase().contains(s) || (f.who?.email ?? '').toLowerCase().contains(s) || f.subject.toLowerCase().contains(s))).toList();
    l.sort((a, b) => switch (_sort) {
          'largest' => b.size.compareTo(a.size),
          'oldest' => a.date.compareTo(b.date),
          _ => b.date.compareTo(a.date),
        });
    return l;
  }

  Future<void> _toMail(_File f) async {
    final c = AppScope.read(context);
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (c.store.message(f.ref) == null) await c.service.fetchOne(f.ref).catchError((Object _) => false);
    if (c.store.message(f.ref) == null) {
      messenger.showSnackBar(SnackBar(content: Text(tr('Aktion fehlgeschlagen: {e}', {'e': 'E502'}))));
      return;
    }
    c.open(f.ref);
    await nav.push(mailRoute(MessageScreen(messageRef: f.ref)));
  }

  Future<Uint8List?> _thumb(_File f) => _thumbs.putIfAbsent(f.key, () => AppScope.read(context).service.attachment(f.ref, f.part).catchError((Object _) => null));

  String _date(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return clockTime(d);
    return '${d.day}.${d.month}.${d.year == now.year ? '' : d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final c = AppScope.of(context);
    final k = AngaroColors.of(context);
    final shown = _shown;
    final counts = <_Kind, int>{};
    for (final f in _files) {
      counts[f.kind] = (counts[f.kind] ?? 0) + 1;
    }
    final wide = MediaQuery.sizeOf(context).width >= 600;
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => tap(), showCheckmark: false),
        );
    final split = MediaQuery.sizeOf(context).width >= _splitAt;
    final total = _started ? tr('{n} Dateien · {size}', {'n': '${_files.length}', 'size': fileSize(_files.fold<int>(0, (n, f) => n + f.size))}) : null;
    // Runde Schaltfläche wie überall (gleicher Hover-Kreis), Menü darunter
    final sortLabel = {'newest': tr('Neueste zuerst'), 'oldest': tr('Älteste zuerst'), 'largest': tr('Größte zuerst')};
    final sort = Builder(builder: (bctx) => RoundIconButton(
          icon: Icons.sort_rounded,
          tooltip: sortLabel[_sort],
          onPressed: () async {
            final box = bctx.findRenderObject() as RenderBox;
            final overlay = Overlay.of(bctx).context.findRenderObject() as RenderBox;
            final o = box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay);
            final v = await showMenu<String>(
              context: bctx,
              position: RelativeRect.fromLTRB(o.dx, o.dy, overlay.size.width - o.dx - box.size.width, 0),
              items: [for (final e in sortLabel.entries) CheckedPopupMenuItem(value: e.key, checked: _sort == e.key, child: Text(e.value))],
            );
            if (v != null && mounted) setState(() => _sort = v);
          },
        ));
    // Breit: Sortieren gehört zu den Dateien (rechte Spalte), am Handy in den Kopf
    final files = _filesView(c, k, shown, counts, wide, chip, split, sort);
    // Kopf wie die Mail-Liste: Titel links, Anzahl darunter, runde Schaltflächen rechts
    Widget head({Widget? leading}) => ColumnHead(title: tr('Anhänge'), subtitle: total, leading: leading, actions: [if (!split) sort]);
    Widget column(Widget child, {Widget? leading}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SafeArea(bottom: false, child: head(leading: leading)),
          const SizedBox(height: 6),
          Expanded(child: child),
        ]);
    if (split) {
      final body = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: widget.embedded ? widget.listWidth : 320, child: ColumnPane(child: column(_tree(c, k), leading: widget.embedded ? null : ColumnHead.back(context)))),
        const ColumnLine(),
        Expanded(child: ReaderPane(child: SafeArea(bottom: false, left: false, child: files))),
      ]);
      return widget.embedded ? body : Scaffold(body: body);
    }
    return PopScope(
      canPop: !_narrowFiles,
      onPopInvokedWithResult: (did, _) { if (!did) setState(() => _narrowFiles = false); },
      child: AngaroBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: column(
            _narrowFiles ? files : _tree(c, k),
            leading: _narrowFiles
                ? IconButton(tooltip: tr('Zurück'), icon: Icon(Icons.arrow_back_rounded, color: k.text), onPressed: () => setState(() => _narrowFiles = false))
                : ColumnHead.back(context),
          ),
        ),
      ),
    );
  }

  /// Ordnerliste wie im Webmailer: „Alle Dateien“, „Meine Ordner“, „Neuer Ordner“ – Dateien lassen sich darauf ziehen.
  Widget _tree(AppController c, AngaroColors k) {
    final map = _map(c);
    void pick(String? id) => setState(() { _box = id; _narrowFiles = true; });
    Widget row(String? id, IconData icon, String name, int n, {bool menu = false}) => _dropTarget(c, k, id, (over) {
          final on = (_box == id && (MediaQuery.sizeOf(context).width >= _splitAt || _narrowFiles)) || over;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: Material(
              color: over ? k.accent.withValues(alpha: .16) : (on ? k.accent.withValues(alpha: .12) : Colors.transparent),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(k.calm ? 8 : 12), side: BorderSide(color: over ? k.accent : Colors.transparent, width: 1.5)),
              child: InkWell(
                borderRadius: BorderRadius.circular(k.calm ? 8 : 12),
                onTap: () => pick(id),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                  child: Row(children: [
                    if (!k.calm) ...[Icon(icon, size: 19, color: k.accent), const SizedBox(width: 10)],
                    Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: on ? FontWeight.w700 : FontWeight.w500))),
                    Text('$n', style: TextStyle(color: k.sub, fontSize: 12.5)),
                    if (menu && id != null)
                      PopupMenuButton<int>(
                        icon: Icon(Icons.more_horiz_rounded, color: k.sub, size: 18),
                        padding: EdgeInsets.zero,
                        onSelected: (v) => v == 0 ? _renameBox(c, id) : _deleteBox(c, id),
                        itemBuilder: (_) => [PopupMenuItem(value: 0, child: Text(tr('Umbenennen'))), PopupMenuItem(value: 1, child: Text(tr('Ordner löschen')))],
                      )
                    else
                      const SizedBox(width: 12),
                  ]),
                ),
              ),
            ),
          );
        });
    return ListView(padding: const EdgeInsets.fromLTRB(10, 8, 10, 24), children: [
      row(null, Icons.attach_file_rounded, tr('Alle Dateien'), _files.length),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
        child: Text(tr('Meine Ordner').toUpperCase(), style: TextStyle(color: k.sub, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.1)),
      ),
      for (final x in _folders(c)) row(x.id, Icons.folder_rounded, x.name, _files.where((f) => map[f.fkey] == x.id).length, menu: true),
      const SizedBox(height: 8),
      _dropTarget(c, k, '+', (over) => InkWell(
            borderRadius: BorderRadius.circular(k.calm ? 8 : 12),
            onTap: () async { await _newFolder(c); if (mounted) setState(() {}); },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(k.calm ? 8 : 12),
                color: over ? k.accent.withValues(alpha: .12) : null,
                border: Border.all(color: over ? k.accent : k.accent.withValues(alpha: .4), width: 1.5),
              ),
              child: Row(children: [
                if (!k.calm) ...[Icon(Icons.add_rounded, size: 19, color: k.sub), const SizedBox(width: 10)],
                Text(tr('Neuer Ordner'), style: TextStyle(color: k.sub)),
              ]),
            ),
          )),
    ]);
  }

  Widget _filesView(AppController c, AngaroColors k, List<_File> shown, Map<_Kind, int> counts, bool wide, Widget Function(String, bool, VoidCallback) chip, bool split, Widget sort) {
    final boxName = _box == null ? tr('Alle Dateien') : (_folders(c).where((x) => x.id == _box).firstOrNull?.name ?? '');
    return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 600) _more();
            return false;
          },
          child: CustomScrollView(slivers: [
            // breit: gleicher Kopf wie die linke Spalte (gleiche Größe und Höhe), Sortieren rechts
            if (split) SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(bottom: 12), child: ColumnHead(title: boxName, actions: [sort]))),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(split ? 14 : 16, split ? 0 : 4, split ? 14 : 16, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (!split) ...[Text(boxName, style: serif(20, color: k.text, weight: FontWeight.w700)), const SizedBox(height: 10)],
                  TextField(
                    decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: tr('Dateiname oder Absender suchen'), isDense: true),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      chip(tr('Alle'), _kind == null && !_sentOnly, () => setState(() { _kind = null; _sentOnly = false; })),
                      for (final x in _Kind.values)
                        if ((counts[x] ?? 0) > 0) chip('${_kindLabel(x)} ${counts[x]}', _kind == x, () => setState(() { _kind = _kind == x ? null : x; _sentOnly = false; })),
                      chip(tr('Von mir gesendet'), _sentOnly, () => setState(() { _sentOnly = !_sentOnly; _kind = null; })),
                    ]),
                  ),
                  const SizedBox(height: 12),
                ]),
              ),
            ),
            if (wide)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 220, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.05),
                  delegate: SliverChildBuilderDelegate((ctx, i) => _draggable(ctx, shown[i], k, _card(ctx, shown[i], k)), childCount: shown.length),
                ),
              )
            else
              SliverList(delegate: SliverChildBuilderDelegate((ctx, i) => _draggable(ctx, shown[i], k, _row(ctx, shown[i], k)), childCount: shown.length)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(children: [
                  if (_busy || !_started)
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 10),
                      Text(_started ? tr('Ältere Anhänge werden geladen …') : tr('Anhänge werden gesucht …'), style: TextStyle(color: k.sub)),
                    ])
                  else if (shown.isEmpty)
                    Text(_files.isEmpty ? tr('Keine Anhänge gefunden.') : tr('Keine Anhänge passen zum Filter.'), style: TextStyle(color: k.sub)),
                  if (_done && _started && !c.isPro) ...[
                    const SizedBox(height: 14),
                    Text(tr('Free zeigt die Anhänge der letzten 30 Tage. Mit Pro siehst du alle Anhänge der letzten 12 Monate.'), textAlign: TextAlign.center, style: TextStyle(color: k.sub)),
                  ],
                ]),
              ),
            ),
          ]),
        );
  }

  Widget _preview(_File f, {double? size}) {
    final color = _kindColor[f.kind]!;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
      child: Text((_ext(f.name).isEmpty ? _kindLabel(f.kind) : _ext(f.name)).toUpperCase().characters.take(5).toString(),
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size == null ? 12 : 9)),
    );
    // Karte: Endung mittig unter den kleinen Schaltflächen oben rechts (sonst verdecken sie sie, v. a. am iPad)
    final bg = Container(color: color.withValues(alpha: .14), alignment: Alignment.center,
        padding: size == null ? const EdgeInsets.only(top: 38) : null, child: badge);
    if (f.kind != _Kind.images || f.size > 3000000 || !AttachmentPreview.isImage(f.attachment)) return bg;
    return FutureBuilder<Uint8List?>(
      future: _thumb(f),
      builder: (_, s) => s.data == null ? bg : Image.memory(s.data!, fit: BoxFit.cover, width: double.infinity, height: double.infinity, errorBuilder: (a, b, c) => bg),
    );
  }

  void _menu(BuildContext context, _File f) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.folder_outlined), title: Text(tr('In Ordner legen')), onTap: () { Navigator.pop(ctx); _fileInto(f); }),
          ListTile(leading: const Icon(Icons.mail_outline_rounded), title: Text(tr('Zur Mail')), onTap: () { Navigator.pop(ctx); _toMail(f); }),
          ListTile(leading: const Icon(Icons.download_rounded), title: Text(tr('Herunterladen')), onTap: () { Navigator.pop(ctx); AttachmentPreview.save(context, f.ref, f.attachment); }),
        ]),
      ),
    );
  }

  Widget _card(BuildContext context, _File f, AngaroColors k) => Material(
        color: k.pane,
        borderRadius: BorderRadius.circular(k.calm ? 8 : 16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => AttachmentPreview.open(context, f.ref, f.attachment),
          onLongPress: () => _menu(context, f),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                _preview(f),
                Positioned(
                  right: 6,
                  top: 6,
                  child: Row(children: [
                    _mini(Icons.folder_outlined, tr('In Ordner legen'), () => _fileInto(f)),
                    const SizedBox(width: 6),
                    _mini(Icons.mail_outline_rounded, tr('Zur Mail'), () => _toMail(f)),
                    const SizedBox(width: 6),
                    _mini(Icons.download_rounded, tr('Herunterladen'), () => AttachmentPreview.save(context, f.ref, f.attachment)),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(height: 3),
                Text('${f.sent ? tr('Von mir gesendet') : (f.who?.label ?? '?')} · ${fileSize(f.size)} · ${_date(f.date)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: k.sub, fontSize: 12)),
              ]),
            ),
          ]),
        ),
      );

  Widget _mini(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: Material(
          color: Colors.white.withValues(alpha: .94),
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: SizedBox(width: 30, height: 30, child: Icon(icon, size: 16, color: const Color(0xFF2A2340))),
          ),
        ),
      );

  Widget _row(BuildContext context, _File f, AngaroColors k) => ListTile(
        leading: ClipRRect(borderRadius: BorderRadius.circular(k.calm ? 6 : 10), child: SizedBox(width: 48, height: 48, child: _preview(f, size: 48))),
        title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${f.sent ? tr('Von mir gesendet') : (f.who?.label ?? '?')} · ${fileSize(f.size)} · ${_date(f.date)}', maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(icon: const Icon(Icons.more_horiz_rounded), tooltip: tr('Zur Mail'), onPressed: () => _menu(context, f)),
        onTap: () => AttachmentPreview.open(context, f.ref, f.attachment),
      );
}
