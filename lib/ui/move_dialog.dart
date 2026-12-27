import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../l10n/tr.dart';
import 'format.dart';
import 'style.dart';

/// Farben der Symbol-Kacheln je Ordnerart (= MOVE_COLOR im Webmailer)
Color _roleColor(FolderRole r, Color accent) => switch (r) {
      FolderRole.inbox => const Color(0xFF7C5CFF),
      FolderRole.sent => const Color(0xFF3B7DDD),
      FolderRole.drafts => const Color(0xFF8A8F98),
      FolderRole.trash => const Color(0xFFE0464F),
      FolderRole.junk => const Color(0xFFE08A00),
      FolderRole.archive => const Color(0xFF1F9D6B),
      FolderRole.other => accent,
    };

const _recentKey = 'move.recent';

List<String> _recent(MailStore store, String acc) {
  try {
    final all = jsonDecode(store.kvGet(_recentKey) ?? '{}') as Map;
    return ((all[acc] as List?) ?? const []).whereType<String>().toList();
  } catch (_) {
    return const [];
  }
}

void _remember(MailStore store, String acc, String path) {
  Map all;
  try {
    all = jsonDecode(store.kvGet(_recentKey) ?? '{}') as Map;
  } catch (_) {
    all = {};
  }
  final list = [path, ..._recent(store, acc).where((p) => p != path)].take(3).toList();
  all[acc] = list;
  store.kvSet(_recentKey, jsonEncode(all));
}

/// Untertitel: „„Betreff““ · aus Posteingang bzw. „3 Mails · aus Posteingang“ (wie im Webmailer)
String moveSubtitle(List<MessageSummary> list, List<Folder> folders) {
  if (list.isEmpty) return '';
  final same = list.every((m) => m.folderPath == list.first.folderPath);
  String? from;
  if (same) {
    final f = folders.where((f) => f.path == list.first.folderPath).firstOrNull;
    from = tr('aus {folder}', {'folder': f?.label ?? list.first.folderPath});
  }
  if (list.length == 1) {
    final s = list.first.subject.trim();
    return [if (s.isNotEmpty) '„$s“', if (from != null) from].join(' · ');
  }
  return [tr('{n} Mails', {'n': '${list.length}'}), if (from != null) from].join(' · ');
}

/// „Verschieben nach“ – gleiches Fenster wie im Webmailer: Kopf mit Mail/Anzahl, Suche, zuletzt verwendete Ordner,
/// Standardordner + Meine Ordner mit Symbol-Kacheln, nur die Liste scrollt, unten „Abbrechen“.
Future<String?> showMoveDialog(BuildContext context, {
  required String accountId,
  required List<Folder> folders,
  String current = '',
  String subtitle = '',
}) {
  final store = AppScope.read(context).store;
  final list = folders.where((f) => f.selectable && !f.isSenderGuard && f.path != current).toList();
  return showDialog<String>(
    context: context,
    builder: (ctx) => MoveDialogView(
      folders: list,
      subtitle: subtitle,
      recent: _recent(store, accountId),
      onPick: (path) {
        _remember(store, accountId, path);
        Navigator.pop(ctx, path);
      },
    ),
  );
}

/// Inhalt des Fensters (auch für die Vorschau)
class MoveDialogView extends StatefulWidget {
  const MoveDialogView({super.key, required this.folders, required this.subtitle, required this.recent, required this.onPick});
  final List<Folder> folders;
  final String subtitle;
  final List<String> recent;
  final void Function(String path) onPick;

  @override
  State<MoveDialogView> createState() => MoveDialogViewState();
}

