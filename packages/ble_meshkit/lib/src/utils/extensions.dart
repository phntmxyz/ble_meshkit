import 'dart:typed_data';

/// Formats an integer as a hex string.
extension IntByteExtension on int {
  /// Returns the value as lowercase hex, padded with zeros to at least [padLength] digits.
  String toByteString([int padLength = 2]) {
    return toRadixString(16).padLeft(padLength, '0');
  }
}

/// Formats the bytes of a [Uint8List] as hex.
extension Uint8Extension on Uint8List {
  /// Returns every byte as two hex digits, joined by [separator].
  String toByteString([String separator = ' ']) {
    return toList().map((e) => e.toByteString()).join(separator);
  }
}

/// Formats a list of byte values as hex.
extension IntListExtension on List<int> {
  /// Returns every byte as two hex digits, joined by [separator].
  String toByteString([String separator = ' ']) {
    return toList().map((e) => e.toByteString()).join(separator);
  }
}

/// Converts an integer to bytes.
extension IntToBytesExtension<T extends int> on T {
  /// Converts this value to a list of bytes
  /// If byteCount is provided, returns exactly that many bytes (padded with zeros)
  /// Otherwise returns the minimum number of bytes needed
  /// Each byte in the resulting list will be in the range 0-255
  List<int> toBytes({Endian endian = Endian.big, int? byteCount}) {
    final bytes = <int>[];
    var value = this as int;

    if (byteCount != null) {
      // Fixed number of bytes
      for (int i = 0; i < byteCount; i++) {
        bytes.add(value & 0xFF);
        value = value >> 8;
      }
    } else {
      // Minimum number of bytes
      do {
        bytes.add(value & 0xFF);
        value = value >> 8;
      } while (value > 0);
    }

    if (endian == Endian.big) {
      return bytes.reversed.toList();
    }
    return bytes;
  }
}
