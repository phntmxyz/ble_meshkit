# Changelog

All notable changes to this package are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The package follows [Semantic Versioning](https://semver.org/).

## Unreleased

- **New** `ProvisioningCapabilities.isOobAuthenticationRequired` reads the Mesh 1.1 bit for devices that only accept OOB authenticated provisioning; `availableOOBTypes` then leaves out No OOB.
- **Fix** The public key type and static OOB type of the capabilities are read as bit fields, so a device that sets further bits is still recognized.

## 0.1.0 - 2026-12-02

Initial version.

- **New** Bluetooth Mesh provisioner and client stack that provisions devices over PB-GATT, configures nodes with the Configuration Client messages and exchanges access messages through a proxy.
- **New** Protocol stack without a BLE library dependency: bytes enter and leave through the callbacks `ProxyConnectionManagerCallback` and `ProvisioningManagerCallback`.
  The GATT bearers built on `flutter_blue_max` are in the `ble_meshkit_blue_max` package.
- **New** `ProvisioningManagerCallback.ensureConnected` lets a bearer restore a dropped link before the next provisioning step.
- **New** IV Update procedure and IV Index recovery, applied from authenticated Secure Network Beacons.
- **New** Keys are written to the log in debug builds only, profile and release builds log a placeholder.
- **New** Requires Dart 3.9 and Flutter 3.35 or newer.
- **New** Licensed under the Apache License 2.0.
