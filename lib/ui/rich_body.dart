import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:vsc_quill_delta_to_html/vsc_quill_delta_to_html.dart';

import '../l10n/tr.dart';
import 'dialog_actions.dart';
import 'style.dart';

/// Text der Mail mit Formatierung (fett, kursiv, Größe, Farbe, Listen, Link) – wie im Webmailer.
/// Nach außen wie ein Textfeld: [text] und [selection] lesen/setzen; Formatierung bleibt erhalten,
/// solange der Text nicht von außen komplett ersetzt wird.
class RichBody extends ChangeNotifier {
  RichBody() {
    controller.addListener(notifyListeners);
  }

  final controller = QuillController.basic();

  /// Klartext (ohne den Zeilenumbruch, den Quill immer ans Ende hängt)
  String get text {
    final t = controller.document.toPlainText();
    return t.endsWith('\n') ? t.substring(0, t.length - 1) : t;
  }

  /// Neuen Klartext übernehmen: nur der geänderte Bereich wird ersetzt, damit die
  /// Formatierung im Rest erhalten bleibt (Signatur tauschen, Vorlage, Zitat …).
  set text(String v) {
    final old = text;
    if (old == v) return;
    var p = 0;
    while (p < old.length && p < v.length && old.codeUnitAt(p) == v.codeUnitAt(p)) {
      p++;
    }
    var e = 0;
    while (e < old.length - p && e < v.length - p &&
        old.codeUnitAt(old.length - 1 - e) == v.codeUnitAt(v.length - 1 - e)) {
      e++;
    }
    replaceRange(p, old.length - e, v.substring(p, v.length - e));
  }

  TextSelection get selection => controller.selection;
  set selection(TextSelection s) {
    final max = text.length;
    controller.updateSelection(
      TextSelection(baseOffset: s.baseOffset.clamp(0, max), extentOffset: s.extentOffset.clamp(0, max)),
      ChangeSource.local,
    );
  }

  static final _inline = <Attribute>[
    Attribute.bold, Attribute.italic, Attribute.underline, Attribute.strikeThrough,
    Attribute.size, Attribute.color, Attribute.link,
  ];

  /// Bereich ersetzen (Vorlagen, Signatur, KI-Text) – eingefügter Text kommt ohne
  /// die Formatierung des Zeichens davor.
  void replaceRange(int start, int end, String t) {
    controller.replaceText(start, end - start, t, TextSelection.collapsed(offset: start + t.length));
    if (t.isEmpty) return;
    for (final a in _inline) {
      controller.formatText(start, t.length, Attribute.clone(a, null));
    }
  }

  /// Zitierte Mail (ab [start]) als ruhige Karte darstellen: alle Zeilen als Zitat-Block, die Kopfzeile
  /// („Am … schrieb …:“) klein und grau, die „>“ am Zeilenanfang unsichtbar. Der Text selbst bleibt
  /// unverändert (die „>“ stehen weiter in der Textfassung); formatiert wird nur hinter dem Beginn des
  /// Zitats – das HTML für den Versand endet davor ([html] mit `end`).
  void styleQuote(int start) {
    final t = text;
    if (start < 0 || start >= t.length) return;
    var pos = start;
    while (pos < t.length && t[pos] == '\n') {
      pos++;
    }
    var first = true;
    final prefix = RegExp(r'^(?:\s*>)+ ?');
    while (pos < t.length) {
      var end = t.indexOf('\n', pos);
      if (end < 0) end = t.length;
      final line = t.substring(pos, end);
      controller.formatText(pos, end - pos, Attribute.blockQuote);
      if (first && line.trim().isNotEmpty) {
        controller.formatText(pos, line.length, Attribute.small);
        controller.formatText(pos, line.length, const ColorAttribute('#7a7f8c'));
        first = false;
      } else {
        final m = prefix.firstMatch(line);
        if (m != null) {
          // unsichtbar und ohne Breite (winzige Schrift), damit die Zeilen bündig stehen
          controller.formatText(pos, m.end, const ColorAttribute('transparent'));
          controller.formatText(pos, m.end, const SizeAttribute('1'));
        }
      }
      pos = end + 1;
    }
  }

  bool get hasFormatting => controller.document.toDelta().operations.any((op) => op.attributes?.isNotEmpty ?? false);