class MoveDialogViewState extends State<MoveDialogView> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final q = _q.trim().toLowerCase();
    final list = widget.folders.where((f) => q.isEmpty || f.label.toLowerCase().contains(q)).toList();
    final std = list.where((f) => f.role != FolderRole.other).toList();
    final mine = list.where((f) => f.role == FolderRole.other).toList();
    final base = mine.isEmpty ? 0 : mine.map((f) => folderDepth(f.path)).reduce((a, b) => a < b ? a : b);
    final recent = q.isNotEmpty
        ? const <Folder>[]
        : [for (final p in widget.recent) ...widget.folders.where((f) => f.path == p)];

    Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
          child: Text(t.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: .7, color: k.sub)),
        );

    Widget row(Folder f, int depth) {
      final kid = depth > 0;
      final c = _roleColor(f.role, k.accent);
      return Padding(
        padding: EdgeInsets.only(left: kid ? 20.0 + 22.0 * depth : 0),
        child: _Row(
          kid: kid,
          calm: k.calm,
          tile: k.calm
              ? null
              : Container(
                  width: kid ? 24 : 30,
                  height: kid ? 24 : 30,
                  decoration: BoxDecoration(color: c.withValues(alpha: .15), borderRadius: BorderRadius.circular(kid ? 7 : 9)),
                  child: Icon(folderIcon(f.role), size: kid ? 14 : 17, color: c),
                ),
          label: f.label,
          onTap: () => widget.onPick(f.path),
        ),
      );
    }

    return Dialog(
      backgroundColor: k.pane,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 26, 0, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('Verschieben nach …'), textAlign: TextAlign.center, style: serif(22, color: k.text)),
            if (widget.subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
                child: Text(widget.subtitle, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: k.sub)),
              ),
            if (widget.folders.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
                child: TextField(
                  autofocus: true,
                  onChanged: (v) => setState(() => _q = v),
                  onSubmitted: (_) {
                    if (list.isNotEmpty) widget.onPick(list.first.path);
                  },
                  decoration: InputDecoration(
                    hintText: tr('Ordner suchen'),
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    isDense: true,
                  ),
                ),
              ),
            if (recent.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
                child: Semantics(
                  label: tr('Zuletzt verwendet'),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final f in recent)
                      InkWell(
                        borderRadius: BorderRadius.circular(k.calm ? 6 : 999),
                        onTap: () => widget.onPick(f.path),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                          decoration: BoxDecoration(
                            color: k.calm ? null : k.accent.withValues(alpha: .07),
                            borderRadius: BorderRadius.circular(k.calm ? 6 : 999),
                            border: Border.all(color: k.calm ? k.border : k.accent.withValues(alpha: .3)),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (!k.calm) ...[Icon(folderIcon(f.role), size: 13, color: k.text), const SizedBox(width: 6)],
                            Flexible(child: Text(f.label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: k.text))),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            const SizedBox(height: 6),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  if (std.isNotEmpty) head(tr('Standardordner')),
                  for (final f in std) row(f, 0),
                  if (mine.isNotEmpty) head(tr('Meine Ordner')),
                  for (final f in mine) row(f, q.isEmpty ? (folderDepth(f.path) - base).clamp(0, 4) : 0),
                ],
              ),
            ),
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: k.border))),
              child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ordnerzeile: Kachel, Name, Pfeil beim Darüberfahren; Unterordner mit feiner Verbindungslinie
class _Row extends StatefulWidget {
  const _Row({required this.kid, required this.calm, required this.tile, required this.label, required this.onTap});
  final bool kid;
  final bool calm;
  final Widget? tile;
  final String label;
  final VoidCallback onTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final row = InkWell(
      borderRadius: BorderRadius.circular(widget.calm ? 8 : 12),
      hoverColor: widget.calm ? k.hover : k.accent.withValues(alpha: .09),
      onHover: (v) => setState(() => _hover = v),
      onTap: widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Row(children: [
          if (widget.tile != null) ...[widget.tile!, const SizedBox(width: 12)],
          Expanded(child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, color: k.text))),
          if (!widget.calm) Opacity(opacity: _hover ? 1 : 0, child: Icon(Icons.arrow_forward_rounded, size: 18, color: k.accent)),
        ]),
      ),
    );
    if (!widget.kid) return row;
    return CustomPaint(painter: _Branch(k.border), child: row);
  }
}

/// Linie vom Elternordner zum Unterordner (└)
class _Branch extends CustomPainter {
  _Branch(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final mid = size.height / 2;
    final path = Path()
      ..moveTo(-18, -4)
      ..lineTo(-18, mid - 8)
      ..quadraticBezierTo(-18, mid, -10, mid)
      ..lineTo(-4, mid);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_Branch old) => old.color != color;
}
