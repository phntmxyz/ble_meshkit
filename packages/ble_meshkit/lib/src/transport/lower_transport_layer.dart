import 'dart:async';

import 'package:ble_meshkit/src/control/block_acknowledgement_message.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/mesh_utils.dart';
import 'package:chirp/chirp.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';

/// Lower Transport PDU format as defined in the Bluetooth Mesh Profile Specification
class LowerTransportLayer {
  /// Creates the layer.
  ///
  /// It reports acknowledgements and reassembly timeouts through [callback] and keeps its replay and sequence
  /// bookkeeping in [storage].
  LowerTransportLayer({required LowerTransportLayerCallback callback, required MeshStorage storage})
    : _callback = callback,
      _storage = storage;
  final _logger = meshLogger.child(name: 'LowerTransportLayer');

  final LowerTransportLayerCallback _callback;
  final MeshStorage _storage;

  // Reassembly buffers for segmented messages
  // Key is (srcAddress, full SeqAuth), including the IV epoch.
  final Map<(int, int), SegmentedMessage> _segmentedAccessMessageBuffer = {};
  final Map<(int, int), SegmentedMessage> _segmentedControlMessageBuffer = {};
  // Block ACK per (srcAddress, seqAuth)
  final Map<(int, int), int> _segmentedAccessMessageBlockAcks = {};
  final Map<(int, int), int> _segmentedControlMessageBlockAcks = {};

  // Failed reassembly floor per (srcAddress, dstAddress), including the IV Index.
  // Retain one value per address pair, not the discarded segments (spec 3.5.3.4).
  final Map<(int, int), int> _discardedSeqAuth = {};

  // Sequence auth tracking (in-memory cache)
  final Map<int, int> _lastSeqAuth = {};

  // Per-reassembly SAR ACK timers, keyed by (srcAddress, seqAuth)
  final Map<(int, int), Timer> _segmentedAccessMessageAcknowledgementTimers = {};
  final Map<(int, int), Timer> _segmentedControlMessageAcknowledgementTimers = {};
  // Per-reassembly SAR Discard timers, keyed by (srcAddress, seqAuth)
  final Map<(int, int), Timer> _incompleteTimers = {};

  // SAR Receiver configuration (spec 4.2.49)
  // ACK timer formula (4.2.49.3): min(SegN + 0.5, ackDelayInc + 1.5) * segmentReceptionInterval
  // ackDelayInc default 0x01 (4.2.49.2), segmentReceptionInterval = (step+1)*10ms, step default 0x05 → 60ms
  static const int _sarAcknowledgmentDelayIncrement = 1;
  static const int _sarReceiverSegmentIntervalMs = 60;
  static const int _sarDiscardTimeoutSec = 10;

  // Number of consecutive segments with seqAuth < lastSeqAuth before we assume the device
  // was reset and lower the stored floor. Matches the SAR Unicast Retransmissions Count
  // default (spec 4.2.48.2: default 3, max 16), so one full retransmit burst triggers recovery.
  static const int _maxConsecutiveRejectionsBeforeReset = 3;
  final Map<int, int> _consecutiveRejections = {};

  void _mergeReceivedFloor(int sourceAddress, int seqAuth) {
    final current = _lastSeqAuth[sourceAddress];
    if (current == null || seqAuth > current) {
      _lastSeqAuth[sourceAddress] = seqAuth;
    }
  }

  Duration _calculateSarAckTimerDuration(int segN) {
    const cap = _sarAcknowledgmentDelayIncrement + 1.5;
    final delayFactor = (segN + 0.5) < cap ? (segN + 0.5) : cap;
    return Duration(milliseconds: (delayFactor * _sarReceiverSegmentIntervalMs).round());
  }

  // Segmentation constants
  /// Maximum payload size in bytes for an unsegmented Access message
  /// Access messages larger than this will be segmented
  static const int maxUnsegmentedAccessSize = 15;

  /// Maximum payload size in bytes for an unsegmented Control message
  /// Control messages larger than this will be segmented
  static const int maxUnsegmentedControlSize = 11;

  /// Maximum payload size in bytes for each segment of an Access message
  static const int accessSegmentSize = 12;

  /// Maximum payload size in bytes for each segment of a Control message
  static const int controlSegmentSize = 8;

  /// Creates a Mesh Message from a Message object
  /// Sets the lower transport layer PDU for the message
  void createMeshMessage({required Message message}) {
    if (message is ControlMessage) {
      // Both proxy configuration and network PDU control messages are wrapped the same way
      message.lowerTransportLayerPdu = wrapControlMessage(
        opcode: message.opcode!,
        upperTransportPdu: message.upperTransportLayerPdu!,
        seq: message.sequenceNumber!,
      );
    } else if (message is AccessMessage) {
      final lowerTransportPdu = wrapAccessMessage(
        upperTransportPdu: message.upperTransportLayerPdu!,
        transMicLength: message.aszmic! == 0
            ? UpperTransportLayer.minimumTransmicLength
            : UpperTransportLayer.maximumTransmicLength,
        akf: message.akf,
        aid: message.aid,
        seq: message.sequenceNumber!,
      );
      message.lowerTransportLayerPdu = lowerTransportPdu;
    }
  }

