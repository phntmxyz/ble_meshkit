import 'dart:convert';
import 'dart:math';

import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/ecc/ecc_fp.dart' as fp;
import 'package:pointycastle/export.dart';

/// Helper class for ECDH operations used in BLE Mesh provisioning
/// BTM_ECDH_P256_CMAC_AES128_AES_CCM
/// BTM_ECDH_P256_HMAC_SHA256_AES_CCM
class ECDHHelper {
  /// Returns the shared helper, which is created on the first call.
  ///
  /// The provisioning state (PDUs, randoms, device public key) lives in this instance, so it is reused until
  /// [ECDHHelper.newInstance] drops it.
  factory ECDHHelper.instance() => _instance ??= ECDHHelper._();

  /// Drops the shared helper and returns a new, empty one, which is the shared helper from now on.
  factory ECDHHelper.newInstance() {
    _instance = null;
    return ECDHHelper.instance();
  }

  ECDHHelper._();

  /// Value of the Algorithm field of the Provisioning Start PDU for BTM_ECDH_P256_CMAC_AES128_AES_CCM (MshPRT v1.1,
  /// table 5.29).
  static const int cmacAes128AlgorithmValue = 0x00;

  /// Value of the Algorithm field of the Provisioning Start PDU for BTM_ECDH_P256_HMAC_SHA256_AES_CCM (MshPRT v1.1,
  /// table 5.29).
  static const int hmacSha256AlgorithmValue = 0x01;

