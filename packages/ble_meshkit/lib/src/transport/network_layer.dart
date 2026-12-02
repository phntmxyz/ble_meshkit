import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/nonce_builder.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:chirp/chirp.dart';
import 'package:flutter/foundation.dart';

export 'package:ble_meshkit/src/transport/sequence_number_exhausted_exception.dart';

/// Network PDU format as defined in the Bluetooth Mesh Profile Specification
///
/// | Field Name    | Bits    | Description                                                   | Req. |
/// |---------------|---------|---------------------------------------------------------------|------|
/// | IVI           | 1       | Least significant bit of IV Index                             | M    |
/// | NID           | 7       | Value derived from the NetKey used to identify the            | M    |
/// |               |         | EncryptionKey and PrivacyKey used to secure this PDU          |      |
/// | CTL           | 1       | Network Control                                               | M    |
/// | TTL           | 7       | Time To Live                                                  | M    |
/// | SEQ           | 24      | Sequence number                                               | M    |
/// | SRC           | 16      | Source address                                                | M    |
/// | DST           | 16      | Destination address                                           | M    |
/// | TransportPDU  | 8 to 128| Transport Protocol Data Unit                                  | M    |
/// | NetMIC        | 32 or 64| Message Integrity Check for Network                           | M    |
class NetworkLayer {
  /// Uses the coordinator owned by the same mesh network as [storage].
  NetworkLayer({required MeshStorage storage, required IvUpdateManager ivUpdateManager})
    : _storage = storage,
      _ivUpdateManager = ivUpdateManager;
  final _logger = meshLogger.child(name: 'NetworkLayer');

  final MeshStorage _storage;
  final IvUpdateManager _ivUpdateManager;

  // Network layer state
  List<int>? _nid;
  List<int>? _encryptionKey;
  List<int>? _privacyKey;
  bool _isInitialized = false;

  /// Initialize the network layer by deriving the NID, encryption key, and privacy key from the network key
  Future<void> _initialize() async {
    if (_isInitialized) return;

    final networkKey = await _storage.getNetworkKey();
    if (networkKey == null) {
      throw Exception('Network Key not found');
    }
    final securityMaterial = CryptoFunctions.securityMaterialFromNetworkKey(networkKey);
    // NID is 7-bit per spec; mask off the MSB to avoid mismatches
    _nid = [securityMaterial.nid[0] & 0x7F];
    _encryptionKey = securityMaterial.encryptionKey;
    _privacyKey = securityMaterial.privacyKey;
    _isInitialized = true;

    _logger.trace('Network layer initialized');
    _logger.trace('Network key: ${describeSecret(networkKey)}');
    _logger.trace('NID: ${_nid?.toByteString()}');
    _logger.trace('Encryption Key: ${describeSecret(_encryptionKey)}');
    _logger.trace('Privacy Key: ${describeSecret(_privacyKey)}');
  }

  /// Wait for the network layer to be initialized
  Future<void> _waitForInitialized() async {
    if (!_isInitialized) {
      await _initialize();
    }
  }

  /// Reserves a persisted source sequence through the shared network coordinator.
  ///
  /// An allocated value is consumed even when later preparation or writes fail.
  Future<List<int>> getNextSequenceNumber(int unicastAddress) async {
    return await _ivUpdateManager.allocateSequenceNumber(unicastAddress);
  }

  /// Wraps the prepared message using its retained transmission IV Index.
  Future<void> createNetworkPdu({required Message message}) async {
    final ivIndex = List<int>.unmodifiable(
      message.ivIndex ?? (throw StateError('Message has no transmission IV Index')),
    );
    message.ivIndex = ivIndex;
    await _waitForInitialized();
    final networkLayerPdu = <List<int>>[];
    final unicastAddress = HexUtils.int16fromBytes(message.src!);
    final segmentCount = message.lowerTransportLayerPdu!.length;

    for (int i = 0; i < segmentCount; i++) {
      List<int> seqBytes;

      if (i == 0) {
        // For segment 0, use message.sequenceNumber if already set by upper transport layer.
        // The upper transport layer sets this and uses it for the nonce, so we must use the same value.
        // If not set, allocate one now.
        message.sequenceNumber ??= await getNextSequenceNumber(unicastAddress);
        seqBytes = message.sequenceNumber!;
      } else {
        // For segments 1+, allocate new sequence numbers via the locked getNextSequenceNumber.
        // This prevents race conditions when multiple segmented messages are sent concurrently.
        // Each call to getNextSequenceNumber acquires a lock, ensuring unique SEQs even under
        // concurrent access.
        seqBytes = await getNextSequenceNumber(unicastAddress);
      }

      networkLayerPdu.add(
        await wrap(
          pduType: message.pduType!,
          transportPdu: message.lowerTransportLayerPdu![i],
          ctl: message.ctl!,
          ttl: message.ttl,
          src: message.src!,
          dst: message.dst!,
          ivIndex: ivIndex,
          seq: seqBytes,
        ),
      );
    }
    message.networkLayerPdu = networkLayerPdu;
  }

