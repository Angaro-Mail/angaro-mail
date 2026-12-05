import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

/// HTML-Mails für schmale Bildschirme vorbereiten.
///
/// Newsletter bauen ihr Layout meist mit festen Breiten (`<table width="600">`, `style="width:640px"`),
/// oft eingerahmt von leeren Abstandsspalten. Ein Browser würde dann waagrecht scrollen; der
/// Flutter-HTML-Renderer quetscht stattdessen die Inhaltsspalte zusammen – die Mail wird sehr schmal.
/// Feste Breiten ab [minFixed] Pixel werden deshalb zu „volle Breite, höchstens N Pixel“,
/// Mindestbreiten fallen weg und Bilder werden nie breiter als ihr Platz.
String fitHtmlForScreen(String source, {int minFixed = 280}) {
  final Document doc;
  try {
    doc = html_parser.parse(source);
  } catch (_) {
    return source;
  }
  var changed = _removeHidden(doc);
  // Breiten in <style>-Blöcken (z. B. `.Content { width: 600px !important; }`)
  for (final st in doc.querySelectorAll('style')) {
    final css = st.text;
    final fixed = css.replaceAllMapped(
      RegExp(r'(min-width|(?<![-\w])width)\s*:\s*(\d+(?:\.\d+)?)px\s*(!important)?', caseSensitive: false),
      (m) {
        final n = double.parse(m.group(2)!);
        if (n < minFixed) return m.group(0)!;
        if (m.group(1)!.toLowerCase() == 'min-width') return 'min-width:0';
        return 'width:100%;max-width:${n.round()}px${m.group(3) != null ? ' !important' : ''}';
      },
    );
    if (fixed != css) {
      st.text = fixed;
      changed = true;
    }
  }
  // Abstandsspalten ganz entfernen, wenn in derselben Zeile echter Inhalt steht: der Flutter-Renderer
  // verteilt die Breite sonst teils gleichmäßig auf alle Spalten – der Text landet im mittleren Drittel.
  for (final row in doc.querySelectorAll('tr')) {
    final cells = row.children.where((c) => c.localName == 'td' || c.localName == 'th').toList();
    if (cells.length < 2 || cells.any((c) => c.attributes.containsKey('colspan'))) continue;
    final spacers = cells.where(_isSpacer).toList();
    if (spacers.isEmpty || spacers.length == cells.length) continue;
    for (final c in spacers) {
      c.remove();
    }
    changed = true;
  }
  for (final el in doc.querySelectorAll('*')) {
    final tag = el.localName;
    if (tag == null || tag == 'html' || tag == 'head' || tag == 'style' || tag == 'script') continue;
    final img = tag == 'img';
    var style = el.attributes['style'] ?? '';
    final add = <String>[];

    // Leere Abstandsspalten (Stripe & Co.: links und rechts je 64 px, oft verschachtelt) auf dem
    // Handy schmal machen – sonst bleibt für den Inhalt nur ein Drittel der Breite.
    if ((tag == 'td' || tag == 'th') && _isSpacer(el)) {
      final w = int.tryParse(RegExp(r'^\s*(\d+)').firstMatch(el.attributes['width'] ?? '')?.group(1) ?? '') ??
          double.tryParse(RegExp(r'(?:^|;)\s*width\s*:\s*(\d+(?:\.\d+)?)px', caseSensitive: false).firstMatch(style)?.group(1) ?? '')?.round();
      if (w != null && w > _spacerMax) {
        el.attributes['width'] = '$_spacerMax';
        style = style.replaceAll(RegExp(r'(^|;)\s*(min-width|width|max-width)\s*:[^;]*', caseSensitive: false), r'$1');
        add.add('width:${_spacerMax}px;min-width:0');
        changed = true;
      }
    }

    // width="600" / width="600px"
    final attr = el.attributes['width'];
    final px = attr == null ? null : RegExp(r'^\s*(\d+)\s*(px)?\s*$').firstMatch(attr);
    if (px != null) {
      final n = int.parse(px.group(1)!);
      if (n >= minFixed) {
        if (img) {
          add.add('max-width:100%');
          if (el.attributes.containsKey('height')) {
            el.attributes.remove('height');
            add.add('height:auto');
          }
        } else {
          el.attributes.remove('width');
          add.add('width:100%;max-width:${n}px');
        }
        changed = true;
      }
    }

    // style="width:600px; min-width:600px"
    if (style.isNotEmpty) {
      final fixed = style.replaceAllMapped(
        RegExp(r'(^|;)\s*(min-width|width)\s*:\s*(\d+(?:\.\d+)?)px\s*(!important)?\s*(?=;|$)', caseSensitive: false),
        (m) {
          final n = double.parse(m.group(3)!);
          if (n < minFixed) return m.group(0)!;
          if (m.group(2)!.toLowerCase() == 'min-width') return m.group(1)!;
          return img ? '${m.group(1)}max-width:100%' : '${m.group(1)}width:100%;max-width:${n.round()}px';
        },
      );
      if (fixed != style) {
        style = fixed;
        changed = true;
      }
    }

    if (add.isNotEmpty || style != (el.attributes['style'] ?? '')) {
      final clean = style.replaceAll(RegExp(r';\s*;+'), ';').trim().replaceAll(RegExp(r'^;|;+\s*$'), '');
      final parts = [if (clean.isNotEmpty) clean, ...add];
      el.attributes['style'] = parts.join(';');
    }
  }
  if (!changed) return source;
  return doc.outerHtml;
}

