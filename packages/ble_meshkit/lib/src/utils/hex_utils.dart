import 'dart:typed_data';

import 'package:ble_meshkit/src/utils/extensions.dart';

/// Utility class for hex string conversions
class HexUtils {
  /// Convert a list of integers to a hex string
  static String toHex(List<int> bytes) {
    return bytes.toByteString('');
  }

  /// Convert a hex string to a list of integers
  static List<int> fromHex(String hex) {
    String hex0 = hex.toLowerCase();
    // Ensure even length
    if (hex0.length % 2 != 0) {
      hex0 = '0$hex0';
    }

    final List<int> bytes = [];
    for (int i = 0; i < hex0.length; i += 2) {
      bytes.add(int.parse(hex0.substring(i, i + 2), radix: 16));
    }
    return bytes;
  }

  /// Pad data to a specified length
  ///
  /// [data] is the data to pad
  /// [padAtEnd] is whether to pad at the end of the data
  /// [length] is the length to pad to
  static List<int> padBytes(List<int> data, {bool padAtEnd = true, int length = 16}) {
    if (data.length >= length) return data.sublist(0, length);
    if (padAtEnd) {
      return [...data, ...List<int>.filled(length - data.length, 0)];
    } else {
      return [...List<int>.filled(length - data.length, 0), ...data];
    }
  }

  /// Reads a single byte from [bytes] as an integer.
  static int int8fromBytes(List<int> bytes) {
    assert(bytes.length == 1, 'Integer must be max 1 byte');
    return bytes[0];
  }

  /// Converts [value] in the range 0 to 255 to a one-byte list.
  static List<int> int8toBytes(int value) {
    assert(value >= 0 && value <= 0xFF, 'Integer must be 0-255');
    return [value];
  }

  /// Reads [bytes] as a big-endian 16-bit integer.
  static int int16fromBytes(List<int> bytes) {
    assert(bytes.length >= 2, 'Integer must be max 2 bytes');
    final bytes0 = padBytes(bytes, length: 2);
    return (bytes0[0] << 8) | bytes0[1];
  }

  /// Converts [value] in the range 0 to 65535 to two bytes, big-endian unless [endian] is [Endian.little].
  static List<int> int16toBytes(int value, {Endian endian = Endian.big}) {
    assert(value >= 0 && value <= 0xFFFF, 'Integer must be 0-65535');
    final msb = (value >> 8) & 0xFF;
    final lsb = value & 0xFF;
    return endian == Endian.little ? [lsb, msb] : [msb, lsb];
  }

  /// Reads [bytes] as a big-endian 24-bit integer.
  static int int24fromBytes(List<int> bytes) {
    assert(bytes.length >= 3, 'Integer must be max 3 bytes');
    final bytes0 = padBytes(bytes, length: 3);
    return (bytes0[0] << 16) | (bytes0[1] << 8) | bytes0[2];
  }

  /// Converts [value] in the range 0 to 16777215 to three bytes, big-endian.
  static List<int> int24toBytes(int value) {
    assert(value >= 0 && value <= 0xFFFFFF, 'Integer must be 0-16777215');
    return [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF];
  }

  /// Reads exactly four [bytes] as a big-endian 32-bit integer.
  static int int32fromBytes(List<int> bytes) {
    assert(bytes.length == 4);
    return (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  }

  /// Converts [value] to four bytes, big-endian; only the lowest 32 bits are used.
  static List<int> int32toBytes(int value) {
    return [(value >> 24) & 0xFF, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF];
  }
}
