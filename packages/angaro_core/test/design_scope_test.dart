import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Design: Farbwelt und Schrift für alle Geräte oder nur dieses', () {
    final store = MailStore.inMemory();
    final data = UserData(store);
    data.setAppearance(const AppearanceSettings(palette: 'wald', font: 'roboto'));
    expect(data.syncedAppearance().palette, 'wald');
    expect(data.syncedAppearance().font, 'roboto');

    // Schrift nur hier: Änderung bleibt lokal, abgeglichener Stand behält Roboto
    data.setDesignScope(fontLocal: true);
    data.setAppearance(data.appearance().copyWith(font: 'comfortaa', palette: 'traube'));
    expect(data.appearance().font, 'comfortaa');
    expect(data.syncedAppearance().font, 'roboto');
    expect(data.syncedAppearance().palette, 'traube'); // Farben gelten weiter überall

    // Farben nur hier
    data.setDesignScope(colorsLocal: true);
    data.setAppearance(data.appearance().copyWith(palette: 'kirsche'));
    expect(data.appearance().palette, 'kirsche');
    expect(data.syncedAppearance().palette, 'traube');

    // Wieder für alle: jetziger Stand gilt überall
    data.setDesignScope(colorsLocal: false, fontLocal: false);
    expect(data.colorsLocal, isFalse);
    expect(data.fontLocal, isFalse);
    expect(data.syncedAppearance().palette, 'kirsche');
    expect(data.syncedAppearance().font, 'comfortaa');
  });

  test('Design: unbekannte Schrift → Fraunces', () {
    expect(AppearanceSettings.fromJson({'font': 'comic'}).font, 'fraunces');
    expect(const AppearanceSettings().toJson().containsKey('font'), isFalse);
  });

  test('Design: Hintergrundfarbe (Verlauf) wird gespeichert – überall und nur hier', () {
    final data = UserData(MailStore.inMemory());
    data.setAppearance(data.appearance().copyWith(glow: '#d4537e'));
    expect(data.appearance().glow, '#d4537e');
    expect(data.syncedAppearance().glow, '#d4537e');
    data.setDesignScope(colorsLocal: true);
    data.setAppearance(data.appearance().copyWith(glow: 'none'));
    expect(data.appearance().glow, 'none');
    expect(data.syncedAppearance().glow, '#d4537e');
    data.setAppearance(data.appearance().copyWith(clearGlow: true));
    expect(data.appearance().glow, isNull);
  });

  test('Oberfläche „Modern“ gilt auf allen Geräten und braucht Pro', () {
    final store = MailStore.inMemory();
    final data = UserData(store);
    expect(data.appearance().modern, isFalse);
    data.setAppearance(data.appearance().copyWith(modern: true));
    expect(data.appearance().modern, isTrue);
    expect(data.syncedAppearance().toJson()['ui'], 'modern');
    // auch, wenn die Farben nur auf diesem Gerät gelten
    data.setDesignScope(colorsLocal: true);
    data.setAppearance(data.appearance().copyWith(modern: false));
    expect(data.syncedAppearance().modern, isFalse);
    expect(AppearanceSettings.fromJson({'ui': 'modern'}).effective(Entitlements.free).modern, isFalse);
    expect(AppearanceSettings.fromJson({'ui': 'modern'}).effective(const Entitlements(pro: true, unlocked: {Extension.themes})).modern, isTrue);
  });
}