  static final _secureRandom = FortunaRandom()
    ..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => Random.secure().nextInt(256)))));

  /// Singleton instance of ECDHHelper
  static ECDHHelper? _instance;

  final _logger = meshLogger.child(name: 'ECDHHelper');

  late AsymmetricKeyPair<PublicKey, PrivateKey> _keyPair;

  List<int>? _provisionerPublicKey;

  /// Parameters of the Provisioning Invite PDU, which are part of the confirmation inputs.
  ///
  /// `null` until the Invite is sent.
  List<int>? invitePdu;

  /// Parameters of the Provisioning Capabilities PDU of the device, which are part of the confirmation inputs.
  ///
  /// `null` until the capabilities are received.
  List<int>? capabilitiesPdu;

  /// Parameters of the Provisioning Start PDU, which are part of the confirmation inputs.
  ///
  /// Its first byte, the Algorithm field, selects how the confirmations are calculated.
  /// `null` until the Start PDU is built.
  List<int>? startPdu;

  /// Public key of the device as 64 bytes, the X coordinate followed by the Y coordinate of 32 bytes each.
  ///
  /// `null` until the device sent its Provisioning Public Key PDU.
  List<int>? devicePublicKey;

  /// Random value of the provisioner, which is part of the provisioner confirmation.
  ///
  /// 16 bytes with BTM_ECDH_P256_CMAC_AES128_AES_CCM and 32 bytes with BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
  /// `null` until it is generated.
  List<int>? provisionerRandom;

  /// Random value of the device, which is part of the device confirmation.
  ///
  /// 16 bytes with BTM_ECDH_P256_CMAC_AES128_AES_CCM and 32 bytes with BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
  /// `null` until the device sent its Provisioning Random PDU.
  List<int>? deviceRandom;

  /// AuthValue of the selected authentication method, which is part of both confirmations.
  ///
  /// 16 bytes with BTM_ECDH_P256_CMAC_AES128_AES_CCM and 32 bytes with BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
  /// 16 zero bytes, the AuthValue of No OOB authentication, until the provisioning flow sets it.
  List<int> authValue = List<int>.filled(16, 0);

  final bool _debugPrints = false;

  void _print(dynamic message) {
    if (_debugPrints) {
      _logger.debug('$message');
    }
  }

  /// Generate a new ECDH key pair
  void generateKeys() {
    final keyGen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(ECCurve_prime256v1()), _secureRandom));

    _keyPair = keyGen.generateKeyPair();
    _storePublicKeyBytes();
  }

  /// Set a key pair from raw byte arrays
  /// publicKey should be 64 bytes (X and Y coordinates, 32 bytes each)
  /// privateKey should be 32 bytes (the private key d value)
  @visibleForTesting
  void generateKeysFromBytes(List<int> publicKey, List<int> privateKey) {
    if (kReleaseMode) {
      throw UnimplementedError('setKeyPair is not implemented in release mode');
    }

    if (publicKey.length != 64) {
      throw 'Public key must be 64 bytes (X and Y coordinates, 32 bytes each)';
    }
    if (privateKey.length != 32) {
      throw 'Private key must be 32 bytes';
    }

    final curve = ECCurve_prime256v1();

    // Extract X and Y coordinates from public key
    final xBytes = publicKey.sublist(0, 32);
    final yBytes = publicKey.sublist(32, 64);

    // Convert to BigInt
    final x = _bytesToBigInt(xBytes);
    final y = _bytesToBigInt(yBytes);
    final d = _bytesToBigInt(privateKey);

    // Create point on curve
    final q = curve.curve.createPoint(x, y);

    // Create key pair
    final ecPublicKey = ECPublicKey(q, curve);
    final ecPrivateKey = ECPrivateKey(d, curve);

    _keyPair = AsymmetricKeyPair(ecPublicKey, ecPrivateKey);
    _storePublicKeyBytes();
  }

  /// Store the public key as a byte array (64 bytes - X and Y coordinates)
  void _storePublicKeyBytes() {
    try {
      final publicKey = _keyPair.publicKey as ECPublicKey;
      final q = publicKey.Q!;

      // Get X and Y coordinates (32 bytes each)
      final xBytes = _bigIntToBytes(q.x!.toBigInteger()!, 32);
      final yBytes = _bigIntToBytes(q.y!.toBigInteger()!, 32);

      // Combine X and Y coordinates
      final result = [...xBytes, ...yBytes];

      _print('Public key (${result.length} bytes):');
      _print('  X: ${xBytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join()}');
      _print('  Y: ${yBytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join()}');

      _provisionerPublicKey = result;
    } catch (e) {
      _print('Error getting public key bytes: $e');
      rethrow;
    }
  }

  /// Public key of the provisioner as 64 bytes, the X coordinate followed by the Y coordinate of 32 bytes each.
  ///
  /// Throws when [generateKeys] has not been called.
  List<int> get provisionerPublicKey {
    if (_provisionerPublicKey == null) {
      throw 'Provisioner public key not set';
    }
    return _provisionerPublicKey!;
  }

  /// Calculates the ECDH shared secret (ECDHSecret) of the provisioner private key and the [devicePublicKey].
  ///
  /// Returns 32 bytes. Throws when [devicePublicKey] is not set or is not 64 bytes.
  List<int> sharedSecret() {
    _print('Calculating confirmation value...');
    if (devicePublicKey == null || devicePublicKey!.length != 64) {
      throw 'Device public key not set or is not 64 bytes';
    }

    // Extract X and Y coordinates from device public key
    final xBytes = devicePublicKey!.sublist(0, 32);
    final yBytes = devicePublicKey!.sublist(32, 64);

    // Convert to BigIntegers
    final x = _bytesToBigInt(xBytes);
    final y = _bytesToBigInt(yBytes);

    // Create ECPoint from device public key
    final curve = ECCurve_secp256r1();
    final q = curve.curve.createPoint(x, y);
    final devicePublicKeyEC = ECPublicKey(q, curve);

    // Initialize ECDH key agreement
    final agreement = ECDHBasicAgreement()..init(_keyPair.privateKey as ECPrivateKey);

    // Calculate shared secret
    final sharedSecret = agreement.calculateAgreement(devicePublicKeyEC);
    final ecdhSecret = _bigIntToBytes(sharedSecret, 32);

    _print('ECDH Shared Secret: ${ecdhSecret.toByteString()}');
    return ecdhSecret;
  }

  /// Calculates the confirmation of the provisioner or, without [forProvisioner], of the device (MshPRT v1.1,
  /// section 5.4.2.4.1).
  ///
  /// The Algorithm field of [startPdu] selects the calculation:
  ///
  /// - BTM_ECDH_P256_CMAC_AES128_AES_CCM: Confirmation = AES-CMAC_ConfirmationKey(Random || AuthValue) with
  ///   ConfirmationKey = k1(ECDHSecret, ConfirmationSalt, "prck") and ConfirmationSalt = s1(ConfirmationInputs),
  ///   16 bytes.
  /// - BTM_ECDH_P256_HMAC_SHA256_AES_CCM: Confirmation = HMAC-SHA-256_ConfirmationKey(Random) with
  ///   ConfirmationKey = k5(ECDHSecret || AuthValue, ConfirmationSalt, "prck256") and
  ///   ConfirmationSalt = s2(ConfirmationInputs), 32 bytes.
  ///
  /// ConfirmationInputs are the Invite, Capabilities and Start PDU values followed by both public keys.
  /// Throws when a value is missing or [authValue] does not have the length of the algorithm.
  List<int> calculateConfirmation({required bool forProvisioner}) {
    try {
      if (devicePublicKey == null || devicePublicKey!.length != 64) {
        throw 'Device public key not set or is not 64 bytes';
      }

      if (forProvisioner && provisionerRandom == null || !forProvisioner && deviceRandom == null) {
        throw 'Provisioner or device random is empty use storeProvisionerRandom or storeDeviceRandom first';
      }

      final ecdhSecret = sharedSecret();
      final usesHmacSha256 = _usesHmacSha256;
      final expectedLength = usesHmacSha256 ? 32 : 16;
      if (authValue.length != expectedLength) {
        throw 'AuthValue is ${authValue.length} bytes, the algorithm needs $expectedLength bytes';
      }

      final confirmationSalt = _confirmationSalt();
      final random = forProvisioner ? provisionerRandom! : deviceRandom!;

      if (usesHmacSha256) {
        final confirmationKey = CryptoFunctions.k5(
          [...ecdhSecret, ...authValue],
          confirmationSalt,
          utf8.encode('prck256'),
        );
        _print('Confirmation Key: ${confirmationKey.toByteString()}');
        return CryptoFunctions.hmacSha256(confirmationKey, random);
      }

      // Calculate ConfirmationKey = k1(ECDHSecret, ConfirmationSalt, "prck")
      final confirmationKey = CryptoFunctions.k1(ecdhSecret, confirmationSalt, utf8.encode('prck'));
      _print('Confirmation Key: ${confirmationKey.toByteString()}');

      // Calculate Confirmation = AES-CMAC(ConfirmationKey, (Random || AuthValue))
      final dataToConfirm = [...random, ...authValue];
      _print('Data to Confirm: ${dataToConfirm.toByteString()}');

      final confirmation = CryptoFunctions.aesCmac(confirmationKey, dataToConfirm);
      _print('Confirmation: ${confirmation.toByteString()}');

      return confirmation;
    } catch (e) {
      throw 'Error calculating confirmation: $e';
    }
  }

  /// Whether the Algorithm field of [startPdu] selects BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
  ///
  /// Throws when [startPdu] is not set.
  bool get _usesHmacSha256 {
    final start = startPdu;
    if (start == null || start.isEmpty) {
      throw 'Start PDU not set';
    }
    return start.first == hmacSha256AlgorithmValue;
  }

  /// ConfirmationSalt of the confirmation inputs: s1 with BTM_ECDH_P256_CMAC_AES128_AES_CCM, s2 with
  /// BTM_ECDH_P256_HMAC_SHA256_AES_CCM.
  ///
  /// The provisioning salt of the session key, the session nonce and the device key is s1 of this salt and both
  /// randoms with either algorithm (MshPRT v1.1, section 5.4.2.5).
  List<int> _confirmationSalt() {
    if (invitePdu == null || capabilitiesPdu == null || startPdu == null || devicePublicKey == null) {
      throw 'PDU values or device public key not set';
    }

    final confirmationInputs = [
      ...invitePdu!,
      ...capabilitiesPdu!,
      ...startPdu!,
      ...provisionerPublicKey,
      ...devicePublicKey!,
    ];

    _print('Confirmation Inputs: ${confirmationInputs.toByteString()}');
    if (_usesHmacSha256) {
      return CryptoFunctions.s2(confirmationInputs);
    }
    return CryptoFunctions.s1(confirmationInputs);
  }

  /// Calculate session key
  /// SessionKey = k1 ( ECDHSecret, ProvisioningSalt, "prsk" )
  /// ProvisioningSalt = s1 ( ConfirmationSalt || RandomProvisioner || RandomDevice )
  List<int> calculateSessionKey() {
    if (provisionerRandom == null || deviceRandom == null) {
      throw 'Provisioner or device random not set';
    }

    final prsk = utf8.encode('prsk');
    final ecdhSecret = sharedSecret();
    final confirmationSalt = _confirmationSalt();

    final provisioningSalt = CryptoFunctions.s1([...confirmationSalt, ...provisionerRandom!, ...deviceRandom!]);
    final seesionKey = CryptoFunctions.k1(ecdhSecret, provisioningSalt, prsk);
    _print('Session Key: ${seesionKey.toByteString()}');
    return seesionKey;
  }

  /// Calculate session nonce
  /// SessionNonce = k1 ( ECDHSecret, ProvisioningSalt, "prsn" )
  /// ProvisioningSalt = s1 ( ConfirmationSalt || RandomProvisioner || RandomDevice )
  List<int> calculateSessionNonce() {
    if (provisionerRandom == null || deviceRandom == null) {
      throw 'Provisioner or device random not set';
    }

    final prsn = utf8.encode('prsn');
    final ecdhSecret = sharedSecret();
    final confirmationSalt = _confirmationSalt();

    final provisioningSalt = CryptoFunctions.s1([...confirmationSalt, ...provisionerRandom!, ...deviceRandom!]);
    final seesionKey = CryptoFunctions.k1(ecdhSecret, provisioningSalt, prsn);
    final sessionNonce = seesionKey.sublist(seesionKey.length - 13);
    _print('Session Nonce: ${sessionNonce.toByteString()}');
    return sessionNonce;
  }

  /// Encrypt data using AES-CCM
  /// Returns the concatenation of encrypted data and MIC (8 bytes)
  List<int> encryptData(List<int> data) {
    final sessionKey = Uint8List.fromList(calculateSessionKey());
    final sessionNonce = Uint8List.fromList(calculateSessionNonce());
    final plaintext = Uint8List.fromList(data);

    return CryptoFunctions.aesCcmEncrypt(sessionKey, sessionNonce, plaintext);
  }

  /// Decrypt data using AES-CCM
  List<int> decryptData(List<int> data) {
    final sessionKey = Uint8List.fromList(calculateSessionKey());
    final sessionNonce = Uint8List.fromList(calculateSessionNonce());
    final encryptedData = Uint8List.fromList(data); // This includes both ciphertext and MIC

    return CryptoFunctions.aesCcmDecrypt(sessionKey, sessionNonce, encryptedData);
  }

  /// Generate a secure random value of specified length
  static List<int> generateRandom(int length) {
    final random = Uint8List(length);
    for (var i = 0; i < length; i++) {
      random[i] = _secureRandom.nextUint8();
    }
    return random;
  }

  /// Convert BigInt to byte array
  List<int> _bigIntToBytes(BigInt bigInt, int length) {
    final bytes = Uint8List(length);
    var tempInt = bigInt;

    for (var i = bytes.length - 1; i >= 0; i--) {
      bytes[i] = tempInt.toUnsigned(8).toInt();
      tempInt = tempInt >> 8;
    }

    return bytes;
  }

  /// Whether [publicKey] is a valid P-256 public key (MshPRT v1.1, section 5.4.3.1).
  ///
  /// The key is 64 bytes, X followed by Y; both coordinates are below the prime modulus p and the point satisfies
  /// y² = x³ + ax + b (mod p). A point off the curve would let a peer learn bits of the private key.
  static bool isValidPublicKey(List<int> publicKey) {
    if (publicKey.length != 64) {
      return false;
    }
    final curve = ECCurve_secp256r1().curve as fp.ECCurve;
    final p = curve.q!;
    final x = _bytesToBigInt(publicKey.sublist(0, 32));
    final y = _bytesToBigInt(publicKey.sublist(32, 64));
    if (x >= p || y >= p) {
      return false;
    }
    final a = curve.a!.toBigInteger()!;
    final b = curve.b!.toBigInteger()!;
    return (y * y - (x * x * x + a * x + b)) % p == BigInt.zero;
  }

  /// Calculate device key
  /// DeviceKey = k1(ECDHSecret, ProvisioningSalt, "prdk")
  /// ProvisioningSalt = s1(ConfirmationSalt || RandomProvisioner || RandomDevice)
  List<int> generateDeviceKey() {
    if (provisionerRandom == null || deviceRandom == null) {
      throw 'Provisioner or device random not set';
    }

    final prdk = utf8.encode('prdk');
    final ecdhSecret = sharedSecret();
    final confirmationSalt = _confirmationSalt();

    final provisioningSalt = CryptoFunctions.s1([...confirmationSalt, ...provisionerRandom!, ...deviceRandom!]);
    final deviceKey = CryptoFunctions.k1(ecdhSecret, provisioningSalt, prdk);
    _print('Device Key: ${deviceKey.toByteString()}');
    return deviceKey;
  }

  /// Generate a random app key and aid
  /// AppKey = random(16)
  /// AID = k4(AppKey)
  static ({List<int> appKey, int aid}) generateAppKey() {
    final appKey = generateRandom(16);
    final aid = CryptoFunctions.k4(appKey);
    return (appKey: appKey, aid: aid);
  }

  /// Generate a random network key
  /// NetworkKey = random(16)
  static List<int> generateNetworkKey() {
    final networkKey = generateRandom(16);
    return networkKey;
  }
}