  /// Wraps an Upper Transport PDU into a Lower Transport Access PDU
  /// An Access message may be sent in up to 32 segments of 12 octets each. This implies that the maximum
  /// number of octets is 384 including the TransMIC field.
  ///
  /// [upperTransportPdu] is the U pper Transport PDU to wrap (0 to 379 octets)
  /// [transMicLength] is the length of the Transport MIC (4 or 8 octets)
  /// [akf] is the Application Key Flag (1 bit)
  /// set to 1 if an Application Key is used for the Access Message encryption
  /// set to 0 if the device Key is used for the Access Message encryption
  /// [aid] is the Application Key Identifier (6 bits)
  /// if AKF is 0, AID is not used
  /// [seq] is the sequence number of the Access Message (3 bytes)
  /// Returns a list of Lower Transport Access PDUs
  @visibleForTesting
  List<List<int>> wrapAccessMessage({
    required List<int> upperTransportPdu,
    required int transMicLength,
    required int akf,
    required int? aid,
    required List<int> seq,
  }) {
    if (akf == 1) {
      assert(aid != null && aid >= 0 && aid <= 0x3F, 'AID must be between 0 and 0x3F');
    }
    assert(transMicLength == 4 || transMicLength == 8, 'TransMicLength must be 4 or 8');
    final maxUpperTransportPduLength = 384 - transMicLength;
    assert(
      upperTransportPdu.length <= maxUpperTransportPduLength,
      'Upper Transport PDU must be at most $maxUpperTransportPduLength octets',
    );

    // If the upper transport PDU is less than or equal to the max unsegmented size for Access messages, it is unsegmented
    final seg = upperTransportPdu.length <= maxUnsegmentedAccessSize ? 0 : 1;

    if (seg == 0) {
      // Unsegmented Access Message
      // First byte format for Unsegmented Access Message:
      // | Field                       | Size (bits) | Description                      | Req. |
      // |-----------------------------|-------------|----------------------------------|------|
      // | SEG                         | 1           | Set to Unsegmented Message       | M    |
      // | AKF                         | 1           | Application Key Flag             | M    |
      // | AID                         | 6           | Application key identifier       | M    |
      // | Upper Transport Access PDU  | 40 to 120   | The Upper Transport Access PDU   | M    |
      //
      // First byte format: SEG(0) | AKF(1) | AID(6)
      final int firstByte;
      if (akf == 1) {
        firstByte = (seg << 7) | (akf << 6) | (aid! & 0x3F);
      } else {
        firstByte = (seg << 7) | (0 & 0x3F);
      }

      // For unsegmented messages, we return a single PDU
      final lowerTransportPdu = [firstByte, ...upperTransportPdu];

      _printUnsegmentedAccessMessageLowerTransportPdu(lowerTransportPdu);
      return [lowerTransportPdu];
    } else {
      // Segmented Access Message
      // For segmented messages, we need to split the upper transport PDU into segments
      // Segmented Access Message format:
      // | Field    | Size (bits) | Description                                |
      // |----------|-------------|--------------------------------------------|
      // | SEG      | 1           | Set to Segmented Message                   |
      // | AKF      | 1           | Application Key Flag                       |
      // | AID      | 6           | Application key identifier                 |
      // | SZMIC    | 1           | Size of the TransMIC field                 |
      // | SeqZero  | 13          | Least significant bits of SeqAuth          |
      // | SegO     | 5           | Segment Offset number                      |
      // | SegN     | 5           | Last Segment number                        |
      // | Segment m| 8 to 96     | Segment m of the Upper Transport Access PDU|

      // Calculate the number of segments needed
      // Each segment can carry up to accessSegmentSize octets of data
      const segmentSize = accessSegmentSize;
      final segN = (upperTransportPdu.length - 1) ~/ segmentSize; // Last segment number (0-based)

      final sequenceNumber = (seq[0] << 16) | (seq[1] << 8) | seq[2];
      final seqZero = MeshUtils.calculateSeqZero(sequenceNumber);

      // SZMIC is 1 if TransMIC is 8 octets, 0 if TransMIC is 4 octets
      final szmic = transMicLength == 8 ? 1 : 0;

      final segments = <List<int>>[];

      for (int segO = 0; segO <= segN; segO++) {
        // Calculate start and end indices for this segment
        final startIndex = segO * segmentSize;
        final endIndex = (segO + 1) * segmentSize;
        final segmentData = upperTransportPdu.sublist(
          startIndex,
          endIndex > upperTransportPdu.length ? upperTransportPdu.length : endIndex,
        );

        // First byte: SEG(1) | AKF(1) | AID(6)
        final int firstByte;
        if (akf == 1) {
          firstByte = (1 << 7) | (1 << 6) | (aid! & 0x3F);
        } else {
          firstByte = (1 << 7) | (0 & 0x3F);
        }

        // Second and third bytes: SZMIC(1) | SeqZero(13) | SegO(5) | SegN(5)
        // We need to pack these fields into 3 bytes (24 bits)
        final secondByte = ((szmic & 0x01) << 7) | ((seqZero >> 6) & 0x7F);
        final thirdByte = ((seqZero & 0x3F) << 2) | ((segO >> 3) & 0x03);
        final fourthByte = ((segO & 0x07) << 5) | (segN & 0x1F);

        // Construct the segment
        final segment = [firstByte, secondByte, thirdByte, fourthByte, ...segmentData];

        segments.add(segment);
      }
      _printSegmentedAccessMessageLowerTransportPdu(segments);
      return segments;
    }
  }

  /// Wraps a Transport Control PDU into a Lower Transport Control PDU
  ///
  /// [opcode] is the opcode of the control message
  /// [upperTransportPdu] is the Upper Transport PDU to wrap
  /// [seq] is the sequence number of the Control Message (3 bytes)
  /// Returns a list of Lower Transport Control PDUs
  @visibleForTesting
  List<List<int>> wrapControlMessage({
    required int opcode,
    required List<int> upperTransportPdu,
    required List<int> seq,
  }) {
    assert(opcode >= 0 && opcode <= 0x7F, 'Opcode must be between 0 and 0x7F');
    assert(upperTransportPdu.length <= 380, 'Upper Transport PDU must be at most 380 octets');
    // Control messages have a different threshold than Access messages
    final seg = upperTransportPdu.length <= maxUnsegmentedControlSize ? 0 : 1;

    if (seg == 0) {
      // Unsegmented Transport Control message
      // | Field                     | Size (bits) | Description                           |
      // |---------------------------|-------------|---------------------------------------|
      // | SEG                       | 1           | Set to Unsegmented Transport Message  |
      // | Opcode                    | 7           | Transport Control Opcode              |
      // | Parameters                | 0 to 88     | Transport Control Message parameters  |
      //
      // First byte format: SEG(0) | Opcode(7)
      final firstByte = opcode & 0x7F;
      final lowerTransportPdu = [firstByte, ...upperTransportPdu];

      _printUnsegmentedControlMessageLowerTransportPdu(lowerTransportPdu);
      return [lowerTransportPdu];
    } else {
      // Segmented Transport Control message
      // | Field     | Size (bits) | Description                                    |
      // |-----------|-------------|------------------------------------------------|
      // | SEG       | 1           | Set to Segmented Transport Message             |
      // | Opcode    | 7           | Transport Control Opcode                       |
      // | RFU       | 1           | Reserved for Future Use                        |
      // | SeqZero   | 13          | Least significant bits of SeqAuth              |
      // | SegO      | 5           | Segment Offset number                          |
      // | SegN      | 5           | Last Segment number                            |
      // | Segment m | 8 to 64     | Segment m of the Upper Transport Control PDU   |

      // Calculate the number of segments needed
      // Each segment can carry up to controlSegmentSize octets of data
      const segmentSize = controlSegmentSize;
      final segN = (upperTransportPdu.length - 1) ~/ segmentSize; // Last segment number (0-based)

      final sequenceNumber = (seq[0] << 16) | (seq[1] << 8) | seq[2];
      final seqZero = MeshUtils.calculateSeqZero(sequenceNumber);

      final segments = <List<int>>[];

      for (int segO = 0; segO <= segN; segO++) {
        // Calculate start and end indices for this segment
        final startIndex = segO * segmentSize;
        final endIndex = (segO + 1) * segmentSize;
        final segmentData = upperTransportPdu.sublist(
          startIndex,
          endIndex > upperTransportPdu.length ? upperTransportPdu.length : endIndex,
        );

        // First byte: SEG(1) | Opcode(7)
        final firstByte = (1 << 7) | (opcode & 0x7F);

        // Second byte: RFU(1) | SeqZero(7 most significant bits)
        // RFU is bit 7 (set to 0), SeqZero's 7 most significant bits are bits 6-0
        final secondByte = (0 << 7) | ((seqZero >> 6) & 0x7F);

        // Third byte: SeqZero(6 least significant bits) | SegO(2 most significant bits)
        // SeqZero's 6 least significant bits are bits 7-2, SegO's 2 most significant bits are bits 1-0
        final thirdByte = ((seqZero & 0x3F) << 2) | ((segO >> 3) & 0x03);

        // Fourth byte: SegO(3 least significant bits) | SegN(5)
        // SegO's 3 least significant bits are bits 7-5, SegN is bits 4-0
        final fourthByte = ((segO & 0x07) << 5) | (segN & 0x1F);

        final segment = [firstByte, secondByte, thirdByte, fourthByte, ...segmentData];
        segments.add(segment);
      }

      _printSegmentedControlMessageLowerTransportPdu(segments);
      return segments;
    }
  }

