import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Provisions a device over the Mesh Provisioning GATT service.
extension GattProvisioning on MeshNetworkManager {
  /// Connects to [device], gives the link a moment to settle and runs the provisioning flow over it.
  ///
  /// [selectMethod] chooses the OOB authentication once the device reported its capabilities, without it the device
  /// is provisioned with No OOB.
  Future<void> provisionDeviceGatt({
    required BluetoothDevice device,
    required ProvisioningConfig config,
    ProvisioningMethodSelector? selectMethod,
  }) async {
    await provisionDeviceWith(
      deviceId: device.remoteId.str,
      deviceName: device.platformName,
      config: config,
      createProvisioningManager: (config) async {
        await device.connect(timeout: const Duration(seconds: 30));
        await Future<void>.delayed(const Duration(seconds: 1));
        return ProvisioningManagerGatt(device, config: config, selectMethod: selectMethod);
      },
    );
  }
}