  /// Creates a retransmitted Network PDU for a specific segment with a new sequence number
  ///
  /// Retransmissions must use new Network Layer Sequence Numbers to prevent replay detection.
  ///
  /// This method:
  /// 1. Takes the Lower Transport PDU for the specified segment
  /// 2. Generates a new sequence number
  /// 3. Creates a new network nonce with the new SEQ
  /// 4. Re-encrypts the Lower Transport PDU with the new nonce
  /// 5. Creates a complete new Network PDU
  ///
  /// [message] The original message containing Lower Transport PDUs
  /// and the retained transmission IV Index.
  /// [segmentIndex] Index of the segment to retransmit (0-based)
  Future<List<int>?> createRetransmitNetworkLayerPdu({required Message message, required int segmentIndex}) async {
    await _waitForInitialized();

    if (message.lowerTransportLayerPdu == null || segmentIndex >= message.lowerTransportLayerPdu!.length) {
      _logger.error('Invalid segment index for retransmission: $segmentIndex');
      return null;
    }

    final ivIndex = List<int>.unmodifiable(
      message.ivIndex ?? (throw StateError('Message has no transmission IV Index')),
    );
    final unicastAddress = HexUtils.int16fromBytes(message.src!);

    // Get the Lower Transport PDU for this segment
    final lowerTransportPdu = message.lowerTransportLayerPdu![segmentIndex];

    // Get next sequence number for this retransmission
    final newSeq = await getNextSequenceNumber(unicastAddress);

    // Create the new Network PDU with the new sequence number
    final newNetworkPdu = await wrap(
      pduType: message.pduType!,
      transportPdu: lowerTransportPdu,
      ctl: message.ctl!,
      ttl: message.ttl,
      src: message.src!,
      dst: message.dst!,
      ivIndex: ivIndex,
      seq: newSeq,
    );

    _logger.tx(
      'Created retransmit Network PDU for segment $segmentIndex with new SEQ ${newSeq.toByteString()}',
      level: ChirpLogLevel.trace,
    );

    return newNetworkPdu;
  }

