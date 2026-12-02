import 'dart:async';

import 'package:ble_meshkit/src/network_manager/mesh_network_manager.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('provisioning reports the error of a bearer that could not be brought up', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = MeshNetworkManager();
    addTearDown(manager.networkContext.dispose);
    await manager.initialize();

    final provisioning = manager.provisionDeviceWith(
      deviceId: 'device',
      config: ProvisioningConfig(
        networkKey: List.filled(16, 0x11),
        unicastAddress: const [0x00, 0x02],
        ivIndex: const [0, 0, 0, 0],
        mtu: 23,
      ),
      createProvisioningManager: (_) async => throw TimeoutException('Could not connect'),
    );

    await expectLater(provisioning, throwsA(isA<TimeoutException>()));
  });
}
