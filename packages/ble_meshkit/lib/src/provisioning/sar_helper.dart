// https://www.bluetooth.com/specifications/mesh-specifications/
// Bluetooth SIG Proprietary Page 714 of 867
// Mesh Protocol / Specification

// 8.8 PB-GATT SAR sample data
// The Provisioner is using PB-GATT to transport Provisioning PDU. The ATT_MTU is 23. The Type is
// Provisioning Public Key (0x03) and the value of the Parameters is:

// Field Name | Size  (bits)| Description | Req.
// SAR | 2 | Message segmentation and reassembly information | M
// MessageType | 6 | Type of message contained in the PDU | M
// Data | variable | Full message or message segment | M

// Bluetooth SIG Proprietary Page 625 of 867
// The SAR field shown in Table 6.2 identifies the message segmentation and defines the contents of the
// Data field:
// Value | Description
// 0b00 | Data field contains a complete message (0x00 & 0x00)
// 0b01 | Data field contains the first segment of a message (0x00 & 0x40)
// 0b10 | Data field contains a continuation segment of a message (0x00 & 0x80)
// 0b11 | Data field contains the last segment of a message (0x00 & 0xC0)

// Sample:
// ATT_MTU = 23
// - 1 byte for ATT Opcode
// - 2 byte for ATT Handle
// = 20 Byte for ATT Value (Payload)
// Those 20 bytes must be the maximum payload size per segment including the SAR header
// PDU Header = 1 byte (SAR 2bit + MessageType 6bit)

import 'dart:typed_data';

import 'package:ble_meshkit/src/logger.dart';

/// SAR (Segmentation and Reassembly) constants
class SarValue {
  /// Mask of the two SAR bits in the first byte of a PB-GATT provisioning PDU.
  ///
  /// The SAR bits are the top 2 bits, the lower 6 bits hold the message type.
  static const int bitmask = 0xC0; // 11000000

  // SAR types

  /// SAR value of a PDU that is not segmented and carries the complete message.
  static const int complete = 0x00; // 00000000

  /// SAR value of the first segment of a segmented message.
  static const int firstSegment = 0x40; // 01000000

  /// SAR value of a segment between the first and the last one.
  static const int continuation = 0x80; // 10000000

  /// SAR value of the last segment of a segmented message.
  static const int lastSegment = 0xC0; // 11000000

  /// Returns the SAR bits of the first byte [byte] of a PDU, one of [complete], [firstSegment], [continuation] or
  /// [lastSegment].
  static int extractSarType(int byte) {
    return byte & bitmask;
  }

  /// Returns the name of the SAR type [value], or `Unknown` when it is none of the four SAR values.
  static String getName(int value) {
    switch (value) {
      case complete:
        return 'Complete';
      case firstSegment:
        return 'First Segment';
      case continuation:
        return 'Continuation';
      case lastSegment:
        return 'Last Segment';
      default:
        return 'Unknown';
    }
  }
}

/// Helper class for SAR (Segmentation and Reassembly) operations
/// The segmentation operates at the Lower Transport Layer
class SARHelper {
  /// Payload size in bytes of a default ATT_MTU of 23, which is 20 bytes after the 3-byte ATT header.
  static const int defaultMtu = 20; // 20 bytes for payload

  /// Smallest payload size in bytes the [mtu] setter accepts, smaller values are raised to it.
  ///
  /// The smallest ATT_MTU is 23 as well, so the smallest payload is 20 bytes.
  static const int absoluteMinMtu = 20;

  // Segmentation buffer for reassembly of incoming segments
  final Map<int, List<int>> _reassemblyBuffers = {};

  // Current MTU size
  int _mtu = 20; // Default MTU size

  /// Set the MTU size
  set mtu(int value) {
    if (value < absoluteMinMtu) {
      meshLogger.warning('Warning: MTU size is too small, using minimum of $absoluteMinMtu');
      _mtu = absoluteMinMtu;
    } else {
      _mtu = value;
    }
  }

  /// Get the current MTU size
  int get mtu => _mtu;

  /// Maximum payload size per segment accounting for the SAR header byte
  /// We need to subtract 1 for the SAR header within each segment
  int get maxSegmentPayloadSize => _mtu - 1;

  /// Segment a provisioning PDU for transmission
  /// Returns a list of segments, each ready to be sent
  /// The opcode is combined with the SAR type in the first byte
  /// Each segment already includes the SAR header in the first byte
  List<Uint8List> segmentPdu(int opcode, List<int> data) {
    // Calculate total PDU size
    final totalPduSize = data.length;
    final segments = <Uint8List>[];

    // If the PDU fits in a single segment, no need for SAR bits
    if (totalPduSize <= maxSegmentPayloadSize) {
      final segment = Uint8List(totalPduSize + 1);
      segment[0] = SarValue.complete | opcode;
      segment.setAll(1, data);
      segments.add(segment);
      return segments;
    }

    // Calculate the number of segments needed
    final segmentsCount = (totalPduSize / maxSegmentPayloadSize).ceil();

    for (var i = 0; i < segmentsCount; i++) {
      // Last segment
      if (i == segmentsCount - 1) {
        final lastSegmentSize = totalPduSize % maxSegmentPayloadSize;
        final segment = Uint8List(lastSegmentSize + 1);
        final sarByte = SarValue.lastSegment | opcode;
        final chunk = data.sublist(i * maxSegmentPayloadSize);
        segment[0] = sarByte;
        segment.setAll(1, chunk);
        segments.add(segment);
      } else {
        // First or other segments
        final sarType = i == 0 ? SarValue.firstSegment : SarValue.continuation;
        final sarByte = sarType | opcode;

        final segment = Uint8List(maxSegmentPayloadSize + 1);
        final chunk = data.sublist(i * maxSegmentPayloadSize, (i + 1) * maxSegmentPayloadSize);
        segment[0] = sarByte;
        segment.setAll(1, chunk);
        segments.add(segment);
      }
    }

    return segments;
  }

  /// Process a received segment and reassemble if needed
  /// Returns the complete PDU when fully reassembled, null if still in progress
  List<int>? processPduSegment(int pduId, List<int> segment) {
    // Segment must have at least 1 byte (the SAR header)
    if (segment.isEmpty) {
      return null;
    }

    // Extract the SAR type from the first byte
    final firstByte = segment[0];
    final sarType = SarValue.extractSarType(firstByte);

    // Handle complete PDU (no segmentation)
    if (sarType == SarValue.complete) {
      // Return the complete PDU without the SAR header
      return segment.sublist(1);
    }

    // Check if this is a first segment
    if (sarType == SarValue.firstSegment) {
      // Start new reassembly
      _reassemblyBuffers[pduId] = segment.sublist(1);
      return null; // Still in progress
    }

    // For continuation or last segment, we must have a buffer already started
    if (!_reassemblyBuffers.containsKey(pduId)) {
      // Received continuation or last segment without first segment
      return null;
    }

    // Add this segment's data to the reassembly buffer
    _reassemblyBuffers[pduId] = _reassemblyBuffers[pduId]!.followedBy(segment.sublist(1)).toList();

    // If this is the last segment, the PDU is complete
    if (sarType == SarValue.lastSegment) {
      final completePdu = _reassemblyBuffers[pduId]!;
      clearReassembly(pduId); // Clean up the buffer
      return completePdu;
    }
    return null;
  }

  /// Clear any in-progress reassembly for a specific PDU ID
  void clearReassembly(int pduId) {
    _reassemblyBuffers.remove(pduId);
  }

  /// Clear all reassembly buffers
  void clearAllReassembly() {
    _reassemblyBuffers.clear();
  }
}