  /// Process a Lower Transport PDU and set the appropriate values on the ReceivedMessage
  Future<void> processLowerTransportPdu({required ReceivedMessage message}) async {
    if (message.lowerTransportLayerPdu == null || message.lowerTransportLayerPdu!.isEmpty) {
      _logger.rx('No lower transport PDU to process', level: ChirpLogLevel.error);
      return;
    }

    // Process each PDU
    final List<int> upperTransportLayerPdu = [];

    for (final pdu in message.lowerTransportLayerPdu!) {
      // Check if it's a control or access message by looking at CTL bit
      if (message.ctl == 1) {
        // Control message
        final unwrapped = await unwrapControlMessage(
          lowerTransportPdu: pdu,
          src: message.src!,
          dst: message.dst!,
          ttl: message.ttl,
          seq: message.sequenceNumber!,
          ivIndex: message.ivIndex!,
        );

        if (unwrapped != null) {
          upperTransportLayerPdu.addAll(unwrapped.upperTransportPdu);
          message.opcode = unwrapped.opcode;
          message.aszmic = 0;
        }
      } else {
        // Access message
        final unwrapped = await unwrapAccessMessage(
          lowerTransportPdu: pdu,
          src: message.src!,
          dst: message.dst!,
          ttl: message.ttl,
          seq: message.sequenceNumber!,
          ivIndex: message.ivIndex!,
        );

        if (unwrapped != null) {
          upperTransportLayerPdu.addAll(unwrapped.upperTransportPdu);
          message.akf = unwrapped.akf;
          message.aid = unwrapped.aid;
          message.sequenceNumber = HexUtils.int24toBytes(unwrapped.sequenceNumber);
          message.aszmic = unwrapped.aszmic;
        }
      }
    }

    // Set the upper transport layer PDU if we have data
    if (upperTransportLayerPdu.isNotEmpty) {
      message.upperTransportLayerPdu = upperTransportLayerPdu;
    } else {
      _logger.rx('No upper transport layer PDU to process yet', level: ChirpLogLevel.trace);
    }
  }

  /// Unwraps a Lower Transport Access PDU into an Upper Transport Access PDU
  ///
  /// [lowerTransportPdu] is the Lower Transport Access PDU to unwrap (0 to 380 octets)
  /// [src] Source address of the message
  /// [dst] Destination address of the message
  /// [ttl] TTL of the message
  /// [seq] Sequence number of the message
  /// [ivIndex] IV Index
  /// Returns the Upper Transport Access PDU or null if the message is incomplete
  @visibleForTesting
  Future<({List<int> upperTransportPdu, int akf, int aid, int sequenceNumber, int aszmic})?> unwrapAccessMessage({
    required List<int> lowerTransportPdu,
    required List<int> src,
    required List<int> dst,
    required int ttl,
    required List<int> seq,
    required List<int> ivIndex,
  }) async {
    // Check if message is segmented by looking at SEG bit (MSB of first byte)
    final seg = (lowerTransportPdu[0] >> 7) & 0x01;
    final akf = (lowerTransportPdu[0] >> 6) & 0x01;
    final aid = lowerTransportPdu[0] & 0x3F;

    if (seg == 0) {
      // Unsegmented Access Message
      // Format: SEG(0) | AKF(1) | AID(6) | Upper Transport Access PDU
      _printUnwrapUnsegmentedAccessMessageUpperTransportPdu(lowerTransportPdu);

      // Return the Upper Transport PDU (everything after the first byte)
      return (
        upperTransportPdu: lowerTransportPdu.sublist(1),
        akf: akf,
        aid: aid,
        sequenceNumber: (seq[0] << 16) | (seq[1] << 8) | seq[2],
        aszmic: 0,
      );
    } else {
      // Segmented Access Message
      // Extract SZMIC and SeqZero from bytes 1-2 as an integer
      final szmic = (lowerTransportPdu[1] >> 7) & 0x01;
      final seqZero = ((lowerTransportPdu[1] & 0x7F) << 6) | ((lowerTransportPdu[2] >> 2) & 0x3F);
      final segO = ((lowerTransportPdu[2] & 0x03) << 3) | ((lowerTransportPdu[3] >> 5) & 0x07);
      final segN = lowerTransportPdu[3] & 0x1F;

      // Calculate SeqAuth
      final sequenceNumber = (seq[0] << 16) | (seq[1] << 8) | seq[2];
      final sequenceAuth = MeshUtils.calculateSeqAuth(sequenceNumber: sequenceNumber, seqZero: seqZero);
      final seqAuth = (HexUtils.int32fromBytes(ivIndex) << 24) | sequenceAuth;

      // Replay protection: Check if this seqAuth was already successfully processed
      final srcInt = (src[0] << 8) | src[1];

      // Diagnostic: log every received segment raw — a segmented message whose
      // remainder never arrives (see "Message reassembly timed out") points at a
      // sender bug or a parsing bug here; the raw PDU tells the two apart.
      _logger.rx(
        'RX segmented access segment: raw=${lowerTransportPdu.toByteString()} '
        'seqZero=$seqZero segO=$segO segN=$segN seqAuth=$seqAuth src=0x${srcInt.toRadixString(16)}',
      );
      if (await _isSegmentReplay(
        sourceAddress: srcInt,
        seqAuth: seqAuth,
        seqZero: seqZero,
        src: src,
        dst: dst,
        ttl: ttl,
        segN: segN,
        ivIndex: ivIndex,
        isAccessMessage: true,
      )) {
        return null;
      }

      _printUnwrapSegmentedAccessMessageUpperTransportPdu(lowerTransportPdu);

      final bufferKey = (srcInt, seqAuth);

      // Restart SAR Discard timer (incomplete timer) per spec 3.5.3.4
      _initIncompleteTimer(
        sourceMeshAddress: srcInt,
        seqAuth: seqAuth,
        src: src,
        dst: dst,
        ivIndex: ivIndex,
        segO: segO + 1,
        restart: true,
      );

      final SegmentedMessage segmentedMessage;
      if (_segmentedAccessMessageBuffer[bufferKey] != null) {
        _logger.rx('Reassembly buffer already exists for src=$srcInt seqAuth=$seqAuth', level: ChirpLogLevel.trace);
        segmentedMessage = _segmentedAccessMessageBuffer[bufferKey]!;
      } else {
        _logger.rx('Creating new reassembly buffer for src=$srcInt seqAuth=$seqAuth', level: ChirpLogLevel.trace);
        segmentedMessage = SegmentedMessage(firstSequenceNumber: sequenceAuth, seqAuth: seqAuth, segN: segN);
      }

      // Add the segment to the reassembly buffer
      segmentedMessage.segments[segO] = lowerTransportPdu.sublist(4);
      if (sequenceNumber > segmentedMessage.highestNetworkSequence) {
        segmentedMessage.highestNetworkSequence = sequenceNumber;
      }
      _segmentedAccessMessageBuffer[bufferKey] = segmentedMessage;

      // Update block acknowledgment by setting the bit for this segment
      final currentBlockAck = _segmentedAccessMessageBlockAcks[bufferKey] ?? 0;
      _segmentedAccessMessageBlockAcks[bufferKey] = BlockAcknowledgementMessage.calculateBlockAcknowledgementFromSegO(
        segO: segO,
        blockAck: currentBlockAck,
      );

      // Check if we have all segments — "Last Segment" per spec Table 3.24
      if (segmentedMessage.isComplete()) {
        _segmentedAccessMessageAcknowledgementTimers[bufferKey]?.cancel();
        _segmentedAccessMessageAcknowledgementTimers.remove(bufferKey);
        _cancelIncompleteTimer(bufferKey);

        // Per spec 3.5.3.4: Only send segment ACKs for messages addressed to a unicast address.
        if (MeshUtils.isUnicastAddress(dst)) {
          await _sendBlockAck(
            sourceMeshAddress: srcInt,
            seqAuth: seqAuth,
            seqZero: seqZero,
            ttl: ttl,
            src: dst,
            dst: src,
            segN: segN,
            ivIndex: ivIndex,
            isAccessMessage: true,
          );
        }

        final upperTransportPdu = segmentedMessage.reassembledMessage!;
        _logger.rx('Reassembled access message: ${upperTransportPdu.toByteString()}');

        final accepted = await _updateSeqAuth(
          seqAuth: seqAuth,
          src: src,
          networkSequence: (seqAuth & ~0xFFFFFF) | segmentedMessage.highestNetworkSequence,
        );

        _segmentedAccessMessageBuffer.remove(bufferKey);
        _segmentedAccessMessageBlockAcks.remove(bufferKey);
        if (!accepted) {
          return null;
        }

        return (
          upperTransportPdu: upperTransportPdu,
          akf: akf,
          aid: aid,
          sequenceNumber: segmentedMessage.firstSequenceNumber,
          aszmic: szmic,
        );
      } else {
        // "First Segment" or "Next Segment" — message incomplete
        final receivedSegments = segmentedMessage.segments.keys.toList()..sort();
        final missingCount = (segN + 1) - segmentedMessage.segments.length;
        _logger.rx(
          'Access message reassembly in progress: src=0x${srcInt.toRadixString(16)} seqAuth=$seqAuth, '
          'received segments $receivedSegments of ${segN + 1} total, waiting for $missingCount more',
        );

        // Per spec 3.5.3.4: Only start SAR ACK timer for messages addressed to a unicast address.
        if (MeshUtils.isUnicastAddress(dst)) {
          _restartSarAckTimer(
            sourceMeshAddress: srcInt,
            seqAuth: seqAuth,
            seqZero: seqZero,
            ttl: ttl,
            src: dst,
            dst: src,
            segN: segN,
            ivIndex: ivIndex,
            isAccessMessage: true,
          );
        }
      }
    }
    return null;
  }

