# Changelog

All notable changes to this package are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The package follows [Semantic Versioning](https://semver.org/).

## Unreleased

- **New** `ProvisioningManagerGatt` takes `selectMethod`, the `ProvisioningMethodSelector` of `ble_meshkit`, so devices can be provisioned over PB-GATT with OOB authentication and an OOB public key.

## 0.1.0 - 2026-12-02

Initial version.

- **New** `ProxyGattBearer`, the Mesh Proxy GATT service of a `flutter_blue_max` device as a `ProxyConnectionManagerCallback` of `ble_meshkit`.
- **New** `ProvisioningGattBearer`, the Mesh Provisioning GATT service as a `ProvisioningManagerCallback`.
  It restores a dropped link during provisioning.
- **New** `ProxyConnectionManagerGatt` and `ProvisioningManagerGatt`, the callback managers of `ble_meshkit` with these bearers built in.
- **New** Requires `flutter_blue_max` 2.1.0 or newer, which has the fix for characteristic discovery on iOS and macOS.
- **New** Requires Dart 3.9 and Flutter 3.35 or newer.
- **New** Licensed under the Apache License 2.0.
