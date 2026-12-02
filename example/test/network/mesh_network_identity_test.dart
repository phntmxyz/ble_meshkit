import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/network/mesh_network_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('derives the public identifiers from Mesh Protocol 1.1 sections 8.2.2, 8.2.4 and 8.2.5', () {
    final identity = MeshNetworkIdentity.fromNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));

    expect(identity.networkIdHex, '3ecaff672f673370');
    expect(identity.nid, 0x68);
    expect(identity.directedNid, 0x0d);
  });

  test('rejects missing, oversized and out-of-range network key input', () {
    for (final key in [
      <int>[],
      List<int>.filled(15, 0),
      List<int>.filled(17, 0),
      [...List<int>.filled(15, 0), -1],
      [...List<int>.filled(15, 0), 256],
    ]) {
      expect(() => MeshNetworkIdentity.fromNetworkKey(key), throwsArgumentError);
    }
  });

  test('does not retain a mutable network key supplied by the caller', () {
    final key = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
    final identity = MeshNetworkIdentity.fromNetworkKey(key);

    key.fillRange(0, key.length, 0);

    expect(identity.networkIdHex, '3ecaff672f673370');
    expect(identity.nid, 0x68);
    expect(identity.directedNid, 0x0d);
  });
}
