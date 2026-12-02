# Architecture overview

This document is the entry point to the `ble_meshkit` architecture: it names the layers, the objects that own them and the path a message takes through the stack.

## Related documents

- [Network manager](./network_manager.md): `MeshNetworkManager`, `MeshNetworkContext`, groups, nodes and the network lifecycle.
- [Transport](./transport.md): network, lower transport and upper transport layers inside `MeshTransport`.
- [Segmentation](./segmentation.md): SAR of lower transport messages and of Proxy PDUs.
- [Provisioning](./provisioning.md): the provisioning protocol and `ProvisioningManager`.
- [Security](./security.md): keys, nonces, encryption and authentication.
- [Messages and models](./messages_and_models.md): `ConfigMessage`, `AccessMessage`, status messages and SIG models.
- [Proxy and bearers](./proxy_and_bearers.md): `ProxyConnectionManager`, callback bearers and GATT bearers.
- [Storage](./storage.md): `MeshStorage` and its persisted records.
- [Testing](./testing.md): test layout and test doubles.
- [IV Update and sequence ownership](./iv_update.md): `IvUpdateManager`, SEQ allocation, replay floors and reset generations.
- [Opcode reference](../reference/opcodes.md): opcodes used by the package.
- [Feature checklist](../feature_checklist.md): implementation status against the Mesh Profile 1.1.
- [Documentation index](../README.md) and [Glossary](../GLOSSARY.md).

## Contents