  /// Wraps the transport PDU into a network PDU
  ///
  /// [pduType] is the PDU type. This is used to determine the nonce type to use.
  /// [transportPdu] is the transport PDU to wrap. From a network layer perspective,
  /// - When CTL=0: maximum of 128 bits (16 bytes)
  /// - When CTL=1: maximum of 96 bits (12 bytes)
  /// The TransportPDU is set by the originating lower transport layer and is not modified by the network layer.
  ///
  /// [ctl] is the control message
  /// | CTL Field | Message Type        | NetMIC Size (bits) |
  /// |-----------|---------------------|--------------------|
  /// | 0         | Access message      | 32                 |
  /// | 1         | Transport Control   | 64                 |
  /// |           | message             |                    |
  ///
  /// [ttl] is the time to live
  /// | Value   | Description                                                           |
  /// |---------|-----------------------------------------------------------------------|
  /// | 0       | Network PDU has not been relayed and will not be relayed.             |
  /// | 1       | Network PDU has been relayed and will not be relayed.                 |
  /// | 2 - 126 | Network PDU has been relayed or Network PDU has not been relayed.     |
  /// |         | Network PDU can be relayed.                                           |
  /// | 127     | Network PDU has not been relayed and can be relayed.                  |
  ///
  /// [src] is the source address 16-bit value (2 bytes)
  /// [dst] is the destination address 16-bit value (2 bytes)
  /// [ivIndex] is the IV index 32-bit value (4 bytes)
  /// [seq] is the sequence number 24-bit value (3 bytes)
  @visibleForTesting
  Future<List<int>> wrap({
    required int pduType,
    required List<int> transportPdu,
    required int ctl,
    required int ttl,
    required List<int> src,
    required List<int> dst,
    required List<int> ivIndex,
    required List<int> seq,
  }) async {
    assert(ivIndex.length == 4, 'IV Index must be 4 bytes');
    assert(seq.length == 3, 'Sequence number must be 3 bytes');
    assert(src.length == 2, 'Source address must be 2 bytes');
    assert(dst.length == 2, 'Destination address must be 2 bytes');
    assert(ttl >= 0 && ttl <= 0x7F, 'TTL must be between 0 and 127');
    assert(ctl >= 0 && ctl <= 0x01, 'CTL must be between 0 and 1');
    assert(
      transportPdu.length <= (ctl == 0 ? 16 : 12),
      'TransportPDU must be at most 16 bytes when CTL=0 and 12 bytes when CTL=1',
    );

    _logger.tx('Creating Network PDU', level: ChirpLogLevel.trace);

    await _waitForInitialized();

    final List<int> networkNonce;
    if (pduType == ProxyPduType.proxyConfiguration) {
      networkNonce = NonceBuilder.generateProxyNonce(seq: seq, src: src, ivIndex: ivIndex);
      _logger.tx('  proxy nonce: ${networkNonce.toByteString()}', level: ChirpLogLevel.trace);
    } else if (pduType == ProxyPduType.networkPdu) {
      networkNonce = NonceBuilder.generateNetworkNonce(ctl: ctl, ttl: ttl, seq: seq, src: src, ivIndex: ivIndex);
      _logger.tx('  network nonce: ${networkNonce.toByteString()}', level: ChirpLogLevel.trace);
    } else {
      throw Exception('Invalid PDU type: $pduType');
    }

    // Construct the network PDU header
    final ivi = ivIndex[ivIndex.length - 1] & 0x01; // least significant bit of the IVI (1 bit)
    final nid = _nid![0] & 0x7F; // Ensure NID is 7-bit
    final iviNid = (ivi << 7) | nid; // Combine IVI and NID
    _logger.tx('  IVI: ${ivi.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  NID: ${nid.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  CTL: ${ctl.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  TTL: ${ttl.toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  SEQ: ${seq.toByteString()}', level: ChirpLogLevel.trace);

    // Extract the appropriate NetMIC size based on CTL field
    // When CTL=0, NetMIC is 32 bits (4 bytes)
    // When CTL=1, NetMIC is 64 bits (8 bytes)
    final netMicSize = (ctl == 0) ? 4 : 8;

    // Encrypt the transport PDU using AES-CCM
    final encryptedWithMic = CryptoFunctions.aesCcmEncrypt(_encryptionKey!, networkNonce, [
      ...dst,
      ...transportPdu,
    ], micSize: netMicSize);

    // Get the encrypted data without the MIC
    final encrypted = encryptedWithMic.sublist(0, encryptedWithMic.length - netMicSize);
    _logger.tx('  encDST: ${encrypted.toByteString()}', level: ChirpLogLevel.trace);

    // Get the NetMIC from the end of the encrypted data
    // NetMIC authenticates that the DST and TransportPDU fields haven't been changed
    final netMic = encryptedWithMic.sublist(encryptedWithMic.length - netMicSize);

    // Construct the privacy plaintext for obfuscation
    final privacyPlaintext = HexUtils.padBytes([
      ...ivIndex, // IV Index (4 bytes)
      ...encryptedWithMic.sublist(0, 7), // EncDST || EncTransportPDU || NetMIC (7 bytes)
    ], padAtEnd: false);
    _logger.tx('  privacyPlaintext: ${privacyPlaintext.toByteString()}', level: ChirpLogLevel.trace);

    // Generate PECB for obfuscation
    final pecb = CryptoFunctions.aesEcb(_privacyKey!, privacyPlaintext);
    _logger.tx('  pecb: ${pecb.toByteString()}', level: ChirpLogLevel.trace);

    // Obfuscate CTL, SEQ, and SRC
    final ctlTtlSeqSrc = [
      (ctl << 7) | ttl, // CTL
      ...seq, // SEQ
      ...src, // SRC
    ];
    final obfuscated = List<int>.generate(ctlTtlSeqSrc.length, (i) => ctlTtlSeqSrc[i] ^ pecb[i]);
    _logger.tx('  obfuscated: ${obfuscated.toByteString()}', level: ChirpLogLevel.trace);

    // Construct the final proxy PDU
    final proxyPdu = [
      iviNid, // IVI and NID
      ...obfuscated, // Obfuscated CTL, TTL, SEQ, and SRC
      ...encrypted, // EncDST || EncTransportPDU
      ...netMic, // NetMIC
    ];
    // Extract IVI and NID from first byte;
    _logger.tx('Proxy PDU: ${proxyPdu.toByteString()} (${proxyPdu.length} bytes)');
    _logger.tx('  iviNid: ${iviNid.toByteString()} (1 byte)', level: ChirpLogLevel.trace);
    _logger.tx(
      '  Obfuscated CTL, TTL, SEQ, and SRC: ${obfuscated.toByteString()} (${obfuscated.length} bytes)',
      level: ChirpLogLevel.trace,
    );
    _logger.tx('  Encrypted: ${encrypted.toByteString()} (${encrypted.length} bytes)', level: ChirpLogLevel.trace);
    _logger.tx('  NetMIC: ${netMic.toByteString()} (${netMic.length} bytes)', level: ChirpLogLevel.trace);
    return proxyPdu;
  }

