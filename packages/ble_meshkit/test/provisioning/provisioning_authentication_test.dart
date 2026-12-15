import 'package:ble_meshkit/src/provisioning/provisioning_authentication.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_method.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProvisioningAuthentication', () {
    test('Start PDU fields per method', () {
      final staticOob = StaticOobAuthentication(List<int>.filled(16, 1));
      final output = OutputOobAuthentication(
        action: OutputOOBAction.outputNumeric,
        size: 6,
        readValue: (_, _) async => '1',
      );
      final input = InputOobAuthentication(action: InputOOBAction.twist, size: 2, showValue: (_, _) {});

      const noOob = NoOobAuthentication();

      expect([noOob.method.value, noOob.actionValue, noOob.size], [0, 0, 0]);
      expect([staticOob.method.value, staticOob.actionValue, staticOob.size], [1, 0, 0]);
      expect([output.method.value, output.actionValue, output.size], [2, 3, 6]);
      expect([input.method.value, input.actionValue, input.size], [3, 1, 2]);
    });

    test('a static OOB value has 1 to 32 bytes and becomes an AuthValue of the algorithm length', () {
      const cmac = AlgorithmType.btmEcdhP256CmacAes128AesCcm;
      const hmac = AlgorithmType.btmEcdhP256HmacSha256AesCcm;
      final short = StaticOobAuthentication([0x12, 0x34, 0x56]);
      final full = StaticOobAuthentication(List<int>.generate(32, (i) => i));

      expect(() => StaticOobAuthentication([]), throwsArgumentError);
      expect(() => StaticOobAuthentication(List<int>.filled(33, 1)), throwsArgumentError);
      expect(short.authValueFor(cmac), [0x12, 0x34, 0x56, ...List<int>.filled(13, 0)]);
      expect(short.authValueFor(hmac), [0x12, 0x34, 0x56, ...List<int>.filled(29, 0)]);
      expect(full.authValueFor(cmac), List<int>.generate(16, (i) => i));
      expect(full.authValueFor(hmac), List<int>.generate(32, (i) => i));
    });

    test('an output OOB entry is checked against the action and size', () {
      final numeric = OutputOobAuthentication(
        action: OutputOOBAction.outputNumeric,
        size: 4,
        readValue: (_, _) async => '',
      );
      final alphanumeric = OutputOobAuthentication(
        action: OutputOOBAction.outputAlphaNumeric,
        size: 4,
        readValue: (_, _) async => '',
      );

      const cmac = AlgorithmType.btmEcdhP256CmacAes128AesCcm;
      const hmac = AlgorithmType.btmEcdhP256HmacSha256AesCcm;

      expect(numeric.authValueOf('0042', cmac), [...List<int>.filled(15, 0), 42]);
      expect(numeric.authValueOf('0042', hmac), [...List<int>.filled(31, 0), 42]);
      expect(() => numeric.authValueOf('', cmac), throwsFormatException);
      expect(() => numeric.authValueOf('12345', cmac), throwsFormatException);
      expect(() => numeric.authValueOf('-1', cmac), throwsFormatException);
      expect(alphanumeric.authValueOf('AB', cmac), [0x41, 0x42, ...List<int>.filled(14, 0)]);
      expect(alphanumeric.authValueOf('AB', hmac), [0x41, 0x42, ...List<int>.filled(30, 0)]);
      expect(() => alphanumeric.authValueOf('ÄB', cmac), throwsFormatException);
      expect(
        () => alphanumeric.authValueOf('ab', cmac),
        throwsFormatException,
        reason: 'devices output uppercase letters',
      );
    });

    test('a device public key from outside the mesh must have 64 bytes', () {
      expect(() => ProvisioningMethod(devicePublicKey: List<int>.filled(63, 1)), throwsArgumentError);
      expect(ProvisioningMethod(devicePublicKey: List<int>.filled(64, 1)).usesPublicKeyOob, isTrue);
      expect(ProvisioningMethod().usesPublicKeyOob, isFalse);
    });
  });
}
