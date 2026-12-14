# ble_meshkit_blue_max

GATT bearers for [`ble_meshkit`](../ble_meshkit/README.md), built on [`flutter_blue_max`](https://pub.dev/packages/flutter_blue_max).

`ble_meshkit` does not depend on a BLE library.
It sends and receives bytes through two callbacks, `ProxyConnectionManagerCallback` and `ProvisioningManagerCallback`.
This package implements both for a `flutter_blue_max` `BluetoothDevice`.

| Class | Purpose |
|---|---|
| `ProxyGattBearer` | The Mesh Proxy GATT service (`0x1828`) as a `ProxyConnectionManagerCallback` |
| `ProvisioningGattBearer` | The Mesh Provisioning GATT service (`0x1827`) as a `ProvisioningManagerCallback` |
| `ProxyConnectionManagerGatt` | A `ProxyConnectionManagerCustom` with a `ProxyGattBearer` built in |
| `ProvisioningManagerGatt` | A `ProvisioningManagerCustom` with a `ProvisioningGattBearer` built in |

The package does not re-export `ble_meshkit` or `flutter_blue_max`, so an application imports them itself.

## Usage

An application owns a `MeshNetworkManager` of `ble_meshkit` and passes it the bearers.
Each bearer hands its GATT link to the stack through `callback`.

```dart
import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

final networkManager = MeshNetworkManager();
await networkManager.initialize();

// Provisioning: connect the device first, the bearer keeps the link open afterwards
await device.connect();
await networkManager.provisionDevice(
  deviceId: device.remoteId.str,
  deviceName: device.platformName,
  config: config,
  callback: ProvisioningGattBearer(device).callback,
);

// Proxy: the bearer connects and disconnects the device itself
final proxy = await networkManager.connectToProxy(
  ProxyGattBearer(device).callback,
  mtu: SARHelper.defaultMtu,
);
```

For OOB authentication or an OOB public key, pass a `ProvisioningMethodSelector` as `selectMethod` to `provisionDevice` or to `ProvisioningManagerGatt`, see the provisioning documentation of `ble_meshkit`.

`mtu` is the largest Proxy PDU written to the device at once.
It is 20 for the default ATT_MTU of 23, pass the negotiated ATT_MTU minus 3 to send larger Proxy PDUs.

A bearer serves one connection or one provisioning attempt.
Create a new bearer, or a new `ProxyConnectionManagerGatt` or `ProvisioningManagerGatt`, for the next one.

## Scanning

The package has no scanner, an application scans with `flutter_blue_max` itself.
Unprovisioned devices advertise the Mesh Provisioning service, provisioned nodes with the proxy feature advertise the Mesh Proxy service.
`ble_meshkit` has both UUIDs as constants:

```dart
await FlutterBlueMax.startScan(
  withServices: [Guid(meshProvisioningServiceUuid), Guid(meshProxyServiceUuid)],
);
```

## Testing

A bearer works on the `BluetoothDevice` it is given, so a test passes it a fake device.
`test/fake_flutter_blue_max.dart` of this package has fake devices, services and characteristics for that.
The [mocking guide of `flutter_blue_max`](https://github.com/phntmxyz/flutter_blue_max/blob/main/packages/flutter_blue_max/MOCKING.md) describes how an application tests its own scanning code.

## Other BLE libraries

A bearer for another BLE library is a package like this one.
It builds the two callbacks from the device type of that library and needs no change in `ble_meshkit`.
[Proxy and bearers](../ble_meshkit/doc/architecture/proxy_and_bearers.md) describes what a bearer has to do.

## Installation

The package needs Dart `^3.9.0` and Flutter `>=3.35.0`.

```yaml
dependencies:
  ble_meshkit: ^0.1.0
  ble_meshkit_blue_max: ^0.1.0
  flutter_blue_max: ^2.1.0
```

## License

Licensed under the Apache License 2.0. See [LICENSE](LICENSE) for details.
