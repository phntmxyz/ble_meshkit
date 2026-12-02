import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/nonce_builder.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:chirp/chirp.dart';
import 'package:flutter/foundation.dart';

/// Upper Transport Layer of the Bluetooth Mesh stack.
///
/// It encrypts the access payload of outgoing messages with an application key or a device key and decrypts received
/// ones. Control messages are not encrypted.
class UpperTransportLayer {
  /// Creates the layer, which reads keys and sequence numbers through [callback].
  UpperTransportLayer({required UpperTransportLayerCallback callback}) : _callback = callback;
  // Nonce paddings
  /// Padding byte of the network nonce. Not used by this class.
  static const int padNetworkNonce = 0x00;

  /// Padding byte of the proxy nonce. Not used by this class.
  static const int padProxyNonce = 0x00;

  /// Padding byte of the application and device nonce. Not used by this class.
  static const int padApplicationDeviceNonce = 0x00;

  // Key identifiers
  /// Value of the AKF bit that marks a message as encrypted with an application key. 0 means a device key.
  static const int applicationKeyIdentifier = 0x01;

  // Payload length limits
  /// Largest upper transport access PDU in bytes, TransMIC included, that fits an unsegmented access message.
  ///
  /// Not used by this class, see `LowerTransportLayer.maxUnsegmentedAccessSize`.
  static const int maxUnsegmentedAccessPayloadLength = 15;

  /// Largest segment payload in bytes of a segmented access message. Not used by this class.
  static const int maxSegmentedAccessPayloadLength = 12;

  /// Largest upper transport PDU in bytes that fits an unsegmented control message.
  static const int maxUnsegmentedControlPayloadLength = 11;

  /// Largest segment payload in bytes of a segmented control message. Not used by this class.
  static const int maxSegmentedControlPayloadLength = 8;

  // MIC lengths
  /// Size in bytes of the 32-bit TransMIC, which is used when ASZMIC is 0.
  static const int minimumTransmicLength = 4;

  /// Size in bytes of the 64-bit TransMIC, which is used when ASZMIC is 1.
  static const int maximumTransmicLength = 8;

  // Transport layer constants
  /// Size in bytes of the opcode of a proxy configuration message. Not used by this class.
  static const int proxyConfigOpcodeLength = 1;

  /// Value of the SZMIC bit for a 64-bit TransMIC. Not used by this class.
  static const int szmic = 1;

  /// Mask of the 13-bit SeqZero field (0x1FFF) of a segmented message. Not used by this class.
  static const int transportSarSeqzeroMask = 8191;

  final _logger = meshLogger.child(name: 'UpperTransportLayer');

  final UpperTransportLayerCallback _callback;