  /// HTML des Textes bis [end] (Klartext-Position, z. B. Beginn des Zitats) für den Versand;
  /// ohne Formatierung null – dann geht die Mail wie bisher als reiner Text raus.
  String? html({int? end}) {
    final delta = controller.document.toDelta();
    // Achtung: delta.length zählt Abschnitte, nicht Zeichen – deshalb die Textlänge selbst ermitteln
    final chars = delta.operations.fold<int>(0, (n, op) => n + (op.length ?? 0));
    final cut = end == null || end >= chars ? delta : delta.slice(0, end);
    if (!cut.operations.any((op) => op.attributes?.isNotEmpty ?? false)) return null;
    // leere Zeilen am Ende weglassen (Abstand zur Signatur setzt die Mail selbst)
    return _toHtml(cut).replaceFirst(RegExp(r'(<div><br\s*/?></div>|<br\s*/?>|\s)+$'), '');
  }

  /// Schrift wie im bisherigen Textfeld; Größen wie im Webmailer (klein/groß/sehr groß).
  static DefaultStyles styles(BuildContext context, Color text, Color sub, Color accent, {String? fontFamily}) {
    final base = TextStyle(fontSize: 15.5, height: 1.5, fontFamily: fontFamily);
    return DefaultStyles(
      paragraph: DefaultTextBlockStyle(
        base.copyWith(color: text),
        HorizontalSpacing.zero,
        VerticalSpacing.zero,
        VerticalSpacing.zero,
        null,
      ),
      placeHolder: DefaultTextBlockStyle(
        base.copyWith(color: sub),
        HorizontalSpacing.zero,
        VerticalSpacing.zero,
        VerticalSpacing.zero,
        null,
      ),
      link: TextStyle(color: accent, decoration: TextDecoration.underline),
      // zitierte Mail beim Antworten: helle, abgerundete Karte (wie im Webmailer)
      quote: DefaultTextBlockStyle(
        base.copyWith(color: text.withValues(alpha: .78)),
        HorizontalSpacing.zero,
        const VerticalSpacing(14, 6),
        const VerticalSpacing(1, 1),
        BoxDecoration(
          color: Color.alphaBlend(accent.withValues(alpha: .05), Theme.of(context).colorScheme.surface),
          border: Border.all(color: sub.withValues(alpha: .22)),
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      sizeSmall: const TextStyle(fontSize: 12),
      sizeLarge: const TextStyle(fontSize: 22),
      sizeHuge: const TextStyle(fontSize: 34),
    );
  }

  static String _toHtml(Delta d) {
    final ops = [for (final op in d.toJson()) Map<String, dynamic>.from(op as Map)];
    return QuillDeltaToHtmlConverter(
      ops,
      ConverterOptions(
        multiLineParagraph: false,
        converterOptions: OpConverterOptions(inlineStylesFlag: true, paragraphTag: 'div'),
      ),
    ).convert();
  }

  @override
  void dispose() {
    controller.removeListener(notifyListeners);
    controller.dispose();
    super.dispose();
  }
}

/// Leiste mit den Formatierungen – gleiche Auswahl und Farben wie im Webmailer.
class RichToolbar extends StatelessWidget {
  const RichToolbar({super.key, required this.body});

  final RichBody body;

  static const colors = [
    Color(0xFF13233A), Color(0xFFB98535), Color(0xFFC0392B), Color(0xFFE67E22),
    Color(0xFF2E8B57), Color(0xFF2C6FBB), Color(0xFF7D3C98), Color(0xFF7F8C8D),
  ];

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final c = body.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final style = c.getSelectionStyle().attributes;
        bool on(Attribute a) => style[a.key]?.value == a.value;
        Widget toggle(Attribute a, Widget icon, String tip) {
          final active = on(a);
          return _Btn(
            tooltip: tip,
            active: active,
            onTap: () => c.formatSelection(active ? Attribute.clone(a, null) : a),
            child: icon,
          );
        }

        // Gehört zum Textfeld: ein Tippen auf die Leiste nimmt dem Text weder Fokus noch Markierung
        return TextFieldTapRegion(
          child: Container(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k.border))),
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              toggle(Attribute.bold, const Icon(Icons.format_bold_rounded), tr('Fett')),
              toggle(Attribute.italic, const Icon(Icons.format_italic_rounded), tr('Kursiv')),
              toggle(Attribute.underline, const Icon(Icons.format_underlined_rounded), tr('Unterstrichen')),
              toggle(Attribute.strikeThrough, const Icon(Icons.format_strikethrough_rounded), tr('Durchgestrichen')),
              _divider(k),
              _Btn(
                tooltip: tr('Schriftgröße'),
                active: style.containsKey('size'),
                onTap: () => _pickSize(context),
                child: const Icon(Icons.format_size_rounded),
              ),
              _Btn(
                tooltip: tr('Textfarbe'),
                active: style.containsKey('color'),
                onTap: () => _pickColor(context),
                child: const Icon(Icons.format_color_text_rounded),
              ),
              _divider(k),
              toggle(Attribute.ul, const Icon(Icons.format_list_bulleted_rounded), tr('Aufzählung')),
              toggle(Attribute.ol, const Icon(Icons.format_list_numbered_rounded), tr('Nummerierung')),
              _Btn(
                tooltip: tr('Link einfügen'),
                active: style.containsKey('link'),
                onTap: () => _pickLink(context),
                child: const Icon(Icons.link_rounded),
              ),
              _Btn(
                tooltip: tr('Formatierung entfernen'),
                active: false,
                onTap: () {
                  for (final a in c.getSelectionStyle().attributes.values) {
                    c.formatSelection(Attribute.clone(a, null));
                  }
                },
                child: const Icon(Icons.format_clear_rounded),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  Widget _divider(AngaroColors k) =>
      Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6), color: k.border);

