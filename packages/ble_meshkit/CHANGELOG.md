# Changelog

All notable changes to this package are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The package follows [Semantic Versioning](https://semver.org/).

## Unreleased

- **New** OOB authentication for provisioning: Static OOB, Output OOB, Input OOB and an OOB public key.
  A `ProvisioningMethodSelector`, passed as `selectMethod` to `MeshNetworkManager.provisionDevice`, `ProvisioningManager` or `ProvisioningManagerCustom`, chooses a `ProvisioningMethod` once the device's capabilities are known.
  The authentications are `NoOobAuthentication`, `StaticOobAuthentication`, `OutputOobAuthentication` and `InputOobAuthentication`, subclasses of the sealed `ProvisioningAuthentication`; `AuthValue` encodes the OOB values.
  Without a selector devices are provisioned with No OOB as before.
  ```dart
  await networkManager.provisionDevice(
    deviceId: deviceId,
    config: config,
    callback: bearer,
    selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(staticOobFromQrCode)),
  );
  ```
- **New** `UnsupportedProvisioningMethodException` is thrown before the Start PDU when the device does not support the selected method or does not offer the `BTM_ECDH_P256_CMAC_AES128_AES_CCM` algorithm.
- **New** `ProvisioningCapabilities.isOobAuthenticationRequired` reads the Mesh 1.1 bit for devices that only accept OOB authenticated provisioning; `availableOOBTypes` then leaves out No OOB.
- **Fix** The public key type and static OOB type of the capabilities are read as bit fields, so a device that sets further bits is still recognized.
- **Fix** The provisioner waits for the device's Provisioning Input Complete PDU instead of sending one.
- **Fix** A device public key that is not a valid P-256 point or equals the provisioner key fails provisioning before the confirmation, as MshPRT v1.1 section 5.4.2.3 requires; `ECDHHelper.isValidPublicKey` checks the point.
- **Fix** A device confirmation equal to the provisioner confirmation fails provisioning (section 5.4.2.4.2).
- **Breaking** `ProvisioningStep.sendInputComplete` is replaced by `ProvisioningStep.authenticate`.
- **Breaking** `ProvisioningRetryConfig.maxInputCompleteAttempts` is replaced by `inputCompleteTimeout`.
- **Breaking** `ECDHHelper.authValue()` is now the field `ECDHHelper.authValue`.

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