1. [What this package is and is not](#1-what-this-package-is-and-is-not)
2. [Overview](#2-overview)
3. [Libraries](#3-libraries)
4. [Layers](#4-layers)
5. [Source map](#5-source-map)
6. [Ownership](#6-ownership)
7. [Transmit flow](#7-transmit-flow)
8. [Receive flow](#8-receive-flow)
9. [Where to start reading the code](#9-where-to-start-reading-the-code)
10. [Known limitations](#10-known-limitations)
11. [Important conventions](#important-conventions)

## 1. What this package is and is not

`ble_meshkit` is a Bluetooth Mesh **provisioner and client stack** written in Dart.
It provisions unprovisioned devices, configures them through the Configuration Server model, and sends and receives access messages through a **proxy node**.
It follows the [Bluetooth Mesh Protocol Specification 1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html) (MshPRT v1.1) and contains nothing specific to a product.
It is not a node: the server role is not implemented, so the package neither relays, nor hosts models, nor answers configuration messages.
It is also not tied to one Bluetooth library, because the core library talks to bearers only through callbacks.
The status of every specification feature is tracked in the [feature checklist](../feature_checklist.md).

## 2. Overview

The application talks to a `MeshNetworkManager` and to one `ProxyConnectionManager` per proxy connection.
The proxy manager owns a `MeshTransport`, which runs every message through the upper transport, lower transport and network layers before the bearer writes it.
All proxies of one network share a `MeshNetworkContext`, which holds the `IvUpdateManager` and the `MeshStorage` handle.

```mermaid
flowchart TD
  App["Application"] --> NM["MeshNetworkManager"]
  NM --> Ctx["MeshNetworkContext"]
  NM --> Prov["ProvisioningManager"]
  NM --> Proxy["ProxyConnectionManager"]
  Proxy --> MT["MeshTransport"]
  Ctx --> Iv["IvUpdateManager"]
  Ctx --> St["MeshStorage"]
  MT --> Upper["UpperTransportLayer"]
  Upper --> Lower["LowerTransportLayer"]
  Lower --> Net["NetworkLayer"]
  Net --> Delegator["DataTransportDelegator"]
  Delegator --> Bearer["Bearer callback or GATT"]
  MT -.-> Ctx
  Prov --> Bearer
```

## 3. Libraries

The package has one public library and depends on no Bluetooth plugin.
The GATT bearers built on `flutter_blue_max` are a package of their own.

| Library | Content |
|---|---|
| `package:ble_meshkit/ble_meshkit.dart` | The protocol stack: network manager, transport, messages, models, opcodes, provisioning (including `ECDHHelper` and `SARHelper`), proxy, storage, IV update, logging. Bearers are supplied as callbacks (`ProxyConnectionManagerCallback`, `ProvisioningManagerCallback`). |
| `package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart` | GATT bearers built on `flutter_blue_max`, in the `ble_meshkit_blue_max` package: `ProxyGattBearer`, `ProvisioningGattBearer`, `ProxyConnectionManagerGatt`, `ProvisioningManagerGatt`. |

The libraries are defined in [`ble_meshkit.dart`](../../lib/ble_meshkit.dart) and [`ble_meshkit_blue_max.dart`](../../../ble_meshkit_blue_max/lib/ble_meshkit_blue_max.dart).
The core library does not export the `Provisioner` and range classes in `lib/src/network_manager/provisioner.dart`, see [Known limitations](#10-known-limitations).

## 4. Layers

The stack follows the layering of the Mesh Profile specification (section 3.1).
Each row names the class that implements the layer and the file that holds it.

| Layer | Specification | Implementation | File |
|---|---|---|---|
| Bearer | 3.3, 6, 7 | `DataTransportDelegator` (`SarTransportDelegator`), `ProxyConnectionManagerCallback`, `ProxyGattBearer` | `../../lib/src/transport/data_transport_delegator.dart`, `../../lib/src/proxy/`, `../../../ble_meshkit_blue_max/lib/src/` |
| Network | 3.4 | `NetworkLayer` | `../../lib/src/transport/network_layer.dart` |
| Lower transport | 3.5 | `LowerTransportLayer` | `../../lib/src/transport/lower_transport_layer.dart` |
| Upper transport | 3.6 | `UpperTransportLayer` | `../../lib/src/transport/upper_transport_layer.dart` |
| Access | 3.7 | `AccessMessage`, `AccessMessageHandler` | `../../lib/src/messages/message.dart`, `../../lib/src/messages/access_message_handler.dart` |
| Foundation models and models | 4 | `ConfigMessage`, status message classes, `SigModelParser` | `../../lib/src/messages/`, `../../lib/src/models/` |

The access layer has no class of its own in the send path.
`AccessMessage.build` creates the Access PDU (opcode plus parameters), and `AccessMessageHandler` parses it on the receive path.
The file `lib/src/transport/access_layer.dart` holds an `AccessLayer.createAccessMessage` helper that no code in the package calls.
[Segmentation](segmentation.md) describes how an access message passes through these layers and is split into segments.

The three transport layers are separate classes with no inheritance relation.
`MeshTransport` instantiates them and calls them in order, so a layer never calls its neighbour directly.
The only upcalls are two small callback interfaces: `UpperTransportLayerCallback` (storage access and SEQ allocation) and `LowerTransportLayerCallback` (sending segment acknowledgements and reporting an expired reassembly timer).

## 5. Source map

| Directory | Responsibility |
|---|---|
| `lib/src/network_manager/` | Network lifecycle (`MeshNetworkManager`), shared network lifetime (`MeshNetworkContext`), `MeshGroup`, node model (`ProvisionedMeshNode`, `UnprovisionedMeshNode`, `NodeFeatures`), `Provisioner`. |
| `lib/src/transport/` | `MeshTransport` plus `NetworkLayer`, `LowerTransportLayer`, `UpperTransportLayer`, their callbacks, and the `DataTransportDelegator` bearer boundary. |
| `lib/src/messages/` | Message base classes (`Message`, `AccessMessage`, `ControlMessage`, `ReceivedMessage`, `StatusMessage`), `ConfigMessage`, config status messages, proxy configuration messages and the two receive-side handlers. |
| `lib/src/models/` | SIG model identifiers (`SigModelParser`), SIG model opcodes and messages (`sig_messages.dart`), `SigModel`. |
| `lib/src/opcodes/` | Opcode constants for config, application, directed forwarding, proxy configuration and transport control messages. |
| `lib/src/provisioning/` | `ProvisioningManager`, `ProvisioningManagerCustom`, capabilities, types, SAR helper for provisioning PDUs, retry configuration. |
| `lib/src/proxy/` | `ProxyConnectionManager`, `ProxyConnectionManagerCustom`, Proxy PDU types and Proxy service UUIDs. |
| `lib/src/beacon/` | `IvUpdateManager`, `IvUpdateState`, `IvUpdateTxContext`, `SecureNetworkBeacon`. |
| `lib/src/storage/` | `MeshStorage`, the persisted network, security and node records. |
| `lib/src/control/` | Transport control PDUs: `BlockAcknowledgementMessage` and `HeartbeatMessage`. |
| `lib/src/crypto/` | `ECDHHelper`: key generation and the crypto primitives used by provisioning and the transport layers. |
| `lib/src/utils/` | Byte and hex helpers, address predicates (`MeshUtils`), nonce construction (`NonceBuilder`). |
| `lib/src/logger.dart` | `meshLogger`, the root logger, and the `tx` and `rx` log helpers. |

## 6. Ownership

Each object below has exactly one owner, which matters when a network is reset or a proxy disconnects.

| Object | Created by | Owns | Lifetime |
|---|---|---|---|
| `MeshNetworkManager` | The application | One `MeshStorage`, the current `MeshNetworkContext`, the observable node and group lists, the active `ProvisioningManager` | Application lifetime |
| `MeshStorage` | `MeshNetworkManager` (field initializer) | In-memory cache and `SharedPreferences` records, the network generation counter | Application lifetime; `clear` bumps the generation |
| `MeshNetworkContext` | `MeshNetworkManager` | One `IvUpdateManager` and the registry of open `MeshTransport` instances | One network generation; replaced after a reset |
| `IvUpdateManager` | `MeshNetworkContext` | IV state transitions, retained transmit epochs, SEQ allocation coordination | Same as its context |
| `ProvisioningManager` | A factory passed to `provisionDeviceWith` | The `UnprovisionedMeshNode` being provisioned and the provisioning PDU exchange | One provisioning run |
| `ProxyConnectionManager` | `connectToProxy` or `connectToProxyWith` | The bearer connection, one `MeshTransport`, the `statusMessages` stream | One proxy connection |
| `MeshTransport` | `ProxyConnectionManager.connect` | The three transport layers, the TX queue, the active TX states, the PDU send pacing | One proxy connection; closed for good by `cancelAllTransactions` |

`MeshTransport` registers itself in the `MeshNetworkContext` so that a segment acknowledgement received on one proxy can reach the transaction of another proxy, and so that a reset can close every transport at once.
Details of the context and of IV state ownership are in [IV Update and sequence ownership](./iv_update.md).
The context, the manager and the node model are described in [Network manager](./network_manager.md).

## 7. Transmit flow

An application sends through `ProxyConnectionManager.sendMessage` (or one of its helpers such as `sendConfigMessage`, `sendVendorMessage` and `addAppKey`).
The manager fills in the source address, destination and application key, then hands the message to `MeshTransport.sendMessage`.
`MeshTransport` runs the layers only when the message is actually sent, so that SEQ numbers are allocated at transmission time and not at queueing time.

```mermaid
sequenceDiagram
  participant App as Application
  participant PM as ProxyConnectionManager
  participant MT as MeshTransport
  participant Iv as IvUpdateManager
  participant UT as UpperTransportLayer
  participant LT as LowerTransportLayer
  participant NL as NetworkLayer
  participant DL as DataTransportDelegator
  participant B as Bearer

  App->>PM: sendMessage(ConfigMessage or AccessMessage, dst)
  PM->>PM: set src, dst, application key (akf = 1)
  PM->>MT: sendMessage(message, supersedeKey)
  MT->>MT: queue if a segmented TX to the same dst is active
  MT->>Iv: retainTransmission()
  Iv-->>MT: IvUpdateTxContext (transmit IV Index)
  MT->>UT: createUpperTransportPdu(message, transmitIvIndex)
  UT->>NL: getNextSequenceNumber(src) via callback
  UT-->>MT: encrypted upper transport PDU
  MT->>LT: createMeshMessage(message)
  LT-->>MT: lower transport PDUs (segmented if needed)
  MT->>NL: createNetworkPdu(message)
  NL-->>MT: obfuscated network PDUs
  loop each network PDU
    MT->>MT: sendPdu (paced, one send chain)
    MT->>DL: processDataToSend(pduType, pdu)
    DL-->>MT: Proxy PDU segments
    MT->>DL: sendData(segment)
    DL->>B: onSendData(segment)
  end
```

The steps in order:

- `ProxyConnectionManager.sendMessage` requires `isConnected`, reads the provisioner unicast address from `MeshStorage` as SRC, and for `akf == 1` messages attaches the application key with index 0.
- `Config Messages` have `akf == 0` and are encrypted with the device key of the destination, which `UpperTransportLayer` reads from `MeshStorage.getDeviceKey`.
- `MeshTransport.sendMessage` predicts segmentation.
  A segmented unicast message needs a tracked transaction, and only one such transaction per (SRC, DST) pair may run, as required by section 3.5.3.3.1.
- A message that cannot start immediately waits in a FIFO queue.
  A `supersedeKey` lets a waiting message be replaced in place by a newer one with the same key.
- `_submitInitialBurst` retains an IV epoch (`IvUpdateManager.retainTransmission`), builds the three layers in order, registers a `_TxState` for tracked messages and sends every network PDU through `sendPdu`.
- `sendPdu` serialises all PDUs of the transport through one chain with a minimum interval between PDUs (`60 ms` by default, overridable through `minPduSendInterval`).
- `DataTransportDelegator.processDataToSend` wraps the network PDU in a Proxy PDU and splits it to the bearer MTU (`SarTransportDelegator`).
- The bearer callback `onSendData` performs the write.
  `ProxyConnectionManagerCustom` bounds it with `writeTimeout` (5 seconds by default) and terminates the link on timeout.
- For tracked messages, a retransmit timer starts after all segments were handed to the bearer.
- Missing segments are resent up to three times, based on the block acknowledgement of the destination.

Proxy Configuration messages follow a shorter path through the same `MeshTransport.sendMessage`, with PDU type `0x02` and without an application or device key.

## 8. Receive flow

Bytes arrive from the bearer through the `receiveData` stream of the callback, which `ProxyGattBearer` feeds from GATT notifications.
`ProxyConnectionManagerCustom` forwards each payload to `MeshTransport.receiveData` and publishes a parsed result on `statusMessages`.

```mermaid
sequenceDiagram
  participant B as Bearer
  participant PM as ProxyConnectionManager
  participant MT as MeshTransport
  participant DL as DataTransportDelegator
  participant NL as NetworkLayer
  participant St as MeshStorage
  participant LT as LowerTransportLayer
  participant UT as UpperTransportLayer
  participant AH as AccessMessageHandler
  participant Ctx as MeshNetworkContext

  B->>PM: payload bytes
  PM->>MT: receiveData(bytes)
  MT->>DL: processReceivedData(bytes)
  DL-->>MT: reassembled Proxy PDU or null
  alt Mesh Beacon (0x01)
    MT->>MT: _handleMeshBeacon, IV state update
  else Network PDU (0x00) or Proxy Configuration (0x02)
    MT->>NL: processNetworkPdu(message)
    NL-->>MT: decrypted network PDU or rejected
    MT->>St: claimReceivedNetworkSequence (unsegmented only)
    MT->>LT: processLowerTransportPdu(message)
    LT-->>MT: upper transport PDU or null while reassembling
    MT->>UT: processUpperTransportPdu(message)
    alt CTL = 0 (access)
      MT->>AH: handle(message)
      AH-->>MT: StatusMessage or null
    else CTL = 1, SAR Acknowledgement
      MT->>Ctx: dispatchAcknowledgement(message)
    else CTL = 1, heartbeat or proxy configuration
      MT->>MT: parse and return StatusMessage or null
    end
  end
  MT-->>PM: rawMessage and parsedMessage
  PM->>PM: dispatchStatusMessage(src, parsedMessage)
```

The steps in order:

- `processReceivedData` reassembles segmented Proxy PDUs and returns the PDU type followed by the payload, or `null` while segments are missing.
- `MeshTransport.receiveData` returns `null` and ignores the data when the transport is closed.
- `NetworkLayer.processNetworkPdu` deobfuscates and authenticates the PDU and resolves its IV Index.
- A rejected PDU stops the pipeline.
- For unsegmented PDUs, `MeshStorage.claimReceivedNetworkSequence` records the (IV Index, SEQ) pair.
- Segmented messages are checked against `SeqAuth` in the lower transport layer through `MeshStorage.claimReceivedSeqAuth`.
- `LowerTransportLayer.processLowerTransportPdu` reassembles segments and sends block acknowledgements through its callback, which calls `MeshTransport.sendMessage` again.
- `UpperTransportLayer.processUpperTransportPdu` decrypts with the device key (looked up by SRC) or the application key (always index 0).
- For access messages (CTL 0) `AccessMessageHandler.handle` dispatches by opcode to a `StatusMessage` subclass.
- Unknown opcodes and malformed PDUs log a warning and return `null`.
- A SAR Acknowledgement received on a network PDU is passed to `MeshNetworkContext.dispatchAcknowledgement`, because the transaction it acknowledges may belong to another transport of the same network.
- Other control messages are handled in `_handleReceivedControlMessages`: Heartbeat is parsed and only logged, anything else goes to `ProxyConfigurationMessageHandler`.
- `ProxyConnectionManager.dispatchStatusMessage` publishes `({int src, StatusMessage message})` on the broadcast `statusMessages` stream.

The stream is the only place where parsed responses reach the application, so subscribe right after `connect` and before sending a request.

## 9. Where to start reading the code

| If you want to understand | Start with | Then |
|---|---|---|
| The public API and what is exported | `../../lib/ble_meshkit.dart` | `../../../ble_meshkit_blue_max/lib/ble_meshkit_blue_max.dart` |
| Network setup, nodes, groups, reset | `../../lib/src/network_manager/mesh_network_manager.dart` | `mesh_network_context.dart`, `provisioned_mesh_node.dart` |
| What happens when a message is sent | `ProxyConnectionManager.sendMessage` in `../../lib/src/proxy/proxy_connection_manager.dart` | `MeshTransport.sendMessage` and `_submitInitialBurst` in `../../lib/src/transport/mesh_transport.dart` |
| What happens when bytes arrive | `ProxyConnectionManagerCustom.connect` in `../../lib/src/proxy/proxy_connection_manager_custom.dart` | `MeshTransport.receiveData` and `_handleNetworkPdu` |
| Packet formats and encryption | `../../lib/src/transport/network_layer.dart` | `upper_transport_layer.dart`, `../../lib/src/utils/nonce_builder.dart` |
| Segmentation and acknowledgements | `../../lib/src/transport/lower_transport_layer.dart` | `../../lib/src/control/block_acknowledgement_message.dart`, `./segmentation.md` |
| Provisioning | `../../lib/src/provisioning/provisioning_manager.dart` | `provisioning_manager_custom.dart`, `../../../ble_meshkit_blue_max/lib/src/provisioning_gatt_bearer.dart` |
| Adding a new config message | `../../lib/src/messages/config_message.dart` | `config_status_message.dart`, `access_message_handler.dart`, `../../lib/src/opcodes/config_message_opcodes.dart` |
| IV state and SEQ allocation | `../../lib/src/beacon/iv_update_manager.dart` | [IV Update and sequence ownership](./iv_update.md) |
| Persistence | `../../lib/src/storage/mesh_storage.dart` | [Storage](./storage.md) |
| Adding a bearer | `ProxyConnectionManagerCallback` in `../../lib/src/proxy/proxy_connection_manager.dart` | `ProvisioningManagerCallback` in `../../lib/src/provisioning/shared.dart` |

## 10. Known limitations

- The node role is not implemented, see the [feature checklist](../feature_checklist.md).
- Only one network key and one application key are used in practice.
  `MeshNetworkManager` stores one network key and the application key with index 0, and the transmit path reads application key index 0.
- `Provisioner`, `AllocatedUnicastRange`, `AllocatedGroupRange` and `AllocatedSceneRange` are not exported by `ble_meshkit.dart`.
- Only `ProvisionedMeshNode.fromProvisioner` refers to them, and the source marks the class with a `todo`.
- `lib/src/transport/access_layer.dart` is unused.

## Important conventions

- Application code must send only through a `ProxyConnectionManager`, which resolves SRC and the application key.
- Calling `MeshTransport.sendMessage` directly requires the caller to set `src`, `dst` and the keys.
- SEQ numbers are allocated when a message is sent, never when it is queued.
- Do not pre-build network PDUs for queued messages.
- A closed `MeshTransport` never reopens.
  `cancelAllTransactions` sets the closed flag, unregisters from the context and fails later sends with a `StateError`.
  Create a new proxy connection after a disconnect.
- The three transport layers are called only by `MeshTransport`.
- Layer code must not call another layer.
- Parsed responses are delivered only on `ProxyConnectionManager.statusMessages`.
- The stream is broadcast, so events sent before a subscription exists are lost.
- All proxies of one network must share the `MeshNetworkContext` of the `MeshNetworkManager`.
- Creating a second context from the same `MeshStorage` breaks IV coordination and acknowledgement routing.
- The core library stays device-agnostic.
- Device-specific bearers, vendor models and workarounds belong in the application that uses the package, not in `lib/src/`.
