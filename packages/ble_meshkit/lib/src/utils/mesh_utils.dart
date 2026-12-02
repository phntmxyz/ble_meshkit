import 'dart:typed_data';

/// Helpers for Bluetooth Mesh addresses and key indexes.
class MeshUtils {
  /// Returns true if [address] is a unicast address (0x0001–0x7FFF).
  /// Per Mesh Profile Specification Section 3.4.2, unicast addresses have the
  /// most significant bit set to 0 (excluding the unassigned address 0x0000).
  ///
  /// Accepts either a 2-byte list or an int.
  static bool isUnicastAddress(Object address) {
    final int addr;
    if (address is List<int>) {
      addr = (address[0] << 8) | address[1];
    } else if (address is int) {
      addr = address;
    } else {
      throw ArgumentError('address must be int or List<int>');
    }
    return addr >= 0x0001 && addr <= 0x7FFF;
  }

  /// Builds a combined key index from two 12-bit key indices
  /// According to Bluetooth Mesh specification, key indices are 12-bit values packed in little-endian format
  ///
  /// For example:
  /// - keyIndex1 = 0x456 (12 bits)
  /// - keyIndex2 = 0x123 (12 bits)
  /// Should become [0x56, 0x34, 0x12]
  ///
  /// Byte layout:
  /// - Byte 0: bits 0-7 of keyIndex1
  /// - Byte 1: bits 8-11 of keyIndex1 (lower nibble) + bits 0-3 of keyIndex2 (upper nibble)
  /// - Byte 2: bits 4-11 of keyIndex2
  ///
  /// [keyIndex1] is the first key index (12 bits)
  /// [keyIndex2] is the second key index (12 bits)
  static List<int> buildCombinedKeyIndex(int keyIndex1, int keyIndex2) {
    // Verify that the indices are within valid ranges (12 bits)
    assert(keyIndex1 >= 0 && keyIndex1 <= 0xfff, 'KeyIndex1 must be between 0 and 0xfff');
    assert(keyIndex2 >= 0 && keyIndex2 <= 0xfff, 'KeyIndex2 must be between 0 and 0xfff');

    // Format in little-endian:
    // Byte 0: bits 0-7 of keyIndex1
    final byte0 = keyIndex1 & 0xFF;

    // Byte 1: bits 8-11 of keyIndex1 (lower nibble) + bits 0-3 of keyIndex2 (upper nibble)
    final byte1 = ((keyIndex1 >> 8) & 0x0F) | ((keyIndex2 & 0x0F) << 4);

    // Byte 2: bits 4-11 of keyIndex2
    final byte2 = (keyIndex2 >> 4) & 0xFF;

    return [byte0, byte1, byte2];
  }

  /// Parses a combined key index (3 bytes) into two 12-bit indices
  ///
  /// Input layout (little-endian):
  /// - Byte 0: bits 0-7 of keyIndex1
  /// - Byte 1: bits 8-11 of keyIndex1 (lower nibble) + bits 0-3 of keyIndex2 (upper nibble)
  /// - Byte 2: bits 4-11 of keyIndex2
  /// Returns a record with keyIndex1 and keyIndex2 (each 0..0xFFF)
  static ({int keyIndex1, int keyIndex2}) parseCombinedKeyIndex(List<int> bytes) {
    assert(bytes.length == 3, 'Combined Key Index must be exactly 3 bytes');
    final int b0 = bytes[0] & 0xFF;
    final int b1 = bytes[1] & 0xFF;
    final int b2 = bytes[2] & 0xFF;

    final int keyIndex1 = b0 | ((b1 & 0x0F) << 8);
    final int keyIndex2 = ((b1 & 0xF0) >> 4) | (b2 << 4);

    return (keyIndex1: keyIndex1 & 0x0FFF, keyIndex2: keyIndex2 & 0x0FFF);
  }