/// Cryptographic functions of the Mesh Protocol (s1, s2, k1 to k5) and the AES and HMAC primitives they are built on.
class CryptoFunctions {
  /// s1 function as defined in Mesh Profile specification
  /// Uses aesCmac with a 16 byte empty key
  /// return a 16 byte salt
  static List<int> s1(List<int> data) {
    return aesCmac(Uint8List(16), data);
  }

  /// k1 function as defined in Mesh Profile specification
  /// k1(N, SALT, P) = AES-CMAC(T, P)
  /// where T = AES-CMAC(SALT, N)
  static List<int> k1(List<int> n, List<int> salt, List<int> p) {
    // T = AES-CMAC(SALT, N)
    final t = aesCmac(salt, n);

    // k1(N, SALT, P) = AES-CMAC(T, P)
    return aesCmac(t, p);
  }

  /// s2 SALT generation function (MshPRT v1.1, section 3.9.2.6): HMAC-SHA-256 of [data] with a 32-byte zero key.
  ///
  /// Returns a 32-byte salt.
  static List<int> s2(List<int> data) {
    return hmacSha256(Uint8List(32), data);
  }

  /// k5 provisioning material derivation function (MshPRT v1.1, section 3.9.2.11).
  ///
  /// k5(N, SALT, P) = HMAC-SHA-256_T(P) with T = HMAC-SHA-256_SALT(N); [n] has at least 32 bytes, [salt] 32 bytes.
  /// Returns 32 bytes.
  static List<int> k5(List<int> n, List<int> salt, List<int> p) {
    final t = hmacSha256(salt, n);
    return hmacSha256(t, p);
  }

