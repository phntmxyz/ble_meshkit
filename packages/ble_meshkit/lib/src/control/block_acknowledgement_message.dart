/// Helpers for the Block Acknowledgment bit field of a Segment Acknowledgment message.
///
/// Bit `i` of the 32-bit field is set once segment `i` of a segmented message has been received.
class BlockAcknowledgementMessage {
  /// Calculate the block acknowledgement value based on the block acknowledgement and segment offset.
  ///
  /// [segO] is the segment offset.
  /// [blockAck] is the block acknowledgement value.
  ///
  /// Returns the calculated block acknowledgement value.
  static int calculateBlockAcknowledgementFromSegO({required int segO, int? blockAck}) {
    int ack = blockAck ?? 0;
    ack |= 1 << segO;
    return ack;
  }

  /// Calculate the block acknowledgement value based on the segment number.
  ///
  /// [segN] is the segment number.
  ///
  /// Returns the calculated block acknowledgement value.
  static int calculateBlockAcknowledgementFromSegN(int segN) {
    final int segCount = segN + 1;
    int ack = 0;
    for (int i = 0; i < segCount; i++) {
      ack |= 1 << i;
    }
    return ack;
  }

  /// Get the segments to be retransmitted based on the block acknowledgements.
  ///
  /// [blockAcks] is the block acknowledgements in big-endian format: [31:24][23:16][15:8][7:0]
  /// [segCount] is the segment count.
  ///
  /// Returns the segments to be retransmitted.
  static List<int> getSegmentsToBeRetransmitted(List<int> blockAcks, int segCount) {
    final List<int> segments = [];
    for (int i = 0; i < segCount; i++) {
      // blockAcks is big-endian: byte 0 = bits 31-24, byte 3 = bits 7-0
      // For segment i, we need to check bit i, which is in byte (3 - i~/8)
      final byteIndex = 3 - (i ~/ 8);
      final bitOffset = i % 8;
      final bit = (blockAcks[byteIndex] >> bitOffset) & 1;
      if (bit == 0) {
        segments.add(i);
      }
    }
    return segments;
  }

  /// Checks if all segments are received based on the segment count.
  ///
  /// [blockAcknowledgement] is the acknowledgement payload received in big-endian format: [31:24][23:16][15:8][7:0]
  /// [segN] is the number of segments (0-based, so segN=1 means 2 segments: 0 and 1).
  ///
  /// Returns true if all segments have been received, false otherwise.
  static bool hasAllSegmentsBeenReceived(List<int>? blockAcknowledgement, int segN) {
    if (blockAcknowledgement == null) {
      return false;
    }

    int setBitCount = 0;
    for (int i = 0; i <= segN; i++) {
      // blockAcknowledgement is big-endian: byte 0 = bits 31-24, byte 3 = bits 7-0
      // For segment i, we need to check bit i, which is in byte (3 - i~/8)
      final byteIndex = 3 - (i ~/ 8);
      final bitOffset = i % 8;
      final bit = (blockAcknowledgement[byteIndex] >> bitOffset) & 1;
      if (bit == 1) {
        setBitCount++;
      }
    }

    // Since segN is 0 based, segN+1 is the total number of segments
    return setBitCount == segN + 1;
  }
}
