import 'dart:convert';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Liste und Adressen aus der Cloud', () {
    final l = ChaparList.fromJson({
      'pro': true, 'domain': 'chaparbox.com', 'max': 20,
      'aliases': [
        {'id': 'a1', 'address': 'billa.k7f2@chaparbox.com', 'label': 'Billa', 'state': 'active', 'notify': true, 'expiresAt': 1800000000000, 'total': 4, 'unread': 2},
        {'id': 'a2', 'address': 'shop.p3q9@chaparbox.com', 'label': 'Shop', 'state': 'off', 'expiresAt': null, 'total': 1, 'unread': 1},
      ],
    });
    expect(l.unread, 3);
    expect(l.aliases.first.state, ChaparState.active);
    expect(l.aliases.last.state, ChaparState.off);
    expect(l.aliases.last.expiresAt, isNull);
  });

  test('Mail lokal aufbereitet: Text, HTML ohne Bilder von außen', () {
    final mail = ChaparMail.fromJson({'id': 'm1', 'aliasId': 'a1', 'receivedAt': 1800000000000, 'from': 'gewinnspiel@billa.at', 'fromName': 'BILLA', 'subject': 'Bitte bestätigen', 'seen': false});
    const raw = 'From: BILLA <gewinnspiel@billa.at>\r\nSubject: Bitte bestaetigen\r\nMIME-Version: 1.0\r\n'
        'Content-Type: multipart/alternative; boundary="b"\r\n\r\n'
        '--b\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nNur noch ein Klick.\r\n'
        '--b\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>Nur noch ein Klick.</p><img src="https://track.example/p.gif">\r\n--b--\r\n';
    final c = chaparContent(mail, utf8.encode(raw));
    expect(c.plainText, contains('Nur noch ein Klick'));
    expect(c.html, contains('Nur noch ein Klick'));
    expect(c.html, isNot(contains('src="https://track.example')));
    expect(c.summary.from.name, 'BILLA');
  });
}
