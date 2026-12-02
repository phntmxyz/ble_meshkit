import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_provisioning_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a network reset that fails disables further provisioning and proxy connection', () async {
    final previousPlatform = SharedPreferencesStorePlatform.instance;
    final platform = FakePreferencesStore();
    SharedPreferencesStorePlatform.instance = platform;
    SharedPreferences.resetStatic();
    final scanner = FakeMeshScanner();
    final controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
    final device = FakeProvisioningDevice();
    addTearDown(() async {
      await controller.close();
      await scanner.close();
      await device.dataOut.values.close();
      SharedPreferencesStorePlatform.instance = previousPlatform;
      SharedPreferences.resetStatic();
    });
    await controller.initialize();
    expect(controller.initialized, isTrue);
    final oldKey = await controller.network.getNetworkKey();
    platform.rejectRemovals = true;

    await controller.resetNetwork();

    expect(controller.lastError, contains('Could not clear the local clock'));
    expect(controller.initialized, isFalse);
    expect(controller.networkIdentity, isNull);
    expect(controller.snapshot, isNull);
    expect(await controller.network.getNetworkKey(), oldKey, reason: 'the reset stopped before replacing the keys');
    expect(() => controller.validateProvisioningAddress(2), throwsStateError);
    final discovered = DiscoveredMeshDevice(
      ScanResult(
        device: device,
        advertisementData: AdvertisementData(
          advName: 'Test lamp',
          txPowerLevel: null,
          appearance: null,
          connectable: true,
          manufacturerData: const {},
          serviceData: const {},
          serviceUuids: [Guid('1827'), Guid('1828')],
        ),
        rssi: -50,
        timeStamp: DateTime.utc(2026, 10, 9),
      ),
    );
    await controller.provision(discovered, unicastAddress: 2);
    expect(controller.lastError, contains('Initialize the local mesh'));
    await controller.connectProxy(discovered);
    expect(controller.lastError, contains('Initialize the local mesh'));
    expect(device.connectCalls, 0);
    expect(device.dataIn.writes, isEmpty);
    expect(controller.proxies, isEmpty);
  });
}
