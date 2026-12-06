import 'package:angaro/services/home_widgets.dart';
import 'package:angaro_core/angaro_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Widget-Links: Mail mit Ordner und UID, Kalender, Schreiben', () {
    final mail = Uri.parse(HomeWidgets.link('mail', {'a': 'acc-1', 'f': 'INBOX/Rechnungen & Co', 'u': '42'}));
    expect(mail.queryParameters['homeWidget'], '1', reason: 'das Plugin erkennt Widget-Tipps an homeWidget');
    final t = HomeWidgets.parse(mail)!;
    expect(t.action, WidgetAction.mail);
    expect(t.ref, const MessageRef('acc-1', 'INBOX/Rechnungen & Co', 42));
    expect(HomeWidgets.parse(Uri.parse(HomeWidgets.link('new-event')))!.action, WidgetAction.newEvent);
    expect(HomeWidgets.parse(Uri.parse(HomeWidgets.link('compose')))!.action, WidgetAction.compose);
    expect(HomeWidgets.parse(Uri.parse(HomeWidgets.link('calendar')))!.action, WidgetAction.calendar);
    expect(HomeWidgets.parse(Uri.parse(HomeWidgets.link('mail', {'a': 'x'})))!.action, WidgetAction.inbox, reason: 'unvollständig → Posteingang');
    expect(HomeWidgets.parse(Uri.parse('https://angaro.io/widget/mail')), isNull);
    expect(HomeWidgets.parse(null), isNull);
  });

  test('Monatsraster beginnt am Montag vor dem Monatsersten', () {
    expect(HomeWidgets.monthGridStart(DateTime(2026, 11, 16)), DateTime(2026, 10, 26)); // 1.11.2026 = Sonntag
    expect(HomeWidgets.monthGridStart(DateTime(2026, 6, 30)), DateTime(2026, 6, 1)); // 1.6.2026 = Montag
    expect(HomeWidgets.monthGridStart(DateTime(2027, 2, 14)), DateTime(2027, 2, 1)); // 1.2.2027 = Montag
    expect(HomeWidgets.monthGridStart(DateTime(2027, 4, 20)), DateTime(2027, 3, 29));
  });

  test('Widget-Stil: Standard Magenta-Violett, „Gold“ klassisch, Farbwelt und Schrift aus dem Design', () {
    final std = HomeWidgets.styleOf(const AppearanceSettings());
    expect(std['accent'], '#b517e0');
    expect(std['bgDark'], '#1c0d33');
    expect(std['bgLight'], isNot('#fbf7ef'));
    final gold = HomeWidgets.styleOf(const AppearanceSettings(palette: 'gold'));
    expect(gold['accent'], '#b98535');
    expect(gold['accentDark'], '#e7b65c');
    expect(gold['bgLight'], '#fbf7ef');
    expect(gold['bgDark'], '#13233a');
    expect(std['font'], 'fraunces');
    expect(std['fontFile'], 'assets/fonts/Fraunces-600.ttf');
    final wald = HomeWidgets.styleOf(const AppearanceSettings(palette: 'wald', font: 'roboto'));
    expect(wald['accent'], '#1d9e75');
    expect(wald['bgDark'], '#10291f');
    expect(wald['bgLight'], isNot('#fbf7ef'));
    expect(wald['fontFile'], 'assets/fonts/Roboto-600.ttf');
    expect(HomeWidgets.styleOf(const AppearanceSettings(pureBlack: true))['bgDark'], '#000000');
    // Helle eigene Spaltenfarbe: dunkle Widgets bleiben dunkel
    final white = HomeWidgets.styleOf(const AppearanceSettings(palette: 'custom', accent: '#3366cc', side: '#ffffff'));
    final v = int.parse((white['bgDark'] as String).substring(1), radix: 16);
    expect(((v >> 16) & 0xff) + ((v >> 8) & 0xff) + (v & 0xff), lessThan(200));
  });
}
