import 'dart:typed_data';

import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

const me = Account(
  id: 'a1',
  email: 'daniel@danielpainter.at',
  displayName: 'Daniel',
  userName: 'daniel@danielpainter.at',
  imap: ServerSettings(host: 'imap.example.at', port: 993),
  smtp: ServerSettings(host: 'smtp.example.at', port: 587),
);

MessageSummary msg(
  int uid, {
  String folder = 'INBOX',
  String from = 'kunde@firma.at',
  List<String> to = const ['daniel@danielpainter.at'],
  MailSignal signal = MailSignal.none,
  String? messageId,
  String? inReplyTo,
  DateTime? date,
  bool seen = false,
}) =>
    MessageSummary(
      accountId: 'a1',
      folderPath: folder,
      uid: uid,
      messageId: messageId ?? '<m$uid.$folder@x>',
      subject: 'Betreff $uid',
      from: Address(from),
      to: to.map(Address.new).toList(),
      date: date ?? DateTime(2026, 10, 1).add(Duration(hours: uid)),
      signal: signal,
      inReplyTo: inReplyTo,
      isSeen: seen,
    );

MailStore newStore() => MailStore.inMemory()
  ..saveAccount(me)
  ..replaceFolders('a1', const [
    Folder(accountId: 'a1', path: 'INBOX', name: 'Posteingang', role: FolderRole.inbox),
    Folder(accountId: 'a1', path: 'Sent', name: 'Gesendet', role: FolderRole.sent),
  ]);

