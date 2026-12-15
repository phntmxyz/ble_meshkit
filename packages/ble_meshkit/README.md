# ble_meshkit

This package provides a Dart implementation of the Bluetooth Mesh protocol, focusing on device provisioning and basic mesh networking capabilities.
The protocol stack does not depend on a BLE library: bytes enter and leave through callbacks that the caller supplies.
GATT bearers built on `flutter_blue_max` ship in the separate [`ble_meshkit_blue_max`](../ble_meshkit_blue_max/README.md) package.

The [documentation index](doc/README.md) lists the design documents.
Start with the [architecture overview](doc/architecture/overview.md).

## Status

`ble_meshkit` is a provisioner and client stack.
It provisions devices over PB-GATT, configures nodes with the Configuration Client messages and exchanges access messages through a proxy.
It does not implement the node (server) role, relay, friendship, advertising bearers or Key Refresh.
The [feature checklist](doc/feature_checklist.md) tracks every feature against the Bluetooth Mesh Protocol Specification 1.1 with progress per chapter.

Provisioning authenticates with No OOB, Static OOB, Output OOB or Input OOB and can take the device's public key out of band.
The application chooses the method once the device's capabilities are known:

```dart
await networkManager.provisionDevice(
  deviceId: deviceId,
  config: config,
  callback: bearer,
  selectMethod: (capabilities) {
    return ProvisioningMethod(
      authentication: OutputOobAuthentication(
        action: OutputOOBAction.outputNumeric,
        size: capabilities.outputOOBSize,
        readValue: (action, size) => askUserForNumber(size),
      ),
    );
  },
);
```

