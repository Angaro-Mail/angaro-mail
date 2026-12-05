import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('Verfolgungs-Link im HTML: DHL, Post, DPD', () {
    final p = Parcels.detect(html: '<a href="https://nolp.dhl.de/nextt-online-public/set_identcodes.do?lang=de&idc=00340434161094015902">Verfolgen</a>'
        '<a href="https://www.post.at/s/sendungsdetails?snr=1012345678901234567890">Post</a>'
        '<a href="https://tracking.dpd.de/status/de_DE/parcel/01234567890123">DPD</a>');
    expect(p.map((x) => x.carrier), ['DHL', 'Österreichische Post', 'DPD']);
    expect(p.first.number, '00340434161094015902');
    expect(p.first.url, contains('00340434161094015902'));
  });

  test('Nummernformate im Text: UPS, DHL, Weltpost AT', () {
    final p = Parcels.detect(text: 'Ihre Sendung 1Z999AA10123456784 ist unterwegs. Brief RR123456785AT. Paket JJD000390007800000001.');
    expect(p.map((x) => x.carrier).toList(), ['UPS', 'DHL', 'Österreichische Post']);
  });

  test('Nummer neben Schlüsselwort nur mit erkanntem Versanddienst', () {
    expect(Parcels.detect(text: 'Sendungsnummer: 0123456789012 – zugestellt durch GLS', from: 'noreply@shop.example').single.carrier, 'GLS');
    expect(Parcels.detect(text: 'Ihre Bestellung wurde versendet. Sendungsnummer: ABCDEFGHIJ'), isEmpty);
    expect(Parcels.detect(text: 'Ihre Rechnung Nr. 2026-1234 über EUR 29'), isEmpty);
  });

  test('Ohne Versand-Bezug keine Nummern-Treffer', () {
    expect(Parcels.detect(text: 'Kundennummer RR123456785AT, Rechnung anbei'), isEmpty);
  });

  test('Amazon: Lieferverfolgung (auch URL-kodiert) und TBA-Nummer', () {
    final a = Parcels.detect(html: '<a href="https://www.amazon.de/gp/r.html?U=https%3A%2F%2Fwww.amazon.de%2Fgp%2Fyour-account%2Fship-track%3FitemId%3Dx%26orderId%3D302-1234567-7654321">Lieferung verfolgen</a>');
    expect(a.single.carrier, 'Amazon');
    expect(a.single.number, '302-1234567-7654321');
    expect(a.single.url, 'https://www.amazon.de/gp/your-account/order-details?orderID=302-1234567-7654321');
    final b = Parcels.detect(text: 'Dein Paket ist unterwegs. Sendungsnummer TBA123456789012');
    expect(b.single.carrier, 'Amazon');
    expect(b.single.url, 'https://track.amazon.com/tracking/TBA123456789012');
  });

  test('Link „Sendungsverfolgung“: Dienst aus der Adresse, sonst aus Absender, sonst ohne Namen', () {
    final a = Parcels.detect(html: '<p>Danke!</p><a href="https://www.postnl.nl/tracktrace/?B=3SABCD1234567&amp;P=1234AB">Sendungsverfolgung</a>');
    expect(a.single.carrier, 'PostNL');
    expect(a.single.number, '3SABCD1234567');
    expect(a.single.url, 'https://www.postnl.nl/tracktrace/?B=3SABCD1234567&P=1234AB');
    final b = Parcels.detect(html: '<a href="https://shop.example/t/abc">Track your order</a>', from: 'versand@shop.example', text: 'Wird mit DPD zugestellt.');
    expect(b.single.carrier, 'DPD');
    expect(b.single.number, '');
    expect(Parcels.detect(html: '<a href="https://shop.example/track?id=xyz">Sendung verfolgen</a>').single.carrier, '');
    expect(Parcels.detect(html: '<a href="https://shop.example/">Zum Shop</a> Ihre Bestellung'), isEmpty);
  });

  test('DPD Österreich: Ziel hinter Mailjet-Weiterleitung, Link auf mydpd.at', () {
    final p = Parcels.detect(html: '<a href="https://xhqxo.mjt.lu/lnk/BAAA/2/oyQk/aHR0cHM6Ly93d3cubXlkcGQuYXQvP2Y9cGFyY2VsLmxvYWQmcD0wNjIxNTIzODc0NjQ2Ng">Verfolgen Sie Ihr Paket</a>', from: 'service@mail.shop.at');
    expect(p.single.carrier, 'DPD');
    expect(p.single.url, 'https://www.mydpd.at/?f=parcel.load&p=06215238746466');
    expect(Parcels.detect(text: 'Ihr Paket wird von DPD zugestellt. Sendungsnummer: 06215238746466', from: 'service@shop.at').single.url,
        'https://www.mydpd.at/?f=parcel.load&p=06215238746466');
  });

  test('DPD-Mail mit &amp; im Link (mydpd.at)', () {
    final p = Parcels.detect(subject: 'Ihr DPD Paket 06215238746466 kommt', html: '<a href="https://www.mydpd.at/?f=parcel.load&amp;p=06215238746466">06215238746466</a><a href="https://www.mydpd.at/navigate.php?h=kYNLM&p=1">x</a>', from: 'no_reply@dpd.at');
    expect(p.single.url, 'https://www.mydpd.at/?f=parcel.load&p=06215238746466');
  });

  test('Verfolgungs-Link der Post hat Vorrang vor DHL-Nummer (DHL-Paket, zugestellt von der Post)', () {
    final p = Parcels.detect(subject: 'Ihre Sendung ist in Verteilung', html: '<p>wir haben Ihre Sendung <a href="https://u1.ct.sendgrid.net/ls/click?upn=abc">CU180542725DE</a> zum Transport erhalten.</p><p>In der <a href="https://u1.ct.sendgrid.net/ls/click?upn=def">Sendungsverfolgung</a> finden Sie …</p>', from: 'Meine Sendung <meinesendung@post.at>');
    expect(p.single.carrier, 'Österreichische Post');
    expect(p.single.number, 'CU180542725DE');
    expect(p.single.url, 'https://u1.ct.sendgrid.net/ls/click?upn=abc');
  });
}