void main() {
  group('Einordnung', () {
    MailSignal sig(String from, {String subject = 'Hallo', Map<String, String> h = const {}}) =>
        MailClassifier.signalOf(fromEmail: from, subject: subject, headers: h);

    test('Signale aus Headern und Absender', () {
      expect(sig('max@firma.at'), MailSignal.none);
      expect(sig('news@shop.at', h: {'list-unsubscribe': '<https://x/u>'}), MailSignal.bulk);
      expect(sig('team@app.io', h: {'precedence': 'bulk'}), MailSignal.bulk);
      expect(sig('noreply@stripe.com', subject: 'Zahlung erhalten'), MailSignal.automated);
      expect(sig('no-reply@post.at', subject: 'Paket'), MailSignal.automated);
      expect(sig('bot@x.at', h: {'auto-submitted': 'auto-generated'}), MailSignal.automated);
      expect(
          sig('shop@x.at', subject: 'Ihre Rechnung Nr. 4711', h: {'list-unsubscribe': '<mailto:u@x>'}),
          MailSignal.automated,
          reason: 'Rechnung über Newsletter-System bleibt ein Update');
    });

    test('Kategorie: Kontakte, Regeln, Ungelesen je Bereich', () {
      final store = newStore();
      store.upsertMessages([
        msg(1),
        msg(2, from: 'news@shop.at', signal: MailSignal.bulk),
        msg(3, from: 'noreply@stripe.com', signal: MailSignal.automated),
        msg(4, from: 'alerts@bank.at', signal: MailSignal.automated),
      ]);
      MailCategory cat(int uid) => store.message(MessageRef('a1', 'INBOX', uid))!.category;
      expect(cat(1), MailCategory.people);
      expect(cat(2), MailCategory.newsletter);
      expect(cat(3), MailCategory.updates);

      // Wem ich schreibe, der ist ein Mensch – auch wenn automatisch aussehend.
      store.upsertMessages([msg(10, folder: 'Sent', from: me.email, to: ['alerts@bank.at'])]);
      expect(cat(4), MailCategory.people);

      // Manuelle Regel schlägt alles.
      store.setSenderCategory('NEWS@shop.at', MailCategory.people);
      expect(cat(2), MailCategory.people);
      store.setSenderCategory('news@shop.at', null);
      expect(cat(2), MailCategory.newsletter);

      expect(store.categoryUnread(),
          {MailCategory.people: 2, MailCategory.updates: 1, MailCategory.newsletter: 1});
      expect(store.unifiedInbox(category: MailCategory.newsletter).single.uid, 2);
      expect(store.messages('a1', 'INBOX', category: MailCategory.people).map((m) => m.uid).toList(),
          [4, 1]);
    });

    test('Abmelde-Header lesen (RFC 2369 / 8058)', () {
      final a = UnsubscribeInfo.parse('<mailto:off@list.at?subject=stop>, <https://list.at/u?id=1>',
          listUnsubscribePost: 'List-Unsubscribe=One-Click')!;
      expect(a.oneClick, isTrue);
      expect(a.httpUrl.toString(), 'https://list.at/u?id=1');
      expect(a.mailto!.path, 'off@list.at');
      final b = UnsubscribeInfo.parse('<https://list.at/u>')!;
      expect(b.oneClick, isFalse);
      expect(UnsubscribeInfo.parse('kaputt'), isNull);
    });
  });

  group('Später', () {
    test('Ausblenden, Liste, Aufwecken oben und ungelesen', () {
      final store = newStore();
      store.upsertMessages([msg(1, seen: true), msg(2), msg(3)]);
      const ref = MessageRef('a1', 'INBOX', 1);
      store.snooze(ref, DateTime.now().add(const Duration(hours: 2)));
      expect(store.messages('a1', 'INBOX').map((m) => m.uid).toList(), [3, 2]);
      expect(store.snoozed().single.uid, 1);
      expect(store.snoozed().single.snoozedUntil, isNotNull);
      expect(store.nextSnoozeWake(), isNotNull);

      expect(store.wakeDueSnoozes(), isEmpty, reason: 'noch nicht fällig');
      final woken = store.wakeDueSnoozes(DateTime.now().add(const Duration(hours: 3)));
      expect(woken.single.uid, 1);
      expect(woken.single.isSeen, isFalse);
      expect(store.snoozed(), isEmpty);
      expect(store.messages('a1', 'INBOX').first.uid, 1, reason: 'geweckt → ganz oben');
    });

    test('Vorschläge für Freitag Mittag', () {
      final p = SnoozePreset.presets(DateTime(2026, 10, 30, 13, 12));
      expect(p.map((e) => e.label).toList(),
          ['Heute Abend', 'Morgen früh', 'Am Wochenende', 'Nächste Woche']);
      expect(p[0].until, DateTime(2026, 10, 30, 18));
      expect(p[1].until, DateTime(2026, 10, 31, 8));
      expect(p[2].until, DateTime(2026, 10, 31, 9));
      expect(p[3].until, DateTime(2026, 11, 2, 8));
      final late = SnoozePreset.presets(DateTime(2026, 10, 31, 20));
      expect(late[0].label, 'In 3 Stunden');
      expect(late[2].until, DateTime(2026, 11, 7, 9), reason: 'Samstag → nächster Samstag');
    });
  });

  group('Wartet auf Antwort', () {
    test('Frage ohne Antwort wird angezeigt, Antwort erledigt sie', () {
      final store = newStore();
      final old = DateTime.now().subtract(const Duration(days: 4));
      store.upsertMessages([
        msg(1, folder: 'Sent', from: me.email, to: ['kunde@firma.at'], messageId: '<q1@me>', date: old),
        msg(2, folder: 'Sent', from: me.email, to: ['anna@x.at'], messageId: '<thanks@me>', date: old),
        msg(3, folder: 'Sent', from: me.email, to: ['hotel@x.at'], messageId: '<q3@me>', date: old),
        msg(4, folder: 'Sent', from: me.email, to: ['neu@x.at'], messageId: '<fresh@me>',
            date: DateTime.now().subtract(const Duration(hours: 3))),
      ]);
      store.storeBody(const MessageRef('a1', 'Sent', 1), Uint8List.fromList([1]),
          preview: '', searchText: '', asksQuestion: MailClassifier.asksQuestion('Ist der 12. Juni frei?'));
      store.storeBody(const MessageRef('a1', 'Sent', 2), Uint8List.fromList([1]),
          preview: '', searchText: '',
          asksQuestion: MailClassifier.asksQuestion('Danke!\n\nAm 1.10.2026 um 10:00 schrieb Anna:\n> Passt das?'));

      List<String?> ids() => store.awaitingReplies().map((a) => a.message.messageId).toList();
      expect(ids(), ['<q1@me>', '<q3@me>'], reason: '"Danke!" fragt nichts, <fresh> ist zu jung');
      expect(store.awaitingReplies().first.days, 4);

      // Kunde antwortet → erledigt, auch wenn die Antwort später archiviert wird.
      store.upsertMessages([msg(20, from: 'kunde@firma.at', inReplyTo: '<q1@me>')]);
      store.deleteMessages('a1', 'INBOX', [20]);
      expect(ids(), ['<q3@me>']);

      store.dismissAwaiting('<q3@me>');
      expect(ids(), isEmpty);
    });

    test('„Hat sich erledigt“ bleibt: andere Schreibweise der ID und Nachfassen im selben Verlauf', () {
      final store = newStore();
      final old = DateTime.now().subtract(const Duration(days: 4));
      store.upsertMessages([msg(1, folder: 'Sent', from: me.email, to: ['kunde@firma.at'], messageId: '<Q1@Me>', date: old)]);
      List<String?> ids() => store.awaitingReplies().map((a) => a.message.messageId).toList();
      expect(ids(), ['<Q1@Me>']);
      store.dismissAwaiting('q1@me');
      expect(ids(), isEmpty, reason: 'ohne <> und in Kleinbuchstaben gespeichert');
      // eigene Nachfass-Mail im selben Verlauf zählt ebenfalls als erledigt
      store.upsertMessages([msg(2, folder: 'Sent', from: me.email, to: ['kunde@firma.at'], messageId: '<f1@me>', inReplyTo: '<Q1@Me>', date: old)]);
      expect(ids(), isEmpty);
    });

    test('Nur eigener Text zählt', () {
      expect(MailClassifier.asksQuestion('Gerne!\n-- \nWie geht\'s?'), isFalse);
      expect(MailClassifier.asksQuestion('Passt 18 Uhr?\n\n> Wann?'), isTrue);
      expect(MailClassifier.ownText('Hi\n> zitat\nOn Mon, 1 Oct 2026 Bob wrote:\nalt'), 'Hi');
    });
  });

  group('Sprache', () {
    test('Englisch: Bereiche, Später, Antwort-Betreff und Zitat', () {
      CoreText.current = CoreText.forLanguage('en-GB');
      try {
        expect(MailCategory.people.label, 'People');
        expect(SnoozePreset.presets(DateTime(2026, 10, 30, 13)).first.label, 'This evening');
        expect(Extension.ai.label, 'AI Assistant');
        final o = MessageSummary(
            accountId: 'a1', folderPath: 'INBOX', uid: 1, subject: 'Booking', from: const Address('k@x.at', 'Kim'),
            to: const [Address('daniel@danielpainter.at')], date: DateTime(2026, 10, 30, 14, 5));
        final c = MessageContent(summary: o, plainText: 'Is June 12 free?', html: null, attachments: const [], replyTo: const []);
        final p = MessageComposer.prefill(mode: ComposeMode.reply, account: me, original: o, content: c);
        expect(p.subject, 'Re: Booking');
        expect(p.quote, contains('On 30 Oct 2026 at 14:05, "Kim" <k@x.at> wrote:'));
        expect(MessageComposer.prefill(mode: ComposeMode.reply, account: me,
            original: o.copyWith(), content: c).subject, 'Re: Booking');
        expect(AppearanceSettings.palettes['wald']!.$1, 'Forest');
      } finally {
        CoreText.current = CoreText.forLanguage('de');
      }
      expect(MailCategory.people.label, 'Personen');
    });
  });

  test('Anbieter: an der Adresse erkennen, Konto mit Vorlage', () {
    expect(MailProvider.forEmail('max@gmx.at')!.id, 'gmx');
    expect(MailProvider.forEmail('Max@Hotmail.com')!.login, ProviderLogin.oauthOnly);
    expect(MailProvider.forEmail('max@eigene-domain.at'), isNull);
    final a = MailProvider.byId('gmx')!.accountFor(id: 'x', email: 'max@gmx.at', displayName: 'Max', protocol: IncomingProtocol.pop3);
    expect(a.isPop, isTrue);
    expect(a.incoming.host, 'pop.gmx.net');
    expect(a.smtp.host, 'mail.gmx.net');
    expect(a.provider, 'gmx');
    expect(MailProvider.byId('icloud')!.supportsPop, isFalse);
  });
}
