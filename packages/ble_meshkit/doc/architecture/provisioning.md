# Provisioning

This document describes how `ble_meshkit` acts as a **Provisioner**: the step state machine, the PDUs it exchanges, the cryptography it applies, the retry and failure behavior, and how a successful run ends up as a stored node.

## Related documents

- [Package overview](./overview.md) places provisioning in the layer stack.
- [Network manager](./network_manager.md) describes `MeshNetworkManager`, which owns the provisioning entry points and the stored result.
- [Security and key handling](./security.md) describes `s1`, `k1`, AES-CMAC, AES-CCM and the ECDH helper used here.
- [Proxy and bearers](./proxy_and_bearers.md) describes the GATT and callback bearers that carry provisioned-node traffic afterwards.
- [Storage](./storage.md) describes where the node, the device key and the address reservation are persisted.
- [Feature checklist](../feature_checklist.md) lists which provisioning features exist and which do not.
- [Testing](./testing.md) describes the test doubles used to drive the provisioning flow.

## Contents

1. [Overview](#overview)
2. [Components](#components)
3. [Step state machine](#step-state-machine)
4. [PDUs and what the Start PDU selects](#pdus-and-what-the-start-pdu-selects)
5. [Authentication and OOB](#authentication-and-oob)
6. [Cryptography as implemented](#cryptography-as-implemented)
7. [Provisioning data](#provisioning-data)
8. [Timeouts, retries and error handling](#timeouts-retries-and-error-handling)
9. [Bearers: callback interface and GATT](#bearers-callback-interface-and-gatt)
10. [From manager to stored node](#from-manager-to-stored-node)
11. [Sequence diagrams](#sequence-diagrams)
12. [Not supported](#not-supported)
13. [Known limitations](#known-limitations)
14. [Important conventions](#important-conventions)

## Overview

Provisioning turns an unprovisioned device into a **node** of the mesh network by authenticating it, deriving shared secrets over ECDH and delivering the network key, IV Index and unicast address.
The package implements only the Provisioner role over the **PB-GATT** provisioning bearer (Mesh Protocol 1.1, sections 5.2.2 and 5.4).
`ProvisioningManager` holds the whole protocol flow; `ProvisioningManagerCustom` runs it over a bearer that the caller supplies as callbacks.
`ProvisioningManagerGatt` of the `ble_meshkit_blue_max` package is such a manager with a `ProvisioningGattBearer` as its bearer.
`MeshNetworkManager.provisionDeviceWith` wraps a manager, completes its configuration from storage and persists the result.

```mermaid
flowchart LR
  App["Application"] --> MNM["MeshNetworkManager.provisionDevice / provisionDeviceWith"]
  MNM -->|"ProvisioningConfig + reserveAddresses + getIvState"| PM["ProvisioningManager (abstract flow)"]
  PM --> Custom["ProvisioningManagerCustom"]
  Custom -->|"ProvisioningManagerCallback"| Bearer["Caller-supplied bearer"]
  Custom -->|"ProvisioningManagerCallback"| GattBearer["ProvisioningGattBearer (ble_meshkit_blue_max)"]
  GattBearer -->|"1827 / 2adb / 2adc"| GattLink["Mesh Provisioning GATT service"]
  PM --> ECDH["ECDHHelper (P-256, CMAC, CCM)"]
  PM --> SAR["SARHelper (PB-GATT SAR)"]
  PM --> Node["UnprovisionedMeshNode"]
  MNM --> Store["MeshStorage: node + device key"]
  Node --> MNM
```

## Components

| File | Purpose |
|---|---|
| [`provisioning_manager.dart`](../../lib/src/provisioning/provisioning_manager.dart) | Abstract `ProvisioningManager`: step machine, PDU send/receive, retries, key and confirmation handling, `ProvisioningException`. |
| [`provisioning_manager_custom.dart`](../../lib/src/provisioning/provisioning_manager_custom.dart) | `ProvisioningManagerCustom`: runs the flow over a `ProvisioningManagerCallback`. |
| [`provisioning_gatt_bearer.dart`](../../../ble_meshkit_blue_max/lib/src/provisioning_gatt_bearer.dart) | `ProvisioningGattBearer`: the Mesh Provisioning GATT service of a `flutter_blue_max` device as a `ProvisioningManagerCallback`. |
| [`provisioning_manager_gatt.dart`](../../../ble_meshkit_blue_max/lib/src/provisioning_manager_gatt.dart) | `ProvisioningManagerGatt`: a `ProvisioningManagerCustom` over a `ProvisioningGattBearer`. |
| [`shared.dart`](../../lib/src/provisioning/shared.dart) | `ProvisioningConfig`, `ProvisioningRetryConfig`, `ProvisioningManagerCallback`. |
| [`provisioning_capabilities.dart`](../../lib/src/provisioning/provisioning_capabilities.dart) | `ProvisioningCapabilities` parser and the algorithm and OOB enums. |
| [`provisioning_method.dart`](../../lib/src/provisioning/provisioning_method.dart) | `ProvisioningMethod` (authentication plus optional OOB public key) and the `ProvisioningMethodSelector` callback. |
| [`provisioning_authentication.dart`](../../lib/src/provisioning/provisioning_authentication.dart) | Sealed `ProvisioningAuthentication` with `NoOobAuthentication`, `StaticOobAuthentication`, `OutputOobAuthentication` and `InputOobAuthentication`. |
| [`auth_value.dart`](../../lib/src/provisioning/auth_value.dart) | `AuthValue`: encoding of numeric and alphanumeric OOB values and generation of Input OOB values. |
| [`unsupported_provisioning_method_exception.dart`](../../lib/src/provisioning/unsupported_provisioning_method_exception.dart) | `UnsupportedProvisioningMethodException`, thrown before the Start PDU when the device does not support the selected method. |
| [`provisioning_types.dart`](../../lib/src/provisioning/provisioning_types.dart) | `PduType`, `PduErrorCode` and the GATT service and characteristic UUIDs. |
| [`sar_helper.dart`](../../lib/src/provisioning/sar_helper.dart) | `SARHelper` and `SarValue`: Proxy PDU segmentation and reassembly for PB-GATT. |
| [`provisioning_logger.dart`](../../lib/src/provisioning/provisioning_logger.dart) | `ProvisioningStep` enum and `ProvisioningLogger`. |
| [`unprovisioned_mesh_node.dart`](../../lib/src/network_manager/unprovisioned_mesh_node.dart) | `UnprovisionedMeshNode`: mutable record of everything learned during one provisioning run. |
| [`ecdh_helper.dart`](../../lib/src/crypto/ecdh_helper.dart) | `ECDHHelper`: key pair, shared secret, confirmation, session keys, provisioning data encryption. |

### ProvisioningManager

| Member | Description |
|---|---|
| `startProvisioning()` | Abstract. Subclasses bring up the bearer, call `startProvisioningFlow()` and mark the node as provisioned. |
| `startProvisioningFlow()` | Resets the cached IV state, logs the start and enters the step machine at `ProvisioningStep.sendInvite`. |
| `onSendData(List<int>)` | Abstract. Writes one SAR-framed segment to the bearer. |
| `handleReceivedData(List<int>)` | Entry point for incoming bearer bytes: checks the Proxy PDU type, reassembles segments and dispatches the provisioning PDU. |
| `setMtu(int)` | Sets the ATT MTU; the SAR payload size is `mtu - 3` and never below 20. |
| `currentStepNotifier` | `ValueNotifier<ProvisioningStep?>` with the current step. |
| `capabilitiesNotifier` | `ValueNotifier<ProvisioningCapabilities?>` set once the Capabilities PDU is parsed. |
| `getNode()` | Returns the `UnprovisionedMeshNode` filled during the run. |
| `setNodeAsProvisioned()` | Marks the node as provisioned. Called by the subclasses after a successful flow. |
| `getProvisionedDeviceKey()` | Recomputes the device key from the helper state and returns it with the unicast address it belongs to. |
| `reconnectAndRediscoverServicesIfNeeded()` | Hook called before every send and wait, it throws when the link cannot be restored; the base version does nothing, the GATT version discovers the services once and keeps the characteristics while the device stays connected. After a reconnect it discovers them again, enables the notifications again and moves the subscription to the new characteristic instances. |

### ProvisioningConfig

| Field | Description |
|---|---|
| `networkKey` | 16-byte NetKey delivered in the Provisioning Data. |
| `unicastAddress` | Two bytes, the address of the primary element. |
| `ivIndex` | Fallback IV Index used when `getIvState` is not supplied. |
| `mtu` | ATT MTU of the bearer. |
| `reserveAddresses` | Optional callback that persists the whole element address range once per run, before the first Data PDU is sent. |
| `getIvState` | Optional callback that reads the IV Index and the update flag together. |

The constructor takes unmodifiable copies of `networkKey`, `unicastAddress` and `ivIndex`.
Later changes to the caller's lists do not reach a running provisioning.

### ProvisioningCapabilities

`ProvisioningCapabilities` parses the 11-byte Capabilities PDU payload (section 5.4.1.2): number of elements, algorithm bitmask, public key type, static OOB type, output and input OOB size and action bitmasks.
It throws `ArgumentError` for zero elements.
The public key type and the static OOB type are read as bit fields: bit 0 of the public key type sets `isPublicKeyOobSupported`, bit 0 of the static OOB type sets `staticOOBInformationAvailable` and bit 1 (Mesh 1.1) sets `isOobAuthenticationRequired`.
`availableOOBTypes` lists the authentication methods the device offers and leaves out `noOob` when the device requires OOB authentication.
The flow reads `numberOfElements`, and `ProvisioningMethod.checkSupportedBy` reads the algorithm and OOB fields to validate the selected method; the algorithm is not chosen from them (see [Known limitations](#known-limitations)).

### ProvisioningStep and the notifiers

`ProvisioningStep` is defined in `provisioning_logger.dart` and exported by the package.
It has twelve values in protocol order: `sendInvite`, `receiveCapabilities`, `sendStart`, `sendPublicKey`, `receivePublicKey`, `authenticate`, `sendConfirmation`, `receiveDeviceConfirmation`, `sendRandom`, `receiveDeviceRandom`, `sendProvisioningData`, `receiveComplete`.
`ProvisioningLogger.getStepNumber` maps each value to its 1-based position for log output.
`MeshNetworkManager` forwards both notifiers as `provisioningStep` and `provisioningCapabilities` for UI binding and clears its copies in `cleanupProvisioningManager`.

## Step state machine

`_continueWithStep` runs the macro steps recursively; inside a macro step the helper methods move `currentStepNotifier` through the paired send and receive values.
Only these macro steps are valid inputs: `sendInvite`, `sendStart`, `sendPublicKey`, `authenticate`, `sendConfirmation`, `sendRandom`, `sendProvisioningData`.
Any other value throws `Exception('Invalid step to continue with: ...')`.

```mermaid
stateDiagram-v2
  [*] --> sendInvite: startProvisioningFlow
  sendInvite --> receiveCapabilities: Invite sent
  receiveCapabilities --> sendStart: Capabilities received
  receiveCapabilities --> receiveCapabilities: timeout, resend Invite
  sendStart --> sendPublicKey: method selected and Start sent
  sendPublicKey --> receivePublicKey: Public Key sent
  receivePublicKey --> sendPublicKey: timeout, resend Public Key
  receivePublicKey --> authenticate: device Public Key received or taken out of band
  authenticate --> sendConfirmation: AuthValue known
  sendConfirmation --> receiveDeviceConfirmation: Confirmation sent
  receiveDeviceConfirmation --> sendConfirmation: timeout, resend Confirmation
  receiveDeviceConfirmation --> sendRandom: device Confirmation received
  sendRandom --> receiveDeviceRandom: Random sent
  receiveDeviceRandom --> sendRandom: timeout, resend Random
  receiveDeviceRandom --> sendProvisioningData: device Random received and confirmation verified
  sendProvisioningData --> receiveComplete: Data sent
  receiveComplete --> sendProvisioningData: timeout, resend Data
  receiveComplete --> [*]: Complete received
  receiveCapabilities --> Failed: Failed PDU or retries exhausted
  sendStart --> Failed: method not supported by the device
  authenticate --> Failed: invalid Output OOB entry or no Input Complete
  receivePublicKey --> Failed: Failed PDU or retries exhausted
  receiveDeviceConfirmation --> Failed: Failed PDU or retries exhausted
  receiveDeviceRandom --> Failed: Failed PDU, bad confirmation or retries exhausted
  receiveComplete --> Failed: Failed PDU or retries exhausted
  Failed --> [*]: exception to caller
```

| Macro step | Helper | Waits for | Notifier values set |
|---|---|---|---|
| `sendInvite` | `_sendInviteAndWaitForCapabilities` | Capabilities | `sendInvite`, `receiveCapabilities` |
| `sendStart` | `_sendStart` | the `ProvisioningMethodSelector` | `sendStart` |
| `sendPublicKey` | `_sendOwnPublicKeyAndWaitForDevicePublicKey`, or `_sendOwnPublicKeyAndUseOobDevicePublicKey` with an OOB public key | Public Key, nothing with an OOB public key | `sendPublicKey`, `receivePublicKey` |
| `authenticate` | `_authenticate` | the user for Output OOB, Input Complete for Input OOB | `authenticate` |
| `sendConfirmation` | `_sendConfirmationAndWaitForDeviceConfirmation` | Confirmation | `sendConfirmation`, `receiveDeviceConfirmation` |
| `sendRandom` | `_sendRandomAndWaitForDeviceRandom` | Random | `sendRandom`, `receiveDeviceRandom` |
| `sendProvisioningData` | `_sendProvisioningDataAndWaitForComplete` | Complete | `sendProvisioningData`, `receiveComplete` |

`currentStepNotifier` is never reset to `null` by the manager, so the documented "`null` means not in progress" holds only before the first step.
After success it stays at `receiveComplete`; after a failure it stays at the step that failed.

## PDUs and what the Start PDU selects

Every provisioning PDU is sent as a Proxy PDU of type `ProxyPduType.provisioningPdu` (`0x03`), so the first byte on the wire is the SAR bits plus the proxy type, followed by the provisioning PDU type and its parameters.
Segmentation uses `SARHelper.segmentPdu`; incoming segments are reassembled under the fixed PDU id `0`.

| PDU | `PduType` | Direction | Parameters as implemented |
|---|---|---|---|
| Invite | `0x00` | to device | One byte, Attention Duration, always `10` seconds. |
| Capabilities | `0x01` | from device | 11 bytes, parsed by `ProvisioningCapabilities`. |
| Start | `0x02` | to device | Five bytes, see [Start PDU contents](#start-pdu-contents). |
| Public Key | `0x03` | both | 64 bytes, X then Y, 32 bytes each. With an OOB public key only the provisioner sends one. |
| Input Complete | `0x04` | from device | Empty. Sent by the device with Input OOB once the user entered the value. |
| Confirmation | `0x05` | both | 16 bytes AES-CMAC value, or 32 bytes HMAC-SHA-256 value with `BTM_ECDH_P256_HMAC_SHA256_AES_CCM`. |
| Random | `0x06` | both | 16 random bytes, or 32 with `BTM_ECDH_P256_HMAC_SHA256_AES_CCM`. |
| Data | `0x07` | to device | 25 bytes encrypted data plus 8 bytes MIC, 33 bytes. |
| Complete | `0x08` | from device | Empty. |
| Failed | `0x09` | from device | One byte `PduErrorCode`. |

### Start PDU contents

`_sendStart` builds the five fields from the `ProvisioningMethod` that the selector returned for the received capabilities and from the algorithm it selects.

| Field | Value sent | Meaning (Mesh Protocol 1.1, section 5.4.1.3) |
|---|---|---|
| Algorithm | `AlgorithmType.value` of the strongest offered algorithm | `0x00` `BTM_ECDH_P256_CMAC_AES128_AES_CCM`, `0x01` `BTM_ECDH_P256_HMAC_SHA256_AES_CCM` |
| Public Key | `0x00`, or `0x01` when `ProvisioningMethod.devicePublicKey` is set | Public key over the bearer, or out of band |
| Authentication Method | `ProvisioningAuthentication.method.value` | `0x00` No OOB, `0x01` Static, `0x02` Output, `0x03` Input |
| Authentication Action | `ProvisioningAuthentication.actionValue` | Bit index of the Output or Input OOB action, `0x00` otherwise |
| Authentication Size | `ProvisioningAuthentication.size` | Digits or characters of the Output or Input OOB value, `0x00` otherwise |

The same five bytes are stored in `ECDHHelper.startPdu` because they are an input to the confirmation salt, and its Algorithm field tells `ECDHHelper` which confirmation calculation to use.

### Algorithm selection

`AlgorithmType` lists both algorithms of section 5.4.1.2, ordered from the weakest to the strongest, with their bit in the capabilities, their Start PDU value and their `authValueLength`.
Section 5.4.2.3 requires a provisioner to support both, to select the strongest offered one and not to use `BTM_ECDH_P256_CMAC_AES128_AES_CCM` when the device offers another; every Mesh 1.1 device sets the HMAC-SHA-256 bit.
`_sendStart` therefore takes `AlgorithmType.strongestOf(capabilities.supportedAlgorithmTypes)`; the application does not choose the algorithm.
A device that only accepts OOB authenticated provisioning clears the CMAC bit, so it is provisioned with HMAC-SHA-256 and one of the OOB methods.
`ProvisioningMethod.checkSupportedBy` rejects a device that offers neither algorithm.

| | `BTM_ECDH_P256_CMAC_AES128_AES_CCM` | `BTM_ECDH_P256_HMAC_SHA256_AES_CCM` |
|---|---|---|
| AuthValue, randoms, confirmations | 16 bytes | 32 bytes |
| ConfirmationSalt | `s1(ConfirmationInputs)`, 16 bytes | `s2(ConfirmationInputs)`, 32 bytes |
| ConfirmationKey | `k1(ECDHSecret, ConfirmationSalt, "prck")` | `k5(ECDHSecret \|\| AuthValue, ConfirmationSalt, "prck256")` |
| Confirmation | `AES-CMAC(ConfirmationKey, Random \|\| AuthValue)` | `HMAC-SHA-256(ConfirmationKey, Random)` |
| Session key, nonce, device key | `k1` with `ProvisioningSalt = s1(ConfirmationSalt \|\| RandomProvisioner \|\| RandomDevice)` | Same formulas, with the longer salt and randoms |

## Authentication and OOB

The **authentication method** decides which **AuthValue** both sides mix into their confirmation (section 5.4.2.4).
An attacker in the middle of the ECDH exchange cannot compute a matching confirmation without it, so every method except No OOB authenticates the device.
The application chooses the method through a `ProvisioningMethodSelector`, passed as `selectMethod` to `ProvisioningManager`, `ProvisioningManagerCustom` or `MeshNetworkManager.provisionDevice`.
The selector runs once the Capabilities PDU is parsed and may be asynchronous, so it can ask the user or look up a static OOB value or an OOB public key, for example from a QR code.
Without a selector the device is provisioned with No OOB, which was the only behavior before.

```mermaid
classDiagram
  class ProvisioningMethod {
    ProvisioningAuthentication authentication
    List~int~? devicePublicKey
    checkSupportedBy(capabilities)
  }
  class ProvisioningAuthentication {
    <<sealed>>
    method
    actionValue
    size
    checkSupportedBy(capabilities)
  }
  ProvisioningMethod --> ProvisioningAuthentication
  ProvisioningAuthentication <|-- NoOobAuthentication
  ProvisioningAuthentication <|-- StaticOobAuthentication
  ProvisioningAuthentication <|-- OutputOobAuthentication
  ProvisioningAuthentication <|-- InputOobAuthentication
```

| Method | What the application supplies | AuthValue | When the manager gets it |
|---|---|---|---|
| `NoOobAuthentication` | Nothing | 16 zero bytes | In the `authenticate` step |
| `StaticOobAuthentication` | The static OOB value, 1 to 32 bytes | `AuthValue.binary` of the value | In the `authenticate` step |
| `OutputOobAuthentication` | `action`, `size` and `readValue`, which returns what the user read from the device | `AuthValue.numeric` or, for `outputAlphaNumeric`, `AuthValue.alphanumeric` of the entry | After the public key exchange, when the device outputs the value |
| `InputOobAuthentication` | `action`, `size` and `showValue`, which shows the generated value to the user | Encoding of the value from `generateValue` | Before the confirmation, after the device's Input Complete PDU |

### Validation before the Start PDU

`ProvisioningMethod.checkSupportedBy` runs before anything is sent and throws `UnsupportedProvisioningMethodException` when the device does not support the method.
It rejects a device that offers no supported algorithm, static OOB without static OOB information, an Output or Input OOB action the device does not list, a size outside 1 to the device's maximum size, an OOB public key the device does not offer, and No OOB for a device with `isOobAuthenticationRequired`.
The size is also capped at `ProvisioningAuthentication.maxOobSize` (8), because sizes from 9 are reserved (section 5.4.1.3, tables 5.33 and 5.35) even if a device reports one.
Checking before the Start PDU gives the application a precise reason instead of a `Failed` PDU with `Invalid Format` from the device.
Constructor arguments that are wrong regardless of the device, such as a static OOB value that is empty or longer than `StaticOobAuthentication.maxStaticOobLength` (32 bytes, section 5.4.1.2) or an OOB public key that is not 64 bytes, throw `ArgumentError`.

### AuthValue encoding

`AuthValue` encodes a value to the `authValueLength` of the selected algorithm, 16 or 32 bytes, for the three data types of section 5.4.2.4.1.
The authentications take the algorithm when they build the AuthValue (`StaticOobAuthentication.authValueFor`, `authValueOf` of Output and Input OOB), because it is only known once the capabilities are parsed.

| Data type | Used by | Encoding | Example from section 5.4.2.4.1 |
|---|---|---|---|
| Numeric | No OOB (the value 0), blink, beep, vibrate, push, twist, numbers | Unsigned number of the AuthValue length, big endian | `019655` is `00 .. 00 4C C7` |
| Binary | Static OOB | The bytes, padded with zeros on the right or cut after the AuthValue length | `12 34 56` is `12 34 56 00 .. 00` |
| Alphanumeric | Output and Input Alphanumeric | The ASCII codes as binary data | `123ABC` is `31 32 33 41 42 43 00 .. 00` |

The specification transfers the data type of a static OOB value out of band; `StaticOobAuthentication` takes the bytes, so a numeric or alphanumeric static value is passed as `AuthValue.numeric` or the ASCII codes of its characters.
For Input OOB the provisioner generates the value as section 5.4.2.4.4 describes: a number from 1 to 10^`size` - 1, or `size` digits and uppercase letters (`0-9A-Z`).
`OutputOobAuthentication.authValueOf` throws a `FormatException` for an empty entry, an entry longer than `size`, a numeric entry that is not a decimal number, or an alphanumeric entry with characters other than digits and uppercase letters (section 5.4.2.4.3); the manager turns it into a `ProvisioningException`.
`test/provisioning/auth_value_test.dart` checks the encodings against the examples of the specification.

### Input OOB and the Input Complete PDU

With Input OOB the provisioner shows the value through `showValue` and waits for the device's Input Complete PDU before it sends its confirmation, for as long as the [provisioning timer](#provisioning-timer) allows.
The completer is created before `showValue` is called, so an Input Complete that arrives at once is not lost.
`showValue` is synchronous on purpose: the manager must keep listening while the value is shown, and the application hides it when `currentStepNotifier` leaves `authenticate`.
The Output OOB entry is bounded by the provisioning timer as well: when it expires before `readValue` returns, the run fails and the value the user enters later is ignored.
`readValue` cannot be cancelled, so the application closes its prompt when `startProvisioning` throws.

### OOB public key

With `ProvisioningMethod.devicePublicKey` set, the Start PDU carries `0x01` and the device does not send its public key.
The provisioner still sends its own public key, then takes the device key from the method and rejects it when it equals its own key.
The OOB key enters the confirmation inputs as `PublicKeyDevice` like a key received over the bearer.

## Cryptography as implemented

All derivations live in [`ecdh_helper.dart`](../../lib/src/crypto/ecdh_helper.dart); see [Security and key handling](./security.md) for the primitives.
The formulas follow Mesh Protocol 1.1, sections 5.4.2.4 and 5.4.2.5.

| Value | Formula in code | Method |
|---|---|---|
| Key pair | New P-256 key pair per run, generated in the `sendPublicKey` step | `ECDHHelper.generateKeys` |
| ECDHSecret | X coordinate of `d * devicePublicKey`, 32 bytes | `ECDHHelper.sharedSecret` |
| ConfirmationInputs | `InvitePDUValue (1) \|\| CapabilitiesPDUValue (11) \|\| StartPDUValue (5) \|\| PublicKeyProvisioner (64) \|\| PublicKeyDevice (64)` | `_confirmationSalt` |
| ConfirmationSalt | `s1(ConfirmationInputs)`, or `s2` with HMAC-SHA-256 | `_confirmationSalt` |
| ConfirmationKey | `k1(ECDHSecret, ConfirmationSalt, "prck")`, or `k5(ECDHSecret \|\| AuthValue, ConfirmationSalt, "prck256")` with HMAC-SHA-256 | `calculateConfirmation` |
| AuthValue | Set in the `authenticate` step from the selected method, see [AuthValue encoding](#authvalue-encoding) | `ECDHHelper.authValue` |
| ConfirmationProvisioner | `AES-CMAC(ConfirmationKey, RandomProvisioner \|\| AuthValue)`, or `HMAC-SHA-256(ConfirmationKey, RandomProvisioner)` | `calculateConfirmation(forProvisioner: true)` |
| ConfirmationDevice (expected) | `AES-CMAC(ConfirmationKey, RandomDevice \|\| AuthValue)`, or `HMAC-SHA-256(ConfirmationKey, RandomDevice)` | `calculateConfirmation(forProvisioner: false)` |
| ProvisioningSalt | `s1(ConfirmationSalt \|\| RandomProvisioner \|\| RandomDevice)` | inline in each derivation |
| SessionKey | `k1(ECDHSecret, ProvisioningSalt, "prsk")` | `calculateSessionKey` |
| SessionNonce | Last 13 bytes of `k1(ECDHSecret, ProvisioningSalt, "prsn")` | `calculateSessionNonce` |
| DeviceKey | `k1(ECDHSecret, ProvisioningSalt, "prdk")` | `generateDeviceKey` |
| Provisioning Data MIC | AES-CCM with an 8-byte MIC, no additional data | `encryptData` |

The Invite value is the single Attention Duration byte without the PDU type byte, the Capabilities value is the 11-byte payload as received, and the Start value is the five bytes sent.
Neither the type byte nor any Proxy framing enters the hash input.

### Order of operations

1. The provisioner generates its key pair and a fresh random value of the algorithm's `authValueLength`, then sends its public key.
2. After the device public key arrives, or is taken from the OOB public key, the shared secret is computed and stored on the node.
3. The `authenticate` step sets `ECDHHelper.authValue` for the selected method.
4. The provisioner sends `ConfirmationProvisioner` before it knows `RandomDevice`; the device confirmation is only stored.
5. After the Random exchange the provisioner recomputes `ConfirmationDevice` with the received `RandomDevice` and compares it with the stored value using `_constantTimeListEquals`.
6. A mismatch, for example after a wrong OOB value, throws an `Exception` and ends the run; a match triggers `generateDeviceKey`, and the result is stored in `UnprovisionedMeshNode.deviceKey`.

The random generator is a `FortunaRandom` seeded once per process from `Random.secure()`.
It produces the ECDH key material indirectly (through the key generator), the provisioning random, the network key and the application key.

## Provisioning data

The plaintext is 25 bytes, built in `_sendProvisioningData` (Mesh Protocol 1.1, section 5.4.2.5, table 5.47):

| Field | Size | Value |
|---|---|---|
| Network Key | 16 | `ProvisioningConfig.networkKey` |
| Key Index | 2 | `0x0000`, always |
| Flags | 1 | `0x02` if the IV Update procedure is in progress, otherwise `0x00`; the Key Refresh bit is never set |
| IV Index | 4 | From the cached `IvUpdateState` |
| Unicast Address | 2 | `ProvisioningConfig.unicastAddress` |

The IV state is read once per provisioning run (`getIvState`, or `IvUpdateState(isInProgress: false, ivIndex: config.ivIndex)` without it) and cached in `_provisioningIvState`.
Retries of the Data PDU therefore reuse the same IV state, flags and ciphertext, so the session nonce is never paired with two different plaintexts.
A `null` IV Index raises a `StateError` before anything is sent.
The encrypted data is the 25 ciphertext bytes followed by the 8-byte MIC.

The manager awaits `reserveAddresses(numberOfElements)` once per provisioning run, so the device never learns an address that is not durably excluded from reuse (see [Storage](./storage.md)).
The reservation happens in the first Data attempt, after the payload is encrypted and the transport check passed, immediately before the first write.
A disconnected transport throws a `StateError` before anything is reserved, and retries of the Data PDU do not reserve again.
If the callback throws, including a `TimeoutException`, no Data PDU is sent and the run ends.

## Timeouts, retries and error handling

Every wait is a `Completer` that `_handleReceivedProvisioningPdu` completes when the matching PDU type arrives.

| Step | Wait timeout | Attempts (`ProvisioningRetryConfig`) |
|---|---|---|
| Capabilities | 5 s | `maxCapabilitiesAttempts`, 3 |
| Public Key | 5 s | `maxPublicKeyAttempts`, 3 |
| Input Complete | The provisioning timer | 1, the device sends it once |
| Confirmation | 10 s | `maxConfirmationAttempts`, 3 |
| Random | 5 s | `maxRandomAttempts`, 3 |
| Complete | 5 s | `maxProvisioningDataAttempts`, 3 |
| Each outgoing segment | 5 s | Counted against the step's attempts |

Fixed delays: 500 ms after the Invite is written, and 500 ms before each retry.
The provisioning timer below bounds all of these waits together.
`ProvisioningRetryConfig` has plain mutable fields and is passed as the optional `retryConfig` constructor argument; `provisionDeviceWith` does not expose it, so a caller sets it inside its `createProvisioningManager` closure.

### Provisioning timer

Section 5.4.4 asks the provisioner to start a **provisioning timer** with the first provisioning PDU it sends and to start it again from its initial value whenever it sends or receives one.
The initial value is `ProvisioningRetryConfig.provisioningTimeout`, 60 s by default, and `oobProvisioningTimeout`, 120 s by default, once the selected method is Output or Input OOB, so the user has time to read or enter the value.
Both defaults are the minimums of the specification.
`_restartProvisioningTimer` runs in `_sendProvisioningPdu` and `_handleReceivedProvisioningPdu`.
When the timer expires, `_abortProvisioning` fails every pending wait with a `ProvisioningException` whose message says that the provisioning timer expired, and the Output OOB entry and the wait between steps fail the same way.
A retry or a PDU that arrives after the expiry does not start the timer again, and `startProvisioningFlow` stops it when the run ends.
The provisioner sends no Provisioning Failed PDU, which only a device sends (section 5.4.1.10); `ProvisioningManagerCustom` disconnects the bearer as for every other failure.

The per-step timeouts stay below the timer and still decide the retries; the timer ends a run that keeps waiting or retrying without progress, for example a device that stops answering, or a user who never enters the value.

### What is retried

- Only `TimeoutException` triggers a retry: the same PDU is sent again with a new completer.
- A resent Confirmation or Random PDU carries the same value; a resent Public Key PDU reuses the same key pair but draws a new provisioning random.
- A resent Data PDU carries the identical ciphertext.
- Any other exception, including an invalid device public key, a device confirmation equal to the provisioner's, an invalid device confirmation, a wrong length (`Confirmation` and `Random` must have the `authValueLength` of the algorithm) or a failed reservation, is wrapped as `Exception('Failed to ...: $e')` and ends the run immediately.

### Failed PDU and aborts

A `Failed` PDU logs the error code name from `PduErrorCode.getErrorCodeName` and calls `_abortProvisioning`.
`_abortProvisioning` completes every pending completer with a `ProvisioningException`, also one that no step awaits yet, such as the Capabilities completer during the pause after the Invite; the step receives the error once it awaits the completer.
The awaiting step rethrows a `ProvisioningException` without retrying, and `_continueWithStep` logs the failed step before rethrowing.
Exceptions thrown inside `_handleReceivedProvisioningPdu` are caught and logged, so one malformed PDU does not crash the notification stream.

### Internal cleanup

A provisioning failure must leave the bearer and the manager usable for a fresh attempt without any external cancel or reset call.
`ProvisioningManagerCustom` guarantees this in the `finally` block of `startProvisioning`: it cancels the receive subscription and calls `callback.disconnect()`, then rethrows the original error.
What `disconnect` closes is up to the bearer:

| Bearer | `disconnect` |
|---|---|
| Caller-supplied callback | Whatever the caller implements, usually closing its channel. |
| `ProvisioningGattBearer` | Cancels the `Data Out` notification subscription; errors during cleanup are logged and swallowed. The GATT connection stays open. |

State that is deliberately not rolled back:

- The address reservation made before the Data PDU, because the device may have received the data.
  A retry must therefore use a new unicast address from `MeshStorage.nextUnicastAddress`; reserving an address at or below the highest used one throws `StateError`.
- Nothing is stored for a failed run: the node and the device key are only written after `startProvisioning` returns normally.

A new attempt always creates a new manager, a new `UnprovisionedMeshNode` and a new key pair; the process-wide `ECDHHelper` fields (`invitePdu`, `capabilitiesPdu`, `startPdu`, `devicePublicKey`, randoms) are overwritten as the new run advances.

## Bearers: callback interface and GATT

Every bearer runs the same flow through `ProvisioningManagerCustom`; only the callbacks differ.
`ProvisioningManagerGatt` takes the device id from `device.remoteId.str` and creates the `ProvisioningGattBearer` itself.

| Callback | Caller-supplied bearer | `ProvisioningGattBearer` |
|---|---|---|
| `connect` | Opens the channel | Discovers service `1827`, characteristics `2adb` (Data In) and `2adc` (Data Out), enables notifications with up to 3 attempts, then subscribes to `onValueReceived` |
| `onSendData` | Writes the segment to the channel | Writes the segment to Data In, without response if the characteristic supports it |
| `onReceiveData` | Called by the caller with received bytes | Called with every `onValueReceived` notification |
| `ensureConnected` | Optional, a bearer without it counts as connected | Reconnects (15 s timeout) if disconnected, then rediscovers the services and enables and subscribes to the notifications again; while connected the discovered characteristics are kept; throws when the device is still disconnected after the reconnect |
| `disconnect` | Closes the channel | Cancels the notification subscription only |

`ProvisioningManagerCallback` carries three required functions: `connect`, `disconnect` and `onSendData` (which returns `Future<List<int>?>`, the value is ignored).
The optional `ensureConnected` restores a dropped link and throws when the bearer stays disconnected.
The manager calls it before its provisioning steps through `reconnectAndRediscoverServicesIfNeeded`, and an error from it fails the step, so nothing is sent over a link that is down.
Inbound data is pushed with `onReceiveData`, which feeds an internal controller exposed through the `receiveData` getter.
The callback bearer lets an application tunnel the PB-GATT byte stream over any transport, since the manager only needs ordered, reliable delivery of whole Proxy PDU segments; each `onSendData` payload must already include the SAR header byte.

`ProvisioningGattBearer` expects a connected device.
The application connects it before it calls `MeshNetworkManager.provisionDevice`, or inside the factory that it passes to `provisionDeviceWith`.
`provisionDeviceWith` replaces the `ivIndex` of the given config with the IV state of the network.

### SAR for PB-GATT

`SARHelper` implements the Proxy PDU SAR of Mesh Protocol 1.1, section 6.3.1: complete (`0x00`), first (`0x40`), continuation (`0x80`) and last (`0xC0`) in the top two bits of the first byte.
`maxSegmentPayloadSize` is `mtu - 1` so each segment, including its header byte, fits the payload MTU.
`setMtu(mtu)` passes `mtu - 3` (ATT header) to the helper, which clamps anything below 20 up to 20.
Reassembly keeps one buffer per PDU id; a continuation or last segment without a first segment is dropped silently and the manager waits for its timeout.

## From manager to stored node

`MeshNetworkManager.provisionDeviceWith` is the single entry point; `provisionDevice` is the convenience wrapper that builds a `ProvisioningManagerCustom` from a callback.

1. Reject the call with `Exception('Device is already provisioned')` if the uuid is already stored.
2. Load the network key (`Exception('Network key not found')` if missing).
3. Load the IV Index; if none is stored, persist an initial `IvUpdateState` at `[0, 0, 0, 0]` in Normal Operation.
4. Build the final `ProvisioningConfig`: the caller's network key, unicast address and MTU, the stored IV Index, `getIvState` bound to the shared `IvUpdateManager`, and `reserveAddresses` bound to `MeshStorage.reserveUnicastAddresses` with the storage generation read at the start of the call.
5. Create the manager through the `createProvisioningManager` closure and attach listeners that mirror `currentStepNotifier` and `capabilitiesNotifier`.
6. `await startProvisioning()`.
7. Copy the BLE advertisement name onto the node when one was supplied.
8. `_storeProvisionedNode`: `ProvisionedMeshNode.fromUnprovisionedNode` creates one empty `Element` per reported element at `unicastAddress + i`, the node's `addedNetKeys` gets key index `0`, `isConfigured` is `false`, and `MeshStorage.storeProvisionedDevice` persists it.
9. `getProvisionedDeviceKey()` derives the device key again from the helper state, and `MeshStorage.storeDeviceKey` stores it under the unicast address bytes.
10. In `finally`, remove the notifier listeners; rethrow any collected error.

`MeshStorage.storeProvisionedDevice` overwrites `sequenceNumber` with the persisted outgoing sequence for the address, so a re-provisioned address does not restart at an old value.
The configuration of the node (AppKey add, model binding) is not part of provisioning; it follows through Config messages, which is why `isConfigured` starts as `false`.

## Sequence diagrams

### Successful provisioning

```mermaid
sequenceDiagram
  participant App as Application
  participant MNM as MeshNetworkManager
  participant PM as ProvisioningManager
  participant Dev as Unprovisioned device
  participant St as MeshStorage

  App->>MNM: provisionDeviceWith(deviceId, config, createProvisioningManager)
  MNM->>St: getNetworkKey, getIvIndex
  MNM->>PM: create manager with completed config
  MNM->>PM: startProvisioning()
  PM->>Dev: Invite (attention 10 s)
  Dev-->>PM: Capabilities (11 bytes)
  PM->>App: selectMethod(capabilities), No OOB without a selector
  PM->>Dev: Start (strongest offered algorithm, key 0, auth 0, 0, 0)
  PM->>Dev: Public Key (64 bytes)
  Dev-->>PM: Public Key (64 bytes)
  Note over PM: ECDHSecret, ConfirmationSalt, ConfirmationKey, AuthValue
  PM->>Dev: Confirmation (CMAC or HMAC-SHA-256 with random and AuthValue)
  Dev-->>PM: Confirmation
  PM->>Dev: Random
  Dev-->>PM: Random
  Note over PM: verify device confirmation, derive SessionKey, SessionNonce, DeviceKey
  PM->>St: reserveUnicastAddresses(address, numberOfElements)
  PM->>Dev: Data (25 bytes encrypted + 8 bytes MIC)
  Dev-->>PM: Complete
  PM-->>MNM: returns, node marked provisioned
  MNM->>St: storeProvisionedDevice(node)
  MNM->>PM: getProvisionedDeviceKey()
  MNM->>St: storeDeviceKey(address, deviceKey)
  MNM-->>App: completes
```

### Failure and retry

The first run times out waiting for the Random PDU on the third attempt after a lost response, then a second call to `provisionDeviceWith` succeeds with a new address.

```mermaid
sequenceDiagram
  participant App as Application
  participant MNM as MeshNetworkManager
  participant PM as ProvisioningManager (run 1)
  participant Dev as Device
  participant St as MeshStorage

  App->>MNM: provisionDeviceWith(address 0x0002)
  MNM->>PM: startProvisioning()
  PM->>Dev: Invite, Start, Public Key, Confirmation
  Dev-->>PM: Capabilities, Public Key, Confirmation
  loop up to 3 attempts, 500 ms apart
    PM->>Dev: Random
    Note over PM: wait 5 s, TimeoutException
  end
  PM->>PM: throw Exception (Failed to receive device random)
  PM->>PM: finally: cancel subscription, disconnect or clean notifications
  PM-->>MNM: error
  Note over St: Nothing stored, no addresses reserved yet
  MNM-->>App: throws
  App->>St: nextUnicastAddress()
  App->>MNM: provisionDeviceWith(address 0x0002, new callback)
  MNM->>PM: new manager, new key pair, new node
  Note over PM: full flow as in the success diagram
```

If the device instead answers with a `Failed` PDU, `_abortProvisioning` errors the pending completer, the wait rethrows the `ProvisioningException` at once and no retry happens.
If the failure occurs after the Data PDU was written, `0x0002` and its element range stay excluded and the second attempt must use the next free address.

### Input OOB authentication

```mermaid
sequenceDiagram
  participant App as Application
  participant PM as ProvisioningManager
  participant Dev as Unprovisioned device
  participant User

  Dev-->>PM: Capabilities (input size, input actions)
  PM->>App: selectMethod(capabilities)
  App-->>PM: InputOobAuthentication(push, size 2, showValue)
  Note over PM: checkSupportedBy(capabilities)
  PM->>Dev: Start (alg 0, key 0, auth 3, action 0, size 2)
  PM->>Dev: Public Key
  Dev-->>PM: Public Key
  Note over PM: generateValue, for example 42
  PM->>App: showValue(push, "42")
  App->>User: push the button 42 times
  User->>Dev: pushes 42 times
  Dev-->>PM: Input Complete
  PM->>Dev: Confirmation (with the AuthValue of 42)
  Note over PM,Dev: Random exchange and Data as in the success diagram
```

With Output OOB the order is the other way round: the device outputs a value after the public key exchange, `readValue` returns what the user read, and the provisioner sends its confirmation without waiting for a PDU.

## Not supported

Verified against the current source:

- Only the Provisioner role; there is no Provisionee implementation.
- Only PB-GATT, no PB-ADV and no PB-Remote bearer.
- No Provisioning Records, certificate-based provisioning or pre-fetched OOB data.
- Provisioning data always uses NetKey Index `0` and never sets the Key Refresh flag.
- No Unprovisioned Device beacon handling; discovery is the caller's responsibility.
- `UnprovisionedMeshNode.identityKey` is declared but never computed (`setAsProvisioned` holds a `TODO`).

See the provisioning section of the [feature checklist](../feature_checklist.md).

## Known limitations

- On failure the provisioner is expected to disconnect the bearer (section 5.4.4).
  `ProvisioningManagerCustom` does through `callback.disconnect()`, but `ProvisioningGattBearer` leaves the GATT link open and the caller must disconnect it.
- The capabilities payload is parsed by direct indexing; a payload shorter than 11 bytes surfaces as a `RangeError` wrapped in the generic failure exception.
- A `Failed` PDU that arrives while no completer is pending (between steps) is lost and the next wait ends in a timeout.
- `handleReceivedData` throws for a non-provisioning Proxy PDU type, and the exception propagates into the bearer's receive listener instead of the flow.
- `ProvisioningManagerCallback.receiveData` calls `asBroadcastStream()` on a single-subscription controller each time it is read.
  After a first `startProvisioning` cancels its subscription, reading the getter again throws `StateError: Stream has already been listened to`, so a callback object is effectively single-use and each attempt needs a new one.
- `SARHelper.segmentPdu` sizes the last segment as `total % maxSegmentPayloadSize` plus the header byte; when the PDU length is an exact multiple of the segment payload that buffer only holds the header and `setAll` raises a `RangeError`.
  None of the provisioning PDU sizes including the type byte (2, 6, 17, 33, 34 and 65 bytes) hit this with a payload MTU of at least 20, so it is latent.
- `MeshNetworkManager.provisionDeviceWith` keeps a stale manager in its field after a run until `cleanupProvisioningManager` is called; if `createProvisioningManager` throws, the listeners of that earlier manager are removed.
- `ECDHHelper.instance()` is a process-wide singleton shared by all managers, so two provisioning runs must not overlap.
- Key material appears in trace-level logs: the network key, the key index and the encrypted data in `_sendProvisioningData`, and the derived device key in `provisionDeviceWith`.

## Important conventions

- Run one provisioning at a time per process; the cryptographic state lives in the `ECDHHelper` singleton.
- Use a fresh `ProvisioningManagerCallback` for every attempt.
- Never call `reserveUnicastAddresses` yourself for a provisioning run; `ProvisioningConfig.reserveAddresses` must be supplied by the network owner and runs right before the Data PDU.
- Derive the next unicast address from `MeshStorage.nextUnicastAddress` after any failure that may have passed the Data PDU.
- Keep `getIvState` and the stored IV Index coherent: both the IV Index and the update flag in the Provisioning Data come from one snapshot, and retries reuse it.
- Do not add external cancel or reset APIs to recover from a failed run; the `finally` blocks and the abort of pending completers are the cleanup path, and a retry creates a new manager.
- The confirmation comparison must stay constant-time (`_constantTimeListEquals`).
- Every run sets `ECDHHelper.authValue` in the `authenticate` step, because the singleton would otherwise carry the AuthValue of an earlier run into the next.
- `ECDHHelper` reads the algorithm from the Algorithm field of `startPdu` instead of keeping its own copy, so a run cannot calculate with the algorithm of an earlier run; the AuthValue must have that algorithm's `authValueLength`, or `calculateConfirmation` throws.
- Validate an OOB method against the capabilities before the Start PDU (`checkSupportedBy`); the Start PDU is part of the confirmation inputs, so it cannot be corrected later in a run.
- Check every device public key with `ECDHHelper.isValidPublicKey` and against the provisioner key before the ECDH calculation, whether it came over the bearer or out of band (section 5.4.2.3); a point off the curve lets a peer learn bits of the private key.
- Reject a device confirmation equal to the provisioner's (section 5.4.2.4.2); a device that reflects the confirmation would otherwise pass without knowing the AuthValue.
- Provisioning PDUs are logged at trace level; treat trace logs as sensitive.
- The device key and the node are stored only after `startProvisioning` returns without error.
