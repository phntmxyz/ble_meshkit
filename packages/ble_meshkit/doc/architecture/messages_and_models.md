# Messages and models

This document describes how `ble_meshkit` represents, builds, sends, receives and dispatches mesh messages, and how SIG models and their IDs relate to message opcodes.

## Related documents

- [Opcode reference](../reference/opcodes.md): lookup tables of every opcode, send builder, parse class and SIG Model ID.
- [Overview](./overview.md): the layered package architecture that these messages travel through.
- [Network manager](./network_manager.md): nodes, node features and the storage of device keys and application keys.
- [Transport](./transport.md): upper, lower and network layer processing, queueing and acknowledgement of built messages.
- [Segmentation](./segmentation.md): how access messages longer than one segment are split and acknowledged.
- [Security](./security.md): key derivation, nonces and the encryption that the key selection below feeds.
- [Proxy and bearers](./proxy_and_bearers.md): `ProxyConnectionManager`, Proxy Configuration PDUs and the status message stream.
- [Provisioning](./provisioning.md): how the device key that Configuration messages use is created.
- [Storage](./storage.md): `MeshStorage`, the source of the keys and addresses used when sending.
- [IV Update](./iv_update.md): IV Index handling that is applied to every built message.
- [Testing](./testing.md): test structure and the spec test vectors used for message tests.

## Contents

