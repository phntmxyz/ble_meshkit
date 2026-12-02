/// Formats protocol identifiers without losing their hexadecimal meaning.
String meshHex(int value, [int width = 4]) => '0x${value.toRadixString(16).padLeft(width, '0').toUpperCase()}';

/// Accepts decimal values and explicitly prefixed hexadecimal values.
int? parseMeshNumber(String input) {
  final value = input.trim();
  if (value.toLowerCase().startsWith('0x')) {
    return int.tryParse(value.substring(2), radix: 16);
  }
  return int.tryParse(value);
}

/// Validates user input before it reaches a protocol command builder.
String? meshNumberValidator(String? value, {int minimum = 0, int maximum = 0xFFFF}) {
  final number = parseMeshNumber(value ?? '');
  if (number == null || number < minimum || number > maximum) {
    return 'Enter $minimum–$maximum (decimal or 0x hex)';
  }
  return null;
}

/// Parses a Label UUID in canonical form or as 16 space-separated hex bytes.
List<int>? parseMeshLabelUuid(String input) {
  final hex = input.replaceAll(RegExp(r'[\s-]'), '');
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex)) {
    return null;
  }
  return [for (var index = 0; index < hex.length; index += 2) int.parse(hex.substring(index, index + 2), radix: 16)];
}

/// Ordinary publications and heartbeats accept disabled, unicast and group destinations.
String? meshPublicationAddressValidator(String? input) {
  final error = meshNumberValidator(input);
  if (error != null) {
    return error;
  }
  final address = parseMeshNumber(input!)!;
  if (address >= 0x8000 && address < 0xC000) {
    return 'Use 0, a unicast address or a group address. Virtual publication requires a Label UUID.';
  }
  return null;
}
