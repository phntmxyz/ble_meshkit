# Proxy and Bearers

This document describes how `ble_meshkit` talks to a **Proxy Server** through a **bearer**, covering the Proxy PDU framing, the connection managers, the proxy filter API and the steps for implementing a new bearer.

## Related documents

- [Documentation index](../README.md) lists the package's documents.
- [Architecture overview](./overview.md) shows where the proxy managers sit in the stack.
- [Network manager](./network_manager.md) describes `MeshNetworkManager`, which creates the proxy managers.
- [Transport](./transport.md) describes the `MeshTransport` pipeline that every proxy manager builds.
- [Segmentation](./segmentation.md) covers the mesh-level SAR of the lower transport layer, which is a different mechanism than the Proxy PDU SAR described here.
- [Provisioning](./provisioning.md) describes the provisioning bearers, which share the SAR helper and the callback pattern.
- [Security](./security.md) describes the network and proxy nonces.
- [Messages and models](./messages_and_models.md) lists the message classes sent through the managers.
- [IV Update and sequence ownership](./iv_update.md) describes the shared `MeshNetworkContext` and its proxy registrations.
- [Storage](./storage.md) describes what the managers read from `MeshStorage`.
- [Opcode reference](../reference/opcodes.md) lists the proxy configuration opcodes.
- [Feature checklist](../feature_checklist.md) lists the implementation status of chapter 6 and 7.2.

## Contents

