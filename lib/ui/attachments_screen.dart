import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'attachment_preview.dart';
import 'format.dart';
import 'kit.dart';
import 'message_view.dart';
import 'style.dart';

/// Anhang-Bibliothek – wie im Webmailer: alle Anhänge aller Postfächer. Die Liste kommt über angaro.io
/// (nur die Struktur der Mails, keine Inhalte); Dateien lädt die App erst beim Öffnen direkt vom Mailserver.
/// Free: letzte 30 Tage, Pro: letzte 12 Monate (in Abschnitten von 60 Tagen).
class AttachmentsScreen extends StatefulWidget {
  const AttachmentsScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AttachmentsScreen()));

  @override
  State<AttachmentsScreen> createState() => _AttachmentsScreenState();
}

enum _Kind { pdf, images, docs, sheets, events, archives, other }

class _File {
  _File(this.acc, this.folder, this.uid, this.date, this.who, this.subject, this.sent, this.part, this.name, this.size, this.type)
      : kind = _kindOf(name, type);
  final Account acc;
  final String folder;
  final int uid;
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
  MessageRef get ref => MessageRef(acc.id, folder, uid);
  MailAttachment get attachment => MailAttachment(fetchId: part, fileName: name, mimeType: type, size: size);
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

  Duration get _limit => AppScope.read(context).isPro ? const Duration(days: 365) : const Duration(days: 30);
  bool get _done => _start.difference(_until) >= _limit + _day;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _more());
  }

  Future<void> _more() async {
    if (_busy || _done) return;
    final c = AppScope.read(context);
    final accs = c.accounts.where((a) => !a.isPop).toList();
    setState(() => _busy = true);
    final before = _until;
    var since = before.subtract(_step);
    final floor = _start.subtract(_limit + _day);
    if (since.isBefore(floor)) since = floor;
    final found = <_File>[];
    await Future.wait([
      for (final a in accs)
        c.cloud.webMail('attachments', a.email, {'since': since.millisecondsSinceEpoch, 'before': before.millisecondsSinceEpoch}).then((r) {
          for (final m in (r['mails'] as List? ?? const [])) {
            if (m is! Map) continue;
            final f = m['from'];
            final who = f is Map && f['address'] is String ? Address(f['address'] as String, (f['name'] as String?)?.isEmpty ?? true ? null : f['name'] as String) : null;
            for (final x in (m['files'] as List? ?? const [])) {
              if (x is! Map) continue;
              found.add(_File(a, '${m['folder']}', (m['uid'] as num).toInt(), DateTime.fromMillisecondsSinceEpoch((m['date'] as num?)?.toInt() ?? 0), who,
                  '${m['subject'] ?? ''}', m['sent'] == true, '${x['part']}', '${x['name']}', (x['size'] as num?)?.toInt() ?? 0, '${x['type'] ?? ''}'));
            }
          }
        }).catchError((Object _) {}),
    ]);
    if (!mounted) return;
    setState(() {
      for (final f in found) {
        if (_seen.add(f.key)) _files.add(f);
      }
      _until = since;
      _busy = false;
      _started = true;
    });
    // Zeitraum ohne Treffer: gleich weiter, bis etwas da ist oder das Ende erreicht ist
    if (found.isEmpty && !_done) _more();
  }

  List<_File> get _shown {
    final s = _q.trim().toLowerCase();
    final l = _files.where((f) =>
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
    final total = _files.fold<int>(0, (n, f) => n + f.size);
    final wide = MediaQuery.sizeOf(context).width >= 600;
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => tap(), showCheckmark: false),
        );
    return AngaroBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(tr('Anhänge')),
          actions: [
            PopupMenuButton<String>(
              tooltip: tr('Neueste zuerst'),
              icon: const Icon(Icons.sort_rounded),
              onSelected: (v) => setState(() => _sort = v),
              itemBuilder: (_) => [
                CheckedPopupMenuItem(value: 'newest', checked: _sort == 'newest', child: Text(tr('Neueste zuerst'))),
                CheckedPopupMenuItem(value: 'oldest', checked: _sort == 'oldest', child: Text(tr('Älteste zuerst'))),
                CheckedPopupMenuItem(value: 'largest', checked: _sort == 'largest', child: Text(tr('Größte zuerst'))),
              ],
            ),
          ],
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 600) _more();
            return false;
          },
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (_started) Text(tr('{n} Dateien · {size}', {'n': '${_files.length}', 'size': fileSize(total)}), style: TextStyle(color: k.sub)),
                  const SizedBox(height: 10),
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
                  delegate: SliverChildBuilderDelegate((ctx, i) => _card(ctx, shown[i], k), childCount: shown.length),
                ),
              )
            else
              SliverList(delegate: SliverChildBuilderDelegate((ctx, i) => _row(ctx, shown[i], k), childCount: shown.length)),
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
        ),
      ),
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
    final bg = Container(color: color.withValues(alpha: .14), alignment: Alignment.center, child: badge);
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