  /// Builds a single key index as a 2-byte list
  ///
  /// The key index is a 12-bit value packed into 2 bytes
  /// according to the Bluetooth Mesh specification
  ///
  /// For example:
  /// - keyIndex = [0x04, 0x56] (representing 0x456)
  /// Should become [0x56, 0x04]
  ///
  /// [keyIndex] is the key index to encode
  static List<int> buildSingleKeyIndex(int keyIndex) {
    assert(keyIndex >= 0 && keyIndex <= 0xfff, 'KeyIndex must be between 0 and 0xfff');

    final buffer = ByteData(2);

    // First byte: Low byte of keyIndex
    buffer.setUint16(0, keyIndex, Endian.little);

    return Uint8List.view(buffer.buffer).toList();
  }

  /// Parses a packed list of 12-bit key indexes (Mesh Protocol 1.1, Section 4.3.1.1).
  ///
  /// Two indexes share 3 bytes. With an odd number of indexes the last one takes 2 bytes.
  static List<int> parseKeyIndexList(List<int> bytes) {
    final indexes = <int>[];
    var offset = 0;
    for (; offset + 3 <= bytes.length; offset += 3) {
      final pair = parseCombinedKeyIndex(bytes.sublist(offset, offset + 3));
      indexes.add(pair.keyIndex1);
      indexes.add(pair.keyIndex2);
    }
    if (bytes.length - offset == 2) {
      indexes.add(parseSingleKeyIndex(bytes.sublist(offset)));
    }
    return indexes;
  }

  /// Parses a single 12-bit key index from 2 bytes (little-endian)
  ///
  /// [bytes] is the 2-byte array containing the key index
  /// Returns the parsed key index (12-bit value)
  static int parseSingleKeyIndex(List<int> bytes) {
    assert(bytes.length == 2, 'Single key index must be 2 bytes');

    final buffer = ByteData(2);
    buffer.setUint8(0, bytes[0]);
    buffer.setUint8(1, bytes[1]);

    // Read as little-endian 16-bit value, but only use lower 12 bits
    return buffer.getUint16(0, Endian.little) & 0xFFF;
  }

  /// Calculates the SeqAuth value from sequence number and SeqZero
  ///
  /// [sequenceNumber] 24-bit sequence number
  /// [seqZero] 13-bit SeqZero
  /// [ivIndex] 32-bit IV Index (optional)
  /// Returns the calculated SeqAuth value
  static int calculateSeqAuth({required int sequenceNumber, required int seqZero, int? ivIndex}) {
    assert(sequenceNumber >= 0 && sequenceNumber <= 0xFFFFFF, 'Sequence number must be between 0 and 0xFFFFFF');
    assert(seqZero >= 0 && seqZero <= 0x1FFF, 'SeqZero must be between 0 and 0x1FFF');
    assert(ivIndex == null || ivIndex >= 0 && ivIndex <= 0xFFFFFFFF, 'IV Index must be between 0 and 0xFFFFFFFF');

    // Get upper 11 bits of sequence number
    final seqHigher = sequenceNumber & 0xFFE000;
    int seqAuth;

    // Calculate SeqAuth based on sequence number and SeqZero
    if (seqZero > (sequenceNumber & 0x1FFF)) {
      // When seqZero is greater than the lower 13 bits, we need to handle wrap-around
      // For seqHigher = 0, we just use seqZero directly
      // For non-zero seqHigher, we subtract 0x2000 (2^13) to handle the wrap-around
      // This is equivalent to decrementing the higher bits by 1
      seqAuth = seqHigher == 0 ? seqZero : (seqHigher - 0x2000) | seqZero;
    } else {
      seqAuth = seqHigher | seqZero;
    }
    if (ivIndex != null) {
      // Shift ivIndex to the left by 24 bits and combine with seqAuth
      seqAuth = (ivIndex << 24) | seqAuth;
    }
    return seqAuth;
  }

  /// Calculates the sequence number zero
  ///
  /// The sequence number zero is the least significant 13 bits of the sequence number
  ///
  /// [seq] is the sequence number
  static int calculateSeqZero(int sequenceNumber) {
    return ((sequenceNumber >> 8) & 0x1F) << 8 | (sequenceNumber & 0xFF); // 13 least significant bits
  }
}
