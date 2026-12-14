import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';

/// Builds the AuthValue that both sides mix into their provisioning confirmation (MshPRT v1.1, section 5.4.2.4.1).
///
/// The values have the length of the BTM_ECDH_P256_CMAC_AES128_AES_CCM algorithm, which is [length] bytes.
/// The specification defines three data types: [binary], [numeric] and [alphanumeric].
abstract final class AuthValue {
  /// Length of an AuthValue for the BTM_ECDH_P256_CMAC_AES128_AES_CCM algorithm in bytes.
  static const int length = 16;

  /// Characters of an alphanumeric OOB value: ASCII digits and uppercase letters.
  static const String alphanumericCharacters = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

  /// AuthValue of No OOB authentication: [length] zero bytes.
  static List<int> none() => List<int>.filled(length, 0);

  /// AuthValue of a binary OOB value, such as a static OOB value.
  ///
  /// The bytes of [value] come first, zeros pad a shorter value on the right and a longer value is cut after [length]
  /// bytes.
  static List<int> binary(List<int> value) {
    if (value.length >= length) {
      return List<int>.of(value.take(length));
    }
    return [...value, ...List<int>.filled(length - value.length, 0)];
  }

  /// AuthValue of a numeric OOB value, such as a number of blinks or a displayed number.
  ///
  /// The number is written big endian and padded with leading zeros to [length] bytes.
  /// Throws an [ArgumentError] when [value] is negative or does not fit.
  static List<int> numeric(BigInt value) {
    if (value.isNegative) {
      throw ArgumentError.value(value, 'value', 'must not be negative');
    }
    if (value.bitLength > length * 8) {
      throw ArgumentError.value(value, 'value', 'does not fit into $length bytes');
    }
    final bytes = List<int>.filled(length, 0);
    var remaining = value;
    for (var i = length - 1; i >= 0 && remaining > BigInt.zero; i--) {
      bytes[i] = (remaining & BigInt.from(0xff)).toInt();
      remaining = remaining >> 8;
    }
    return bytes;
  }

  /// AuthValue of an alphanumeric OOB value: the ASCII codes of [value] as a [binary] value.
  ///
  /// Throws an [ArgumentError] when [value] has a character outside ASCII.
  static List<int> alphanumeric(String value) {
    final codeUnits = value.codeUnits;
    if (codeUnits.any((unit) => unit > 0x7f)) {
      throw ArgumentError.value(value, 'value', 'must only contain ASCII characters');
    }
    return binary(codeUnits);
  }

  /// Generates a random numeric OOB value for the provisioner to show, from 1 to 10^[digits] - 1.
  ///
  /// This is the range section 5.4.2.4.4 asks for with Push and Twist; a number of pushes or twists is never 0.
  /// Throws an [ArgumentError] when [digits] is less than 1.
  static BigInt randomNumeric(int digits) {
    if (digits < 1) {
      throw ArgumentError.value(digits, 'digits', 'must be at least 1');
    }
    final largest = BigInt.from(10).pow(digits) - BigInt.one;
    // Eight extra random bytes keep the modulo bias negligible.
    final randomBytes = ECDHHelper.generateRandom((largest.bitLength + 7) ~/ 8 + 8);
    var random = BigInt.zero;
    for (final byte in randomBytes) {
      random = (random << 8) | BigInt.from(byte);
    }
    return random % largest + BigInt.one;
  }

  /// Generates a random alphanumeric OOB value of [characters] characters from [alphanumericCharacters].
  ///
  /// Throws an [ArgumentError] when [characters] is less than 1.
  static String randomAlphanumeric(int characters) {
    if (characters < 1) {
      throw ArgumentError.value(characters, 'characters', 'must be at least 1');
    }
    final buffer = StringBuffer();
    while (buffer.length < characters) {
      final byte = ECDHHelper.generateRandom(1).single;
      // Only bytes below the largest multiple of the alphabet size keep every character equally likely.
      if (byte < 256 - 256 % alphanumericCharacters.length) {
        buffer.write(alphanumericCharacters[byte % alphanumericCharacters.length]);
      }
    }
    return buffer.toString();
  }
}