  Future<void> _pickSize(BuildContext context) async {
    final c = body.controller;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (v, label, size) in [
            ('small', tr('Klein'), 13.0),
            ('', tr('Normal'), 15.5),
            ('large', tr('Groß'), 20.0),
            ('huge', tr('Sehr groß'), 25.0),
          ])
            ListTile(title: Text(label, style: TextStyle(fontSize: size)), onTap: () => Navigator.pop(ctx, v)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked == null) return;
    c.formatSelection(picked.isEmpty ? Attribute.clone(Attribute.size, null) : Attribute.fromKeyValue('size', picked)!);
  }

  Future<void> _pickColor(BuildContext context) async {
    final c = body.controller;
    final k = AngaroColors.of(context);
    final picked = await showModalBottomSheet<Color?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Textfarbe'), style: TextStyle(fontWeight: FontWeight.w700, color: k.text)),
            const SizedBox(height: 14),
            Wrap(spacing: 14, runSpacing: 14, children: [
              for (final col in colors)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.pop(ctx, col),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: Border.all(color: k.border)),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            TextButton(onPressed: () => Navigator.pop(ctx, Colors.transparent), child: Text(tr('Standard'))),
          ]),
        ),
      ),
    );
    if (picked == null) return;
    if (picked == Colors.transparent) {
      c.formatSelection(Attribute.clone(Attribute.color, null));
    } else {
      final hex = '#${(picked.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
      c.formatSelection(ColorAttribute(hex));
    }
  }

  Future<void> _pickLink(BuildContext context) async {
    final c = body.controller;
    final input = TextEditingController(text: 'https://');
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(actionsAlignment: MainAxisAlignment.center,
        title: Text(textAlign: TextAlign.center, tr('Link einfügen')),
        content: TextField(
          controller: input,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(labelText: tr('Adresse des Links:')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          DialogActions(children: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Abbrechen'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, input.text), child: Text(tr('Übernehmen'))),
          ]),
        ],
      ),
    );
    final u = url?.trim() ?? '';
    if (!RegExp(r'^(https?:|mailto:)', caseSensitive: false).hasMatch(u)) return;
    final sel = c.selection;
    if (sel.isCollapsed) {
      // ohne Auswahl: die Adresse selbst einfügen und verlinken
      c.replaceText(sel.start, 0, u, TextSelection.collapsed(offset: sel.start + u.length));
      c.formatText(sel.start, u.length, LinkAttribute(u));
    } else {
      c.formatSelection(LinkAttribute(u));
    }
  }
}

class _Btn extends StatelessWidget {
  const _Btn({required this.tooltip, required this.active, required this.onTap, required this.child});

  final String tooltip;
  final bool active;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: active,
        label: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            width: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? k.accent.withValues(alpha: .16) : null,
              borderRadius: BorderRadius.circular(8),
            ),
            child: IconTheme(data: IconThemeData(size: 21, color: active ? k.accent : k.text), child: child),
          ),
        ),
      ),
    );
  }
}
