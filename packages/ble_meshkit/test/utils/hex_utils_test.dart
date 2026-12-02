import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromHex parses an even number of digits', () {
    expect(HexUtils.fromHex('0aBC'), [0x0A, 0xBC]);
  });

  test('fromHex pads an odd number of digits with a leading zero', () {
    expect(HexUtils.fromHex('abc'), [0x0A, 0xBC]);
  });
}
