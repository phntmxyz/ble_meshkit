/// Address validation and supported destinations for the example app.
abstract final class MeshAddressing {
  /// Bluetooth Mesh fixed group address for all nodes.
  static const allNodesAddress = 0xFFFF;

  /// Explains destinations unavailable to the example app's label-free access controls.
  static String? destinationError(int? address) {
    if (address == null || address < 1 || address > 0xFFFF) {
      return 'Enter an address from 1–65535 (decimal or 0x hex)';
    }
    if (address >= 0x8000 && address <= 0xBFFF) {
      return 'Virtual destinations need a Label UUID and are not available here.';
    }
    if (address >= 0xFF00 && address != allNodesAddress) {
      return 'Use unicast, a group (0xC000–0xFEFF), or All Nodes (0xFFFF).';
    }
    return null;
  }

  /// Checks a contiguous element range against the first unused address.
  static void validateRange(int address, {required int numberOfElements, required int minimumAddress}) {
    if (address < 1 || address > 0x7FFF) {
      throw ArgumentError.value(address, 'address', 'Use a unicast address from 0x0001 to 0x7fff');
    }
    if (numberOfElements < 1 || numberOfElements > 255) {
      throw ArgumentError.value(numberOfElements, 'numberOfElements', 'Device must report 1–255 elements');
    }
    if (minimumAddress < 1 || minimumAddress > 0x8000) {
      throw ArgumentError.value(minimumAddress, 'minimumAddress', 'Invalid allocation boundary');
    }
    if (minimumAddress == 0x8000) {
      throw StateError('No unused unicast addresses remain in this network');
    }
    if (address < minimumAddress) {
      throw StateError(
        'This address is already allocated or reserved. Choose 0x${minimumAddress.toRadixString(16)} or higher',
      );
    }
    if (address + numberOfElements - 1 > 0x7FFF) {
      throw ArgumentError.value(address, 'address', 'The device’s complete element range must fit below 0x8000');
    }
  }
}
