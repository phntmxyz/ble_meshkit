import 'package:ble_meshkit/src/provisioning/auth_value.dart';
import 'package:flutter_test/flutter_test.dart';

/// The expected bytes are the examples of MshPRT v1.1, section 5.4.2.4.1: 16 bytes for the
/// BTM_ECDH_P256_CMAC_AES128_AES_CCM algorithm, 32 bytes for BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
void main() {
  group('AuthValue', () {
    test('No OOB is the number 0', () {
      expect(AuthValue.none(length: 16), List<int>.filled(16, 0));
      expect(AuthValue.none(length: 32), List<int>.filled(32, 0));
      expect(AuthValue.numeric(BigInt.zero, length: 16), AuthValue.none(length: 16));
    });

    test('a number is an unsigned integer of the AuthValue length, big endian', () {
      // Blink with an output of 5.
      expect(AuthValue.numeric(BigInt.from(5), length: 16), [...List<int>.filled(15, 0), 0x05]);
      // Output Numeric with the displayed number 019655.
      expect(AuthValue.numeric(BigInt.parse('019655'), length: 16), [...List<int>.filled(14, 0), 0x4c, 0xc7]);
      expect(AuthValue.numeric(BigInt.parse('019655'), length: 32), [...List<int>.filled(30, 0), 0x4c, 0xc7]);
    });

    test('the largest unsigned number of the length fits, a larger or negative one does not', () {
      final largest = BigInt.two.pow(128) - BigInt.one;

      expect(AuthValue.numeric(largest, length: 16), List<int>.filled(16, 0xff));
      expect(() => AuthValue.numeric(largest + BigInt.one, length: 16), throwsArgumentError);
      expect(AuthValue.numeric(largest + BigInt.one, length: 32), [
        ...List<int>.filled(15, 0),
        1,
        ...List.filled(16, 0),
      ]);
      expect(() => AuthValue.numeric(BigInt.from(-1), length: 16), throwsArgumentError);
    });

    test('binary data is padded with zeros on the right', () {
      expect(AuthValue.binary([0x12, 0x34, 0x56], length: 16), [0x12, 0x34, 0x56, ...List<int>.filled(13, 0)]);
      expect(AuthValue.binary([0x78, 0x9a, 0xbc, 0xde], length: 32), [0x78, 0x9a, 0xbc, 0xde, ...List.filled(28, 0)]);
    });

    test('binary data longer than the AuthValue is cut after its length', () {
      expect(AuthValue.binary(List<int>.generate(20, (i) => i), length: 16), List<int>.generate(16, (i) => i));
    });

    test('an alphanumeric value is its ASCII codes as binary data', () {
      // Output Alphanumeric with the displayed string 123ABC.
      expect(AuthValue.alphanumeric('123ABC', length: 16), [0x31, 0x32, 0x33, 0x41, 0x42, 0x43, ...List.filled(10, 0)]);
    });

    test('an alphanumeric value outside ASCII is rejected', () {
      expect(() => AuthValue.alphanumeric('Ä', length: 16), throwsArgumentError);
    });

    test('a random number has at most the given digits and is never zero', () {
      final values = List.generate(500, (_) => AuthValue.randomNumeric(1));

      expect(values.every((value) => value >= BigInt.one && value <= BigInt.from(9)), isTrue);
      expect(values.toSet(), hasLength(9), reason: '500 draws from 1 to 9 hit every value');
      expect(AuthValue.randomNumeric(8) < BigInt.from(100000000), isTrue);
      expect(() => AuthValue.randomNumeric(0), throwsArgumentError);
    });

    test('a random alphanumeric value has the given length and only digits and capital letters', () {
      final value = AuthValue.randomAlphanumeric(8);

      expect(value, matches(RegExp(r'^[0-9A-Z]{8}$')));
      expect(() => AuthValue.randomAlphanumeric(0), throwsArgumentError);
    });
  });
}