  /// Unwraps a Lower Transport Control PDU into an Upper Transport Control PDU
  ///
  /// [lowerTransportPdu] is the Lower Transport Control PDU to unwrap (0 to 380 octets)
  /// [src] Source address of the message
  /// [dst] Destination address of the message
  /// [ttl] TTL of the message
  /// [seq] Sequence number of the message
  /// [ivIndex] IV Index
  /// Returns the Upper Transport Control PDU or null if the message is incomplete
  @visibleForTesting
  Future<({List<int> upperTransportPdu, int opcode, int sequenceNumber})?> unwrapControlMessage({
    required List<int> lowerTransportPdu,
    required List<int> src,
    required List<int> dst,
    required int ttl,
    required List<int> seq,
    required List<int> ivIndex,
  }) async {
    // Check if message is segmented by looking at SEG bit (MSB of first byte)
    final seg = (lowerTransportPdu[0] >> 7) & 0x01;
    final opcode = lowerTransportPdu[0] & 0x7F;

    if (seg == 0) {
      // Unsegmented Control Message
      // Format: SEG(0) | Opcode(7) | Parameters
      _printUnwrapUnsegmentedControlMessageUpperTransportPdu(lowerTransportPdu);

      final upperTransportPdu = lowerTransportPdu.sublist(1);

      // Return the Parameters (everything after the first byte)
      return (
        upperTransportPdu: upperTransportPdu,
        opcode: opcode,
        sequenceNumber: (seq[0] << 16) | (seq[1] << 8) | seq[2],
      );
    } else {
      // Segmented Control Message
      // Extract SeqZero from bytes 1-2
      final seqZero = ((lowerTransportPdu[1] & 0x7F) << 6) | ((lowerTransportPdu[2] >> 2) & 0x3F);
      final segO = ((lowerTransportPdu[2] & 0x03) << 3) | ((lowerTransportPdu[3] >> 5) & 0x07);
      final segN = lowerTransportPdu[3] & 0x1F;

      // Calculate SeqAuth
      final sequenceNumber = (seq[0] << 16) | (seq[1] << 8) | seq[2];
      final sequenceAuth = MeshUtils.calculateSeqAuth(sequenceNumber: sequenceNumber, seqZero: seqZero);
      final seqAuth = (HexUtils.int32fromBytes(ivIndex) << 24) | sequenceAuth;

      // Replay protection: Check if this seqAuth was already successfully processed
      final srcInt = (src[0] << 8) | src[1];

      // Diagnostic: control messages (e.g. heartbeats) should normally fit
      // unsegmented — a segmented one whose remainder never arrives (see
      // "Message reassembly timed out") points at a sender bug or a parsing
      // bug here; the raw PDU tells the two apart.
      _logger.rx(
        'RX segmented control segment: raw=${lowerTransportPdu.toByteString()} '
        'opcode=0x${opcode.toRadixString(16)} seqZero=$seqZero segO=$segO segN=$segN '
        'seqAuth=$seqAuth src=0x${srcInt.toRadixString(16)}',
      );
      if (await _isSegmentReplay(
        sourceAddress: srcInt,
        seqAuth: seqAuth,
        seqZero: seqZero,
        src: src,
        dst: dst,
        ttl: ttl,
        segN: segN,
        ivIndex: ivIndex,
        isAccessMessage: false,
      )) {
        return null;
      }

      _printUnwrapSegmentedControlMessageUpperTransportPdu(lowerTransportPdu);

      final bufferKey = (srcInt, seqAuth);

      // Restart SAR Discard timer (incomplete timer) per spec 3.5.3.4
      _initIncompleteTimer(
        sourceMeshAddress: srcInt,
        seqAuth: seqAuth,
        src: src,
        dst: dst,
        ivIndex: ivIndex,
        segO: segO + 1,
        restart: true,
      );

      final SegmentedMessage segmentedMessage;
      if (_segmentedControlMessageBuffer[bufferKey] != null) {
        _logger.rx('Reassembly buffer already exists for src=$srcInt seqAuth=$seqAuth', level: ChirpLogLevel.trace);
        segmentedMessage = _segmentedControlMessageBuffer[bufferKey]!;
      } else {
        _logger.rx('Creating new reassembly buffer for src=$srcInt seqAuth=$seqAuth', level: ChirpLogLevel.trace);
        segmentedMessage = SegmentedMessage(firstSequenceNumber: sequenceAuth, seqAuth: seqAuth, segN: segN);
      }
      segmentedMessage.segments[segO] = lowerTransportPdu.sublist(4);
      if (sequenceNumber > segmentedMessage.highestNetworkSequence) {
        segmentedMessage.highestNetworkSequence = sequenceNumber;
      }

      _segmentedControlMessageBuffer[bufferKey] = segmentedMessage;

      // Update block acknowledgment by setting the bit for this segment
      final currentBlockAck = _segmentedControlMessageBlockAcks[bufferKey] ?? 0;
      _segmentedControlMessageBlockAcks[bufferKey] = BlockAcknowledgementMessage.calculateBlockAcknowledgementFromSegO(
        segO: segO,
        blockAck: currentBlockAck,
      );

      // Check if we have all segments — "Last Segment" per spec Table 3.24
      if (segmentedMessage.isComplete()) {
        _segmentedControlMessageAcknowledgementTimers[bufferKey]?.cancel();
        _segmentedControlMessageAcknowledgementTimers.remove(bufferKey);
        _cancelIncompleteTimer(bufferKey);

        // Per spec 3.5.3.4: Only send segment ACKs for messages addressed to a unicast address.
        if (MeshUtils.isUnicastAddress(dst)) {
          await _sendBlockAck(
            sourceMeshAddress: srcInt,
            seqAuth: seqAuth,
            seqZero: seqZero,
            ttl: ttl,
            src: dst,
            dst: src,
            segN: segN,
            ivIndex: ivIndex,
            isAccessMessage: false,
          );
        }

        final upperTransportPdu = segmentedMessage.reassembledMessage!;
        _logger.rx('Reassembled control message: ${upperTransportPdu.toByteString()}');

        final accepted = await _updateSeqAuth(
          seqAuth: seqAuth,
          src: src,
          networkSequence: (seqAuth & ~0xFFFFFF) | segmentedMessage.highestNetworkSequence,
        );

        _segmentedControlMessageBuffer.remove(bufferKey);
        _segmentedControlMessageBlockAcks.remove(bufferKey);
        if (!accepted) {
          return null;
        }

        return (
          upperTransportPdu: upperTransportPdu,
          opcode: opcode,
          sequenceNumber: (seq[0] << 16) | (seq[1] << 8) | seq[2],
        );
      } else {
        final receivedSegments = segmentedMessage.segments.keys.toList()..sort();
        final missingCount = (segN + 1) - segmentedMessage.segments.length;
        _logger.rx(
          'Control message reassembly in progress: src=0x${srcInt.toRadixString(16)} seqAuth=$seqAuth, '
          'received segments $receivedSegments of ${segN + 1} total, waiting for $missingCount more',
        );

        // Per spec 3.5.3.4: Only start SAR ACK timer for messages addressed to a unicast address.
        if (MeshUtils.isUnicastAddress(dst)) {
          _restartSarAckTimer(
            sourceMeshAddress: srcInt,
            seqAuth: seqAuth,
            seqZero: seqZero,
            ttl: ttl,
            src: dst,
            dst: src,
            segN: segN,
            ivIndex: ivIndex,
            isAccessMessage: false,
          );
        }

        return null;
      }
    }
  }

