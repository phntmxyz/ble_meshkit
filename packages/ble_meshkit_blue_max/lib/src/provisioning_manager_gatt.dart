import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/src/provisioning_gatt_bearer.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Provisioning manager that communicates over the Mesh Provisioning GATT service of a
/// `flutter_blue_max` device.
///
/// A [ProvisioningManagerCustom] whose bearer is a [ProvisioningGattBearer]. It serves one
/// provisioning attempt, a new attempt needs a new manager.
class ProvisioningManagerGatt extends ProvisioningManagerCustom {
  /// Creates the manager for a connected [device], its remote id becomes the UUID of the unprovisioned node.
  ///
  /// [selectMethod] chooses the OOB authentication and public key source once the device's capabilities are known,
  /// see [ProvisioningMethodSelector]. Without it the device is provisioned with No OOB authentication.
  ProvisioningManagerGatt(
    BluetoothDevice device, {
    required ProvisioningConfig config,
    ProvisioningRetryConfig? retryConfig,
    ProvisioningMethodSelector? selectMethod,
  }) : this._(ProvisioningGattBearer(device), config: config, retryConfig: retryConfig, selectMethod: selectMethod);

  ProvisioningManagerGatt._(
    ProvisioningGattBearer bearer, {
    required super.config,
    super.retryConfig,
    super.selectMethod,
  }) : super(deviceUuid: bearer.device.remoteId.str, callback: bearer.callback);
}
