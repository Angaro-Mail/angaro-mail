import 'package:flutter_test/flutter_test.dart';
import 'package:angaro/ui/rich_body.dart';
import 'package:material_ui/material_ui.dart';

int at(String t) {
  final i = t.indexOf('\n\nAm ');
  return i < 0 ? -1 : i + 2;
}

void main() {
  test('Signatur-Block steht vor dem Zitat und zählt nicht zum Text', () {
    final b = RichBody();
    b.text = 'Hallo\n\nAm 1. schrieb X:\n> alt';
    b.setSig('<p>Sig</p>', at);
    expect(b.sigInline, isTrue);
    expect(b.text, 'Hallo\n\nAm 1. schrieb X:\n> alt');
    expect((b.html(end: 5) ?? '').contains('angaro-sig'), isFalse);
    // Tippen nach dem Zitatbeginn landet richtig
    b.replaceRange(5, 5, '!');
    expect(b.text, 'Hallo!\n\nAm 1. schrieb X:\n> alt');
    b.replaceRange(b.text.length, b.text.length, 'x');
    expect(b.text.endsWith('altx'), isTrue);
    // Text ersetzen setzt den Block neu
    b.text = 'Neu\n\nAm 2. schrieb Y:\n> z';
    expect(b.sigInline, isTrue);
    expect(b.text, 'Neu\n\nAm 2. schrieb Y:\n> z');
    b.selection = const TextSelection.collapsed(offset: 10);
    expect(b.selection.baseOffset, 10);
    b.setSig(null, at);
    expect(b.sigInline, isFalse);
    expect(b.text, 'Neu\n\nAm 2. schrieb Y:\n> z');
  });
}