  Future<bool> _isSegmentReplay({
    required int sourceAddress,
    required int seqAuth,
    required int seqZero,
    required List<int> src,
    required List<int> dst,
    required int ttl,
    required int segN,
    required List<int> ivIndex,
    required bool isAccessMessage,
  }) async {
    // Another proxy may have completed this source's message since our last segment.
    final sharedFloor = await _storage.getLastReceivedSeqAuth(sourceAddress);
    if (sharedFloor != null) {
      _mergeReceivedFloor(sourceAddress, sharedFloor);
    }
    final acceptedFloor = _lastSeqAuth[sourceAddress];
    final discardedFloor = _discardedSeqAuth[(sourceAddress, HexUtils.int16fromBytes(dst))];
    if (seqAuth == discardedFloor) {
      _consecutiveRejections.remove(sourceAddress);
      return true;
    }
    if (seqAuth == acceptedFloor) {
      _consecutiveRejections.remove(sourceAddress);
      // A failed replay write must be retried without delivering the message again.
      try {
        await _storage.storeLastReceivedSeqAuth(sourceAddress, seqAuth);
      } catch (error, stackTrace) {
        _logger.error('Failed to retry received SeqAuth persistence: $error\n$stackTrace');
      }
      if (MeshUtils.isUnicastAddress(dst)) {
        await _sendBlockAck(
          sourceMeshAddress: sourceAddress,
          seqAuth: seqAuth,
          seqZero: seqZero,
          ttl: ttl,
          src: dst,
          dst: src,
          segN: segN,
          ivIndex: ivIndex,
          isAccessMessage: isAccessMessage,
          blockAckOverride: (1 << (segN + 1)) - 1,
        );
      }
      return true;
    }
    final floor = acceptedFloor == null
        ? discardedFloor
        : discardedFloor == null || acceptedFloor > discardedFloor
        ? acceptedFloor
        : discardedFloor;
    if (floor == null || seqAuth > floor) {
      _consecutiveRejections.remove(sourceAddress);
      return false;
    }
    if ((seqAuth >> 24) != (floor >> 24)) {
      // Traffic from a previous IV epoch cannot indicate a same-epoch source reset.
      _consecutiveRejections.remove(sourceAddress);
      return true;
    }
    final rejections = (_consecutiveRejections[sourceAddress] ?? 0) + 1;
    _consecutiveRejections[sourceAddress] = rejections;
    if (rejections >= _maxConsecutiveRejectionsBeforeReset) {
      // Preserve the existing source-reset policy within its current epoch only.
      // The triggering message remains rejected; only a newer one may be delivered.
      _consecutiveRejections.remove(sourceAddress);
      try {
        if (await _storage.resetReceivedSource(sourceAddress, seqAuth)) {
          _clearSourceReassembly(sourceAddress);
          _lastSeqAuth[sourceAddress] = seqAuth;
          _logger.warning('Reset same-epoch receive floor for source $sourceAddress to $seqAuth');
        }
      } catch (error, stackTrace) {
        _logger.error('Failed to reset received SeqAuth floor: $error\n$stackTrace');
      }
    }
    return true;
  }