Both provisioning algorithms are implemented, `BTM_ECDH_P256_CMAC_AES128_AES_CCM` and `BTM_ECDH_P256_HMAC_SHA256_AES_CCM`; the provisioner selects the strongest one the device offers, see [Provisioning](doc/architecture/provisioning.md#algorithm-selection).
The keys of a network are stored with `shared_preferences`.
The package adds no encryption of its own, it relies on the app sandbox and the storage encryption of the platform.
[Security](doc/architecture/security.md) describes the key handling, what is not implemented and the known limitations.

## Architecture

The stack is split into packages of this workspace, so that an application only pulls in the BLE library it uses:

| Package | Contents | Depends on a BLE library |
|---|---|---|
| `ble_meshkit` | Protocol stack, storage, `MeshNetworkManager`, callback bearers | No |
| [`ble_meshkit_blue_max`](../ble_meshkit_blue_max/README.md) | `ProxyGattBearer`, `ProvisioningGattBearer` and the GATT managers | `flutter_blue_max` |
| [`ble_meshkit_testing`](../ble_meshkit_testing/README.md) | Test doubles | No |

A bearer is a set of callbacks: `ProxyConnectionManagerCallback` for a proxy connection and `ProvisioningManagerCallback` for provisioning.
Supporting another BLE library means implementing these two callbacks for it, see [Proxy and bearers](doc/architecture/proxy_and_bearers.md).

| Topic | Document |
|---|---|
| Layers, ownership, TX and RX flow | [Architecture overview](doc/architecture/overview.md) |
| `MeshNetworkManager`, groups, nodes | [Network manager](doc/architecture/network_manager.md) |
| Network, lower and upper transport | [Transport](doc/architecture/transport.md) |
| SEQ, `SeqZero`, segmentation | [Segmentation](doc/architecture/segmentation.md) |
| IV Update and replay state | [IV Update](doc/architecture/iv_update.md) |
| Keys, nonces, encryption | [Security](doc/architecture/security.md) |
| Provisioning flow | [Provisioning](doc/architecture/provisioning.md) |
| Messages, models, adding a message | [Messages and models](doc/architecture/messages_and_models.md) |
| Proxy protocol, writing a bearer | [Proxy and bearers](doc/architecture/proxy_and_bearers.md) |
| Persistence | [Storage](doc/architecture/storage.md) |
| Tests | [Testing](doc/architecture/testing.md) |
| Opcode and model ID tables | [Opcodes](doc/reference/opcodes.md) |

## Usage Example

Here's a simple example of how to discover and provision a BLE Mesh device via GATT with `flutter_blue_max` and the bearers of the `ble_meshkit_blue_max` package:

```dart
import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

// Create the manager of the mesh network
final networkManager = MeshNetworkManager();
await networkManager.initialize();

// Listen for discovered devices
final subscription = FlutterBlueMax.onScanResults.listen((results) {
  for (final result in results) {
    print('Found device: ${result.device.platformName}');
  }
});

// Start scanning for unprovisioned BLE Mesh devices
await FlutterBlueMax.startScan(withServices: [Guid(meshProvisioningServiceUuid)]);

// Stop scanning
await FlutterBlueMax.stopScan();
await subscription.cancel();

// Provision a device (GATT), the bearer needs a connected device
await device.connect();
await networkManager.provisionDevice(
  deviceId: device.remoteId.str,
  deviceName: device.platformName,
  config: ProvisioningConfig(
    networkKey: yourNetworkKey,    // 16 bytes
    unicastAddress: yourUnicast,   // 2 bytes
    ivIndex: [],                   // replaced by the IV Index of the network
    mtu: 23,                       // ATT_MTU (payload MTU will be mtu-3)
  ),
  callback: ProvisioningGattBearer(device).callback,
);
```

## Provisioning

Provisioning can be performed via the Mesh Provisioning GATT service or via a bearer that the caller supplies through callbacks.
Both flows follow the Bluetooth Mesh specification, including ECDH key exchange, confirmation/random validation, and encrypted provisioning data.

### Managers
- Custom bearer: `ProvisioningManagerCustom` uses a callback interface that you provide to open a channel, send bytes, and receive incoming data.
- GATT: `ProvisioningManagerGatt` of `ble_meshkit_blue_max` is such a manager.
  Its bearer discovers the Mesh Provisioning service (0x1827), enables notifications on Data Out, and writes to Data In.

Both managers accept a `ProvisioningConfig` (network key, IV index, unicast address, and MTU). The MTU is used to configure SAR (`payloadMtu = mtu - 3` due to ATT header).

### GATT Provisioning (direct usage)

`ProvisioningManagerGatt` is part of the `ble_meshkit_blue_max` package.

```dart
final config = ProvisioningConfig(
  networkKey: yourNetworkKey,    // 16 bytes
  ivIndex: yourIvIndex,          // 4 bytes
  unicastAddress: yourUnicast,   // 2 bytes
  mtu: 23,                      // ATT_MTU (payload MTU will be mtu-3)
);

final mgr = ProvisioningManagerGatt(bleDevice, config: config);
await mgr.startProvisioning();

// Access the resulting node info
final node = mgr.getNode();
```

### Custom Bearer Provisioning (direct usage)
```dart
final callback = ProvisioningManagerCallback(
  connect: () async { /* open your channel */ },
  disconnect: () async { /* close your channel */ },
  onSendData: (bytes) async { /* write bytes to channel */ return null; },
  // Optional: restore a dropped link before the next provisioning step
  ensureConnected: () async { /* reconnect if needed, throw when the link stays down */ },
);

final config = ProvisioningConfig(
  networkKey: yourNetworkKey,
  ivIndex: yourIvIndex,
  unicastAddress: yourUnicast,
  mtu: 512,
);

final mgr = ProvisioningManagerCustom(
  deviceUuid: deviceUuidString,
  config: config,
  callback: callback,
);

// Forward incoming bytes from your channel to the manager
// callback.onReceiveData(incomingBytes);

await mgr.startProvisioning();
```

Used directly, a manager only runs the provisioning protocol.
`MeshNetworkManager.provisionDevice()` additionally completes the config with the network's IV state, reserves the unicast range and stores the node and its device key.

```dart
await networkManager.provisionDevice(
  deviceId: deviceUuidString,
  config: config,
  callback: callback,
);
```

`MeshNetworkManager.provisionDeviceWith()` takes a factory instead of a callback, for bearers with their own `ProvisioningManager` subclass.

The provisioning managers expose `currentStepNotifier` and `capabilitiesNotifier` to observe progress and the device's reported capabilities during the flow.

## Proxy Connections

`MeshNetworkManager.connectToProxy()` connects a proxy over a caller-supplied bearer and returns its `ProxyConnectionManager`.
`mtu` is the largest Proxy PDU the bearer carries in one write.

```dart
final callback = ProxyConnectionManagerCallback(
  connect: () async { /* open your channel */ },
  disconnect: () async { /* close your channel */ },
  onSendData: (bytes) async { /* write bytes to channel */ return null; },
);

final proxy = await networkManager.connectToProxy(callback, mtu: 512);

// Forward incoming bytes from your channel to the proxy
// callback.onReceiveData(incomingBytes);
```

`ProxyGattBearer` of `ble_meshkit_blue_max` is such a callback for the Mesh Proxy GATT service (0x1828).
`MeshNetworkManager.connectToProxyWith()` takes a factory for bearers with their own `ProxyConnectionManager` subclass.

## Logging

The package logs through [chirp](https://pub.dev/packages/chirp).
`meshLogger` is silent until the application adopts it, which makes it inherit the application's writers:

```dart
Chirp.root.adopt(meshLogger);
meshLogger.setMinLogLevel(ChirpLogLevel.info);
```

A logger can be adopted only once.
Each class logs through a child logger named after it, for example `MeshTransport`, so the name arrives as `loggerName` in every `LogRecord`.
A minimum level set on `meshLogger` takes precedence over the level of the logger that adopted it.
Keys are written to the log in debug builds only, profile and release builds log a placeholder with the length of the key.

Entries about bytes exchanged with a peer use `tx()` and `rx()`.
They prefix the message with `[->]` or `[<-]` and add `direction: tx` or `direction: rx` to the record's `data`.
To forward the output to another logging system, add a `ChirpWriter` to the adopting logger.

## Testing

The `ble_meshkit_testing` package next to this one provides `MockMeshStorage`, an in-memory `MeshStorage` for tests of code built on `ble_meshkit`, and `FakePreferencesStore`, which fails or holds back preference writes below the real `MeshStorage`.
See its [README](../ble_meshkit_testing/README.md) for what it does and what a test needs to set up, and [Testing](doc/architecture/testing.md) for how the package's own tests are organized.

## Installation

The package needs Dart `^3.9.0` and Flutter `>=3.35.0`.

```yaml
dependencies:
  ble_meshkit: ^0.1.0
```

Add [`ble_meshkit_blue_max`](../ble_meshkit_blue_max/README.md) for the GATT bearers built on `flutter_blue_max`.
The keys, nodes and sequence numbers of the network are stored with `shared_preferences`.

## References
- [Bluetooth Mesh Profile Specification](https://www.bluetooth.com/specifications/)
- [PointyCastle](https://github.com/bcgit/pc-dart)

## Sequence Numbers and IV Index

`MeshNetworkContext` supplies one `IvUpdateManager` for outgoing sequence allocation across all proxies of a network.
Every new Network PDU, including later segments and retransmissions, uses a fresh 24-bit SEQ that is persisted before use.
The IV Update procedure is applied automatically from authenticated Secure Network Beacons.

```dart
final state = await meshTransport.ivUpdateManager.getState();
await meshTransport.ivUpdateManager.initiateIvUpdate();
await meshTransport.sendMeshBeacon();
```

See [Segmentation](doc/architecture/segmentation.md) for SEQ, `SeqZero` and `SeqAuth`, and [IV Update](doc/architecture/iv_update.md) for timing, retained transmissions, persistence and boundaries.

## License

Licensed under the Apache License 2.0. See [LICENSE](LICENSE) for details.
