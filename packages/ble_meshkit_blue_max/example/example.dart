import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Provisions [device] over the Mesh Provisioning GATT service and reads its Composition Data over
/// the Mesh Proxy GATT service.
///
/// [device] comes from a scan for the Mesh Provisioning service:
///
/// ```dart
/// await FlutterBlueMax.startScan(withServices: [Guid(meshProvisioningServiceUuid)]);
/// ```
Future<void> provisionAndConfigure(BluetoothDevice device) async {
  // Loads the stored network, or creates the keys of a new one
  final networkManager = MeshNetworkManager();
  await networkManager.initialize();

  // The provisioning bearer needs a connected device and leaves the link open
  await device.connect();
  final unicastAddress = await networkManager.getStorage().nextUnicastAddress();
  await networkManager.provisionDevice(
    deviceId: device.remoteId.str,
    deviceName: device.platformName,
    config: ProvisioningConfig(
      networkKey: (await networkManager.getNetworkKey())!,
      unicastAddress: HexUtils.int16toBytes(unicastAddress),
      // Replaced by the IV Index of the network
      ivIndex: [],
      mtu: 23,
    ),
    callback: ProvisioningGattBearer(device).callback,
  );
  await device.disconnect();

  // The proxy bearer connects and disconnects the device itself
  final proxy = await networkManager.connectToProxy(ProxyGattBearer(device).callback, mtu: SARHelper.defaultMtu);
  await proxy.configureProxyFilterForProvisioner();
  await proxy.sendConfigCompositionDataGet(dst: unicastAddress);
  await proxy.disconnect();
}