  /// Cancels outstanding timers and releases reassembly state when this layer is no longer needed.
  void dispose() {
    for (final timer in _segmentedAccessMessageAcknowledgementTimers.values) {
      timer.cancel();
    }
    _segmentedAccessMessageAcknowledgementTimers.clear();
    for (final timer in _segmentedControlMessageAcknowledgementTimers.values) {
      timer.cancel();
    }
    _segmentedControlMessageAcknowledgementTimers.clear();
    for (final timer in _incompleteTimers.values) {
      timer.cancel();
    }
    _incompleteTimers.clear();
    _segmentedAccessMessageBuffer.clear();
    _segmentedControlMessageBuffer.clear();
    _segmentedAccessMessageBlockAcks.clear();
    _segmentedControlMessageBlockAcks.clear();
    _discardedSeqAuth.clear();
  }

  void _clearSourceReassembly(int sourceAddress) {
    // Old timers must not restore a discard floor after the source's reset recovery.
    for (final timers in [
      _segmentedAccessMessageAcknowledgementTimers,
      _segmentedControlMessageAcknowledgementTimers,
      _incompleteTimers,
    ]) {
      timers.removeWhere((key, timer) {
        if (key.$1 != sourceAddress) {
          return false;
        }
        timer.cancel();
        return true;
      });
    }
    _segmentedAccessMessageBuffer.removeWhere((key, _) => key.$1 == sourceAddress);
    _segmentedControlMessageBuffer.removeWhere((key, _) => key.$1 == sourceAddress);
    _segmentedAccessMessageBlockAcks.removeWhere((key, _) => key.$1 == sourceAddress);
    _segmentedControlMessageBlockAcks.removeWhere((key, _) => key.$1 == sourceAddress);
    _discardedSeqAuth.removeWhere((key, _) => key.$1 == sourceAddress);
  }

  /// SAR Discard timer — restarts from initial value on each segment (spec 3.5.3.4).
  void _initIncompleteTimer({
    required int sourceMeshAddress,
    required int seqAuth,
    required List<int> src,
    required List<int> dst,
    required List<int> ivIndex,
    required int segO,
    bool restart = false,
  }) {
    final timerKey = (sourceMeshAddress, seqAuth);
    if (restart) {
      _cancelIncompleteTimer(timerKey);
    }

    if (_incompleteTimers[timerKey]?.isActive == true) {
      return;
    }

    const timeout = Duration(seconds: _sarDiscardTimeoutSec);
    _incompleteTimers[timerKey] = Timer(timeout, () {
      _logger.rx('SAR Discard timer expired');
      _incompleteTimers.remove(timerKey);
      _segmentedAccessMessageAcknowledgementTimers.remove(timerKey)?.cancel();
      _segmentedControlMessageAcknowledgementTimers.remove(timerKey)?.cancel();
      _segmentedAccessMessageBuffer.remove(timerKey);
      _segmentedControlMessageBuffer.remove(timerKey);
      _segmentedAccessMessageBlockAcks.remove(timerKey);
      _segmentedControlMessageBlockAcks.remove(timerKey);

      final addressPair = (sourceMeshAddress, HexUtils.int16fromBytes(dst));
      final discardedSeqAuth = _discardedSeqAuth[addressPair];
      if (discardedSeqAuth == null || seqAuth > discardedSeqAuth) {
        _discardedSeqAuth[addressPair] = seqAuth;
      }
      _callback.onIncompleteTimerExpired(src, segO);
    });
  }

  void _cancelIncompleteTimer((int, int) timerKey) {
    _incompleteTimers[timerKey]?.cancel();
    _incompleteTimers.remove(timerKey);
  }

  /// (Re)starts the SAR Acknowledgment timer per Spec 3.5.3.4.
  ///
  /// The spec says "start from initial value" on both First Segment and Next Segment,
  /// which means the timer is CANCELLED and RESTARTED every time a new segment arrives.
  /// When the timer expires, a Segment Acknowledgment message is sent.
  void _restartSarAckTimer({
    required int sourceMeshAddress,
    required int seqAuth,
    required int seqZero,
    required int ttl,
    required List<int> src,
    required List<int> dst,
    required int segN,
    required List<int> ivIndex,
    required bool isAccessMessage,
  }) {
    final duration = _calculateSarAckTimerDuration(segN);
    final timerKey = (sourceMeshAddress, seqAuth);

    if (isAccessMessage) {
      _segmentedAccessMessageAcknowledgementTimers[timerKey]?.cancel();
      _logger.rx(
        'SAR ACK timer (re)started for access message: ${duration.inMilliseconds}ms (segN=$segN, src=0x${sourceMeshAddress.toRadixString(16)})',
        level: ChirpLogLevel.trace,
      );
      _segmentedAccessMessageAcknowledgementTimers[timerKey] = Timer(duration, () {
        _logger.debug('SAR ACK timer expired for access message');
        _segmentedAccessMessageAcknowledgementTimers.remove(timerKey);
        _sendBlockAck(
          sourceMeshAddress: sourceMeshAddress,
          seqAuth: seqAuth,
          seqZero: seqZero,
          ttl: ttl,
          src: src,
          dst: dst,
          segN: segN,
          ivIndex: ivIndex,
          isAccessMessage: true,
        );
      });
    } else {
      _segmentedControlMessageAcknowledgementTimers[timerKey]?.cancel();
      _logger.rx(
        'SAR ACK timer (re)started for control message: ${duration.inMilliseconds}ms (segN=$segN, src=0x${sourceMeshAddress.toRadixString(16)})',
        level: ChirpLogLevel.trace,
      );
      _segmentedControlMessageAcknowledgementTimers[timerKey] = Timer(duration, () {
        _logger.debug('SAR ACK timer expired for control message');
        _segmentedControlMessageAcknowledgementTimers.remove(timerKey);
        _sendBlockAck(
          sourceMeshAddress: sourceMeshAddress,
          seqAuth: seqAuth,
          seqZero: seqZero,
          ttl: ttl,
          src: src,
          dst: dst,
          segN: segN,
          ivIndex: ivIndex,
          isAccessMessage: false,
        );
      });
    }
  }

