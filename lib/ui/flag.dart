import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

// Kleine Flaggen für die Sprachauswahl – gleiche Zeichnung wie im Webmailer (web/components/Flag.tsx).
// Als SVG statt Emoji: Windows zeigt Flaggen-Emojis nur als Buchstaben („DE“).
String _h(String a, String b, String c) =>
    '<rect width="30" height="20" fill="$b"/><rect width="30" height="6.67" fill="$a"/><rect y="13.33" width="30" height="6.67" fill="$c"/>';
String _v(String a, String b, String c) =>
    '<rect width="30" height="20" fill="$b"/><rect width="10" height="20" fill="$a"/><rect x="20" width="10" height="20" fill="$c"/>';
String _nordic(String bg, String cross) =>
    '<rect width="30" height="20" fill="$bg"/><rect x="9" width="4" height="20" fill="$cross"/><rect y="8" width="30" height="4" fill="$cross"/>';

final Map<String, String> _flags = {
  'de': _h('#000', '#DD0000', '#FFCE00'),
  'en': '<rect width="30" height="20" fill="#012169"/>'
      '<path d="M0 0 30 20M30 0 0 20" stroke="#fff" stroke-width="4"/>'
      '<path d="M0 0 30 20M30 0 0 20" stroke="#C8102E" stroke-width="1.4"/>'
      '<path d="M15 0v20M0 10h30" stroke="#fff" stroke-width="6"/>'
      '<path d="M15 0v20M0 10h30" stroke="#C8102E" stroke-width="3.4"/>',
  'it': _v('#009246', '#fff', '#CE2B37'),
  'fr': _v('#0055A4', '#fff', '#EF4135'),
  'es': '<rect width="30" height="20" fill="#AA151B"/><rect y="5" width="30" height="10" fill="#F1BF00"/>',
  'pt': '<rect width="30" height="20" fill="#009C3B"/><path d="M15 2.5 27 10 15 17.5 3 10Z" fill="#FFDF00"/>'
      '<circle cx="15" cy="10" r="4.4" fill="#002776"/><path d="M10.8 9.1q4.4-1 8.3 1.6" stroke="#fff" stroke-width=".8" fill="none"/>',
  'nl': _h('#AE1C28', '#fff', '#21468B'),
  'pl': '<rect width="30" height="20" fill="#DC143C"/><rect width="30" height="10" fill="#fff"/>',
  'tr': '<rect width="30" height="20" fill="#E30A17"/><circle cx="11" cy="10" r="5" fill="#fff"/><circle cx="12.25" cy="10" r="4" fill="#E30A17"/>'
      '<polygon points="15.30,10.00 16.83,9.44 16.89,7.81 17.89,9.10 19.46,8.65 18.55,10.00 19.46,11.35 17.89,10.90 16.89,12.19 16.83,10.56" fill="#fff"/>',
  'uk': '<rect width="30" height="20" fill="#FFD500"/><rect width="30" height="10" fill="#005BBB"/>',
  'cs': '<rect width="30" height="20" fill="#D7141A"/><rect width="30" height="10" fill="#fff"/><path d="M0 0 15 10 0 20Z" fill="#11457E"/>',
  'sv': _nordic('#006AA7', '#FECC00'),
  'da': _nordic('#C8102E', '#fff'),
};

/// Flagge zur Sprache (3:2, abgerundet)
class LanguageFlag extends StatelessWidget {
  const LanguageFlag(this.lang, {super.key, this.width = 20});

  final String lang;
  final double width;

  @override
  Widget build(BuildContext context) {
    final body = _flags[lang];
    if (body == null) return SizedBox(width: width);
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 30 20">'
        '<defs><clipPath id="c"><rect width="30" height="20" rx="3"/></clipPath></defs>'
        '<g clip-path="url(#c)">$body</g>'
        '<rect x=".5" y=".5" width="29" height="19" rx="2.6" fill="none" stroke="#000" stroke-opacity=".15"/></svg>';
    return SvgPicture.string(svg, width: width, height: width * 2 / 3);
  }
}