  /// k2 function as defined in Mesh Profile specification
  /// k2(N, P) = (T1 || T2 || T3) mod 2^263
  /// where T3 = AES-CMAC(T, T2 || P || 0x03)
  /// where T2 = AES-CMAC(T, T1 || P || 0x02)
  /// where T1 = AES-CMAC(T, T0 || P || 0x01)
  /// where T0 = empty string zero length
  /// where SALT = s1("smk2")
  /// where T = AES-CMAC(SALT, N)
  static List<int> k2(List<int> n, List<int> p) {
    final salt = s1(utf8.encode('smk2'));
    final t = aesCmac(salt, n);

    final t0 = Uint8List(0);
    final t1 = aesCmac(t, [...t0, ...p, 0x01]);
    final t2 = aesCmac(t, [...t1, ...p, 0x02]);
    final t3 = aesCmac(t, [...t2, ...p, 0x03]);

    // Concatenate T1 || T2 || T3
    final modResult = List<int>.from([...t1, ...t2, ...t3]);

    // Apply mod 2^263
    final res = modResult.sublist(modResult.length - 33);
    return res;
  }

  /// k3 function as defined in Mesh Profile specification
  /// k3(N, P) = AES-CMAC(T, "id64" || 0x01) mod 2^64
  /// where T = AES-CMAC(SALT, N)
  /// where SALT = s1("smk3")
  static List<int> k3(List<int> n) {
    final salt = s1(utf8.encode('smk3'));
    final t = aesCmac(salt, n);

    final id64 = utf8.encode('id64');
    final cmac = aesCmac(t, [...id64, 0x01]);

    // Apply mod 2^64
    return cmac.sublist(cmac.length - 8);
  }

