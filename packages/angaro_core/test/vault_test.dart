import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('PIN-Prüfwert wie im Webmailer (PBKDF2-SHA256)', () {
    expect(VaultPin.derive('1234', utf8.encode('0123456789abcdef'), 1000), 'sIKcBVbe+qNqpw0itRTHhoq8XEx5FiKVlsbx4uJ+YtI=');
    final p = VaultPin.create('2468', iter: 2000);
    expect(p.check('2468'), isTrue);
    expect(p.check('1111'), isFalse);
    expect(VaultPin.valid('12'), isFalse);
    expect(VaultPin.valid('123456'), isTrue);
  });
}
