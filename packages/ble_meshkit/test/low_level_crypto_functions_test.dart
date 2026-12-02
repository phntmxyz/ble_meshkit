// Test vectors from the Bluetooth Mesh specification (Page 861 Chapter 8.17.1)

import 'dart:convert';

import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('s1 - simple', () {
    final testS1 = CryptoFunctions.s1(utf8.encode('test'));
    final expectedTestS1 = HexUtils.fromHex('b73cefbd641ef2ea598c2b6efb62f79c');
    expect(testS1, expectedTestS1);
  });

  test('s1 - complex', () {
    // Test vectors from the Bluetooth Mesh specification (Page 664 Chapter 8.1.2)
    final provisioningInvite = HexUtils.fromHex('00');
    final provisioningCapabilities = HexUtils.fromHex('0100010000000000000000');
    final provisioningStart = HexUtils.fromHex('0000000000');
    // Public keys
    final publicKeyProvisionerX = HexUtils.fromHex('2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd');
    final publicKeyProvisionerY = HexUtils.fromHex('919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f');
    final publicKeyProvisioner = [...publicKeyProvisionerX, ...publicKeyProvisionerY];

    final publicKeyDeviceX = HexUtils.fromHex('f465e43ff23d3f1b9dc7dfc04da8758184dbc966204796eccf0d6cf5e16500cc');
    final publicKeyDeviceY = HexUtils.fromHex('0201d048bcbbd899eeefc424164e33c201c2b010ca6b4d43a8a155cad8ecb279');
    final publicKeyDevice = [...publicKeyDeviceX, ...publicKeyDeviceY];

    final expectedConfirmationSalt = HexUtils.fromHex('5faabe187337c71cc6c973369dcaa79a');

    final confirmationInputs = [
      ...provisioningInvite,
      ...provisioningCapabilities,
      ...provisioningStart,
      ...publicKeyProvisioner,
      ...publicKeyDevice,
    ];

    final s1 = CryptoFunctions.s1(confirmationInputs);
    expect(s1, expectedConfirmationSalt);
  });

  test('k1 - confirmation key', () {
    // Test vectors from the Bluetooth Mesh specification (Page 664 Chapter 8.1.2)
    final n = HexUtils.fromHex('3216d1509884b533248541792b877f98');
    final salt = HexUtils.fromHex('2ba14ffa0df84a2831938d57d276cab4');
    final p = HexUtils.fromHex('5a09d60797eeb4478aada59db3352a0d');
    final expectedK1 = HexUtils.fromHex('f6ed15a8934afbe7d83e8dcb57fcf5d7');

    final k1 = CryptoFunctions.k1(n, salt, p);
    expect(k1, expectedK1);
  });

  test('k2', () {
    final n = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
    final p = HexUtils.fromHex('00');

    final nId = HexUtils.fromHex('68');
    final enctyptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
    final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');

    final k2 = CryptoFunctions.k2(n, p);
    expect(k2, [...nId, ...enctyptionKey, ...privacyKey]);
  });

  test('k3', () {
    final n0 = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
    final expectedK3 = HexUtils.fromHex('3ecaff672f673370');

    final k3 = CryptoFunctions.k3(n0);
    expect(k3, expectedK3);
  });

  test('k4', () {
    final n0 = HexUtils.fromHex('3216d1509884b533248541792b877f98');
    const expectedAid = 0x38;

    final k4 = CryptoFunctions.k4(n0);
    expect(k4, expectedAid);
  });

  test('aesCmac - confirmation provisioner (NO OOB)', () {
    final random = HexUtils.fromHex('8b19ac31d58b124c946209b5db1021b9');
    final authValue = List<int>.filled(16, 0); // NO OOB
    final dataToConfirm = [...random, ...authValue];
    final key = HexUtils.fromHex('e31fe046c68ec339c425fc6629f0336f');
    final expectedConfirmation = HexUtils.fromHex('b38a114dfdca1fe153bd2c1e0dc46ac2');

    final aesCmac = CryptoFunctions.aesCmac(key, dataToConfirm);
    expect(aesCmac, expectedConfirmation);
  });

  test('aesEcb - obfuscation with privacy key', () {
    final privacyKey = HexUtils.fromHex('f695fcce709ccface4d8b7a1e6e39d25');
    final data = HexUtils.fromHex('0000000000123456788b8c28512e792d');
    final expectedEncryptedData = HexUtils.fromHex('b86bd60ffbba6ca41e7109226f247a16');

    final encryptedData = CryptoFunctions.aesEcb(privacyKey, data);
    expect(encryptedData, expectedEncryptedData);
  });

  test('aesCcmEncrypt', () {
    final key = HexUtils.fromHex('c80253af86b33dfa450bbdb2a191fea3');
    final nonce = HexUtils.fromHex('da7ddbe78b5f62b81d6847487e');
    final data = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c');
    final expectedEncryptedData = HexUtils.fromHex('d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec29');
    final expectedDataMic = HexUtils.fromHex('73e0ec50783b10c7');

    final expectedEncryptedDataWithMic = [...expectedEncryptedData, ...expectedDataMic];

    final encryptedData = CryptoFunctions.aesCcmEncrypt(key, nonce, data);
    expect(encryptedData.toByteString(), expectedEncryptedDataWithMic.toByteString());
  });

  test('aesCcmDecrypt', () {
    final key = HexUtils.fromHex('c80253af86b33dfa450bbdb2a191fea3');
    final nonce = HexUtils.fromHex('da7ddbe78b5f62b81d6847487e');
    final encryptedData = HexUtils.fromHex('d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec29');
    final dataMic = HexUtils.fromHex('73e0ec50783b10c7');
    final encryptedDataWithMic = [...encryptedData, ...dataMic];

    final expectedDecryptedData = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c');

    final decryptedData = CryptoFunctions.aesCcmDecrypt(key, nonce, encryptedDataWithMic);
    expect(decryptedData.toByteString(), expectedDecryptedData.toByteString());
  });
}