1. [Overview](#overview)
2. [Class hierarchy](#class-hierarchy)
3. [Building a message](#building-a-message)
4. [Configuration messages](#configuration-messages)
5. [SIG model messages](#sig-model-messages)
6. [Control and proxy configuration messages](#control-and-proxy-configuration-messages)
7. [Receiving and dispatching messages](#receiving-and-dispatching-messages)
8. [Models and Model IDs](#models-and-model-ids)
9. [Sequence diagram: Config AppKey Add](#sequence-diagram-config-appkey-add)
10. [How to add a new message](#how-to-add-a-new-message)
11. [How to add a new SIG model message](#how-to-add-a-new-sig-model-message)
12. [Known limitations](#known-limitations)
13. [Important conventions](#important-conventions)

## Overview

A mesh **message** is an object that carries an opcode and parameters and is filled in by the layers below it.
Outgoing messages are built by a factory, receive their addresses and keys from `ProxyConnectionManager.sendMessage` and are then encrypted, segmented and wrapped by `MeshTransport`.
Incoming PDUs travel the same layers upwards and end in one of two handlers that turn the decrypted opcode and parameters into a typed **status message**.

```mermaid
flowchart LR
  Factory["Message factory<br/>ConfigMessage.appKeyAdd, GenericOnOffMessage.set"] --> Send["ProxyConnectionManager.sendMessage<br/>sets src, dst, AppKey"]
  Send --> Transport["MeshTransport<br/>upper, lower, network layer"]
  Transport --> Bearer["Bearer"]
  Bearer --> Receive["MeshTransport.receiveData"]
  Receive --> Decrypt["Network, lower and upper transport<br/>decryption"]
  Decrypt -->|"CTL = 0"| AccessHandler["AccessMessageHandler"]
  Decrypt -->|"CTL = 1"| Control["Control message routing"]
  Control --> ProxyHandler["ProxyConfigurationMessageHandler"]
  AccessHandler --> Status["StatusMessage subclass"]
  ProxyHandler --> Status
  Status --> Stream["ProxyConnectionManager.statusMessages"]
```

Source files:

| Directory | Content |
|---|---|
| [`lib/src/messages/`](../../lib/src/messages/) | Base classes, Config messages, Config status messages, proxy configuration messages, both handlers, vendor status message |
| [`lib/src/models/`](../../lib/src/models/) | `MeshModel` and `SigModel` classes, `SigModelParser`, SIG model messages |
| [`lib/src/opcodes/`](../../lib/src/opcodes/) | Opcode constants, see the [opcode reference](../reference/opcodes.md) |
| [`lib/src/control/`](../../lib/src/control/) | `HeartbeatMessage` and `BlockAcknowledgementMessage` |
| [`lib/src/network_manager/node_feature.dart`](../../lib/src/network_manager/node_feature.dart) | `NodeFeatures` bit field |

## Class hierarchy

All sendable messages extend `Message` in [`message.dart`](../../lib/src/messages/message.dart).
`AccessMessage` carries application and configuration payloads, `ControlMessage` carries transport control payloads.
Received PDUs are stored in a `ReceivedMessage` and wrapped by a `StatusMessage`, which is deliberately not a `Message`.

```mermaid
classDiagram
  class Message {
    +int ctl
    +int ttl
    +List~int~ src
    +List~int~ dst
    +int opcode
    +List~int~ parameters
    +int companyIdentifier
    +List~int~ applicationKey
    +List~int~ deviceKey
  }
  class AccessMessage {
    +int akf
    +int aid
    +List~int~ labelUUID
    +List~int~ accessPdu
    +build()
    +parseFromPdu()$
  }
  class ControlMessage {
    +ControlMessage.blockAcknowledgment()
  }
  class ReceivedMessage {
    +List~int~ accessPdu
    +List~int~ transportControlPdu
    +int akf
    +int aid
  }
  class StatusMessage {
    +ReceivedMessage receivedMessage
    +parseStatusParameters()
  }
  class ConfigMessage
  class CustomAccessMessage {
    +CustomAccessMessage.vendor()
  }
  class SigAccessMessages["GenericOnOffMessage, LightCtlSetMessage, ..."]
  class ProxyConfigMessage
  class ConfigStatusMessage {
    +int statusCode
  }
  class ConfigStatusSubclasses["ConfigAppKeyStatusMessage, ..."]
  class SigStatusSubclasses["GenericOnOffStatusMessage, ..."]
  class VendorAccessStatusMessage
  class ProxyFilterStatusMessage
  class DirectedProxyCapabilitiesStatusMessage

  Message <|-- AccessMessage
  Message <|-- ControlMessage
  Message <|-- ReceivedMessage
  AccessMessage <|-- ConfigMessage
  AccessMessage <|-- CustomAccessMessage
  AccessMessage <|-- SigAccessMessages
  ControlMessage <|-- ProxyConfigMessage
  StatusMessage <|-- ConfigStatusMessage
  StatusMessage <|-- SigStatusSubclasses
  StatusMessage <|-- VendorAccessStatusMessage
  StatusMessage <|-- ProxyFilterStatusMessage
  StatusMessage <|-- DirectedProxyCapabilitiesStatusMessage
  ConfigStatusMessage <|-- ConfigStatusSubclasses
  StatusMessage o-- ReceivedMessage
```

| Class | Role |
|---|---|
| `Message` | Fields shared by all messages: layer PDUs, `ctl`, `ttl`, `src`, `dst`, `sequenceNumber`, keys, `opcode`, `parameters`, `companyIdentifier`, `ivIndex` |
| `AccessMessage` | Abstract base of access messages, sets `ctl = 0x00`, `ttl = 7` and the network PDU type, adds `akf`, `aid`, `labelUUID` and `accessPdu` |
| `ControlMessage` | Transport control message, sets `ctl = 0x01` and `ttl = 0` |
| `ConfigMessage` | Factory-only subclass for Configuration Client messages, always device key |
| `CustomAccessMessage` | Arbitrary opcode and parameters, always application key, `.vendor` builds a three-octet vendor opcode |
| SIG model classes | One `AccessMessage` subclass per SIG Set or Set Unacknowledged message, in [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) |
| `ProxyConfigMessage` | `ControlMessage` for Proxy Configuration PDUs, factories `setFilterType`, `addAddress`, `removeAddress` |
| `ReceivedMessage` | Mutable container filled by the transport layers on receive, adds `accessPdu`, `transportControlPdu`, `akf`, `aid` |
| `StatusMessage` | Abstract wrapper that parses a `ReceivedMessage` in its constructor |
| `ConfigStatusMessage` | Abstract base of status messages whose first parameter octet is a status code, exposes `statusCode` |
| `VendorAccessStatusMessage` | Generic wrapper for received vendor messages, exposes `companyId`, `vendorOpcode` and `payload` |

## Building a message

### Opcode encoding

The first octet of an opcode selects its length (Mesh Protocol 1.1, Section 3.7.2.1, Table 3.62).
`AccessMessage.build` stores the opcode as an integer and writes it big-endian through `toBytes()`, so the number of octets follows from the magnitude of the integer.

| First octet | Length | Used for | Example |
|---|---|---|---|
| `0xxxxxxx`, excluding `0x7F` | 1 octet | A few Config messages (`0x00`, `0x01`, `0x02`, `0x03`, `0x06`) | `ConfigMessageOpcodes.configAppkeyAdd` is `0x00` |
| `10xxxxxx` | 2 octets | Most Config messages and all implemented SIG model messages | `SigMessageOpcodes.genericOnOffSet` is `0x8202` |
| `11xxxxxx` | 3 octets | Vendor messages, second and third octet are the little-endian Company Identifier | `CustomAccessMessage.vendor` |
| `01111111` | none | Reserved for future use | Rejected by an assertion in `_verifyOpcode` |

For receiving, `AccessMessage.parseFromPdu` does the inverse and returns a record of opcode, parameters and an optional company identifier.
The company identifier is read little-endian from the second and third octet of a three-octet opcode.

### Parameters and size

`AccessMessage.build` runs `_verifyOpcode`, then sets `accessPdu` to the opcode octets followed by `parameters`.
The checks are `assert`s: opcode length of 1 to 3 octets, first octet not `0x7F`, and at most 380 minus the opcode length parameter octets.
In release builds these checks are not executed, so factories validate their own inputs with `assert` as well and the package relies on callers passing valid values.

A factory builds the parameter list from typed arguments.
Multi-octet values are little-endian for model and Config parameters, for example `HexUtils.int16toBytes(value, endian: Endian.little)`.
`MeshUtils.buildSingleKeyIndex` and `MeshUtils.buildCombinedKeyIndex` pack 12-bit key indexes as the specification requires.

### Fields set at build time and at send time

| Field | Set by | Value |
|---|---|---|
| `ctl` | `AccessMessage` or `ControlMessage` constructor | `0x00` for access, `0x01` for control |
| `ttl` | Constructor | `7` for access and Config messages, `0` for control messages |
| `pduType` | Constructor | `ProxyPduType.networkPdu`, or `ProxyPduType.proxyConfiguration` for `ProxyConfigMessage` |
| `akf` | Concrete subclass | `0` for `ConfigMessage` (device key), `1` for SIG model messages and `CustomAccessMessage` (application key) |
| `aid` | `ConfigMessage` constructor, or `UpperTransportLayer` | `0` for the device key, otherwise derived from the application key with `CryptoFunctions.k4` |
| `src`, `dst` | `ProxyConnectionManager.sendMessage` | Provisioner unicast address from `MeshStorage`, and the destination passed by the caller |
| `applicationKey` | `ProxyConnectionManager.sendMessage` | `MeshStorage.getAppKey(0)`, only when `akf == 1` |
| `sequenceNumber`, `ivIndex` | `MeshTransport` at transmission time | Allocated when the message is actually sent, see [IV Update](./iv_update.md) |

The **TTL** (time to live) of access messages is fixed to 7 by the constructor and no factory parameter overrides it.
The doc comment on `Message.ttl` explains why the base default is 7 rather than a high value: a missing override must never flood the mesh.
A caller that needs another TTL assigns `message.ttl` after the factory returns, because `ttl` is a plain field.

### Key selection: device key versus application key

The `akf` field (Application Key Flag) decides which key encrypts the access PDU (Mesh Protocol 1.1, Section 3.7.3.1).

| `akf` | Key | Who sets it | Where the key comes from |
|---|---|---|---|
| `0` | Device key (DevKey) of the destination node | `ConfigMessage` | `UpperTransportLayer.createUpperTransportPdu` reads `MeshStorage.getDeviceKey(message.dst)` and throws if it is missing |
| `1` | Application key (AppKey) | SIG model messages, `CustomAccessMessage` | `ProxyConnectionManager.sendMessage` copies `MeshStorage.getAppKey(0)` into `message.applicationKey` |

Configuration messages use the device key because the Configuration Server and Configuration Client models are bound to it (Mesh Protocol 1.1, Section 4.4.2 for the Configuration Client model).
`SigModelParser.usesDeviceKey` encodes the same rule for model IDs, see [Models and Model IDs](#models-and-model-ids).

On the receive side `UpperTransportLayer.processUpperTransportPdu` mirrors the choice: with `akf == 1` it decrypts with `getAppKey(0)`, otherwise with the device key of `message.src`.

Two details are easy to miss:

- Only application key index `0` is ever used by the send and receive paths, a message cannot select another AppKey index.
- `Message.deviceKey` and `Message.networkKey` exist as fields, but the upper transport layer does not read them, it always asks storage.
  `ProxyConnectionManager.sendVendorMessage` copies the AppKey unconditionally because `CustomAccessMessage` always has `akf = 1`.

### Destination, acknowledged and unacknowledged messages

The destination is a plain parameter of `ProxyConnectionManager.sendMessage`, passed as an `int` and stored as two octets.
`MeshTransport.sendMessage` only distinguishes unicast from other destinations: a likely segmented message to a unicast destination is tracked for Segment Acknowledgment, anything else is sent without tracking.

At the access layer a message is **acknowledged** when the receiver answers with a status message, and **unacknowledged** when no response is required (Mesh Protocol 1.1, Section 3.7.4).
The package expresses this only through distinct opcodes and distinct classes: `GenericOnOffMessage` (Set, opcode `0x8202`) versus `GenericOnOffSetUnackMessage` (Set Unacknowledged, opcode `0x8203`).
There is no flag on `Message` and no list of expected response opcodes.

The package does not correlate requests and responses.
`MeshTransport.sendMessage` returns when the PDUs have been handed to the bearer or the message has been queued, and a status message arrives later on the `ProxyConnectionManager.statusMessages` stream as a `({int src, StatusMessage message})` record.
A caller that needs the response subscribes to that stream and matches on the `src` address and the status message type, for example `ConfigAppKeyStatusMessage` for an AppKey Add.
Retransmission of an unanswered acknowledged message is therefore up to the caller (Mesh Protocol 1.1, Section 3.7.4.2 leaves the timeout application specific).
The only acknowledgement the transport tracks itself is the lower transport Segment Acknowledgment for segmented unicast messages, see [Segmentation](./segmentation.md).

## Configuration messages

`ConfigMessage` ([`config_message.dart`](../../lib/src/messages/config_message.dart)) has a private constructor and one named factory per message.
The private constructor sets `akf = 0`, `aid = 0` and `ttl = 7` and assigns opcode and parameters.
Every factory then calls `build()` and returns the message, so a returned `ConfigMessage` is always ready to send.
`ConfigMessage.custom` accepts any opcode and parameter list for messages that have no dedicated factory.

Factories follow the name of the specification message with the `Config` prefix dropped, for example `appKeyAdd`, `modelAppBind`, `heartbeatPublicationSet` and `sarTransmitterSet`.
Which opcodes have a factory is listed in the [opcode reference](../reference/opcodes.md#2-configuration-messages).

### Config status messages

Status classes live in [`config_status_message.dart`](../../lib/src/messages/config_status_message.dart).
They split into two groups.

| Base class | Meaning | Examples |
|---|---|---|
| `ConfigStatusMessage` | First parameter octet is a status code, available as `statusCode` | `ConfigAppKeyStatusMessage`, `ConfigModelAppStatusMessage`, `ConfigNetKeyStatusMessage`, `ConfigModelPublicationStatusMessage`, `DirectedForwardingControlStatusMessage` |
| `StatusMessage` directly | The specification message has no status code field | `ConfigBeaconStatusMessage`, `ConfigDefaultTtlStatusMessage`, `ConfigRelayStatusMessage`, `ConfigNodeResetStatusMessage`, `SarTransmitterStatusMessage` |

`ConfigStatusMessage.statusCode` throws an `Exception` when the parameters hold two octets or fewer.
`ConfigCompositionDataStatusMessage` also extends `ConfigStatusMessage`, but its first parameter octet is the page number, not a status code, so its inherited `statusCode` getter returns the page.

All status classes follow the same pattern.
The constructor receives a `ReceivedMessage`, the base `StatusMessage` constructor calls `parseStatusParameters()`, and the subclass fills nullable fields from `receivedMessage.parameters`.
A parser that finds a malformed length returns without setting its fields, so the fields stay `null` rather than throwing.

## SIG model messages

[`sig_messages.dart`](../../lib/src/models/sig_messages.dart) contains `SigMessageOpcodes` and the message classes for Generic OnOff, Generic Level, Light Lightness, Light CTL, Light CTL Temperature, Light HSL and Scene Recall.
Each Set or Set Unacknowledged message is its own `AccessMessage` subclass with a private constructor that fixes `akf = 1`, the opcode and the parameters, and a public `.set` factory with typed arguments.
Each Status message is a `StatusMessage` subclass that asserts its opcode in the initializer list and parses the parameters.

| Aspect | Behavior |
|---|---|
| Key | Always the application key (`akf = 1`) |
| Transaction ID | Every Set takes a `transactionId` argument which is masked to one octet, the caller owns the TID sequence |
| Optional fields | Transition Time and Delay are not sent, the models use their default transition |
| Value clamping | Level is clamped to a signed 16-bit range, Light CTL values to 16 bit |
| Status parsing | Present value is required, target value and remaining time are optional and set only when the parameters are long enough |

## Control and proxy configuration messages

`ControlMessage` is the base for transport control messages, which use only the network key and have no `akf` or `aid`.
`ControlMessage.blockAcknowledgment` creates a Segment Acknowledgment with the opcode `TransportLayerOpcodes.sarAckOpcode`.

`ProxyConfigMessage` extends `ControlMessage` for Proxy Configuration PDUs (Mesh Protocol 1.1, Section 6.6).
Its constructor sets `pduType = ProxyPduType.proxyConfiguration` and `dst = 0x0000`, and `ControlMessage` supplies `ctl = 1` and `ttl = 0`.
Its `build()` returns the raw bytes of opcode plus parameters, which differs from `AccessMessage.build`, which fills `accessPdu`.
Proxy Configuration messages are sent with `ProxyConnectionManager.sendProxyConfigMessage`, not `sendMessage`, because they are not access messages.

| Class | File | Purpose |
|---|---|---|
| `HeartbeatMessage` | [`heartbeat_message.dart`](../../lib/src/control/heartbeat_message.dart) | Parses a received heartbeat (Section 3.6.5.10): initial TTL, hop count from the received TTL, source, destination and `NodeFeatures` |
| `BlockAcknowledgementMessage` | [`block_acknowledgement_message.dart`](../../lib/src/control/block_acknowledgement_message.dart) | Static helpers to compute and evaluate the block acknowledgement bit field of segmented messages |
| `ProxyFilterStatusMessage` | [`proxy_config_message.dart`](../../lib/src/messages/proxy_config_message.dart) | Parsed Filter Status, exposes `filterType`, `listSize` and `isAcceptList` |
| `DirectedProxyCapabilitiesStatusMessage` | [`proxy_config_message.dart`](../../lib/src/messages/proxy_config_message.dart) | Parsed Directed Proxy Capabilities Status |

`HeartbeatMessage` computes the hop count as the initial TTL minus the received TTL plus one and clamps it at zero.
Received heartbeats are parsed and logged by `MeshTransport` only, they are not delivered on the status stream.

## Receiving and dispatching messages

### Access messages

`MeshTransport.receiveData` accepts network PDUs and Proxy Configuration PDUs, runs the network, lower and upper transport layers and then branches on `ctl`.
For `ctl == 0x00` it calls `AccessMessageHandler.handle` with the decrypted `ReceivedMessage`.

```mermaid
flowchart TD
  Start["AccessMessageHandler.handle"] --> Empty{"accessPdu null or empty?"}
  Empty -->|"yes"| Null1["warn, return null"]
  Empty -->|"no"| Len{"long enough for its opcode format?"}
  Len -->|"no"| Null2["warn with first octet and length only, return null"]
  Len -->|"yes"| Parse["AccessMessage.parseFromPdu<br/>sets opcode, parameters, companyIdentifier"]
  Parse --> Vendor{"companyIdentifier set and<br/>opcode at least 0xC00000?"}
  Vendor -->|"yes"| VStatus["VendorAccessStatusMessage"]
  Vendor -->|"no"| Switch{"switch on opcode"}
  Switch -->|"known case"| Typed["typed StatusMessage subclass"]
  Switch -->|"default"| Null3["warn Unknown access message opcode, return null"]
```

Behavior worth knowing:

- The handler validates the PDU length before `parseFromPdu`, because the asserts in `parseFromPdu` are an internal contract and not a guard against network input.
- The malformed-length warning logs only the first octet and the length, since a decrypted access PDU can carry secrets.
- Every received three-octet opcode becomes a `VendorAccessStatusMessage`, independent of the company, and the caller filters on `companyId` and `vendorOpcode`.
- An unknown opcode is not an error: it is logged as a warning and `handle` returns `null`.
  `MeshTransport` then returns the `ReceivedMessage` with a `null` parsed message, and nothing is dispatched on the status stream.
- Dispatch is by opcode only, the source and destination address and the model are not considered.

The dispatch table, with the class for each opcode, is derived in the [opcode reference](../reference/opcodes.md).

### Control messages

For `ctl == 0x01`, `MeshTransport` first handles a Segment Acknowledgment (opcode `0x00` on a network PDU) by forwarding it to the transaction that owns it.
All other control messages go through `_handleReceivedControlMessages`: a heartbeat opcode (`0x0A`) is parsed into a `HeartbeatMessage` and logged, and every other opcode is passed to `ProxyConfigurationMessageHandler.handle`.

`ProxyConfigurationMessageHandler` returns `ProxyFilterStatusMessage` for `0x03` and `DirectedProxyCapabilitiesStatusMessage` for `0x04`.
The request opcodes `0x00`, `0x01`, `0x02` and `0x05` are logged at info level and return `null`, and any other opcode is logged as a warning and returns `null`.

### Delivery to callers

The bearer-specific proxy connection manager calls `ProxyConnectionManager.dispatchStatusMessage(src, message)` for every non-null parsed message.
`src` is the source address of the raw message, and the broadcast `statusMessages` stream emits it together with the `StatusMessage`.

## Models and Model IDs

A **model** is a unit of node functionality, and a **Model ID** identifies which model an element supports (Mesh Protocol 1.1, Section 3.8.2).
The Composition Data and the Config model messages carry Model IDs, access messages carry opcodes.
The two number spaces overlap numerically in no useful way, so the package keeps them in separate classes.

### Model IDs versus opcodes

| Concept | Where | Example | Purpose |
|---|---|---|---|
| Model ID | `SigModelParser` | `SigModelParser.genericOnOffServer` is `0x1000` | Says that an element supports the Generic OnOff Server model, used in Composition Data, `ConfigMessage.modelAppBind` and subscription messages |
| Opcode | `SigMessageOpcodes` | `SigMessageOpcodes.genericOnOffSet` is `0x8202` | Says which operation an access message performs |

To control a Generic OnOff Server the client binds an application key to model `0x1000` with `ConfigMessage.modelAppBind` and then sends a message with opcode `0x8202`.
Vendor model IDs are 32 bits: the Company Identifier plus a 16-bit vendor model ID (Section 3.8.2, Table 3.64).

### Model classes

[`sig_model.dart`](../../lib/src/models/sig_model.dart) holds the mutable model state classes.

| Class | Description |
|---|---|
| `MeshModel` | Base class with `modelId`, bound AppKey indexes and keys, subscription addresses and label UUIDs, `publicationSettings`, and scene state |
| `PublicationSettings` | Publish address, optional label UUID, AppKey index, credential flag, publish TTL, publication period steps and resolution, retransmit count and interval steps |
| `SigModel` | Abstract `MeshModel` that adds the `modelName` getter |
| `NamedSigModel` | `SigModel` with a name passed to the constructor, used for every known SIG model |
| `UnknownModel` | `SigModel` for an unrecognized ID, its name is the ID as four-digit upper-case hex |

`MeshModel.setPublicationStatus` creates `PublicationSettings` for a non-zero publish address and clears them for the address `0x0000`.
`MeshModel.updatePublicationStatus` changes the existing settings in place and drops the label UUID when the new address is outside the virtual address range `0x8000` to `0xBFFF`.
The subscription helpers keep address and label UUID lists consistent, for example `overwriteSubscriptionAddressWithLabel` clears both lists before adding.

Nothing inside the package constructs these model classes: `SigModelParser.getSigModel` and `MeshModel` are consumer-facing helpers.
The package itself stores per-node model data in `NodeModel` of `ProvisionedMeshNode`, see [Network manager](./network_manager.md).

### SigModelParser

`SigModelParser` ([`sig_model_parser.dart`](../../lib/src/models/sig_model_parser.dart)) contains the SIG Model ID constants, listed in the [opcode reference](../reference/opcodes.md#8-sig-model-ids).

| Member | Description |
|---|---|
| Model ID constants | One `static const int` per SIG model, grouped by category in the source |
| `getSigModel(int modelId)` | Returns a `NamedSigModel` with the SIG name for a known ID, otherwise an `UnknownModel` |
| `usesDeviceKey(int modelId)` | `true` for Configuration Server and Client and for Directed Forwarding Configuration Server and Client |

`usesDeviceKey` states which models must not have an application key bound, because their messages are encrypted with the device key (Mesh Protocol 1.1, Section 4.4.7 for the Directed Forwarding Configuration Server).
The send path does not call it, since the key choice is made by the `akf` of the message class.

### Node features

`NodeFeatures` ([`node_feature.dart`](../../lib/src/network_manager/node_feature.dart)) decodes the 16-bit features field format that Composition Data and heartbeats use.
It stores one value per feature, taken from these bits.

| Bit | Feature | Field |
|---|---|---|
| 0 | Relay | `relay` |
| 1 | GATT Proxy | `proxy` |
| 2 | Friend | `friend` |
| 3 | Low Power | `lowPower` |
| 4 | Directed Forwarding | `directedForwarding` |

The static `supportsRelayFeature`, `supportsProxyFeature`, `supportsFriendFeature`, `supportsLowPowerFeature` and `supportsDirectedForwardingFeature` helpers test one bit of a raw value.
`toBytes()` reassembles the bit field, and `toJson` and `fromJson` persist it under the key `feature`.

## Sequence diagram: Config AppKey Add

The flow below sends a Config AppKey Add to a node and receives the Config AppKey Status.
The AppKey Add access PDU is 20 octets (1 opcode, 3 key indexes, 16 key) plus a 4 octet TransMIC, which exceeds the 15 octets of an unsegmented access message, so the message is segmented and tracked for Segment Acknowledgments.
The sequence is the one `ProxyConnectionManager.addAppKey` drives, and it is the same for any other Config message.

```mermaid
sequenceDiagram
  participant App as Caller
  participant PCM as ProxyConnectionManager
  participant CM as ConfigMessage
  participant MT as MeshTransport
  participant UT as UpperTransportLayer
  participant Node as Remote node
  participant AH as AccessMessageHandler

  App->>PCM: addAppKey(dst, appKey, appKeyIndex)
  PCM->>CM: ConfigMessage.appKeyAdd(netKeyIndex, appKeyIndex, appKey)
  CM-->>PCM: message with akf 0, opcode 0x00, accessPdu built
  PCM->>PCM: sendMessage sets src and dst, akf is 0 so no AppKey
  PCM->>MT: sendMessage(message)
  MT->>UT: createUpperTransportPdu
  UT->>UT: read device key for dst, encrypt with device nonce
  MT->>Node: segments through lower and network layer
  Node-->>MT: Segment Acknowledgment
  Node-->>MT: network PDU with Config AppKey Status
  MT->>UT: processUpperTransportPdu
  UT->>UT: akf 0, decrypt with device key of src
  MT->>AH: handle(ReceivedMessage)
  AH->>AH: parseFromPdu, opcode 0x8003
  AH-->>MT: ConfigAppKeyStatusMessage
  MT-->>PCM: parsedMessage
  PCM-->>App: statusMessages emits (src, ConfigAppKeyStatusMessage)
```

`addAppKey` does not wait for the status.
The caller waits for the status by listening on `statusMessages` and checking `statusCode` and `appKeyIndex` of the `ConfigAppKeyStatusMessage`.

## How to add a new message

This guide adds a Configuration message pair.
It uses Config Beacon Set and Config Beacon Status as the model, both already in the code.

1. Add the opcode constants to the right class in [`lib/src/opcodes/`](../../lib/src/opcodes/).
   Take the value from the Bluetooth Assigned Numbers document, because the Mesh Protocol document refers to it.
   Use `ConfigMessageOpcodes` for Config messages, or a new class in its own file for a different group, and export the file from `lib/ble_meshkit.dart` if callers need it.
2. Add a factory to `ConfigMessage` with typed, asserted arguments.
   Call the private constructor with the opcode and the parameter bytes, then call `build()`.

   ```dart
   factory ConfigMessage.beaconSet({
     required int beacon,
   }) {
     assert(beacon == 0x00 || beacon == 0x01, 'Beacon must be 0x00 or 0x01');
     final message = ConfigMessage._(
       ConfigMessageOpcodes.configBeaconSet,
       [beacon],
     );
     message.build();
     return message;
   }
   ```

3. Add a status class to [`config_status_message.dart`](../../lib/src/messages/config_status_message.dart).
   Extend `ConfigStatusMessage` when the first parameter octet is a status code, otherwise extend `StatusMessage`.
   Assert the opcode in the initializer list, and return from `parseStatusParameters` without setting fields when the length is wrong.

   ```dart
   class ConfigBeaconStatusMessage extends StatusMessage {
     ConfigBeaconStatusMessage(super.receivedMessage)
         : assert(receivedMessage.opcode == ConfigMessageOpcodes.configBeaconStatus);

     int? beacon;

     @override
     void parseStatusParameters() {
       final p = receivedMessage.parameters ?? const <int>[];
       if (p.isEmpty) return;
       beacon = p[0];
     }
   }
   ```

4. Register the status class in `AccessMessageHandler.handle` with a `case` that returns it.
   Without the `case`, the response is logged as an unknown opcode and dropped.

   ```dart
   case ConfigMessageOpcodes.configBeaconStatus:
     return ConfigBeaconStatusMessage(message);
   ```

5. Add a convenience method to `ProxyConnectionManager` only if the message is commonly sent, the generic call is `sendConfigMessage(message: ..., dst: ...)`.
6. Test the builder and the parser in [`test/messages/`](../../test/messages/) with a vector from the specification where one exists.
   Build the message and compare `accessPdu`, and feed a PDU through `AccessMessage.parseFromPdu` and `AccessMessageHandler().handle` as `directed_forwarding_message_test.dart` does.
7. Update the [opcode reference](../reference/opcodes.md) and the [feature checklist](../feature_checklist.md).

A message for a new Proxy Configuration opcode follows the same pattern with `ProxyConfigMessage` factories and a `case` in `ProxyConfigurationMessageHandler`.

## How to add a new SIG model message

This guide adds a message of a SIG model such as Generic OnOff.
The model messages differ from Config messages in three ways: they use the application key, they live in [`sig_messages.dart`](../../lib/src/models/sig_messages.dart), and each operation is a separate class.

1. Add the opcode constants to `SigMessageOpcodes`: one for the Set, one for the Set Unacknowledged and one for the Status.
   The Model Spec opcodes are two octets starting with `0x82`.

   ```dart
   // Generic OnOff
   static const int genericOnOffSet = 0x8202;
   static const int genericOnOffSetUnack = 0x8203;
   static const int genericOnOffStatus = 0x8204;
   ```

2. Add one class per sent message, extending `AccessMessage`.
   Set `akf = 1`, the opcode and the parameters in a private constructor, call `build()`, and expose a `.set` factory.

   ```dart
   class GenericOnOffMessage extends AccessMessage {
     GenericOnOffMessage._(bool onOff, int transactionId) {
       akf = 1;
       opcode = SigMessageOpcodes.genericOnOffSet;
       parameters = [if (onOff) 0x01 else 0x00, transactionId & 0xFF];
       build();
     }

     factory GenericOnOffMessage.set({required bool onOff, required int transactionId}) =>
         GenericOnOffMessage._(onOff, transactionId);
   }
   ```

3. Add the status class extending `StatusMessage`.
   Put the opcode assertion in the initializer list, mark required fields `late` and optional fields nullable, and parse little-endian values.

   ```dart
   class GenericOnOffStatusMessage extends StatusMessage {
     GenericOnOffStatusMessage(super.receivedMessage)
         : assert(receivedMessage.opcode == SigMessageOpcodes.genericOnOffStatus);

     late bool presentOnOff;
     bool? targetOnOff;

     @override
     void parseStatusParameters() {
       final params = receivedMessage.parameters ?? const <int>[];
       if (params.isEmpty) return;
       presentOnOff = params[0] != 0;
       if (params.length >= 2) targetOnOff = params[1] != 0;
     }
   }
   ```

4. Register the status class with a `case` in `AccessMessageHandler.handle` under the model's comment group.
5. If the model is new to the package, add its Model ID constants and a `getSigModel` case to `SigModelParser`, and decide whether `usesDeviceKey` applies, which is true only for models the specification says use the device key.
6. Send the message through `ProxyConnectionManager.sendMessage(message, dst: address)`.
   The caller must have bound an application key to the model on the node with `ConfigMessage.modelAppBind` first.
7. Add tests, then update the [opcode reference](../reference/opcodes.md) and the [feature checklist](../feature_checklist.md).

Use a different transaction ID for every new transaction, because the `transactionId` argument is not generated by the package.

## Known limitations

- `Message.deviceKey` and `Message.networkKey` look like inputs but are not read by the upper transport layer, which always fetches keys from `MeshStorage`.
- Only AppKey index `0` is used for sending and for decrypting received access messages.
- `AccessMessage.labelUUID` is supported by `UpperTransportLayer` for virtual address encryption, but no send path in `ProxyConnectionManager` sets it.
- `AccessMessage.parseFromPdu` does not reject the reserved first octet `0x7F`, and the two- and three-octet reserved checks in `_verifyOpcode` mask a single byte with a 14-bit and 29-bit value, so they cannot fail.
- `CustomAccessMessage.vendor` documents the vendor opcode as 7-bit in its comment, but asserts and masks it as 6-bit, which matches the three-octet opcode format.
- Every control message that is neither a Segment Acknowledgment nor a heartbeat is routed to `ProxyConfigurationMessageHandler`, without checking `pduType`.
  A transport control message such as a Friend message arriving as a network PDU is therefore interpreted by its opcode as a proxy configuration opcode, which can return a parsed object with unset fields or a log entry.
- `ConfigCompositionDataStatusMessage.statusCode` returns the page number, see [Config status messages](#config-status-messages).
- `NodeFeatures` stores the raw bit, so `disabled` (0) and `enabled` (1) are the only parsed values, and the `isRelayFeatureSupported`-style getters return `true` for both because only the `unsupported` constant (2) is treated as unsupported.
- `ConfigNetKeyListMessage` is not a `StatusMessage` and has no handler `case`, so NetKey List responses are not delivered.
- `TransportLayerOpcodes`, `HeartbeatMessage` and `BlockAcknowledgementMessage` are not exported from `package:ble_meshkit/ble_meshkit.dart`.
- Further limitations of single opcodes are listed in the [opcode reference](../reference/opcodes.md#10-known-limitations).

## Important conventions

- Every `ConfigMessage` factory ends with `message.build()`, because `accessPdu` is only populated by `build()` and the transport asserts on it.
- Every SIG model message class sets `akf = 1` and every `ConfigMessage` sets `akf = 0`, the key choice is a property of the message class and not of the call site.
- A status class must be registered in a handler `case`, otherwise its opcode is dropped with an "Unknown access message opcode" warning.
- `StatusMessage`'s constructor calls `parseStatusParameters()` before a subclass constructor body runs.
  Assert the opcode in the initializer list, as the SIG model status classes do, to fail before any parsing, and give parsed fields default values that do not depend on the constructor body.
- Parsers return silently on malformed lengths and leave nullable fields `null`, callers must check for `null` before trusting a status message.
- Never log clear-text parameters at a level that appears in release logs, the handler and transport log opcode and length only because parameters can carry secrets.
- Keep opcodes and Model IDs in separate classes and never reuse one for the other.
- Multi-octet fields in Config and model parameters are little-endian, while Proxy Configuration addresses and heartbeat features are big-endian, check the field table in the specification before writing a factory.
- The mesh package follows the specification only, a device-specific message does not belong in these directories.
