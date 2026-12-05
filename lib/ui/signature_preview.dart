import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:angaro_core/angaro_core.dart';

import 'style.dart';
import '../l10n/tr.dart';

/// Gestaltete (HTML-)Signatur wie im Webmailer: weiße Karte, Bilder eingebettet,
/// optional mit Schaltfläche zum Entfernen.
class SignaturePreview extends StatelessWidget {
  const SignaturePreview({super.key, required this.html, this.onRemove, this.maxHeight = 220, this.removeLabel, this.inline = false});

  final String html;
  final VoidCallback? onRemove;
  final double maxHeight;
  final String? removeLabel;

  /// Im Nachrichtenfeld: ohne eigene Karte (nur im dunklen Design mit hellem Grund)
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final k = AngaroColors.of(context);
    final bare = inline && Theme.of(context).brightness == Brightness.light;
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: bare ? const EdgeInsets.fromLTRB(0, 4, 0, 8) : const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: bare
          ? null
          : BoxDecoration(
              // Signaturen sind für weißen Hintergrund gestaltet – auch im dunklen Design
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: inline ? null : Border.all(color: k.border),
            ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: SingleChildScrollView(
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Colors.black87, fontSize: 14, height: 1.45),
              child: HtmlWidget(SignatureHtml.clean(html), key: ValueKey(html.hashCode)),
            ),
          ),
        ),
        if (onRemove != null)
          IconButton(
            tooltip: removeLabel ?? tr('Signatur entfernen'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 18, color: Colors.black54),
            onPressed: onRemove,
          ),
      ]),
    );
  }
}
