// Test vectors from the Bluetooth Mesh specification (Page 861 Chapter 8.17.1)

// BTM_ECDH_P256_CMAC_AES128_AES_CCM algorithm
// The following sample data shows a provisioning security functions computation when the Algorithm field
// is BTM_ECDH_P256_CMAC_AES128_AES_CCM.
// ProvisioningInvite : 00
// ProvisioningCapabilities : 0100010000000000000000
// ProvisioningStart : 0000000000
// PublicKeyProvisionerX : 2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd
// PublicKeyProvisionerY : 919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f
// PrivateKeyProvisioner : 06a516693c9aa31a6084545d0c5db641b48572b97203ddffb7ac73f7d0457663

// PublicKeyDeviceX : f465e43ff23d3f1b9dc7dfc04da8758184dbc966204796eccf0d6cf5e16500cc
// PublicKeyDeviceY : 0201d048bcbbd899eeefc424164e33c201c2b010ca6b4d43a8a155cad8ecb279
// PrivateKeyDevice : 529aa0670d72cd6497502ed473502b037e8803b5c60829a5a3caa219505530ba
// ECDHSecret : ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69

// ConfirmationInputs : 00010001000000000000000000000000002c31a47b5779809ef44cb5eaaf5c3e
// 43d5f8faad4a8794cb987e9b03745c78dd919512183898dfbecd52e2408e4387
// 1fd021109117bd3ed4eaf8437743715d4ff465e43ff23d3f1b9dc7dfc04da875
// 8184dbc966204796eccf0d6cf5e16500cc0201d048bcbbd899eeefc424164e33
// c201c2b010ca6b4d43a8a155cad8ecb279
// S1 M : 00010001000000000000000000000000002c31a47b5779809ef44cb5eaaf5c3e
// 43d5f8faad4a8794cb987e9b03745c78dd919512183898dfbecd52e2408e4387
// 1fd021109117bd3ed4eaf8437743715d4ff465e43ff23d3f1b9dc7dfc04da875
// 8184dbc966204796eccf0d6cf5e16500cc0201d048bcbbd899eeefc424164e33
// c201c2b010ca6b4d43a8a155cad8ecb279
// S1 ZERO : 00000000000000000000000000000000
// ConfirmationSalt : 5faabe187337c71cc6c973369dcaa79a
// K1 N : ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69
// K1 SALT : 5faabe187337c71cc6c973369dcaa79a
// K1 T : ace84c6f002e0b4c23467e75687bae8f
// K1 P : 7072636b
// ConfirmationKey : e31fe046c68ec339c425fc6629f0336f
// AuthValue : 00000000000000000000000000000000
// RandomProvisioner : 8b19ac31d58b124c946209b5db1021b9
// ConfirmationProvisionerInput:8b19ac31d58b124c946209b5db1021b900000000000000000000000000000000
// ConfirmationProvisioner : b38a114dfdca1fe153bd2c1e0dc46ac2

// RandomDevice : 55a2a2bca04cd32ff6f346bd0a0c1a3a
// ConfirmationDeviceInput : 55a2a2bca04cd32ff6f346bd0a0c1a3a00000000000000000000000000000000
// ConfirmationDevice : eeba521c196b52cc2e37aa40329f554e
// ProvisioningSaltInput : 5faabe187337c71cc6c973369dcaa79a8b19ac31d58b124c946209b5db1021b9
// 55a2a2bca04cd32ff6f346bd0a0c1a3a
// S1 M : 5faabe187337c71cc6c973369dcaa79a8b19ac31d58b124c946209b5db1021b9
// 55a2a2bca04cd32ff6f346bd0a0c1a3a
// S1 ZERO : 00000000000000000000000000000000
// K1 N : ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69
// K1 SALT : a21c7d45f201cf9489a2fb57145015b4
// K1 T : 97f950b2d08dd315f96ed3e3b7f25a90
// K1 P : 7072736b
// SessionKey : c80253af86b33dfa450bbdb2a191fea3
// K1 N : ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69
// K1 SALT : a21c7d45f201cf9489a2fb57145015b4
// K1 T : 97f950b2d08dd315f96ed3e3b7f25a90
// K1 P : 7072736e
// SessionNonceFull : c5e02eda7ddbe78b5f62b81d6847487e
// SessionNonce : da7ddbe78b5f62b81d6847487e
// NetworkKey : efb2255e6422d330088e09bb015ed707
// NetKeyIndex : 0567
// Flags : 00
// IVindex : 01020304
// UnicastAddress : 0b0c
// Data : efb2255e6422d330088e09bb015ed707056700010203040b0c
// DataEncrypted : d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec29
// DataMIC : 73e0ec50783b10c7
// K1 N : ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69
// K1 SALT : a21c7d45f201cf9489a2fb57145015b4
// K1 T : 97f950b2d08dd315f96ed3e3b7f25a90
// K1 P : 7072646b
// DeviceKey : 0520adad5e0142aa3e325087b4ec16d8