  /// Prepares the message using the IV Index retained for its transmission.
  Future<void> createUpperTransportPdu({required Message message, required List<int> transmitIvIndex}) async {
    final srcInt = HexUtils.int16fromBytes(message.src!);
    message.sequenceNumber = await _callback.getSequenceNumber(srcInt);
    message.ivIndex = List<int>.unmodifiable(transmitIvIndex);

    _logger.tx('Creating upper transport PDU', level: ChirpLogLevel.trace);
    _logger.tx('  SEQ: ${message.sequenceNumber?.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  SRC: ${message.src?.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  DST: ${message.dst?.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  IV Index: ${message.ivIndex?.toByteString()}', level: ChirpLogLevel.trace);

    assert(message.sequenceNumber != null, 'Sequence number is required');
    assert(message.src != null, 'Source address is required');
    assert(message.dst != null, 'Destination address is required');
    assert(message.ivIndex != null, 'IV index is required');

    final seq = message.sequenceNumber!;
    final src = message.src!;
    final dst = message.dst!;
    final ivIndex = message.ivIndex!;

    if (message is AccessMessage) {
      final accessPdu = message.accessPdu;
      final akf = message.akf;

      // upper transport layer will always have the aszmic as 0 because the mic is always 32bit
      const aszmic = 0;
      message.aszmic = aszmic;

      // Determine if the message should be segmented
      // 0 = unsegmented, 1 = segmented
      final seg = (accessPdu!.length + minimumTransmicLength) <= maxUnsegmentedControlPayloadLength ? 0 : 1;

      // TransMIC
      // the TransMIC is 32 bits or 64 bits.
      // for a segmented message, where SEG = 1, the size is determined by ASZMIC of the lower transport segment.
      // for unsegmented access messages, the size is always 32 bits.
      final int transMicSize;
      if (seg == 0) {
        transMicSize = minimumTransmicLength;
      } else {
        transMicSize = aszmic == 0 ? minimumTransmicLength : maximumTransmicLength;
      }

      // Ensure application key and AID are populated (derive from storage if missing)
      // Always ensure AID matches current app key (derive if zero)
      if (message.applicationKey != null) {
        message.aid = CryptoFunctions.k4(message.applicationKey!);
      }

      _logger.tx('  Access PDU: ${accessPdu.toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('  ASZMIC: $aszmic', level: ChirpLogLevel.trace);
      _logger.tx('  TransMic Size: $transMicSize', level: ChirpLogLevel.trace);
      _logger.tx('  AKF: ${akf.toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('  AID: ${message.aid.toByteString()}', level: ChirpLogLevel.trace);

      if (akf == applicationKeyIdentifier) {
        final nonce = NonceBuilder.generateApplicationNonce(
          aszmic: aszmic,
          seq: seq,
          src: src,
          dst: dst,
          ivIndex: ivIndex,
        );
        _logger.tx('  Application Key: ${describeSecret(message.applicationKey)}', level: ChirpLogLevel.trace);
        _logger.tx('  Application Nonce: ${nonce.toByteString()}}', level: ChirpLogLevel.trace);
        // todo check if dest is virtual address correct and verify it
        if (message.labelUUID != null) {
          final upperPdu = encryptAccessMessageWithVirtualAddress(
            appKey: message.applicationKey!,
            appNonce: nonce,
            message: accessPdu,
            labelUUID: message.labelUUID!,
            micSize: transMicSize,
          );
          message.upperTransportLayerPdu = upperPdu;
        } else {
          final upperPdu = encryptAccessMessageWithAppKey(
            appKey: message.applicationKey!,
            appNonce: nonce,
            message: accessPdu,
            micSize: transMicSize,
          );
          message.upperTransportLayerPdu = upperPdu;
        }
      } else {
        // Device key is used (akf = 0), get it from storage if not provided
        // For device key messages, we always use the destination address (receiver's device key)
        final deviceKey = await _callback.getStorage().getDeviceKey(message.dst!);

        if (deviceKey == null) {
          throw Exception('Device key not found for device ${message.dst!.toByteString()}');
        }

        final nonce = NonceBuilder.generateDeviceNonce(aszmic: aszmic, seq: seq, src: src, dst: dst, ivIndex: ivIndex);
        _logger.tx('  Device Key: ${describeSecret(deviceKey)}', level: ChirpLogLevel.trace);
        _logger.tx('  Device Nonce: ${nonce.toByteString()}', level: ChirpLogLevel.trace);
        final upperPdu = encryptAccessMessageWithDeviceKey(
          deviceKey: deviceKey,
          deviceNonce: nonce,
          message: accessPdu,
          micSize: transMicSize,
        );
        message.upperTransportLayerPdu = upperPdu;
      }
      _logger.tx(
        '  TransMIC: ${message.upperTransportLayerPdu!.sublist(message.upperTransportLayerPdu!.length - transMicSize).toByteString()}',
        level: ChirpLogLevel.trace,
      );
      _logger.tx(
        '  Upper transport layer PDU: ${message.upperTransportLayerPdu!.toByteString()} (${message.upperTransportLayerPdu!.length} bytes)',
        level: ChirpLogLevel.trace,
      );
    } else if (message is ControlMessage) {
      message.upperTransportLayerPdu = message.parameters;
      _logger.tx(
        '  Upper transport layer PDU: ${message.upperTransportLayerPdu!.toByteString()} (${message.upperTransportLayerPdu!.length} bytes)',
        level: ChirpLogLevel.trace,
      );

      final transportControlPdu = [...HexUtils.int8toBytes(message.opcode!), ...message.parameters!];
      message.transportControlPdu = transportControlPdu;
      _logger.tx(
        '  Transport control PDU: ${transportControlPdu.toByteString()} (${transportControlPdu.length} bytes)',
        level: ChirpLogLevel.trace,
      );
    }
  }

  /// Process an Upper Transport PDU and set the appropriate values on the ReceivedMessage
  Future<void> processUpperTransportPdu({required ReceivedMessage message}) async {
    if (message.upperTransportLayerPdu == null || message.upperTransportLayerPdu!.isEmpty) {
      _logger.rx('No upper transport PDU to process', level: ChirpLogLevel.error);
      return;
    }

    if (message.ctl == 1) {
      // Control message - no decryption needed
      message.transportControlPdu = message.upperTransportLayerPdu;
      return;
    }

    // Access message - needs decryption
    if (message.akf == applicationKeyIdentifier) {
      // Application key
      final applicationKey = await _callback.getStorage().getAppKey(0);
      if (applicationKey == null) {
        _logger.rx('No application key available', level: ChirpLogLevel.error);
        return;
      }

      final nonce = NonceBuilder.generateApplicationNonce(
        aszmic: message.aszmic!,
        seq: message.sequenceNumber!,
        src: message.src!,
        dst: message.dst!,
        ivIndex: message.ivIndex!,
      );

      try {
        final decrypted = CryptoFunctions.aesCcmDecrypt(
          applicationKey,
          nonce,
          message.upperTransportLayerPdu!,
          micSize: message.aszmic == 1 ? maximumTransmicLength : minimumTransmicLength,
        );

        message.accessPdu = decrypted;
        _logger.rx('Decrypted access PDU: ${decrypted.toByteString()}');
      } catch (e) {
        _logger.rx('Failed to decrypt access PDU with application key: $e', level: ChirpLogLevel.error);
        return;
      }
    } else {
      final deviceKey = await _callback.getStorage().getDeviceKey(message.src!);
      if (deviceKey == null) {
        _logger.error('No device key available for device ${message.src!.toByteString()}');
        return;
      }

      final nonce = NonceBuilder.generateDeviceNonce(
        aszmic: message.aszmic!,
        seq: message.sequenceNumber!,
        src: message.src!,
        dst: message.dst!,
        ivIndex: message.ivIndex!,
      );

      try {
        final decrypted = CryptoFunctions.aesCcmDecrypt(
          deviceKey,
          nonce,
          message.upperTransportLayerPdu!,
          micSize: message.aszmic == 1 ? maximumTransmicLength : minimumTransmicLength,
        );

        message.accessPdu = decrypted;
        _logger.rx('Decrypted access PDU: ${decrypted.toByteString()}');
      } catch (_) {
        return;
      }
    }
  }

  /// Wraps a message for sending to a virtual address
  /// Returns the encrypted data
  ///
  /// [appKey] - The application key used for encryption (16 bytes)
  /// [appNonce] - The application nonce used for encryption (13 bytes)
  /// [message] - The message to encrypt
  /// [labelUUID] - The label UUID of the virtual address (16 bytes)
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  @visibleForTesting
  List<int> encryptAccessMessageWithVirtualAddress({
    required List<int> appKey,
    required List<int> appNonce,
    required List<int> message,
    required List<int> labelUUID,
    required int micSize,
  }) {
    assert(appKey.length == 16, 'App key must be 16 bytes');
    assert(appNonce.length == 13, 'App nonce must be 13 bytes');
    assert(labelUUID.length == 16, 'Label UUID must be 16 bytes');

    final encrypted = CryptoFunctions.aesCcmEncrypt(appKey, appNonce, [...message, ...labelUUID], micSize: micSize);
    return encrypted;
  }

  /// Wraps a message for sending to a unicast or group address using an application key
  /// Returns the encrypted data
  ///
  /// [appKey] - The application key used for encryption (16 bytes)
  /// [appNonce] - The application nonce used for encryption (13 bytes)
  /// [message] - The message to encrypt
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  @visibleForTesting
  List<int> encryptAccessMessageWithAppKey({
    required List<int> appKey,
    required List<int> appNonce,
    required List<int> message,
    required int micSize,
  }) {
    assert(appKey.length == 16, 'App key must be 16 bytes');
    assert(appNonce.length == 13, 'App nonce must be 13 bytes');

    final encrypted = CryptoFunctions.aesCcmEncrypt(appKey, appNonce, message, micSize: micSize);
    return encrypted;
  }

  /// Wraps a message for sending to a unicast address using a device key
  /// Returns the encrypted data
  ///
  /// [deviceKey] - The device key used for encryption (16 bytes)
  /// [deviceNonce] - The device nonce used for encryption (13 bytes)
  /// [message] - The message to encrypt
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  @visibleForTesting
  List<int> encryptAccessMessageWithDeviceKey({
    required List<int> deviceKey,
    required List<int> deviceNonce,
    required List<int> message,
    required int micSize,
  }) {
    assert(deviceKey.length == 16, 'Device key must be 16 bytes');
    assert(deviceNonce.length == 13, 'Device nonce must be 13 bytes');

    final encrypted = CryptoFunctions.aesCcmEncrypt(deviceKey, deviceNonce, message, micSize: micSize);
    return encrypted;
  }

  /// Unwraps an encrypted message that was sent to a virtual address
  /// Returns null if decryption fails
  ///
  /// [appKey] - The application key used for decryption (16 bytes)
  /// [appNonce] - The application nonce used for decryption (13 bytes)
  /// [encryptedData] - The encrypted data to decrypt
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  ({List<int> message, List<int> labelUUID})? decryptAccessMessageWithVirtualAddress({
    required List<int> appKey,
    required List<int> appNonce,
    required List<int> encryptedData,
    required int micSize,
  }) {
    assert(appKey.length == 16, 'App key must be 16 bytes');
    assert(appNonce.length == 13, 'App nonce must be 13 bytes');
    assert(micSize == 4 || micSize == 8, 'MIC size must be 4 or 8 bytes');

    _logger.rx('Unwrapping message for virtual address', level: ChirpLogLevel.trace);
    _logger.rx('  App Key: ${describeSecret(appKey)}', level: ChirpLogLevel.trace);
    _logger.rx('  App Nonce: ${appNonce.toByteString()}}}', level: ChirpLogLevel.trace);
    _logger.rx('  Encrypted Data: ${encryptedData.toByteString()}}}', level: ChirpLogLevel.trace);
    _logger.rx('  MIC Size: $micSize', level: ChirpLogLevel.trace);

    try {
      final decrypted = CryptoFunctions.aesCcmDecrypt(appKey, appNonce, encryptedData, micSize: micSize);
      final message = decrypted.sublist(0, decrypted.length - 16);
      final labelUUID = decrypted.sublist(decrypted.length - 16);
      _logger.rx('  Message: ${message.toByteString()}}', level: ChirpLogLevel.trace);
      _logger.rx('  Label UUID: ${labelUUID.toByteString()}}', level: ChirpLogLevel.trace);
      return (message: message, labelUUID: labelUUID);
    } catch (e) {
      _logger.rx('  Decryption failed: $e', level: ChirpLogLevel.error);
      return null;
    }
  }

  /// Unwraps an encrypted message that was sent to a unicast or group address using an application key
  /// Returns null if decryption fails
  ///
  /// [appKey] - The application key used for decryption (16 bytes)
  /// [appNonce] - The application nonce used for decryption (13 bytes)
  /// [encryptedData] - The encrypted data to decrypt
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  List<int>? decryptAccessMessageWithAppKey({
    required List<int> appKey,
    required List<int> appNonce,
    required List<int> encryptedData,
    required int micSize,
  }) {
    assert(appKey.length == 16, 'App key must be 16 bytes');
    assert(appNonce.length == 13, 'App nonce must be 13 bytes');
    assert(micSize == 4 || micSize == 8, 'MIC size must be 4 or 8 bytes');

    _logger.rx('Unwrapping message for unicast/group address with app key', level: ChirpLogLevel.trace);
    _logger.rx('  App Key: ${describeSecret(appKey)}', level: ChirpLogLevel.trace);
    _logger.rx('  App Nonce: ${appNonce.toByteString()}}}', level: ChirpLogLevel.trace);
    _logger.rx('  Encrypted Data: ${encryptedData.toByteString()}}}', level: ChirpLogLevel.trace);
    _logger.rx('  MIC Size: $micSize', level: ChirpLogLevel.trace);

    try {
      final decrypted = CryptoFunctions.aesCcmDecrypt(appKey, appNonce, encryptedData, micSize: micSize);
      _logger.rx('  Decrypted: ${decrypted.toByteString()}}}', level: ChirpLogLevel.trace);
      return decrypted;
    } catch (e) {
      _logger.rx('  Decryption failed: $e', level: ChirpLogLevel.error);
      return null;
    }
  }

  /// Unwraps an encrypted message that was sent to a unicast address using a device key
  /// Returns null if decryption fails
  ///
  /// [deviceKey] - The device key used for decryption (16 bytes)
  /// [deviceNonce] - The device nonce used for decryption (13 bytes)
  /// [encryptedData] - The encrypted data to decrypt
  /// [micSize] - The size of the Message Integrity Check (4 or 8 bytes)
  List<int>? decryptAccessMessageWithDeviceKey({
    required List<int> deviceKey,
    required List<int> deviceNonce,
    required List<int> encryptedData,
    required int micSize,
  }) {
    assert(deviceKey.length == 16, 'Device key must be 16 bytes');
    assert(deviceNonce.length == 13, 'Device nonce must be 13 bytes');
    assert(micSize == 4 || micSize == 8, 'MIC size must be 4 or 8 bytes');

    _logger.rx('Unwrapping message for unicast address with device key', level: ChirpLogLevel.trace);
    _logger.rx('  Device Key: ${describeSecret(deviceKey)}', level: ChirpLogLevel.trace);
    _logger.rx('  Device Nonce: ${deviceNonce.toByteString()}}', level: ChirpLogLevel.trace);
    _logger.rx('  Encrypted Data: ${encryptedData.toByteString()}}', level: ChirpLogLevel.trace);
    _logger.rx('  MIC Size: $micSize', level: ChirpLogLevel.trace);

    try {
      final decrypted = CryptoFunctions.aesCcmDecrypt(deviceKey, deviceNonce, encryptedData, micSize: micSize);
      _logger.rx('  Decrypted: ${decrypted.toByteString()}}}', level: ChirpLogLevel.trace);
      return decrypted;
    } catch (e) {
      _logger.rx('  Decryption failed: $e', level: ChirpLogLevel.error);
      return null;
    }
  }
}
