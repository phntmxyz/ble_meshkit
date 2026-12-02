import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const key = [0x7d, 0xd7, 0x36, 0x4c];

  test('a debug build logs the bytes of a key', () {
    expect(describeSecret(key), '7d d7 36 4c');
  });

  test('a build that must not reveal keys logs only their length', () {
    final described = describeSecret(key, reveal: false);

    expect(described, '<redacted, 4 bytes>');
    expect(described, isNot(contains('7d')));
  });

  test('a missing key is logged as null in every build', () {
    expect(describeSecret(null), 'null');
    expect(describeSecret(null, reveal: false), 'null');
  });
}