  /// k4 function as defined in Mesh Profile specification
  /// k4(N) = AES-CMAC(T, "id6" || 0x01) mod 2^6
  /// where T = AES-CMAC(SALT, N)
  /// where SALT = s1("smk4")
  static int k4(List<int> n) {
    final salt = s1(utf8.encode('smk4'));
    final t = aesCmac(salt, n);

    final id6 = utf8.encode('id6');
    final cmac = aesCmac(t, [...id6, 0x01]);
    // Take the least significant byte and mask with 0x3F (0b00111111) to get 6 bits
    //This is the same as converting the list to int and use modulo 2^6
    return cmac.last & 0x3F;
  }

  /// AES-CMAC calculation
  static List<int> aesCmac(List<int> key, List<int> data) {
    final cmac = CMac(AESEngine(), 128);
    cmac.init(KeyParameter(Uint8List.fromList(key)));

    final output = Uint8List(16);
    cmac.update(Uint8List.fromList(data), 0, data.length);
    cmac.doFinal(output, 0);

    return output.toList();
  }

  /// HMAC-SHA-256 of [data] with [key] (MshPRT v1.1, section 3.9.2.4), 32 bytes.
  static List<int> hmacSha256(List<int> key, List<int> data) {
    final hmac = HMac(SHA256Digest(), 64)..init(KeyParameter(Uint8List.fromList(key)));
    return hmac.process(Uint8List.fromList(data)).toList();
  }