  /// Send block acknowledgement for segmented messages
  ///
  /// [seqAuth] Sequence authentication value
  /// [seqZero] Least significant 13-bits of the SeqAuth as 2 bytes
  /// [ttl] TTL of the segmented messages
  /// [src] Source address (element address)
  /// [dst] Destination address
  /// [segN] Total number of segments
  /// [ivIndex] IV Index
  /// [isAccessMessage] True for access messages, false for control messages
  Future<void> _sendBlockAck({
    required int sourceMeshAddress,
    required int seqAuth,
    required int seqZero,
    required int ttl,
    required List<int> src,
    required List<int> dst,
    required int segN,
    required List<int> ivIndex,
    required bool isAccessMessage,
    // When set, overrides the blockAck lookup from the reassembly buffer.
    // Used when re-sending an ACK for an already-fully-received message whose
    // buffer has already been cleaned up (spec 3.5.3.3 retransmission handling).
    int? blockAckOverride,
  }) async {
    final bufferKey = (sourceMeshAddress, seqAuth);
    final blockAck =
        blockAckOverride ??
        (isAccessMessage
            ? (_segmentedAccessMessageBlockAcks[bufferKey] ?? 0)
            : (_segmentedControlMessageBlockAcks[bufferKey] ?? 0));

    // Convert int to 4-byte array (little-endian) for checking if all segments are received
    final blockAckArray = [
      (blockAck >> 0) & 0xFF,
      (blockAck >> 8) & 0xFF,
      (blockAck >> 16) & 0xFF,
      (blockAck >> 24) & 0xFF,
    ];

    final allSegmentsReceived = BlockAcknowledgementMessage.hasAllSegmentsBeenReceived(blockAckArray, segN);
    if (allSegmentsReceived) {
      _logger.rx('All segments received, cancelling incomplete segments timer', level: ChirpLogLevel.trace);
      _cancelIncompleteTimer(bufferKey);
    }

    final acknowledgementPayload = _createAcknowledgementPayload(seqZero: seqZero, blockAcknowledgement: blockAck);

    _logger.tx('Sending block acknowledgement: ${acknowledgementPayload.toByteString()}');
    final controlMessage = ControlMessage.blockAcknowledgment(acknowledgementPayload);
    controlMessage.ttl = ttl;
    controlMessage.src = src;
    controlMessage.dst = dst;
    controlMessage.ivIndex = ivIndex;

    await _callback.sendSegmentAcknowledgementMessage(controlMessage);
    if (isAccessMessage) {
      _segmentedAccessMessageAcknowledgementTimers[bufferKey]?.cancel();
      _segmentedAccessMessageAcknowledgementTimers.remove(bufferKey);
    } else {
      _segmentedControlMessageAcknowledgementTimers[bufferKey]?.cancel();
      _segmentedControlMessageAcknowledgementTimers.remove(bufferKey);
    }
  }

  /// Creates the acknowledgement parameters
  ///
  /// [seqZero] Least significant 13-bits of the SeqAuth as 2 bytes
  /// [blockAcknowledgement] Block acknowledgement as a 32-bit integer
  /// Returns acknowledgement parameters
  List<int> _createAcknowledgementPayload({required int seqZero, required int blockAcknowledgement}) {
    const obo = 0;
    const rfu = 0;

    // Byte 1: OBO (1 Bit) | SeqZero[12:6] (lower 7 Bits von SeqZero)
    final byte1 = (obo << 7) | ((seqZero >> 6) & 0x7F);

    // Byte 2: SeqZero[5:0] (higher 6 Bits von SeqZero) | RFU (2 Bits)
    final byte2 = ((seqZero & 0x3F) << 2) | (rfu & 0x03);

    // Convert 32-bit int to 4-byte array (big-endian for wire format)
    // The receiver reverses these bytes, so we send MSB first
    return [
      byte1,
      byte2,
      (blockAcknowledgement >> 24) & 0xFF, // BlockAck[31:24] - MSB
      (blockAcknowledgement >> 16) & 0xFF, // BlockAck[23:16]
      (blockAcknowledgement >> 8) & 0xFF, // BlockAck[15:8]
      (blockAcknowledgement >> 0) & 0xFF, // BlockAck[7:0] - LSB
    ];
  }

  Future<bool> _updateSeqAuth({required int seqAuth, required List<int> src, required int networkSequence}) async {
    final sourceAddress = HexUtils.int16fromBytes(src);
    final accepted = await _storage.claimReceivedSeqAuth(sourceAddress, seqAuth, networkSequence: networkSequence);
    if (accepted) {
      _mergeReceivedFloor(sourceAddress, seqAuth);
    }
    return accepted;
  }

