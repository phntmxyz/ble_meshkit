import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';

/// The byte channel of a BLE library to one device.
///
/// `ble_meshkit` does not depend on a BLE library, so an application wraps the connection of the
/// library it uses. The `ble_meshkit_blue_max` package has such bearers for `flutter_blue_max`.
abstract class Link {
  /// Opens the channel to the device.
  Future<void> open();

  /// Closes the channel.
  Future<void> close();

  /// Writes one PDU segment to the device.
  Future<void> write(List<int> bytes);

  /// The PDU segments received from the device.
  Stream<List<int>> get received;
}

/// Provisions a device and reads its Composition Data through a proxy.
///
/// [provisioningLink] reaches the Mesh Provisioning service of the unprovisioned device,
/// [proxyLink] the Mesh Proxy service of a node of the network.
Future<void> provisionAndConfigure({
  required String deviceId,
  required Link provisioningLink,
  required Link proxyLink,
}) async {
  // Loads the stored network, or creates the keys of a new one
  final networkManager = MeshNetworkManager();
  await networkManager.initialize();

  final unicastAddress = await networkManager.getStorage().nextUnicastAddress();
  await networkManager.provisionDevice(
    deviceId: deviceId,
    config: ProvisioningConfig(
      networkKey: (await networkManager.getNetworkKey())!,
      unicastAddress: HexUtils.int16toBytes(unicastAddress),
      // Replaced by the IV Index of the network
      ivIndex: [],
      mtu: 23,
    ),
    callback: provisioningBearer(provisioningLink),
  );

  final proxy = await networkManager.connectToProxy(proxyBearer(proxyLink), mtu: 20);
  final statusSubscription = proxy.statusMessages.listen((status) {
    meshLogger.info('Status from ${status.src}: ${status.message}');
  });
  await proxy.configureProxyFilterForProvisioner();
  await proxy.sendConfigCompositionDataGet(dst: unicastAddress);

  await statusSubscription.cancel();
  await proxy.disconnect();
}

/// Builds the provisioning bearer of the mesh stack from [link].
ProvisioningManagerCallback provisioningBearer(Link link) {
  StreamSubscription<List<int>>? incoming;
  late final ProvisioningManagerCallback callback;
  callback = ProvisioningManagerCallback(
    connect: () async {
      await link.open();
      incoming = link.received.listen(callback.onReceiveData);
    },
    disconnect: () async {
      await incoming?.cancel();
      await link.close();
    },
    onSendData: (data) async {
      await link.write(data);
      return null;
    },
  );
  return callback;
}

/// Builds the proxy bearer of the mesh stack from [link].
ProxyConnectionManagerCallback proxyBearer(Link link) {
  StreamSubscription<List<int>>? incoming;
  late final ProxyConnectionManagerCallback callback;
  callback = ProxyConnectionManagerCallback(
    connect: () async {
      await link.open();
      incoming = link.received.listen(callback.onReceiveData);
    },
    disconnect: () async {
      await incoming?.cancel();
      await link.close();
    },
    onSendData: (data) async {
      await link.write(data);
      return null;
    },
  );
  return callback;
}