  /// AES-ECB encryption
  /// Used for network PDU encryption and privacy
  static List<int> aesEcb(List<int> key, List<int> data) {
    final engine = AESEngine();
    engine.init(true, KeyParameter(Uint8List.fromList(key)));

    final output = Uint8List(16);
    engine.processBlock(Uint8List.fromList(data), 0, output, 0);

    return output.toList();
  }

  /// AES-CCM encryption of [data] with the 16-byte [key] and the 13-byte [nonce], without additional data.
  ///
  /// Returns the ciphertext followed by the MIC of [micSize] bytes. Throws an [ArgumentError] when [key] or [nonce] has
  /// the wrong length.
  static List<int> aesCcmEncrypt(List<int> key, List<int> nonce, List<int> data, {int micSize = 8}) {
    if (key.length != 16) throw ArgumentError('AES key must be 16 bytes (128-bit) but was ${key.length}');
    if (nonce.length != 13) throw ArgumentError('Nonce must be 13 bytes but was ${nonce.length}');

    final uintListKey = Uint8List.fromList(key);
    final uintListNonce = Uint8List.fromList(nonce);
    final uintListData = Uint8List.fromList(data);

    final macSize = micSize; // 8 octets as specified in the Bluetooth Mesh spec

    final params = AEADParameters(
      KeyParameter(uintListKey),
      macSize * 8,
      uintListNonce,
      Uint8List(0), // No additional data
    );

    final cipher = CCMBlockCipher(AESEngine());
    cipher.init(true, params);

    final output = Uint8List(cipher.getOutputSize(uintListData.length));
    final len = cipher.processBytes(uintListData, 0, uintListData.length, output, 0);
    cipher.doFinal(output, len);

    return output.toList();
  }

