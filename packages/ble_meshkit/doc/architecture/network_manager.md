# Network manager

This document describes `MeshNetworkManager`, the objects it owns and the node and group model it persists.

## Related documents

- [Architecture overview](./overview.md): layers, ownership table and the end-to-end flows.
- [Provisioning](./provisioning.md): the provisioning protocol that `provisionDeviceWith` drives.
- [Proxy and bearers](./proxy_and_bearers.md): the proxy managers that `connectToProxyWith` creates.
- [Storage](./storage.md): the `MeshStorage` records behind every method on this page.
- [IV Update and sequence ownership](./iv_update.md): `MeshNetworkContext`, `IvUpdateManager`, network generations and SEQ persistence.
- [Messages and models](./messages_and_models.md): `ConfigMessage` and the subscription messages used for groups.
- [Security](./security.md): network, application and device keys.
- [Testing](./testing.md): test doubles such as `MockMeshStorage`.
- [Feature checklist](../feature_checklist.md): provisioner and node feature status.

## Contents

1. [Overview](#1-overview)
2. [MeshNetworkManager](#2-meshnetworkmanager)
3. [MeshNetworkContext](#3-meshnetworkcontext)
4. [Lifecycle](#4-lifecycle)
5. [Groups](#5-groups)
6. [Node model](#6-node-model)
7. [Provisioner and address ranges](#7-provisioner-and-address-ranges)
8. [Persistence and JSON serialization](#8-persistence-and-json-serialization)
9. [Known limitations](#9-known-limitations)
11. [Important conventions](#important-conventions)

## 1. Overview

`MeshNetworkManager` is the facade for one mesh network.
It creates the network keys on first start, tracks provisioned nodes and groups in observable lists, provisions new devices and opens proxy connections.
It holds no protocol logic itself: provisioning is delegated to a `ProvisioningManager`, and sending and receiving to a `ProxyConnectionManager` with its `MeshTransport`.

```mermaid
flowchart TD
  App["Application"] --> NM["MeshNetworkManager"]
  NM --> St["MeshStorage"]
  NM --> Ctx["MeshNetworkContext"]
  Ctx --> Iv["IvUpdateManager"]
  Ctx --> St
  NM -->|"provisionDeviceWith"| Prov["ProvisioningManager"]
  NM -->|"connectToProxyWith"| Proxy["ProxyConnectionManager"]
  Proxy --> MT["MeshTransport"]
  MT -->|"registerTransport"| Ctx
  Prov --> UN["UnprovisionedMeshNode"]
  UN -->|"fromUnprovisionedNode"| PN["ProvisionedMeshNode"]
  PN --> St
  NM --> Groups["MeshGroup list"]
  Groups --> St
```

```mermaid
classDiagram
  class MeshNetworkManager {
    +ValueListenable provisionedDevices
    +ValueListenable groups
    +ValueListenable provisioningStep
    +ValueListenable provisioningCapabilities
    +MeshNetworkContext networkContext
    +initialize()
    +provisionDevice()
    +provisionDeviceWith()
    +connectToProxy()
    +connectToProxyWith()
    +removeDevice()
    +resetNetwork()
    +createGroup()
    +createVirtualGroup()
    +deleteGroup()
  }
  class MeshNetworkContext {
    +MeshStorage storage
    +IvUpdateManager ivUpdateManager
    +isDisposed
    +registerTransport()
    +dispatchAcknowledgement()
    +dispose()
  }
  class ProvisionedMeshNode {
    +uuid
    +unicastAddress
    +Map elements
    +List addedNetKeys
    +List addedAppKeys
    +NodeFeatures nodeFeatures
  }
  class Element {
    +elementAddress
    +Map meshModels
  }
  class NodeModel {
    +modelId
    +companyId
    +boundAppKeyIndexes
  }
  class NodeKey {
    +index
    +updated
  }
  class MeshGroup {
    +address
    +name
    +addressLabel
    +isVirtual
  }
  MeshNetworkManager --> MeshNetworkContext
  MeshNetworkManager --> ProvisionedMeshNode
  MeshNetworkManager --> MeshGroup
  ProvisionedMeshNode --> Element
  Element --> NodeModel
  ProvisionedMeshNode --> NodeKey
```

## 2. MeshNetworkManager

The class lives in [`mesh_network_manager.dart`](../../lib/src/network_manager/mesh_network_manager.dart).
Its constructor creates the `MeshStorage` and the first `MeshNetworkContext` and starts loading the stored nodes and groups without awaiting.
`initialize` must complete before the manager is used, see [Lifecycle](#4-lifecycle).

### Observable state

| Member | Type | Description |
|---|---|---|
| `provisionedDevices` | `ValueListenable<List<ProvisionedMeshNode>>` | All stored nodes, including the entry for the provisioner itself. |
| `groups` | `ValueListenable<List<MeshGroup>>` | All stored groups. |
| `provisioningStep` | `ValueListenable<ProvisioningStep?>` | Current step of the running provisioning, `null` when idle. |
| `provisioningCapabilities` | `ValueListenable<ProvisioningCapabilities?>` | Capabilities reported by the device being provisioned. |
| `networkContext` | `MeshNetworkContext` | Shared network lifetime used by every proxy. |

### Methods

| Method | Description |
|---|---|
| `initialize()` | Loads storage, creates missing keys, IV state and provisioner node, and replaces a disposed context. |
| `provisionDevice({deviceId, deviceName, config, callback})` | Provisions over a caller-supplied bearer by wrapping `callback` in a `ProvisioningManagerCustom`. |
| `provisionDeviceWith({deviceId, deviceName, config, createProvisioningManager})` | Provisions through a manager created by the factory, and stores the node and its device key. |
| `connectToProxy(callback, {mtu, ackTimeout, minPduSendInterval})` | Opens a proxy connection over a caller-supplied bearer through `ProxyConnectionManagerCustom`. |
| `connectToProxyWith(createProxyManager)` | Opens a proxy connection through a manager created by the factory, and calls `connect` on it. |
| `removeDevice(uuid)` | Removes a node and its device key from storage. |
| `resetNetwork()` | Clears all storage and creates a new network. |
| `createGroup(name)` | Creates a fixed group with the next free address. |
| `createVirtualGroup({name, addressLabel, address})` | Stores a virtual group. |
| `deleteGroup(address)` | Removes a group. |
| `isDeviceProvisioned(deviceId)` | Whether a node with this UUID is stored. |
| `getProvisionedNode(deviceId)` | The stored node with this UUID, or `null`. |
| `getNetworkKey()` / `getAppKey(index)` | Reads a key from storage. |
| `getAvailableAppKeys()` | Application keys with index 0 to 9 as `{index, key}` maps. |
| `getStorage()` | The `MeshStorage` instance. |
| `cleanupProvisioningManager()` | Detaches the listeners of the provisioning manager and clears the two provisioning notifiers. |

## 3. MeshNetworkContext

A `MeshNetworkContext` is the shared lifetime of one network generation, see [`mesh_network_context.dart`](../../lib/src/network_manager/mesh_network_context.dart).
It exists because several proxy connections of the same network must agree on one IV state, one SEQ allocation and one acknowledgement route.
Its detailed role in IV coordination is described in [IV Update and sequence ownership](./iv_update.md).

| Member | Description |
|---|---|
| `storage` | The `MeshStorage` shared by every transport of the network. |
| `ivUpdateManager` | The `IvUpdateManager` created for this context from `storage`. |
| `isDisposed` | Whether the context has been released. |
| `registerTransport({onAcknowledgement, onClose})` | Registers a `MeshTransport` and returns the callback that unregisters it. |
| `dispatchAcknowledgement(message)` | Delivers an accepted SAR acknowledgement to every registered transport. |
| `dispose()` | Calls `onClose` on every transport, clears the registry and disposes the `IvUpdateManager`. |

The context records `storage.networkGeneration` when it is created.
`registerTransport` and `dispatchAcknowledgement` compare it with the current generation and dispose the context if storage was cleared in between.
This turns a late call from a stale proxy into a `StateError` (register) or a no-op (dispatch) instead of a write into the new network.

## 4. Lifecycle

```mermaid
stateDiagram-v2
  [*] --> Constructed: MeshNetworkManager()
  Constructed --> Ready: initialize()
  Ready --> Provisioning: provisionDeviceWith()
  Provisioning --> Ready: node stored or error
  Ready --> Connected: connectToProxyWith()
  Connected --> Ready: proxy disconnect
  Ready --> Resetting: resetNetwork()
  Resetting --> Ready: new network initialized
```

### initialize

`initialize` calls the private `_initializeStorage` and then replaces the context if it was disposed.
If `_initializeStorage` throws, the context is disposed and the error is rethrown.

`_initializeStorage` runs these steps, each only when the record is missing:

- `MeshStorage.refresh` reloads the cache from `SharedPreferences`.
- If no network key exists, `ECDHHelper.generateNetworkKey` creates one, and `ECDHHelper.generateAppKey` creates the application key stored at index 0.
- If the IV state has no IV Index, it is initialized to `[0, 0, 0, 0]` in Normal Operation, as section 3.9.4 of the specification starts a new network at IV Index zero.
- If no provisioner unicast address exists, `0x0001` is stored.
- If no stored node has the provisioner address, a `ProvisionedMeshNode` named `Provisioner` with the UUID `provisioner` is stored.
  It exists to hold the outgoing SEQ of the provisioner as SRC.
- The node and group notifiers are reloaded from storage.

Calling `initialize` on an already initialized network is safe because every step checks for existing data.

### provisionDeviceWith

```mermaid
sequenceDiagram
  participant App as Application
  participant NM as MeshNetworkManager
  participant St as MeshStorage
  participant PM as ProvisioningManager
  App->>NM: provisionDeviceWith(deviceId, config, factory)
  NM->>NM: reject if uuid already provisioned
  NM->>St: getNetworkKey, getIvIndex
  NM->>NM: build ProvisioningConfig with getIvState and reserveAddresses
  NM->>PM: factory(config) then startProvisioning()
  PM->>St: reserveUnicastAddresses (before Provisioning Data)
  PM-->>NM: UnprovisionedMeshNode
  NM->>NM: set nodeName from deviceName if not empty
  NM->>St: storeProvisionedDevice(ProvisionedMeshNode.fromUnprovisionedNode)
  NM->>St: storeDeviceKey(dst, deviceKey)
  NM-->>App: complete or rethrow error
```

Behavior in detail:

- A device whose UUID is already in `provisionedDevices` is rejected with an `Exception`.
- The network key must exist, otherwise an `Exception` is thrown.
  If the IV Index is missing it is initialized to zero.
- The manager completes the caller's `ProvisioningConfig`: it keeps `networkKey`, `unicastAddress` and `mtu`, and replaces `ivIndex` with the stored value.
- It adds `getIvState` (the `IvUpdateManager` state, read together with the update flag when the Provisioning Data is built) and `reserveAddresses` (which calls `MeshStorage.reserveUnicastAddresses` for the full element range).
  The reservation is bound to the storage generation read at the start of the call and throws a `StateError` once the network context is disposed, so a provisioning that outlives a network reset cannot reserve addresses in the new network.
- The factory brings up the bearer and returns the `ProvisioningManager`.
  Listeners on its step and capabilities notifiers update `provisioningStep` and `provisioningCapabilities`.
- After `startProvisioning` returns, the node is stored through `ProvisionedMeshNode.fromUnprovisionedNode`, then the device key is stored under the destination address.
- Any error is captured and rethrown after the listeners are removed.
  A non-`Exception` error is wrapped in an `Exception`.

Address reservation happens before the Provisioning Data reaches the device and is never rolled back.
A failed attempt therefore keeps its addresses excluded, because the device may have received them.
The caller chooses the first address, for example from `MeshStorage.nextUnicastAddress`.

### connectToProxy and connectToProxyWith

`connectToProxyWith` reads the network key, application key 0 and the IV Index and throws an `Exception` if any is missing.
It then calls the factory with the manager's `networkContext`, calls `connect` on the returned manager and returns it.
`connectToProxy` is the callback variant: it builds a `ProxyConnectionManagerCustom` with the given `mtu`, `ackTimeout` and `minPduSendInterval`.
The returned manager registers its `MeshTransport` in the context on `connect`.

### removeDevice

`removeDevice(uuid)` is a local operation: it does not send a Config Node Reset to the node.
It finds the node in `provisionedDevices`, calls `MeshStorage.removeDevice` and reloads the node list.
If the UUID is unknown it logs and returns.
`MeshStorage.removeDevice` excludes the unicast address and every element address of the node from reuse, removes the node and its device key, and keeps the replay floors, so a removed node cannot replay old messages.
Errors are wrapped in an `Exception` with the prefix `Failed to remove device`.

### resetNetwork

`resetNetwork` calls the private `_clearStorage`:

- The current context is disposed, which closes every registered transport and the `IvUpdateManager`.
- `MeshStorage.clear` removes all records and increments the network generation.
- `provisionedDevices` is set to an empty list.
- `initialize` runs again, which creates new keys, IV state and provisioner node, and replaces the disposed context with a new one.

Proxies obtained before the reset are closed and cannot be reused.
Reconnect through `connectToProxyWith` after the reset.

### Provisioning cleanup

The manager does not clear the `ProvisioningManager` after a run.
Call `cleanupProvisioningManager` when the provisioning UI is done, which detaches the listeners and sets `provisioningStep` and `provisioningCapabilities` to `null`.

## 5. Groups

A `MeshGroup` pairs a 16-bit address with a name, see [`mesh_group.dart`](../../lib/src/network_manager/mesh_group.dart).
Groups are only stored in the provisioner's database.
Subscribing nodes to a group is a separate step, done with `ProxyConnectionManager.subscribeNodeModelsToGroup` and its virtual and unsubscribe counterparts.

| Field | Description |
|---|---|
| `address` | 16-bit group address. |
| `name` | Display name. |
| `meshUuid` | Optional UUID of the network. Not set today because only one network exists. |
| `addressLabel` | Label UUID string of a virtual address, `null` for fixed groups. |
| `isVirtual` | `true` when `addressLabel` is not `null`. |

Equality and hash code use `address` and `meshUuid` only, so two groups with the same address are equal even when their names differ.

### Fixed groups

`createGroup(name)` scans addresses from `0xC000` upward and uses the first one not taken by a stored group, up to `0xFEFE`.
It throws an `Exception` when the range is exhausted.
The address `0xFEFF` is excluded from allocation and exported as `kMultiSelectGroupAddress`, a transient broadcast target the application can use without colliding with user groups.
The constant `kAllNodesGroupAddress` (`0xFFFF`) is the all-nodes fixed group, to which every node listens without a subscription.
The Mesh Profile specification (section 3.4.2.4) reserves `0xFF00` to `0xFFFF` for fixed group addresses such as all-proxies and all-nodes, and leaves `0xC000` to `0xFEFF` for general use.

### Virtual groups

A virtual address is the 16-bit hash of a 128-bit Label UUID (section 3.4.2.3), in the range `0x8000` to `0xBFFF`.
`createVirtualGroup` stores the group with its `addressLabel` and the `address` supplied by the caller.
The caller must derive the address from the label.
The manager only asserts the range `0x8000` to `0xBFFF` and does not compute the hash.
Two virtual groups can have the same 16-bit address, because the Label UUID distinguishes them cryptographically.
`storeGroup` however replaces a stored group with the same `address`, see [Known limitations](#9-known-limitations).
Subscriptions for a virtual group must use `Config Model Subscription Virtual Address Add`, which carries the full label (`subscribeNodeModelsToVirtualGroup`).

### Deleting groups

`deleteGroup(address)` removes the group from storage and reloads the list.
Nothing happens if the group does not exist.
Node subscriptions are not removed, so unsubscribe the models first.

## 6. Node model

The node classes are in [`provisioned_mesh_node.dart`](../../lib/src/network_manager/provisioned_mesh_node.dart), [`unprovisioned_mesh_node.dart`](../../lib/src/network_manager/unprovisioned_mesh_node.dart) and [`node_feature.dart`](../../lib/src/network_manager/node_feature.dart).

| Class | Role |
|---|---|
| `UnprovisionedMeshNode` | Mutable scratch object of one provisioning run: device UUID, public keys, ECDH secret, random values, confirmation, the assigned unicast address, the derived device key and the received capabilities. |
| `ProvisionedMeshNode` | Persisted record of a node in the network. |
| `Element` | One element of a node, keyed by its element address. |
| `NodeModel` | One model on an element, with its bound application key indexes. |
| `NodeKey` | A network or application key index known by the node, with an `updated` flag. |
| `NetworkTransmitSettings`, `RelaySettings` | Count and interval steps as reported by Config Network Transmit and Config Relay. |
| `NodeFeatures` | The relay, proxy, friend, low power and directed forwarding feature bits of a node. |

### UnprovisionedMeshNode

It is created by the `ProvisioningManager` and read by the network manager once `startProvisioning` returns.
`isProvisioned` is set by `setAsProvisioned` (called through `ProvisioningManager.setNodeAsProvisioned`).
`_storeProvisionedNode` throws an `Exception` if the node is not marked as provisioned.
The class is not serialized.

### ProvisionedMeshNode

All fields are nullable and public, which keeps old stored records readable when a field is added.

| Field | Meaning |
|---|---|
| `uuid` | Device identifier used as the primary key in storage and in `removeDevice`. |
| `nodeName` | Display name. Defaults to `Unknown Device` in `fromUnprovisionedNode`. |
| `unicastAddress` | Address of the primary element. |
| `deviceKey` | Device key as `Uint8List`, serialized as colon-separated hex. |
| `ttl` | Default TTL of the node (5 after provisioning). |
| `sequenceNumber` | Mirror of the last allocated outgoing SEQ. `MeshStorage.storeProvisionedDevice` overwrites it from its security record. |
| `companyIdentifier`, `productIdentifier`, `versionIdentifier`, `crpl` | Composition Data Page 0 fields. |
| `elements` | `Map<int, Element>` keyed by element address. |
| `addedNetKeys`, `addedAppKeys` | Key indexes known by the node. |
| `seqAuth` | Map of source address to last received SeqAuth. |
| `networkTransmitSettings`, `relaySettings` | Transmit and relay settings. |
| `nodeFeatures` | `NodeFeatures`. |
| `secureNetworkBeaconSupported`, `excluded`, `flags`, `isConfigured`, `timestampInMillis`, `meshUuid` | Bookkeeping fields. |

Two factories build a node:

- `fromUnprovisionedNode` creates one empty `Element` per element reported by the capabilities (addresses from `unicastAddress` upward), one `NodeKey` for the provisioned key index, `isConfigured: false` and `NodeFeatures(feature: 0)`.
- `fromProvisioner` builds the node for a `Provisioner` with a Configuration Client model.
  It is not used by `MeshNetworkManager`, which stores the provisioner node in `_initializeStorage` with only a name, UUID, address and SEQ.

`isConfigured` is the only marker that tells whether the Config Composition Data and key setup have run.
The package does not set it to `true` after a configuration, so the application is responsible for that.

### Element, NodeModel and NodeKey

`Element` holds `elementAddress`, `locationDescriptor` and `meshModels`, a map from model ID to `NodeModel`.
`NodeModel` holds `modelId`, `boundAppKeyIndexes` and `companyId`.
`isVendorModel` is `true` when `companyId` is not `null`, so SIG models leave it empty.
Because the map key is only the model ID, a SIG model and a vendor model with the same 16-bit ID on one element would collide.

`NodeKey` stores a key `index` and `updated`, the Key Refresh flag of the node's key.
The package stores the flag but does not run a Key Refresh procedure, see the [feature checklist](../feature_checklist.md).

### NodeFeatures

`NodeFeatures` decodes and encodes the feature bits of a node.
It is described in [`node_feature.dart`](../../lib/src/network_manager/node_feature.dart).

| Bit | Feature | Accessor |
|---|---|---|
| 0 | Relay | `relay`, `isRelayFeatureSupported()` |
| 1 | Proxy | `proxy`, `isProxyFeatureSupported()` |
| 2 | Friend | `friend`, `isFriendFeatureSupported()` |
| 3 | Low Power | `lowPower`, `isLowPowerFeatureSupported()` |
| 4 | Directed Forwarding | `directedForwarding`, `isDirectedForwardingSupported()` |

The state constants are `FeatureState.disabled` (0), `enabled` (1), `unsupported` (2) and `unknown` (3).
`NodeFeatures.toJson` writes `{"feature": <int>}` using `toBytes`, which packs one bit per feature.
The constructor takes the bit field, so `NodeFeatures(feature: 0)` means all features absent.

## 7. Provisioner and address ranges

`Provisioner` models a provisioner as described in the nRF Mesh database format: UUIDs, name, primary address, global TTL and allocated ranges, see [`provisioner.dart`](../../lib/src/network_manager/provisioner.dart).

| Member | Description |
|---|---|
| `meshUuid`, `provisionerUuid`, `provisionerName` | Identity. The default name is `nRF Mesh Provisioner`. |
| `provisionerAddress` | Unicast address, `null` when the provisioner cannot configure the network. |
| `globalTtl` | Default 5. `setGlobalTtl` accepts 0 to 127. |
| `allocatedUnicastRanges`, `allocatedGroupRanges`, `allocatedSceneRanges` | Lists of `AllocatedUnicastRange`, `AllocatedGroupRange`, `AllocatedSceneRange`, each a `lowAddress` to `highAddress` pair. |
| `setProvisionerAddress(address)` | Accepts `null` or `0x0001` to `0x7FFF`, otherwise throws `ArgumentError`. |
| `addRange(range)` / `removeRange(range)` | Adds a range of the matching kind and keeps the list sorted by `lowAddress`. |
| `isAddressWithinAllocatedRange(address)` | `true` when `address` is `null` or inside an allocated unicast range. |
| `supportsConfiguration()` | `true` when `provisionerAddress` is not `null`. |

`Range.overlaps` is the shared overlap test for the range classes.
The class is not wired into the running stack, see [Known limitations](#9-known-limitations).
The running provisioner is represented only by the stored unicast address and the node named `Provisioner`.

## 8. Persistence and JSON serialization

`MeshNetworkManager` persists nothing itself.
Every record is written by `MeshStorage` into `SharedPreferences` and cached in memory, see [Storage](./storage.md).

| Data | Preferences key | Format |
|---|---|---|
| Network key | `network_key` | JSON list of bytes. |
| Application keys | `app_keys` | JSON map of index string to byte list. |
| Device keys | `device_keys` | JSON map of the destination address as hex to byte list. |
| Provisioned nodes | `provisioned_devices` | JSON list of `ProvisionedMeshNode.toJson` maps. |
| Provisioner address | `provisioner_unicast_address` | Decimal string. |
| Groups | `mesh_groups` | JSON list of `MeshGroup.toJson` maps. |
| IV state and security records | `mesh_iv_state` | Versioned record, see [IV Update and sequence ownership](./iv_update.md). |
| Unicast exclusions | `mesh_unicast_exclusions` | Addresses that must not be reused. |

`MeshStorage.clear` also removes the legacy keys `last_received_seq_auth`, `iv_index`, `iv_update_in_progress` and `iv_update_start_time`, so a reset cannot be undone by a migration from old keys.

### Node JSON

`ProvisionedMeshNode`, `Element`, `NodeModel`, `NodeKey`, `NetworkTransmitSettings` and `RelaySettings` use `json_serializable` with `createFactory: true`.
The generated code is in `provisioned_mesh_node.g.dart` and is regenerated with `build_runner`.
Field names are the JSON keys without renaming, and null fields are written as `null`.

- `deviceKey` uses `Uint8ListConverter`, which writes `00:11:22` style colon-separated lowercase hex and an empty string for empty bytes.
- `elements`, `Element.meshModels` and `seqAuth` are `Map<int, ...>` and use decimal strings as JSON keys, parsed back with `int.parse`.
- `nodeFeatures` is the hand-written `NodeFeatures.toJson` form `{"feature": <int>}`, not generated code.
- `MeshGroup` has a hand-written `toJson` and `fromJson`.
  It writes `meshUuid` and `addressLabel` only when they are not `null`.

```json
{
  "uuid": "11111111-2222-3333-4444-555555555555",
  "nodeName": "Node 1",
  "unicastAddress": 2,
  "deviceKey": "00:11:22:33:44:55:66:77:88:99:aa:bb:cc:dd:ee:ff",
  "elements": {
    "2": {
      "elementAddress": 2,
      "locationDescriptor": 0,
      "meshModels": {"4096": {"modelId": 4096, "boundAppKeyIndexes": [0]}}
    }
  },
  "nodeFeatures": {"feature": 0}
}
```

The example shows a subset of the keys.
A real record contains every field of `ProvisionedMeshNode`.

### Compatibility

All `ProvisionedMeshNode` fields are nullable and parsed with a null-safe cast, so a record without a newer field still loads.
A record that fails to decode makes `MeshStorage` log an error and fall back to an empty node list for that load.

## 9. Known limitations

- If the factory of `provisionDeviceWith` throws and an earlier manager was not cleaned up, the listeners of that earlier manager are removed.
- `provisionDeviceWith` does not call `cleanupProvisioningManager`, so a stale manager and its notifier values stay until the application cleans up.
- `MeshStorage.storeGroup` replaces any group with the same `address`.
  Two virtual groups whose labels hash to the same 16-bit address therefore overwrite each other in storage, although `MeshGroup` documents that the label keeps them unique.
- `createVirtualGroup` only guards the address range with an `assert`, which is not evaluated in release builds.
- `NodeFeatures` can never hold `FeatureState.unsupported` or `unknown` after decoding, because each feature is read from one bit.
  `isRelayFeatureSupported()` and its siblings therefore return `true` for every decoded value, including `disabled`.
- `NodeFeatures.fromJson` and `toJson` use the bit field only, and the constructor documents a 16-bit value although only five bits are used.
- `ProvisionedMeshNode.fromUnprovisionedNode` sets `sequenceNumber` to 1, which `MeshStorage.storeProvisionedDevice` immediately overwrites with the stored allocation or 0.
- `getAvailableAppKeys` only checks indexes 0 to 9.
- `Provisioner` and its range classes are unused by the manager and not exported from `ble_meshkit.dart`, so `ProvisionedMeshNode.fromProvisioner` cannot be called from outside the package.
  The class carries a `todo` in its source.

## Important conventions

- Call `initialize` before any other manager call.
  The constructor loads nodes and groups asynchronously and does not create keys.
- Do not keep a `MeshNetworkContext` across `resetNetwork`.
  Always read `networkContext` from the manager after a reset, and create new proxy connections.
- Provision and connect only through the manager, which passes the shared context and the reservation and IV callbacks.
  A `ProvisioningManager` created without `reserveAddresses` does not protect against address reuse.
- A UUID is unique per network.
  `provisionDeviceWith` rejects a UUID that is already stored, so call `removeDevice` first to re-provision a device.
- `removeDevice` does not reset the node.
  A node that was removed locally but still holds the network keys keeps working until it is reset.
- Store the primary key of a node as `uuid`, and its address as `unicastAddress`.
  Nodes without a UUID cannot be stored or removed.
- Persisted JSON must stay backward compatible: add fields as nullable, and never change an existing key or its encoding without a migration.
- Edit `provisioned_mesh_node.dart` and regenerate `provisioned_mesh_node.g.dart`, never edit the generated file by hand.
- The group address `0xFEFF` is reserved for transient multi-selection, so `createGroup` never returns it.
- Group membership lives on the nodes.
  Deleting a `MeshGroup` or removing a node does not change subscriptions, so unsubscribe models before deleting the group.