import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Test vectors from the Bluetooth Mesh specification
  // Provisioning PDUs
  final provisioningInvite = HexUtils.fromHex('00');
  final provisioningCapabilities = HexUtils.fromHex('0100010000000000000000');
  final provisioningStart = HexUtils.fromHex('0000000000');

  // Private keys
  final privateKeyProvisioner = HexUtils.fromHex('06a516693c9aa31a6084545d0c5db641b48572b97203ddffb7ac73f7d0457663');

  // Public keys
  final publicKeyProvisionerX = HexUtils.fromHex('2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd');
  final publicKeyProvisionerY = HexUtils.fromHex('919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f');
  final publicKeyProvisioner = [...publicKeyProvisionerX, ...publicKeyProvisionerY];

  final publicKeyDeviceX = HexUtils.fromHex('f465e43ff23d3f1b9dc7dfc04da8758184dbc966204796eccf0d6cf5e16500cc');
  final publicKeyDeviceY = HexUtils.fromHex('0201d048bcbbd899eeefc424164e33c201c2b010ca6b4d43a8a155cad8ecb279');
  final publicKeyDevice = [...publicKeyDeviceX, ...publicKeyDeviceY];

  // ECDH Shared Secret
  final n = HexUtils.fromHex('ab85843a2f6d883f62e5684b38e307335fe6e1945ecd19604105c6f23221eb69');

  // Random values
  final randomProvisioner = HexUtils.fromHex('8b19ac31d58b124c946209b5db1021b9');
  final randomDevice = HexUtils.fromHex('55a2a2bca04cd32ff6f346bd0a0c1a3a');

  // Expected values
  final expectedConfirmationProvisioner = HexUtils.fromHex('b38a114dfdca1fe153bd2c1e0dc46ac2');
  final expectedConfirmationDevice = HexUtils.fromHex('eeba521c196b52cc2e37aa40329f554e');
  final expectedSessionKey = HexUtils.fromHex('c80253af86b33dfa450bbdb2a191fea3');
  final expectedSessionNonce = HexUtils.fromHex('da7ddbe78b5f62b81d6847487e');
  group('ECDH function tests', () {
    late ECDHHelper ecdhHelper;

    setUp(() {
      ecdhHelper = ECDHHelper.instance();
      ecdhHelper.generateKeysFromBytes(publicKeyProvisioner, privateKeyProvisioner);
      ecdhHelper.devicePublicKey = publicKeyDevice;
    });

    test('shared secret', () {
      final sharedSecret = ecdhHelper.sharedSecret();
      expect(sharedSecret, n);
    });

    test('generate session key', () {
      ecdhHelper.deviceRandom = randomDevice;
      ecdhHelper.provisionerRandom = randomProvisioner;
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      final sessionKey = ecdhHelper.calculateSessionKey();
      expect(sessionKey, expectedSessionKey);
    });

    test('generate session nonce', () {
      ecdhHelper.deviceRandom = randomDevice;
      ecdhHelper.provisionerRandom = randomProvisioner;
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      final sessionNonce = ecdhHelper.calculateSessionNonce();
      expect(sessionNonce, expectedSessionNonce);
    });

    test('encrypt data', () {
      ecdhHelper.devicePublicKey = publicKeyDevice;
      ecdhHelper.deviceRandom = randomDevice;
      ecdhHelper.provisionerRandom = randomProvisioner;
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      final data = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c');
      final expectedEncryptedData = HexUtils.fromHex('d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec29');
      final expectedMic = HexUtils.fromHex('73e0ec50783b10c7');

      final encrypted = ecdhHelper.encryptData(data);
      expect(encrypted, [...expectedEncryptedData, ...expectedMic]);
    });

    test('decrypt data', () {
      ecdhHelper.devicePublicKey = publicKeyDevice;
      ecdhHelper.deviceRandom = randomDevice;
      ecdhHelper.provisionerRandom = randomProvisioner;
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      final plainData = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c');
      final encrypted = HexUtils.fromHex('d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec2973e0ec50783b10c7');
      final decrypted = ecdhHelper.decryptData(encrypted);
      expect(decrypted, plainData);
    });

    test('should calculate confirmation value correctly', () {
      // Store PDU values
      ecdhHelper.deviceRandom = randomDevice;
      ecdhHelper.provisionerRandom = randomProvisioner;
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      // Test provisioner confirmation calculation
      final provisionerConfirmation = ecdhHelper.calculateConfirmation(forProvisioner: true);
      expect(HexUtils.toHex(provisionerConfirmation), HexUtils.toHex(expectedConfirmationProvisioner));

      // Test device confirmation calculation
      final deviceConfirmation = ecdhHelper.calculateConfirmation(forProvisioner: false);
      expect(HexUtils.toHex(deviceConfirmation), HexUtils.toHex(expectedConfirmationDevice));
    });

    test('should throw error when PDU values are missing', () {
      // Create a new helper without storing PDU values
      final newHelper = ECDHHelper.newInstance();

      // Expect an error when calculating confirmation without PDU values
      expect(
        () => newHelper.calculateConfirmation(forProvisioner: true),
        throwsA(isA<String>()),
        reason: 'Should throw error when PDU values are missing',
      );
    });

    test('should throw error when device public key has invalid length', () {
      // Store PDU values
      ecdhHelper.invitePdu = provisioningInvite;
      ecdhHelper.capabilitiesPdu = provisioningCapabilities;
      ecdhHelper.startPdu = provisioningStart;

      // Create invalid public key (wrong length)
      final invalidPublicKey = publicKeyDevice.sublist(0, 32); // Only X coordinate
      ecdhHelper.devicePublicKey = invalidPublicKey;
      ecdhHelper.provisionerRandom = randomProvisioner;

      // Expect an error when calculating confirmation with invalid public key
      expect(
        () => ecdhHelper.calculateConfirmation(forProvisioner: true),
        throwsA(isA<String>()),
        reason: 'Should throw error when device public key has invalid length',
      );
    });

    test('should generate random values of correct length', () {
      // Test random generation
      final random16 = ECDHHelper.generateRandom(16);
      expect(random16.length, 16, reason: 'Random value should be 16 bytes');

      final random32 = ECDHHelper.generateRandom(32);
      expect(random32.length, 32, reason: 'Random value should be 32 bytes');
    });

    test('generate security material from network key', () {
      final generatedNetworkKey = ECDHHelper.generateNetworkKey();
      final networkKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');

      expect(generatedNetworkKey.length, networkKey.length);

      final expectedNId = HexUtils.fromHex('68');
      final expectedEnctyptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
      final expectedPrivacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');

      final material = CryptoFunctions.securityMaterialFromNetworkKey(networkKey);
      expect(material.nid, expectedNId);
      expect(material.encryptionKey, expectedEnctyptionKey);
      expect(material.privacyKey, expectedPrivacyKey);
    });
  });

  /// Helper with the provisioner keys, PDUs, AuthValue and randoms of MshPRT v1.1, section 8.17.2.
  ECDHHelper hmacSample() {
    return ECDHHelper.newInstance()
      ..generateKeysFromBytes(publicKeyProvisioner, privateKeyProvisioner)
      ..devicePublicKey = publicKeyDevice
      ..invitePdu = HexUtils.fromHex('00')
      ..capabilitiesPdu = HexUtils.fromHex('0100030001000000000000')
      // BTM_ECDH_P256_HMAC_SHA256_AES_CCM with static OOB.
      ..startPdu = HexUtils.fromHex('0100010000')
      ..authValue = HexUtils.fromHex('906d73a3c7a7cb3ff730dca68a46b9c18d673f50e078202311473ebbe253669f')
      ..provisionerRandom = HexUtils.fromHex('36f968b94a13000e64b223576390db6bcc6d62f02617c369ee3f5b3e89df7e1f')
      ..deviceRandom = HexUtils.fromHex('5b9b1fc6a64b2de8bece53187ee989c6566db1fc7dc8580a73dafdd6211d56a5');
  }

  group('BTM_ECDH_P256_HMAC_SHA256_AES_CCM with the sample data of MshPRT v1.1, section 8.17.2', () {
    test('confirmations', () {
      final ecdhHelper = hmacSample();
      expect(
        ecdhHelper.calculateConfirmation(forProvisioner: true),
        HexUtils.fromHex('c99b54617ae646f5f32cf7e1ea6fcc49fd69066078eba9580fa6c7031833e6c8'),
      );
      expect(
        ecdhHelper.calculateConfirmation(forProvisioner: false),
        HexUtils.fromHex('56e3722d291373d38c995d6f942c02928c96abb015c233557d7974b6e2df662b'),
      );
    });

    test('session key, session nonce and device key', () {
      final ecdhHelper = hmacSample();
      expect(ecdhHelper.calculateSessionKey(), HexUtils.fromHex('df4a494da3d45405e402f1d6a6cea338'));
      expect(ecdhHelper.calculateSessionNonce(), HexUtils.fromHex('11b987db2ae41fbb9e96b80446'));
      expect(ecdhHelper.generateDeviceKey(), HexUtils.fromHex('2770852a737cf05d8813768f22af3a2d'));
    });

    test('encrypted provisioning data', () {
      final ecdhHelper = hmacSample();
      final data = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c');

      expect(
        ecdhHelper.encryptData(data),
        HexUtils.fromHex('f9df98cbb736be1f600659ac4c37821a82db31e410a03de7693a2a0428fbdaf321'),
      );
    });

    test('an AuthValue of the CMAC length is rejected', () {
      final ecdhHelper = hmacSample();
      ecdhHelper.authValue = List<int>.filled(16, 0);

      expect(() => ecdhHelper.calculateConfirmation(forProvisioner: true), throwsA(isA<String>()));
    });
  });
}