  /// AES-CCM decryption of [encryptedData] with the 16-byte [key] and the 13-byte [nonce], without additional data.
  ///
  /// [encryptedData] is the ciphertext followed by the MIC of [micSize] bytes. Returns the plaintext without the MIC.
  /// Throws an [ArgumentError] when [key] or [nonce] has the wrong length.
  static List<int> aesCcmDecrypt(List<int> key, List<int> nonce, List<int> encryptedData, {int micSize = 8}) {
    if (key.length != 16) throw ArgumentError('AES key must be 16 bytes (128-bit) but was ${key.length}');
    if (nonce.length != 13) throw ArgumentError('Nonce must be 13 bytes but was ${nonce.length}');

    final uintListKey = Uint8List.fromList(key);
    final uintListNonce = Uint8List.fromList(nonce);
    final uintListData = Uint8List.fromList(encryptedData);

    final macSize = micSize; // 8 octets as specified in the Bluetooth Mesh spec

    final params = AEADParameters(
      KeyParameter(uintListKey),
      macSize * 8,
      uintListNonce,
      Uint8List(0), // No additional data
    );

    final cipher = CCMBlockCipher(AESEngine());
    cipher.init(false, params);

    // For decryption, we need to pass the entire encrypted data (including MIC)
    final output = Uint8List(cipher.getOutputSize(uintListData.length));
    final len = cipher.processBytes(uintListData, 0, uintListData.length, output, 0);
    cipher.doFinal(output, len);

    // The output will be the decrypted plaintext (without MIC)
    return output.toList();
  }

  /// Generate security material from network key
  /// This security material is used for all security operations but friendship and directed security
  static ({List<int> nid, List<int> encryptionKey, List<int> privacyKey}) securityMaterialFromNetworkKey(
    List<int> networkKey,
  ) {
    return _securityMaterialFromNetworkKey(networkKey, parameters: [0x00]);
  }

  /// Generate security material for friendship security
  static ({List<int> nid, List<int> encryptionKey, List<int> privacyKey}) friendshipSecurityMaterialFromNetworkKey(
    List<int> networkKey, {
    required List<int> lpnAddress,
    required List<int> friendAddress,
    required List<int> lpnCounter,
    required List<int> friendCounter,
  }) {
    final parameters = [0x01, ...lpnAddress, ...friendAddress, ...lpnCounter, ...friendCounter];
    return _securityMaterialFromNetworkKey(networkKey, parameters: parameters);
  }

  /// Generate security material for directed security
  static ({List<int> nid, List<int> encryptionKey, List<int> privacyKey}) directedSecurityMaterialFromNetworkKey(
    List<int> networkKey,
  ) {
    return _securityMaterialFromNetworkKey(networkKey, parameters: [0x02]);
  }

  /// Generate security material from network key
  /// SecurityMaterial = k2(NetworkKey, parameters)
  static ({List<int> nid, List<int> encryptionKey, List<int> privacyKey}) _securityMaterialFromNetworkKey(
    List<int> networkKey, {
    required List<int> parameters,
  }) {
    final securityMaterial = CryptoFunctions.k2(networkKey, parameters);

    final nid = securityMaterial.sublist(0, securityMaterial.length - 32);
    final encryptionKey = securityMaterial.sublist(securityMaterial.length - 32, securityMaterial.length - 16);
    final privacyKey = securityMaterial.sublist(securityMaterial.length - 16);

    return (nid: nid, encryptionKey: encryptionKey, privacyKey: privacyKey);
  }

  /// Generate network ID from network key
  /// NetworkID = k3(NetworkKey)
  List<int> networkIdFromKey(List<int> key) {
    final id = CryptoFunctions.k3(key);
    return id;
  }
}

/// Convert byte array to BigInt
BigInt _bytesToBigInt(List<int> bytes) {
  BigInt result = BigInt.zero;

  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte);
  }

  return result;
}
