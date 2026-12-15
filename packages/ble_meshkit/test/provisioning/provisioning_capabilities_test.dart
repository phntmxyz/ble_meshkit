import 'dart:typed_data';

import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ProvisioningCapabilities parse(List<int> bytes) => ProvisioningCapabilities(Uint8List.fromList(bytes));

  test('a device without OOB support offers No OOB only', () {
    final capabilities = parse([1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);

    expect(capabilities.availableOOBTypes, [AuthenticationOOBMethod.noOob]);
    expect(capabilities.isPublicKeyOobSupported, isFalse);
    expect(capabilities.staticOOBInformationAvailable, isFalse);
    expect(capabilities.isOobAuthenticationRequired, isFalse);
  });

  test('the OOB fields list every method and action the device offers', () {
    final capabilities = parse([
      2, // Number of elements
      0x00, 0x01, // Algorithms
      0x01, // Public Key Type: OOB public key available
      0x01, // Static OOB Type: static OOB available
      0x04, 0x00, 0x18, // Output OOB: size 4, Output Numeric and Output Alphanumeric
      0x06, 0x00, 0x03, // Input OOB: size 6, Push and Twist
    ]);

    expect(capabilities.isPublicKeyOobSupported, isTrue);
    expect(capabilities.availableOOBTypes, [
      AuthenticationOOBMethod.noOob,
      AuthenticationOOBMethod.staticOob,
      AuthenticationOOBMethod.outputOob,
      AuthenticationOOBMethod.inputOob,
    ]);
    expect(capabilities.outputOOBSize, 4);
    expect(capabilities.supportedOutputOOBActions, [OutputOOBAction.outputNumeric, OutputOOBAction.outputAlphaNumeric]);
    expect(capabilities.inputOOBSize, 6);
    expect(capabilities.supportedInputOOBActions, [InputOOBAction.push, InputOOBAction.twist]);
  });

  test('a device that only accepts OOB authentication does not offer No OOB', () {
    // Static OOB Type 0x03: static OOB available and only OOB authenticated provisioning (Mesh 1.1).
    final capabilities = parse([1, 0, 1, 0, 0x03, 0, 0, 0, 0, 0, 0]);

    expect(capabilities.staticOOBInformationAvailable, isTrue);
    expect(capabilities.isOobAuthenticationRequired, isTrue);
    expect(capabilities.availableOOBTypes, [AuthenticationOOBMethod.staticOob]);
  });

  test('only the bits of the static OOB and public key types count', () {
    final capabilities = parse([1, 0, 1, 0xfe, 0x02, 0, 0, 0, 0, 0, 0]);

    expect(capabilities.isPublicKeyOobSupported, isFalse);
    expect(capabilities.staticOOBInformationAvailable, isFalse);
    expect(capabilities.isOobAuthenticationRequired, isTrue);
  });

  test('the algorithms field lists both algorithms, from the weakest to the strongest', () {
    final both = parse([1, 0, 0x03, 0, 0, 0, 0, 0, 0, 0, 0]);
    final cmacOnly = parse([1, 0, 0x01, 0, 0, 0, 0, 0, 0, 0, 0]);
    final reservedOnly = parse([1, 0, 0x04, 0, 0, 0, 0, 0, 0, 0, 0]);

    expect(both.supportedAlgorithmTypes, [
      AlgorithmType.btmEcdhP256CmacAes128AesCcm,
      AlgorithmType.btmEcdhP256HmacSha256AesCcm,
    ]);
    expect(AlgorithmType.strongestOf(both.supportedAlgorithmTypes), AlgorithmType.btmEcdhP256HmacSha256AesCcm);
    expect(AlgorithmType.strongestOf(cmacOnly.supportedAlgorithmTypes), AlgorithmType.btmEcdhP256CmacAes128AesCcm);
    expect(AlgorithmType.strongestOf(reservedOnly.supportedAlgorithmTypes), isNull);
  });

  test('the Start PDU values and AuthValue lengths of the algorithms (MshPRT v1.1, tables 5.29 and 5.21)', () {
    expect(AlgorithmType.btmEcdhP256CmacAes128AesCcm.value, 0x00);
    expect(AlgorithmType.btmEcdhP256CmacAes128AesCcm.authValueLength, 16);
    expect(AlgorithmType.btmEcdhP256HmacSha256AesCcm.value, 0x01);
    expect(AlgorithmType.btmEcdhP256HmacSha256AesCcm.authValueLength, 32);
  });
}
