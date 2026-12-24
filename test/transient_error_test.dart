import 'package:angaro/services/errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('getrennte Verbindung der Überwachung wird nicht gemeldet', () {
    expect(isTransientNetworkError(StateError('connection lost: SocketException: Bad file descriptor (OS Error: Bad file descriptor, errno = 9)')), isTrue);
    expect(isTransientNetworkError(StateError('connection lost')), isTrue);
    expect(isTransientNetworkError(StateError('No element')), isFalse);
    expect(isTransientNetworkError(StateError('timeout')), isTrue);
    expect(isTransientNetworkError(ArgumentError('x')), isFalse);
  });
}