1. [Overview](#overview)
2. [Package split and the bearer boundary](#package-split-and-the-bearer-boundary)
3. [Proxy PDU framing](#proxy-pdu-framing)
4. [Connection managers](#connection-managers)
5. [Connection lifecycle](#connection-lifecycle)
6. [Write timeout and abort handling](#write-timeout-and-abort-handling)
7. [Receive path and beacons](#receive-path-and-beacons)
8. [Proxy filter API](#proxy-filter-api)
9. [Device discovery](#device-discovery)
10. [How to implement a new bearer](#how-to-implement-a-new-bearer)
11. [Known limitations](#known-limitations)
12. [Important conventions](#important-conventions)

## Overview

A **bearer** is the link that carries Proxy PDUs between the provisioner and a Proxy Server.
The mesh stack never touches a BLE library: a connection manager hands finished Proxy PDUs to a bearer for sending and receives raw bytes from it.
`MeshNetworkManager` creates the managers, passes them the shared `MeshNetworkContext` and returns them to the application.
Specification references are to the [Mesh Protocol 1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html).

```mermaid
flowchart TB
  App["Application"] --> Manager["ProxyConnectionManager (abstract)"]
  Manager --> Custom["ProxyConnectionManagerCustom"]
  Custom --> Callback["ProxyConnectionManagerCallback (caller-supplied bearer)"]
  Callback --> GattBearer["ProxyGattBearer (ble_meshkit_blue_max)"]
  GattBearer --> Fbm["flutter_blue_max characteristics"]
  Manager --> Transport["MeshTransport"]
  Transport --> Delegator["SarTransportDelegator"]
  Delegator --> Sar["SARHelper (Proxy PDU SAR)"]
  Transport --> Context["MeshNetworkContext"]
  Context --> Storage["MeshStorage"]
```

| File | Purpose |
|---|---|
| `../../lib/src/proxy/proxy_connection_manager.dart` | `ProxyConnectionManager` base class, `ProxyConnectionManagerCallback` and the send helpers |
| `../../lib/src/proxy/proxy_connection_manager_custom.dart` | `ProxyConnectionManagerCustom`, the manager for caller-supplied bearers |
| `../../lib/src/proxy/proxy_pdu_types.dart` | `ProxyPduType` constants and the Mesh Proxy Service UUID constants |
| `../../../ble_meshkit_blue_max/lib/src/proxy_gatt_bearer.dart` | `ProxyGattBearer`, the Mesh Proxy GATT service as a `ProxyConnectionManagerCallback` |
| `../../../ble_meshkit_blue_max/lib/src/proxy_connection_manager_gatt.dart` | `ProxyConnectionManagerGatt`, a `ProxyConnectionManagerCustom` over a `ProxyGattBearer` |
| `../../lib/src/transport/data_transport_delegator.dart` | `DataTransportDelegator`, `SarTransportDelegator` and `NoOpTransportDelegator` |
| `../../lib/src/provisioning/sar_helper.dart` | `SARHelper` and `SarValue`, the Proxy PDU segmentation |
| `../../lib/src/messages/proxy_config_message.dart` | `ProxyConfigMessage`, `ProxyFilterStatusMessage`, `DirectedProxyCapabilitiesStatusMessage` |
| `../../lib/src/messages/proxy_configuration_message_handler.dart` | `ProxyConfigurationMessageHandler`, parses received proxy configuration messages |
| `../../lib/src/opcodes/proxy_config_message_opcodes.dart` | `ProxyConfigMessageOpcodes` and `ProxyConfigMessageFilterType` |

## Package split and the bearer boundary

The stack is split into two packages.
`ble_meshkit` holds the whole protocol stack and the callback bearers, and depends on no BLE library.
`ble_meshkit_blue_max` holds the GATT bearers built on `flutter_blue_max`.
It reaches the stack only through the callbacks of `ble_meshkit`, like any other bearer.

```mermaid
flowchart LR
  subgraph core["ble_meshkit (no BLE library)"]
    Net["MeshNetworkManager"]
    Mgr["ProxyConnectionManager"]
    Cust["ProxyConnectionManagerCustom"]
    Cb["ProxyConnectionManagerCallback"]
    Prov["ProvisioningManagerCustom"]
    Tr["MeshTransport + SarTransportDelegator"]
  end
  subgraph blue["ble_meshkit_blue_max (flutter_blue_max)"]
    GattP["ProxyConnectionManagerGatt"]
    GattV["ProvisioningManagerGatt"]
    BearP["ProxyGattBearer"]
    BearV["ProvisioningGattBearer"]
  end
  Own["Your bearer (any transport)"] --> Cb
  BearP --> Cb
  Cb --> Cust
  Cust --> Tr
  GattP --> BearP
  GattV --> BearV
  GattP -. extends .-> Cust
  GattV -. extends .-> Prov
  Cust -. extends .-> Mgr
```

The boundary is a set of byte-level callbacks:

- Outgoing: the stack calls `onSendData` with one complete Proxy PDU (SAR header and message type already applied).
- Incoming: the bearer calls `onReceiveData` with the bytes of one received Proxy PDU.
- Lifecycle: the stack calls `connect` and `disconnect`.

The stack has no BLE dependency for three reasons:

- The protocol code can be tested with plain Dart fakes, see [Testing](./testing.md).
- Another BLE library, a serial link or a socket can serve as a bearer without touching the protocol code.
- A BLE library with static APIs and platform channels would otherwise leak into every file of the stack.

The cost is that the bearer owns everything below the Proxy PDU, including MTU negotiation, flow control and link supervision.

## Proxy PDU framing

A Proxy PDU is one byte of header followed by data (Mesh Protocol 1.1, section 6.3.1).
The upper two bits of the header are the **SAR** field and the lower six bits are the message type.

| Constant | Value | Content | Spec |
|---|---|---|---|
| `ProxyPduType.networkPdu` | `0x00` | Network PDU | 3.4.4 |
| `ProxyPduType.meshBeacon` | `0x01` | Mesh beacon | 3.10 |
| `ProxyPduType.proxyConfiguration` | `0x02` | Proxy configuration message | 6.6 |
| `ProxyPduType.provisioningPdu` | `0x03` | Provisioning PDU | 5.4.1 |

| `SarValue` constant | Header bits | Meaning |
|---|---|---|
| `complete` | `0x00` | The data field holds a complete message |
| `firstSegment` | `0x40` | First segment of a message |
| `continuation` | `0x80` | Continuation segment |
| `lastSegment` | `0xC0` | Last segment of a message |

### Segmentation to the bearer MTU

`SARHelper.segmentPdu(type, data)` splits a message into segments that each fit the bearer's PDU size.
`SARHelper.mtu` is the largest Proxy PDU including the header byte, so the data capacity per segment is `mtu - 1` (`maxSegmentPayloadSize`).
Values below `SARHelper.absoluteMinMtu` (20) are raised to 20 with a warning, so the smallest usable bearer PDU is 20 bytes.
The same helper serves provisioning, where `ProvisioningManager.setMtu` passes `mtu - 3` to account for the ATT header, see [Provisioning](./provisioning.md).

| Method | Description |
|---|---|
| `segmentPdu(type, data)` | Returns the segments of one message, each with the SAR header and message type in the first byte |
| `processPduSegment(pduId, segment)` | Returns the reassembled data without header, or `null` while segments are missing |
| `clearReassembly(pduId)` | Drops the reassembly buffer of one message type |
| `clearAllReassembly()` | Drops all reassembly buffers |

`SarTransportDelegator` is the `DataTransportDelegator` that applies this SAR for the proxy managers.
`MeshTransport` calls `processDataToSend` to obtain the segments and `sendData` once per segment, and `processReceivedData` for every incoming PDU.
`processReceivedData` returns `[type, ...reassembledData]` once a message is complete.
`NoOpTransportDelegator` never segments and is meant for tests and bearers that frame PDUs on their own.

The Proxy PDU SAR is independent of the lower transport layer segmentation: the first moves a Network PDU over a bearer whose frames are too small, the second splits an access message into several Network PDUs, see [Segmentation](./segmentation.md).

## Connection managers

### ProxyConnectionManager

`ProxyConnectionManager` is the abstract base.
It holds the `MeshNetworkContext`, exposes `storage`, and defines `connect`, `disconnect`, `isConnected` and `meshTransport`.
`meshTransport` is `null` until the connection is established.
`statusMessages` is a broadcast stream of `({int src, StatusMessage message})` records for every parsed status message received from the network, including proxy filter status.

| Member | Description |
|---|---|
| `connect()` | Opens the bearer and builds the `MeshTransport` |
| `disconnect()` | Closes the bearer and tears down the transport |
| `isConnected` | Whether the connection is established |
| `meshTransport` | The active `MeshTransport` or `null` |
| `statusMessages` | Stream of parsed status messages with their source address |
| `dispatchStatusMessage(src, message)` | Pushes a status message to the subscribers, used by subclasses |
| `sendMessage(message, {dst, supersedeKey})` | Sets source, destination and the app key at index 0 for application messages, then sends through the transport |
| `sendConfigMessage({message, dst})` | Sends a `ConfigMessage` through `sendMessage` |
| `sendVendorMessage({dst, companyId, vendorOpcode, parameters, supersedeKey})` | Builds a `CustomAccessMessage.vendor` and sends it with app key 0 |
| `sendProxyConfigMessage(message)` | Sends a proxy configuration message, see [Proxy filter API](#proxy-filter-api) |

The base class also has convenience helpers for Config Messages (`sendConfigCompositionDataGet`, `addAppKey`, `bindAppKeyToModel`, the model subscription helpers and the subscription list getters).
They build a `ConfigMessage` and call `sendConfigMessage`, see [Messages and models](./messages_and_models.md).
Every send helper throws when the manager is not connected or the provisioner unicast address is missing from `MeshStorage`.

### ProxyConnectionManagerCallback

`ProxyConnectionManagerCallback` is the bearer contract for `ProxyConnectionManagerCustom`.
All fields are supplied by the caller.

| Field | Type | Description |
|---|---|---|
| `connect` | `Future<void> Function()` | Opens the underlying transport |
| `disconnect` | `Future<void> Function()` | Closes the underlying transport |
| `onSendData` | `Future<List<int>?> Function(List<int> data)` | Writes one complete Proxy PDU segment; the optional return value is ignored by the manager |
| `abortPendingWrite` | `Future<void> Function()?` | Stops the underlying link after a timed-out write so the pending bytes cannot reach a later session; when omitted, `disconnect` must provide the same guarantee |
| `receiveData` | `Stream<List<int>>` getter | Stream of incoming Proxy PDUs, fed by `onReceiveData` |
| `onReceiveData(data)` | method | Called by the bearer for every received Proxy PDU |

`receiveData` is built from a single-subscription controller.
Bytes passed to `onReceiveData` before the manager has subscribed are buffered and delivered on subscription.
The getter wraps the controller with `asBroadcastStream()` on every call and the wrapper never cancels its source subscription, so one callback instance supports exactly one subscription.
Create a new `ProxyConnectionManagerCallback` for every connection, see [Known limitations](#known-limitations).

### ProxyConnectionManagerCustom

`ProxyConnectionManagerCustom` runs the proxy protocol over a `ProxyConnectionManagerCallback`.

| Parameter | Description |
|---|---|
| `callback` | The bearer |
| `networkContext` | The shared `MeshNetworkContext` |
| `mtu` | Largest Proxy PDU the bearer carries in one write, used directly as the SAR size (no ATT header is subtracted) |
| `ackTimeout` | Optional override of the segment acknowledgement timeout, forwarded to `MeshTransport` |
| `minPduSendInterval` | Optional override of the minimum interval between outgoing PDUs, forwarded to `MeshTransport` |
| `writeTimeout` | Maximum wait for one `onSendData` call, default 5 seconds |

After each successful write the sender waits 5 ms for flow control.
`MeshNetworkManager.connectToProxy(callback, {mtu, ackTimeout, minPduSendInterval})` creates this manager and connects it.

### ProxyGattBearer and ProxyConnectionManagerGatt

Both are part of the `ble_meshkit_blue_max` package.
`ProxyGattBearer` turns the Mesh Proxy GATT service of a `flutter_blue_max` `BluetoothDevice` into a `ProxyConnectionManagerCallback`.
`ProxyConnectionManagerGatt` is a `ProxyConnectionManagerCustom` that creates this bearer for its device, so the GATT bearer runs through the same proxy logic as every other bearer.
The `connect` of the bearer runs these steps, and the manager disconnects the device on any failure:

1. Connect to the device with a 15 second timeout and wait one second for the link to settle.
2. Discover services and find the Mesh Proxy service `1828`.
3. Resolve the Data In (`2add`) and Data Out (`2ade`) characteristics.
4. Require write without response on Data In and notify on Data Out.
5. Enable notifications on Data Out and wait 100 ms.
6. Subscribe to Data Out notifications and forward them with `onReceiveData`.

The manager then creates the `SarTransportDelegator` and `MeshTransport` as for any callback bearer.
The UUIDs are the constants `meshProxyServiceUuid`, `meshProxyDataInUuid` and `meshProxyDataOutUuid`.
Each Data In write uses write without response and is followed by a 10 ms pause in the bearer to avoid overrunning the BLE stack (spec section 7.2.3.1 defines Write Without Response for Data In).
The `mtu` of `ProxyConnectionManagerGatt` defaults to `SARHelper.defaultMtu` of 20, independent of the negotiated ATT_MTU.
Pass the negotiated ATT_MTU minus 3 to send larger Proxy PDUs.
Section 7.2.2.2.7 recommends a server ATT_MTU of at least 33 octets so that a full Proxy PDU fits without SAR.

### Comparison

| Aspect | `ProxyConnectionManagerCustom` with your callback | `ProxyConnectionManagerGatt` |
|---|---|---|
| Package | `ble_meshkit` | `ble_meshkit_blue_max` |
| Bearer | `ProxyConnectionManagerCallback` | `ProxyGattBearer` over `BluetoothDevice` characteristics |
| SAR size | `mtu` parameter | `mtu` parameter, 20 by default |
| Write timeout and abort | Yes, `writeTimeout` and `abortPendingWrite` | Yes, `writeTimeout` of 5 seconds, the abort disconnects the device at once |
| Flow-control pause after a write | 5 ms | 15 ms, 10 ms in the bearer and 5 ms in the manager |

## Connection lifecycle

```mermaid
sequenceDiagram
  participant App
  participant Net as MeshNetworkManager
  participant Mgr as ProxyConnectionManagerCustom
  participant Cb as ProxyConnectionManagerCallback
  participant Tr as MeshTransport
  participant Ctx as MeshNetworkContext
  App->>Net: connectToProxy(callback, mtu)
  Net->>Net: read network key, app key 0, IV index
  Net->>Mgr: create with shared context
  Net->>Mgr: connect()
  Mgr->>Cb: connect()
  Mgr->>Tr: create with SarTransportDelegator
  Tr->>Ctx: registerTransport(onAcknowledgement, onClose)
  Mgr->>Cb: receiveData.listen(...)
  Mgr-->>App: isConnected = true
  App->>Mgr: sendProxyConfigMessage / sendMessage
  Mgr->>Tr: sendMessage
  Tr->>Cb: onSendData(segment)
  Cb-->>Tr: bytes (Data Out)
  Tr-->>Mgr: parsed status message
  Mgr-->>App: statusMessages
  App->>Mgr: disconnect()
  Mgr->>Tr: cancelAllTransactions()
  Tr->>Ctx: unregister
  Mgr->>Cb: disconnect()
```

`MeshNetworkManager.connectToProxyWith` checks that the network key, app key 0 and an IV index exist in storage and throws otherwise.
It then calls the factory with the shared `MeshNetworkContext` and awaits `connect()`.
`MeshTransport` registers itself with the context in its constructor, so a transport receives accepted segment acknowledgements and is closed when the context is disposed.

### Disconnect

A manager disconnects in this order:

1. `MeshTransport.cancelAllTransactions()` marks the transport closed, unregisters it from the `MeshNetworkContext`, cancels the IV state subscription, cancels all retransmission timers, releases retained IV transmit contexts, clears the send queue and disposes the lower transport timers.
2. The receive subscription is cancelled so closing bytes cannot reach the transport.
3. The bearer is closed through `callback.disconnect`.
   `ProxyGattBearer` disables the notifications and calls `device.disconnect()`.
4. The manager clears `isConnected`, the transport and the delegator, also when step 2 or 3 failed.

After step 1 `MeshTransport.sendMessage` throws a `StateError` and `receiveData` returns `null`.
Cancelling first matters because a pending retransmission would otherwise write to a closed channel.
`disconnect()` throws the error of the bearer after step 4, because the underlying link may then still be open.
When the manager disconnects on its own, after a failed `connect()` or a write timeout, it only logs that error and the caller gets the original one.
A `disconnect()` during a pending `connect()` is final: the `connect()` fails with a `StateError` and closes the bearer again once the bearer has opened its link.
`ProxyGattBearer` disconnects the device even when the notifications cannot be disabled.

### Disposal of the network context

`MeshNetworkContext.dispose()` calls the `onClose` callback of every registered transport, which is `cancelAllTransactions`.
`MeshNetworkManager` disposes the context before it resets storage.
Disposal closes the transports but does not call `disconnect` on the managers or their bearers, so the application disconnects the bearer itself, see [Network manager](./network_manager.md).
Registering a transport on a disposed context, or one whose storage `networkGeneration` has changed, throws a `StateError`.

## Write timeout and abort handling

`ProxyConnectionManagerCustom` bounds every `onSendData` call with `writeTimeout`.
A write that never completes would otherwise block the paced send chain and keep an IV transmit epoch retained.

```mermaid
sequenceDiagram
  participant Tr as MeshTransport
  participant Mgr as ProxyConnectionManagerCustom
  participant Cb as Callback
  Tr->>Mgr: sendData(segment)
  Mgr->>Cb: onSendData(segment)
  Note over Mgr,Cb: no completion within writeTimeout
  Mgr->>Tr: cancelAllTransactions()
  Mgr->>Cb: abortPendingWrite() or disconnect()
  alt abort succeeds
    Mgr->>Mgr: disconnect()
    Mgr-->>Tr: rethrow TimeoutException
  else abort fails
    Mgr->>Cb: await the original write
    Mgr->>Mgr: disconnect()
    Mgr-->>Tr: rethrow the abort error (or the write's own error)
  end
```

The sequence on a `TimeoutException`:

1. All transactions are cancelled so no retransmission follows.
2. `abortPendingWrite` runs, or `disconnect` when it is not supplied.
   Its contract is to stop the link so that the timed-out write cannot be delivered to a later session.
   A bearer that reuses native streams must therefore disconnect the device.
3. If the abort succeeds, the manager runs its regular `disconnect()` and rethrows the `TimeoutException`.
4. If the abort throws, the error and stack trace are logged, the manager waits for the original write to settle and runs `disconnect()`.
   It then rethrows the abort error when the write completed, or the write's own error when the write failed.
   Waiting for the write keeps the IV transmit fence until no bytes can still be written, because a late write under an old epoch would otherwise reach the peer after a transition.

The bearer must make `onSendData` complete or fail eventually once the link is stopped, otherwise step 4 waits forever.

`ProxyGattBearer` aborts with `device.disconnect(queue: false)`.
`flutter_blue_max` runs one GATT operation at a time, so disabling the notifications or a queued disconnect would wait behind the hanging write.
The regular `disconnect` that follows finds the device disconnected and leaves the notifications alone.

## Receive path and beacons

`ProxyConnectionManagerCustom` subscribes to `callback.receiveData`.
`ProxyGattBearer` feeds it from the Data Out `onValueReceived` stream.
Each payload goes to `MeshTransport.receiveData`, which reassembles the Proxy PDU through the delegator and dispatches by message type:

| Message type | Handling in `MeshTransport.receiveData` |
|---|---|
| `meshBeacon` | `_handleMeshBeacon` parses the `SecureNetworkBeacon`, authenticates it with the network key and passes the IV Index and IV Update flag to `IvUpdateManager.processBeacon` |
| `networkPdu` | Network, lower and upper transport processing, then access message parsing |
| `proxyConfiguration` | Network layer processing with the proxy nonce, then `ProxyConfigurationMessageHandler` |
| other | Logged as unknown and ignored |

If the transport returns a parsed message, the manager dispatches it with the source address on `statusMessages`.
Errors while handling a payload are logged and do not close the connection.

### Beacons over the proxy

Beacons share the Proxy PDU channel with network traffic.
Received Secure Network Beacons drive the IV Update procedure, see [IV Update and sequence ownership](./iv_update.md).
`MeshTransport.sendMeshBeacon()` sends a Secure Network Beacon with the current IV Index and IV Update flag and the Key Refresh flag cleared.
The transport also sends one automatically whenever `IvUpdateManager.stateChanges` fires, so the Proxy Server learns about a new IV state.
The package does not send a beacon when the connection opens and does not support Mesh Private beacons, see the [Feature checklist](../feature_checklist.md).
According to section 6.7 the Proxy Server sends a beacon for each known subnet when a client connects, which the receive path handles like any other beacon.

## Proxy filter API

A **proxy filter** limits which Network PDUs a Proxy Server forwards to the client by destination address (section 6.4).
An accept list filter blocks every destination except the listed ones, a reject list filter accepts every destination except the listed ones.
On connection the server starts with an empty accept list, and Set Filter Type clears the list (sections 6.4.1 and 6.7).
In accept list mode the server also adds the source address of every valid Network PDU it receives from the client.

Proxy configuration messages are sent with message type `0x02`.
`ProxyConfigMessage` is a control message with `CTL = 1`, `TTL = 0` and destination `0x0000`.
The network layer secures it with the proxy nonce instead of the network nonce (section 6.6).

| Method | Description |
|---|---|
| `setProxyFilterToWhitelist()` | Sends Set Filter Type with `ProxyConfigMessageFilterType.acceptList` (`0x00`) |
| `setProxyFilterToBlacklist()` | Sends Set Filter Type with `ProxyConfigMessageFilterType.rejectList` (`0x01`) |
| `addAddressToProxyFilter(addresses)` | Sends Add Addresses To Filter with the given unicast or group addresses |
| `removeAddressFromProxyFilter(addresses)` | Sends Remove Addresses From Filter |
| `configureProxyFilterForProvisioner()` | Sets the accept list and adds the provisioner unicast address; logs a warning and stops after the Set Filter Type message when no provisioner address is stored |
| `sendProxyConfigMessage(message)` | Low-level send; sets the source to the provisioner unicast address and throws when not connected or no address is stored |

| `ProxyConfigMessage` factory | Opcode | Parameters |
|---|---|---|
| `setFilterType` | `0x00` | One byte filter type |
| `addAddress` | `0x01` | Two bytes per address, big-endian |
| `removeAddress` | `0x02` | Two bytes per address, big-endian |

Received proxy configuration messages are parsed by `ProxyConfigurationMessageHandler`:

| Opcode | Parsed to | Fields |
|---|---|---|
| `0x03` Filter Status | `ProxyFilterStatusMessage` | `filterType`, `listSize`, `isAcceptList` |
| `0x04` Directed Proxy Capabilities Status | `DirectedProxyCapabilitiesStatusMessage` | `directedProxy`, `useDirected` and their boolean getters |
| `0x00`, `0x01`, `0x02`, `0x05` | `null` | Client-to-server opcodes, logged as no status message |
| other | `null` | Logged as unknown opcode |

The send helpers return when the message has been handed to the bearer and do not wait for the Filter Status.
Subscribe to `statusMessages` and filter for `ProxyFilterStatusMessage` to observe the reply.
A status message with a parameter length other than the expected one keeps its fields `null`.
Directed Proxy Control has an opcode constant but no message builder.

## Device discovery

Neither package scans for devices, an application does that with its BLE library.
A mesh device is recognized by the service it advertises:

| Constant | Service | Advertised by |
|---|---|---|
| `meshProvisioningServiceUuid` | Mesh Provisioning (`0x1827`) | Unprovisioned devices |
| `meshProxyServiceUuid` | Mesh Proxy (`0x1828`) | Provisioned nodes with the proxy feature |

The example app scans for both with `flutter_blue_max` in [`gatt_mesh_bearer.dart`](../../../../example/lib/bearer/gatt_mesh_bearer.dart).

## How to implement a new bearer

A bearer for the proxy protocol needs four functions and one rule for incoming bytes.
Pass them to `MeshNetworkManager.connectToProxy`, which builds the `ProxyConnectionManagerCustom`, shares the network context and connects.

1. Decide the largest Proxy PDU your link carries in one write and pass it as `mtu` (at least 20).
   For a GATT-like link with ATT_MTU `n` this is `n - 3`.
2. Implement `connect` to open the link and make it ready to exchange bytes.
   Throw if it fails, the manager cleans up and rethrows.
3. Implement `onSendData` to write exactly the bytes it receives, without reframing, and to complete when the bytes are handed to the link.
   Do not return before the write is accepted, because the transport paces the next segment on this future.
4. Implement `disconnect` to close the link and complete.
5. Implement `abortPendingWrite` when a write can hang.
   It must stop the link, so that a write that has not completed cannot be delivered later.
6. Forward every received Proxy PDU unchanged, one call per PDU, with `callback.onReceiveData(bytes)`.
   Do not strip the header byte and do not reassemble segments, the manager does both.
7. Create a new `ProxyConnectionManagerCallback` for every connection attempt.

```dart
import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';

/// Any byte pipe that can open, close, write frames and report incoming frames.
abstract class Link {
  Future<void> open();
  Future<void> close();
  Future<void> write(List<int> frame);
  Stream<List<int>> get frames;
}

Future<ProxyConnectionManager> connectOverLink(
  MeshNetworkManager network,
  Link link, {
  required int frameSize,
}) async {
  StreamSubscription<List<int>>? incoming;

  late final ProxyConnectionManagerCallback callback;
  callback = ProxyConnectionManagerCallback(
    connect: () async {
      await link.open();
      incoming = link.frames.listen((frame) => callback.onReceiveData(frame));
    },
    disconnect: () async {
      await incoming?.cancel();
      await link.close();
    },
    onSendData: (data) async {
      await link.write(data);
      return null;
    },
    abortPendingWrite: () async {
      await incoming?.cancel();
      await link.close();
    },
  );

  return network.connectToProxy(callback, mtu: frameSize);
}
```

The example is a sketch: `Link` is a placeholder for your transport.
`../../test/transport/iv_update_transport_test.dart` builds a `ProxyConnectionManagerCustom` over a hand-written `ProxyConnectionManagerCallback` for its write timeout and failed abort tests, and is the closest runnable reference.
`../../test/transport/gatt_transport_test.dart` shows the segmenting `SarTransportDelegator` without a manager, `../../test/proxy_config_message_test.dart` shows a proxy configuration message through the transport, and see [Testing](./testing.md) for the patterns.

Once connected, the application uses the returned manager:

```dart
final proxy = await connectOverLink(network, link, frameSize: 20);

final filterStatus = proxy.statusMessages
    .where((event) => event.message is ProxyFilterStatusMessage)
    .first;
await proxy.configureProxyFilterForProvisioner();
print(await filterStatus);

await proxy.disconnect();
```

When your bearer is built on a BLE library other than `flutter_blue_max`, do not add it to `ble_meshkit`.
Create a package next to `ble_meshkit_blue_max` that builds the two callbacks from the device type of that library, so that applications that do not use that BLE library do not pull it in.
`../../../ble_meshkit_blue_max/lib/src/proxy_gatt_bearer.dart` and `../../../ble_meshkit_blue_max/lib/src/provisioning_gatt_bearer.dart` are the reference for a GATT bearer.

## Known limitations

- A `ProxyConnectionManagerCallback` instance supports one connection.
  `receiveData` calls `asBroadcastStream()` on a single-subscription controller on every access, so a second `connect()` on the same callback fails with `Bad state: Stream has already been listened to`.
  Verified with a small Dart program, no repository test covers it.
  The single-use constraint is a property of the getter and `StreamController`, not of the manager.
  `ProxyGattBearer` holds one callback, so a `ProxyConnectionManagerGatt` also serves one connection.
- `ProxyConnectionManagerCustom` is tested for its write timeout and failed abort paths (`../../test/transport/iv_update_transport_test.dart`) and for a failing or overtaking disconnect (`../../test/proxy_connection_manager_custom_test.dart`), not for the receive path or reconnecting.
  `ProxyConnectionManagerGatt` is covered by `../../../ble_meshkit_blue_max/test/proxy_connection_manager_gatt_test.dart`, which exercises connect, disconnect, a missing proxy service and one Config Message send.
- `SARHelper.segmentPdu` throws a `RangeError` when the data length is an exact multiple of the segment payload size and spans more than one segment (for example 38 bytes at `mtu` 20).
  Verified with a small Dart program.
  The current message sizes are not affected: Network PDUs are at most 29 bytes, beacons 22 bytes, and the provisioning PDUs are shorter than two segments or not multiples of 19.
- Proxy PDU reassembly has no 20 second SAR timeout (section 6.3.2.2) and no disconnect on an unexpected SAR value.
  Incomplete buffers are keyed by message type and are overwritten by the next first segment.
- `configureProxyFilterForProvisioner` is documented as accepting all addresses, but it sets an accept list that contains only the provisioner address.
- `ProxyConnectionManagerGatt` does not read the negotiated ATT_MTU and segments at 20 bytes unless `mtu` is passed.
- `MeshNetworkContext.dispose()` closes the transports without notifying the managers, so `isConnected` can stay `true` on a manager whose transport is closed.

## Important conventions

- `ble_meshkit` must not depend on a BLE library, BLE integrations go into their own package.
- A bearer forwards Proxy PDUs unchanged in both directions and never reframes or reassembles them.
- Pass the bearer's real per-write capacity as `mtu`, because the SAR size is taken from it directly.
- Supply `abortPendingWrite` whenever a write can hang, and make it stop the link rather than only cancel a Dart future.
- Create one `ProxyConnectionManagerCallback` per connection.
- Disconnect through the manager, not through the bearer, so that `MeshTransport.cancelAllTransactions` runs first.
- Proxy configuration messages use PDU type `0x02` and the proxy nonce, all other messages use PDU type `0x00`.
- `ProxyConnectionManager` helpers resolve the source address and app key 0 from `MeshStorage`, so the provisioner address must be stored before sending.