/// Versteckten Vorschautext („Preheader“) und andere unsichtbare Teile entfernen. Newsletter verstecken
/// ihn per CSS (display:none, max-height:0 + overflow:hidden, opacity:0 …) – der Flutter-Renderer kennt
/// nicht alle diese Tricks und zeigte den Text sonst über der Mail an.
bool _removeHidden(Document doc) {
  // Klassen, die ein <style>-Block versteckt – außer sie werden in @media wieder eingeblendet
  final hiddenClasses = <String>{};
  final mediaClasses = <String>{};
  for (final st in doc.querySelectorAll('style')) {
    var css = st.text.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
    // @media-Blöcke (eine Ebene verschachtelt) herausnehmen und deren Klassen merken
    css = css.replaceAllMapped(RegExp(r'@media[^{]*\{((?:[^{}]*\{[^{}]*\})*)[^{}]*\}', caseSensitive: false), (m) {
      for (final c in RegExp(r'\.([\w-]+)').allMatches(m.group(1)!)) {
        mediaClasses.add(c.group(1)!);
      }
      return '';
    });
    for (final r in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(css)) {
      if (!_hiddenStyle(r.group(2)!)) continue;
      for (final sel in r.group(1)!.split(',')) {
        final m = RegExp(r'^\s*(?:[a-z]+)?\.([\w-]+)\s*$', caseSensitive: false).firstMatch(sel);
        if (m != null) hiddenClasses.add(m.group(1)!);
      }
    }
  }
  hiddenClasses.removeAll(mediaClasses);
  var changed = false;
  final body = doc.body;
  if (body == null) return false;
  for (final el in body.querySelectorAll('*').toList()) {
    if (el.parent == null) continue; // schon mit dem Elternteil entfernt
    final hidden = el.localName == 'title' || el.localName == 'meta' || el.attributes.containsKey('hidden') ||
        _hiddenStyle(el.attributes['style'] ?? '') ||
        el.classes.any(hiddenClasses.contains);
    if (!hidden) continue;
    el.remove();
    changed = true;
  }
  return changed;
}

bool _hiddenStyle(String style) {
  final s = style.toLowerCase().replaceAll(RegExp(r'\s+'), '').replaceAll('!important', '');
  bool has(String re) => RegExp('(?:^|;)$re(?:;|\$)').hasMatch(s);
  if (has('display:none') || has('visibility:hidden') || has('mso-hide:all') || has(r'opacity:0(?:\.0+)?')) return true;
  final zeroHeight = has(r'(?:max-)?height:0(?:px)?') && has('overflow:hidden');
  final tinyFont = has(r'font-size:[01](?:px)?') && (has(r'line-height:[01](?:px)?') || has('color:transparent') || has(r'max-height:0(?:px)?'));
  return zeroHeight || tinyFont;
}

const _spacerMax = 12;

/// Zelle ohne sichtbaren Inhalt: nur Leerzeichen/&nbsp; und höchstens winzige Abstandsbilder
/// (z. B. `spacer.gif` mit 20×1 Pixel) – keine Tabellen, Links oder echten Bilder.
bool _isSpacer(Element el) {
  if (el.text.replaceAll('\u00a0', '').replaceAll('\u200c', '').trim().isNotEmpty) return false;
  if (el.querySelector('table, a, input, button, svg, video') != null) return false;
  for (final img in el.querySelectorAll('img')) {
    final w = int.tryParse(img.attributes['width'] ?? '');
    final h = int.tryParse(img.attributes['height'] ?? '');
    final tiny = (h != null && h <= 2) || (w != null && w <= 2) || RegExp(r'spacer|blank\.gif|clear\.gif', caseSensitive: false).hasMatch(img.attributes['src'] ?? '');
    if (!tiny) return false;
  }
  return true;
}
