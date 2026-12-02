import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/network/mesh_network_identity.dart';

/// An explicitly requested snapshot of the actual stored mesh keys.
class MeshKeyDetails {
  const MeshKeyDetails._({
    required this.networkIdHex,
    required this.networkKeyHex,
    required this.appKeys,
    required this.deviceKeys,
  });

  /// Reads every valid AppKey index and the DeviceKeys of persisted primary nodes.
  ///
  /// This is an on-demand operation, separate from periodic network diagnostics.
  static Future<MeshKeyDetails> load(MeshStorage storage) async {
    final generation = storage.networkGeneration;
    final networkKey = await storage.getNetworkKey();
    if (networkKey == null) {
      throw StateError('Network key is unavailable.');
    }
    final identity = MeshNetworkIdentity.fromNetworkKey(networkKey);
    final networkKeyHex = _keyHex(networkKey);
    final appKeys = <int, String>{};
    for (var index = 0; index <= 0xfff; index++) {
      final key = await storage.getAppKey(index);
      if (key != null) {
        appKeys[index] = _keyHex(key);
      }
    }
    final addresses =
        (await storage.getProvisionedDevices()).map((node) => node.unicastAddress).whereType<int>().toSet().toList()
          ..sort();
    final deviceKeys = <int, String>{};
    for (final address in addresses) {
      if (address < 1 || address > 0x7fff) {
        throw StateError('A stored primary node address is outside the unicast range.');
      }
      final key = await storage.getDeviceKey(HexUtils.int16toBytes(address));
      if (key != null) {
        deviceKeys[address] = _keyHex(key);
      }
    }
    final currentKey = await storage.getNetworkKey();
    if (generation != storage.networkGeneration || currentKey == null || _keyHex(currentKey) != networkKeyHex) {
      throw StateError('The local mesh changed while reading keys.');
    }
    return MeshKeyDetails._(
      networkIdHex: identity.networkIdHex,
      networkKeyHex: networkKeyHex,
      appKeys: Map.unmodifiable(appKeys),
      deviceKeys: Map.unmodifiable(deviceKeys),
    );
  }

  /// The public identifier of the network this snapshot belongs to.
  final String networkIdHex;

  /// The stored NetKey as selectable hexadecimal text.
  final String networkKeyHex;

  /// All stored AppKeys in the standard 12-bit index space.
  final Map<int, String> appKeys;

  /// Stored DeviceKeys keyed by known primary unicast address.
  final Map<int, String> deviceKeys;

  static String _keyHex(List<int> bytes) {
    if (bytes.length != 16 || bytes.any((byte) => byte < 0 || byte > 0xff)) {
      throw StateError('A stored mesh key does not contain 16 bytes.');
    }
    return HexUtils.toHex(bytes);
  }
}
