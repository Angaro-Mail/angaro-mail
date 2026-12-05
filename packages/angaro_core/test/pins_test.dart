import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('pinId stimmt mit dem Webmailer überein', () {
    // Werte aus web/lib/pins.ts (Node)
    expect(pinId('Daniel@Example.com', '<abc.123@mail.example>'), 'p-1ywewl-18jb5zr');
    expect(pinId('ä@ü.at', '<ö€@x>'), 'p-13h4n6r-rsu3pp');
  });

  test('Pin übersteht toDoc/fromDoc', () {
    final p = Pin(
      id: 'p-1', account: 'a@b.at', messageId: '<m@x>', folder: 'INBOX', uid: 7, subject: 'Hallo',
      fromName: 'Eva', fromEmail: 'eva@x.at', date: DateTime.fromMillisecondsSinceEpoch(1000), pinnedAt: DateTime.fromMillisecondsSinceEpoch(2000),
    );
    final back = Pin.fromDoc('p-1', p.toDoc())!;
    expect(back.key, pinKey('A@B.at', '<m@x>'));
    expect(back.uid, 7);
    expect(back.pinnedAt.millisecondsSinceEpoch, 2000);
    expect(Pin.fromDoc('x', {'account': 'a@b.at'}), isNull);
  });
}
