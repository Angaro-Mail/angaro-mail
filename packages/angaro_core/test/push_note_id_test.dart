import 'package:angaro_core/angaro_core.dart';
import 'package:test/test.dart';

void main() {
  test('pushNoteId stimmt mit dem Push-Server überein (noteId in push/src/fcm.ts)', () {
    expect(pushNoteId('acc_anna', 42), 2120994811);
    expect(pushNoteId('acc_anna', 43), isNot(2120994811));
    expect(pushNoteId('x', 1), inInclusiveRange(0, 0x7fffffff));
  });

  test('Store meldet gelöschte und gelesene Mails zum Zurückziehen', () {
    final store = MailStore.inMemory();
    final got = <List<MessageRef>>[];
    store.retracted.listen(got.add);
    store.deleteMessages('a', 'INBOX', [5, 6]);
    store.setFlags(const MessageRef('a', 'INBOX', 7), seen: true);
    store.setFlags(const MessageRef('a', 'INBOX', 8), flagged: true);
    return Future<void>.delayed(Duration.zero, () {
      expect(got.length, 2);
      expect(got[0].map((r) => r.uid), [5, 6]);
      expect(got[1].single.uid, 7);
    });
  });
}