  /// Unwraps a network PDU to get the transport PDU and metadata
  ///
  /// [message] is the complete network PDU to unwrap
  /// [pduType] is the PDU type. This is used to determine the nonce type to use.
  /// Returns a record containing the transport PDU and metadata if successful
  /// Returns null if unwrapping fails
  @visibleForTesting
  Future<({List<int> transportPdu, int ctl, int ttl, List<int> src, List<int> dst, List<int> seq, List<int> ivIndex})?>
  unwrap(List<int> message, {required int pduType, bool usePrivateKey = false}) async {
    try {
      _logger.rx('Unwrapping Network PDU: ${message.toByteString()}', level: ChirpLogLevel.trace);

      await _waitForInitialized();

      // Extract IVI and NID from first byte
      final iviNid = message[0];
      final ivi = (iviNid >> 7) & 0x01;
      final ivIndex = await _ivUpdateManager.getIvIndexForReception(ivi);
      if (ivIndex == null) {
        _logger.rx('Discarding Network PDU: no receive IV Index for IVI $ivi');
        return null;
      }
      final nid = iviNid & 0x7F;

      _logger.rx('  iviNid: ${iviNid.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  IVI: ${ivi.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  NID: ${nid.toByteString()}', level: ChirpLogLevel.trace);

      // Verify NID matches
      if (nid != (_nid![0] & 0x7F)) {
        _logger.rx('Invalid NID: ${nid.toByteString()} != ${_nid![0].toByteString()}', level: ChirpLogLevel.error);
        return null;
      }

      // Get the obfuscated data (6 bytes: CTL, TTL, SEQ, SRC)
      final obfuscated = message.sublist(1, 7);

      // Get encrypted destination and transport PDU
      final encryptedWithMic = message.sublist(7, message.length);

      // Construct privacy plaintext for deobfuscation
      final privacyText = HexUtils.padBytes([...ivIndex, ...encryptedWithMic.sublist(0, 7)], padAtEnd: false);
      _logger.rx('  privacyText: ${privacyText.toByteString()}', level: ChirpLogLevel.trace);

      // Generate PECB for deobfuscation
      final pecb = CryptoFunctions.aesEcb(_privacyKey!, privacyText);
      _logger.rx('  pecb: ${pecb.toByteString()}', level: ChirpLogLevel.trace);

      // Deobfuscate CTL, TTL, SEQ, and SRC
      final deobfuscated = List<int>.generate(obfuscated.length, (i) => obfuscated[i] ^ pecb[i]);

      // Extract header fields
      final ctl = (deobfuscated[0] >> 7) & 0x01;
      final ttl = deobfuscated[0] & 0x7F;
      final seq = deobfuscated.sublist(1, 4);
      final src = deobfuscated.sublist(4, 6);

      _logger.rx('  CTL: ${ctl.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  TTL: ${ttl.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  SEQ: ${seq.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  SRC: ${src.toByteString()}', level: ChirpLogLevel.trace);

      // Determine NetMIC size based on CTL
      final micSize = (ctl == 0) ? 4 : 8;

      // Generate network nonce
      final List<int> nonce;
      if (pduType == ProxyPduType.proxyConfiguration) {
        nonce = NonceBuilder.generateProxyNonce(seq: seq, src: src, ivIndex: ivIndex);
        _logger.rx('  proxy nonce: ${nonce.toByteString()}', level: ChirpLogLevel.trace);
      } else if (pduType == ProxyPduType.networkPdu) {
        nonce = NonceBuilder.generateNetworkNonce(ctl: ctl, ttl: ttl, seq: seq, src: src, ivIndex: ivIndex);
        _logger.rx('  network nonce: ${nonce.toByteString()}', level: ChirpLogLevel.trace);
      } else {
        throw Exception('Invalid PDU type: $pduType');
      }

      // Decrypt the transport PDU using AES-CCM
      final decrypted = CryptoFunctions.aesCcmDecrypt(
        usePrivateKey ? _privacyKey! : _encryptionKey!,
        nonce,
        encryptedWithMic,
        micSize: micSize,
      );

      // First 2 bytes are DST, rest is TransportPDU
      final dst = decrypted.sublist(0, 2);
      final transportPdu = decrypted.sublist(2);

      _logger.rx('Decrypted data:', level: ChirpLogLevel.trace);
      _logger.rx('  DST: ${dst.toByteString()}', level: ChirpLogLevel.trace);
      _logger.rx('  TransportPDU: ${transportPdu.toByteString()}', level: ChirpLogLevel.trace);

      return (transportPdu: transportPdu, ctl: ctl, ttl: ttl, src: src, dst: dst, seq: seq, ivIndex: ivIndex);
    } catch (e) {
      _logger.rx('Failed to unwrap network PDU: $e', level: ChirpLogLevel.error);
      return null;
    }
  }