  void _printUnsegmentedAccessMessageLowerTransportPdu(List<int> pdu) {
    _logger.tx('Lower Transport PDU: ${pdu.toByteString()} (${pdu.length} bytes)', level: ChirpLogLevel.trace);
    _logger.tx('  First byte: ${pdu[0].toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('    SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('    AKF: ${(pdu[0] >> 6 & 0x01).toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('    AID: ${(pdu[0] & 0x3F).toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('  Upper Transport PDU: ${pdu.sublist(1).toByteString()}', level: ChirpLogLevel.trace);
  }

  void _printSegmentedAccessMessageLowerTransportPdu(List<List<int>> pdu) {
    _logger.tx('Lower Transport PDU Segments: ${pdu.length}', level: ChirpLogLevel.trace);
    for (int i = 0; i < pdu.length; i++) {
      _logger.tx('  Segment $i: ${pdu[i].toByteString()} (${pdu[i].length} bytes)', level: ChirpLogLevel.trace);
      _logger.tx('    SEG: ${(pdu[i][0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    AKF: ${(pdu[i][0] >> 6 & 0x01).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    AID: ${(pdu[i][0] & 0x3F).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    SZMIC: ${(pdu[i][1] >> 7).toByteString()}', level: ChirpLogLevel.trace);
      // SeqZero is split across bytes 1 and 2
      final seqZero = ((pdu[i][1] & 0x7F) << 6) | ((pdu[i][2] >> 2) & 0x3F);
      _logger.tx('    SeqZero: ${seqZero.toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx(
        '    SegO: ${((pdu[i][2] & 0x03) << 3 | (pdu[i][3] >> 5) & 0x07).toByteString()}',
        level: ChirpLogLevel.trace,
      );
      _logger.tx('    SegN: ${(pdu[i][3] & 0x1F).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    Segment m: ${pdu[i].sublist(4).toByteString()}', level: ChirpLogLevel.trace);
    }
  }

  void _printUnsegmentedControlMessageLowerTransportPdu(List<int> pdu) {
    _logger.tx('Lower Transport PDU: ${pdu.toByteString()} (${pdu.length} bytes)', level: ChirpLogLevel.trace);
    _logger.tx('  First byte: ${pdu[0].toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('    SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.tx('    Opcode: ${pdu[0] & 0x7F}', level: ChirpLogLevel.trace);
    _logger.tx('  Upper Transport PDU: ${pdu.sublist(1).toByteString()}', level: ChirpLogLevel.trace);
  }

  void _printSegmentedControlMessageLowerTransportPdu(List<List<int>> pdu) {
    _logger.tx('Lower Transport PDU Segments: ${pdu.length}', level: ChirpLogLevel.trace);
    for (int i = 0; i < pdu.length; i++) {
      _logger.tx('  Segment $i: ${pdu[i].toByteString()} (${pdu[i].length} bytes)', level: ChirpLogLevel.trace);
      _logger.tx('    SEG: ${(pdu[i][0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    Opcode: ${(pdu[i][0] & 0x7F).toByteString()}', level: ChirpLogLevel.trace);
      _logger.tx('    RFU: ${(pdu[i][1] >> 7).toByteString()}', level: ChirpLogLevel.trace);

      // SeqZero is split across bytes 1 and 2
      // Second byte: RFU(1) | SeqZero(7 most significant bits)
      // Third byte: SeqZero(6 least significant bits) | SegO(2 most significant bits)
      final seqZero = ((pdu[i][1] & 0x7F) << 6) | ((pdu[i][2] >> 2) & 0x3F);
      _logger.tx('    SeqZero: ${seqZero.toByteString()}', level: ChirpLogLevel.trace);

      // SegO is split across bytes 2 and 3
      // Third byte: SeqZero(6 least significant bits) | SegO(2 most significant bits)
      // Fourth byte: SegO(3 least significant bits) | SegN(5)
      final segO = ((pdu[i][2] & 0x03) << 3) | ((pdu[i][3] >> 5) & 0x07);
      _logger.tx('    SegO: ${segO.toByteString()}', level: ChirpLogLevel.trace);

      // SegN is in the lower 5 bits of byte 3
      final segN = pdu[i][3] & 0x1F;
      _logger.tx('    SegN: ${segN.toByteString()}', level: ChirpLogLevel.trace);

      _logger.tx('    Segment data: ${pdu[i].sublist(4).toByteString()}', level: ChirpLogLevel.trace);
    }
  }

  void _printUnwrapUnsegmentedAccessMessageUpperTransportPdu(List<int> pdu) {
    _logger.rx(
      'Unwrapping unsegmented access message: ${pdu.toByteString()} (${pdu.length} bytes)',
      level: ChirpLogLevel.trace,
    );
    _logger.rx('  SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  AKF: ${((pdu[0] >> 6) & 0x01).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  AID: ${(pdu[0] & 0x3F).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  Upper Transport PDU: ${pdu.sublist(1).toByteString()}', level: ChirpLogLevel.trace);
  }

  void _printUnwrapSegmentedAccessMessageUpperTransportPdu(List<int> pdu) {
    _logger.rx(
      'Unwrapping segmented access message: ${pdu.toByteString()} (${pdu.length} bytes)',
      level: ChirpLogLevel.trace,
    );
    _logger.rx('  SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  AKF: ${((pdu[0] >> 6) & 0x01).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  AID: ${(pdu[0] & 0x3F).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  SZMIC: ${(pdu[1] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    // SeqZero is split across bytes 1 and 2
    final seqZero = ((pdu[1] & 0x7F) << 6) | ((pdu[2] >> 2) & 0x3F);
    _logger.rx('  SeqZero: ${seqZero.toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  SegO: ${((pdu[2] & 0x03) << 3 | (pdu[3] >> 5) & 0x07).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  SegN: ${(pdu[3] & 0x1F).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  Segment m: ${pdu.sublist(4).toByteString()}', level: ChirpLogLevel.trace);
  }

  void _printUnwrapUnsegmentedControlMessageUpperTransportPdu(List<int> pdu) {
    _logger.rx(
      'Unwrapping unsegmented control message: ${pdu.toByteString()} (${pdu.length} bytes)',
      level: ChirpLogLevel.trace,
    );
    _logger.rx('  SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  Opcode: ${pdu[0] & 0x7F}', level: ChirpLogLevel.trace);
    _logger.rx('  Parameters: ${pdu.sublist(1).toByteString()}', level: ChirpLogLevel.trace);
  }

  void _printUnwrapSegmentedControlMessageUpperTransportPdu(List<int> pdu) {
    _logger.rx(
      'Unwrapping segmented control message: ${pdu.toByteString()} (${pdu.length} bytes)',
      level: ChirpLogLevel.trace,
    );
    _logger.rx('  SEG: ${(pdu[0] >> 7).toByteString()}', level: ChirpLogLevel.trace);
    _logger.rx('  Opcode: ${pdu[0] & 0x7F}', level: ChirpLogLevel.trace);
    _logger.rx('  RFU: ${(pdu[1] >> 7).toByteString()}', level: ChirpLogLevel.trace);

    // SeqZero is split across bytes 1 and 2
    // Second byte: RFU(1) | SeqZero(7 most significant bits)
    // Third byte: SeqZero(6 least significant bits) | SegO(2 most significant bits)
    final seqZero = ((pdu[1] & 0x7F) << 6) | ((pdu[2] >> 2) & 0x3F);
    _logger.rx('  SeqZero: ${seqZero.toByteString()}', level: ChirpLogLevel.trace);

    // SegO is split across bytes 2 and 3
    // Third byte: SeqZero(6 least significant bits) | SegO(2 most significant bits)
    // Fourth byte: SegO(3 least significant bits) | SegN(5)
    final segO = ((pdu[2] & 0x03) << 3) | ((pdu[3] >> 5) & 0x07);
    _logger.rx('  SegO: ${segO.toByteString()}', level: ChirpLogLevel.trace);

    // SegN is in the lower 5 bits of byte 3
    final segN = pdu[3] & 0x1F;
    _logger.rx('  SegN: ${segN.toByteString()}', level: ChirpLogLevel.trace);

    _logger.rx('  Segment data: ${pdu.sublist(4).toByteString()}', level: ChirpLogLevel.trace);
  }
}

/// Reassembly buffer of one segmented message that is being received.
class SegmentedMessage {
  /// Creates an empty buffer for a message with the sequence number [firstSequenceNumber] of its first segment, the
  /// [seqAuth] and the last segment number [segN].
  SegmentedMessage({required this.firstSequenceNumber, required this.seqAuth, required this.segN});

  /// Sequence number of the first segment, derived from the SEQ of the received segment and its SeqZero.
  final int firstSequenceNumber;

  /// Highest SEQ of the network PDUs received for this message so far, 0 before the first segment is stored.
  int highestNetworkSequence = 0;

  /// SeqAuth of the message, which includes the IV Index in the bits above the 24-bit sequence number.
  final int seqAuth;

  /// Number of the last segment (SegN), so the message consists of `segN + 1` segments.
  final int segN;

  // Map of segment number to segment data
  /// Payload of every segment received so far by its segment number (SegO).
  final Map<int, List<int>> segments = {};

  /// Whether every segment from 0 to [segN] has been received.
  bool isComplete() => segments.length == segN + 1;

  /// The segment payloads joined in the order of their segment numbers, or `null` while segments are missing.
  List<int>? get reassembledMessage {
    if (segments.length != segN + 1) {
      return null; // Not all segments received
    }
    final List<int> reassembled = [];
    segments.entries.sortedBy((e) => e.key).forEach((entry) {
      reassembled.addAll(entry.value);
    });
    return reassembled;
  }
}
