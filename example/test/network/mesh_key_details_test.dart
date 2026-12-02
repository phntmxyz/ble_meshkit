import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/network/mesh_key_details.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reads all 12-bit AppKey indexes and actual DeviceKeys for known primary nodes', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = MeshStorage();
    await storage.storeNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));
    await storage.storeAppKey(0, List.filled(16, 0xab));
    await storage.storeAppKey(0xfff, List.filled(16, 0xcd));
    await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'node-two', unicastAddress: 2));
    await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'node-without-key', unicastAddress: 3));
    await storage.storeDeviceKey([0, 2], List.filled(16, 0xef));
    await storage.storeDeviceKey([0, 9], List.filled(16, 0x12));

    final details = await MeshKeyDetails.load(storage);

    expect(details.networkIdHex, '3ecaff672f673370');
    expect(details.networkKeyHex, '7dd7364cd842ad18c17c2b820c84c3d6');
    expect(details.appKeys, {0: 'abababababababababababababababab', 0xfff: 'cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd'});
    expect(details.deviceKeys, {2: 'efefefefefefefefefefefefefefefef'});
    expect(() => details.appKeys[1] = 'changed', throwsUnsupportedError);
    expect(() => details.deviceKeys[2] = 'changed', throwsUnsupportedError);
  });

  test('rejects an unavailable network and malformed stored key material', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = MeshStorage();
    await expectLater(MeshKeyDetails.load(storage), throwsStateError);
    await storage.storeNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));
    await storage.storeAppKey(0x100, List.filled(15, 0xab));

    await expectLater(MeshKeyDetails.load(storage), throwsStateError);
  });

  test('discards a snapshot when the real storage changes during the asynchronous read', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = MeshStorage();
    await storage.storeNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));

    final reading = MeshKeyDetails.load(storage);
    final rejected = expectLater(reading, throwsStateError);
    await storage.clear();
    await rejected;
  });
}