  /// Authenticates network PDUs and sets the decrypted transport data and metadata on [message].
  ///
  /// [message] is the ReceivedMessage to process.
  /// The ReceivedMessage must have a networkLayerPdu property set.
  /// Returns true when ready for lower transport processing, or false for rejected or malformed PDUs.
  Future<bool> processNetworkPdu({required ReceivedMessage message}) async {
    assert(message.networkLayerPdu.isNotEmpty, 'Network layer PDU is required');
    await _waitForInitialized();

    final lowerTransportPdus = <List<int>>[];
    for (int i = 0; i < message.networkLayerPdu.length; i++) {
      final result = await unwrap(message.networkLayerPdu[i], pduType: message.pduType!);
      if (result == null) {
        // Unwrap already logs the cause; do not emit a second error without that context.
        return false;
      }

      final srcAddress = HexUtils.int16fromBytes(result.src);
      final ownUnicastAddress = await _storage.getProvisionerUnicastAddress();
      if (ownUnicastAddress != null && srcAddress == ownUnicastAddress) {
        _logger.rx('Ignoring our own message (src=0x${srcAddress.toByteString(4)})');
        return false;
      }
      lowerTransportPdus.add(result.transportPdu);

      message.ctl = result.ctl;
      message.ttl = result.ttl;
      message.src = result.src;
      message.dst = result.dst;
      message.sequenceNumber = result.seq;
      message.ivIndex = result.ivIndex;
    }

    message.lowerTransportLayerPdu = lowerTransportPdus;
    return true;
  }

  /// Processes a private identity PDU and returns true if the identity is valid
  ///
  /// [message] is the ReceivedMessage to process.
  /// The ReceivedMessage must have a networkLayerPdu property set.
  /// The networkLayerPdu must be a private identity PDU.
  /// Returns true if the the message belongs to our network, false otherwise.
  /// Message must be 8 bytes long.
  Future<bool> processPrivateIdentityPdu({required ReceivedMessage message}) async {
    final receivedIdentity = message.networkLayerPdu[0];

    _logger.rx('Processing private identity message: ${receivedIdentity.toByteString()}');

    if (receivedIdentity.length != 8) {
      _logger.warning('Invalid length for private identity. Expected 8 bytes, got ${receivedIdentity.length}.');
      return false;
    }

    await _waitForInitialized();

    final privacyKey = _privacyKey!;
    final netId = _nid!;

    _logger.trace('  using PrivacyKey: ${describeSecret(privacyKey)}');
    _logger.trace('  using NetID: ${netId.toByteString()}');

    final fullHash = CryptoFunctions.aesCmac(privacyKey, netId);
    final expectedIdentity = fullHash.sublist(0, 8);

    _logger.debug('  Expected Identity: ${expectedIdentity.toByteString()}');

    final bool match = listEquals(receivedIdentity, expectedIdentity);

    if (match) {
      _logger.log('✅ Private identity successfully verified. Node belongs to our network.', level: ChirpLogLevel.debug);
    } else {
      _logger.warning('🚨 Received private identity does not match our network.');
    }

    return match;
  }
}
