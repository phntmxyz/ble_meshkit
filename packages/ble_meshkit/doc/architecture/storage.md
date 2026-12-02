# Storage

This document describes `MeshStorage`, the class that persists the keys, nodes, groups, address allocations and security counters of one mesh network in `SharedPreferences`.

## Related documents

- [Documentation index](../README.md) lists the package's documents.
- [Architecture overview](./overview.md) shows where storage sits in the stack.
- [IV Update and sequence ownership](./iv_update.md) is the authoritative description of the `mesh_iv_state` record, IV epochs, replay floors, migration and persistence failures.
- [Network manager](./network_manager.md) describes `MeshNetworkManager`, which owns the `MeshStorage` instance and initializes it.
- [Transport](./transport.md) describes the layers that read keys and allocate sequence numbers through storage.
- [Security](./security.md) describes the key hierarchy that the stored keys belong to.
- [Provisioning](./provisioning.md) describes the flow that reserves addresses and stores node and device key.
- [Proxy and bearers](./proxy_and_bearers.md) describes the managers that read the provisioner address and app key.
- [Testing](./testing.md) describes `MockMeshStorage` and the failure injection used for storage tests.

## Contents

1. [Overview](#overview)
2. [Abstraction and supplying a different storage](#abstraction-and-supplying-a-different-storage)
3. [Persisted keys](#persisted-keys)
4. [Keys and node data](#keys-and-node-data)
5. [Address allocation](#address-allocation)
6. [IV and sequence journal](#iv-and-sequence-journal)
7. [Caching, refresh and clear](#caching-refresh-and-clear)
8. [Write guarantees](#write-guarantees)
9. [Public API](#public-api)
10. [MockMeshStorage](#mockmeshstorage)
11. [Known limitations](#known-limitations)
12. [Important conventions](#important-conventions)

## Overview

`MeshStorage` is the single persistence object of a network.
`MeshNetworkManager` creates it, `MeshNetworkContext` carries it to every proxy transport, and `MeshTransport`, the transport layers, the provisioning flow and the proxy managers read and write through it.
Everything is stored as strings in `SharedPreferences`, JSON-encoded where the value is structured.

```mermaid
flowchart TB
  Manager["MeshNetworkManager"] --> Storage["MeshStorage"]
  Manager --> Context["MeshNetworkContext"]
  Context --> Storage
  Context --> Iv["IvUpdateManager"]
  Iv --> Storage
  Transport["MeshTransport"] --> Storage
  Layers["Network / lower / upper transport"] --> Storage
  Prov["Provisioning"] --> Storage
  Storage --> Cache["In-memory cache"]
  Storage --> Prefs["SharedPreferences"]
```

| File | Purpose |
|---|---|
| `../../lib/src/storage/mesh_storage.dart` | `MeshStorage`, all keys, the cache, the security record and address allocation |
| `../../lib/src/network_manager/provisioned_mesh_node.dart` | `ProvisionedMeshNode`, the JSON model of a stored node |
| `../../lib/src/network_manager/mesh_group.dart` | `MeshGroup`, the JSON model of a stored group |
| `../../lib/src/beacon/iv_update_state.dart` | `IvUpdateState`, the IV procedure state held in the security record |
| `../../../ble_meshkit_testing/lib/src/mock_mesh_storage.dart` | `MockMeshStorage`, the in-memory test double |

## Abstraction and supplying a different storage

`MeshStorage` is a concrete class, not an interface or abstract class.
Its methods read and write `SharedPreferences.getInstance()` directly and keep their cache in private fields.
There is no storage backend parameter.

Three seams exist:

| Seam | How | Used for |
|---|---|---|
| Replace the `shared_preferences` platform store | Set `SharedPreferencesStorePlatform.instance` and call `SharedPreferences.resetStatic()` before the first use | Failure injection and in-memory runs, see `../../test/storage/mesh_storage_test.dart` |
| Subclass `MeshStorage` | Override the public methods, as `MockMeshStorage` does, and pass the instance to `MeshNetworkContext(storage:)` | Tests of transports and managers that take a context |
| Different key-value store | Provide a `shared_preferences` platform implementation that writes to your store | Production use with another persistence layer |

A subclass must override every method that should not touch `SharedPreferences`, including the security record methods, because every method left alone runs the base implementation against the preferences.
`MeshNetworkManager` creates its `MeshStorage` in a field initializer and has no constructor parameter for it, so a subclass cannot be injected into the manager, see [Known limitations](#known-limitations).
`MeshNetworkManager.getStorage()` returns the manager's instance.

One `MeshStorage` instance must own a network at a time.
Each instance has its own cache, the replay claims are serialized inside one instance, and the security record is rewritten as a whole.
Two live instances over the same preferences would overwrite each other's counters unless `refresh()` is called between writes.

## Persisted keys

`SharedPreferences` may prefix keys with `flutter.` on some platforms, the table lists the package's own key names.
The package only reads and removes the keys listed here, and `clear()` leaves other preferences of the application untouched.

| Key | Content | Written by |
|---|---|---|
| `network_key` | JSON array of 16 integers, the network key | `storeNetworkKey`, called by `MeshNetworkManager.initialize` for a new network |
| `app_keys` | JSON object from the app key index as a string to an array of 16 integers | `storeAppKey`, called by `MeshNetworkManager.initialize` for index 0 |
| `device_keys` | JSON object from the four-digit lowercase hex address (for example `"0002"`) to an array of 16 integers | `storeDeviceKey` after provisioning, `removeDevice` |
| `provisioned_devices` | JSON array of `ProvisionedMeshNode.toJson()` objects | `storeProvisionedDevice`, `removeDevice` |
| `provisioner_unicast_address` | Decimal string of the provisioner unicast address | `storeProvisionerUnicastAddress`, called by `MeshNetworkManager.initialize` with `1` when absent |
| `mesh_groups` | JSON array of `MeshGroup.toJson()` objects | `storeGroup`, `removeGroup`, called by the group methods of `MeshNetworkManager` |
| `mesh_iv_state` | The versioned IV and sequence record, see [IV and sequence journal](#iv-and-sequence-journal) | Every IV state, outgoing sequence and replay floor write |
| `mesh_unicast_exclusions` | JSON array of `{"iv_index": int, "addresses": [int]}` objects | `reserveUnicastAddresses`, `removeDevice` |
| `iv_index`, `iv_update_in_progress`, `iv_update_start_time`, `last_received_seq_auth` | Legacy security state of earlier versions | Never written, read once for migration and then removed |

## Keys and node data

### Network key, app keys and device keys

The network key is one 16-byte key.
App keys are stored by index and the transport uses index 0, see [Proxy and bearers](./proxy_and_bearers.md).
Device keys are stored per node address.
The map key is the node address rendered as hex digits without separator, so a node at `0x0002` is stored under `"0002"`.
`getDeviceKey` takes the address as a byte list, `removeDevice` derives the same key from the node's primary unicast address.
Keys are stored as plain integer arrays, `SharedPreferences` provides no encryption, see [Security](./security.md).

### Provisioned nodes

`provisioned_devices` holds every provisioned node including the provisioner's own node with the UUID `provisioner`.
A node entry contains these `ProvisionedMeshNode` fields:

| Field group | Fields |
|---|---|
| Identity | `uuid`, `nodeName`, `meshUuid`, `unicastAddress`, `deviceKey` (colon-separated hex string, present when the node carries one) |
| Composition | `companyIdentifier`, `productIdentifier`, `versionIdentifier`, `crpl`, `elements` (address to element with models), `nodeFeatures` |
| Keys | `addedNetKeys`, `addedAppKeys` (key indexes with an update flag) |
| Settings | `ttl`, `networkTransmitSettings`, `relaySettings`, `secureNetworkBeaconSupported`, `excluded`, `flags`, `isConfigured`, `timestampInMillis` |
| Counters | `sequenceNumber`, `seqAuth` |

`storeProvisionedDevice` replaces an existing entry with the same `uuid` or appends a new one, and throws when `uuid` is `null`.
The `sequenceNumber` of a node is a mirror: storage overwrites it from the security record when the node is stored and when the record is accepted, and the authoritative counter is `sequences` in `mesh_iv_state`.
The value in `provisioned_devices` therefore does not track later allocations and serves only as the migration source for legacy installations.

`removeDevice` removes the node and its device key, excludes the node's addresses from reuse (see [Address allocation](#address-allocation)), and keeps the replay floors.
Keeping the floors is deliberate, removing them could accept repeated messages from the removed node.

### Groups

`mesh_groups` holds `MeshGroup` objects with `address` and `name`, plus `meshUuid` and `addressLabel` when set.
`storeGroup` replaces a group with the same `address`.
Fixed group allocation and virtual groups are handled in `MeshNetworkManager`, see [Network manager](./network_manager.md).

### Provisioner address

`provisioner_unicast_address` is the source address of every message the provisioner sends.
The managers read it for each send and throw when it is missing, so it must exist before any traffic.
`MeshNetworkManager.initialize` stores `0x0001` when no address exists and creates the provisioner node when no node has that address.

## Address allocation

Unicast addresses are allocated in ascending order and never reused until the IV Index has advanced far enough.
Both methods work on the range `0x0001` to `0x7FFF`.

| Method | Description |
|---|---|
| `nextUnicastAddress()` | Returns the highest address known to the network plus one, and throws a `StateError` when the space is exhausted; the result is a candidate, not a reservation |
| `reserveUnicastAddresses({address, elementCount, expectedNetworkGeneration})` | Validates the range, requires it to lie above every known address, and persists the exclusion of all element addresses |

The highest known address is the maximum over:

- the provisioner address,
- every address with an outgoing sequence number,
- every address with a replay floor whose epoch is at least the current transmit IV Index,
- every provisioned node's unicast address and element addresses, and
- every active exclusion.

`reserveUnicastAddresses` runs before the Provisioning Data is sent, through `ProvisioningConfig.reserveAddresses` in `MeshNetworkManager.provisionDeviceWith`.
A failed provisioning attempt keeps its exclusion because the device may already have received the data.
It throws an `ArgumentError` for an invalid range (address below 1, element count outside 1 to 255, last address above `0x7FFF`) and a `StateError` when the range is not above the highest known address.
With `expectedNetworkGeneration` it also throws a `StateError` when the network was cleared since the caller read `networkGeneration`, so a reservation from a retired network cannot change the new one.
A stored exclusion that fails validation throws a `FormatException` that names the field.
If the write is not acknowledged, `SharedPreferences` is reloaded and the error is rethrown, so allocation and removal stop.

`removeDevice` also writes an exclusion for the removed node's addresses.
Mesh Protocol 1.1, section 3.11.7 allows a provisioner to reuse the addresses of a removed node only after the IV Index at the time of removal has been updated, so that sequence numbers can be reused.
The implementation keeps an exclusion until the current IV Index is at least two above the IV Index recorded with it, which guarantees that every new sequence authentication value exceeds those of the removed node.
Expired exclusions are dropped on the next exclusion write.

## IV and sequence journal

`mesh_iv_state` is one JSON record that holds everything whose ordering matters for security: the IV Index and procedure state, the outgoing sequence number of every source, and the two replay floors per remote source.
Keeping them in one `setString` makes the IV transition, the sequence reset and the counters atomic.

| Field | Type | Content |
|---|---|---|
| `version` | integer | Record version, currently `1`; any other value is rejected on load |
| `iv_index` | array of 4 bytes or `null` | Current IV Index |
| `in_progress` | boolean | Whether IV Update is in progress |
| `update_start`, `normal_start`, `last_recovery`, `last_initiation` | integer or `null` | Timestamps in milliseconds since the epoch |
| `phase_timing_exempt` | boolean | Whether phase timing rules are waived after a recovery |
| `sequences` | object, address string to integer | Last allocated outgoing SEQ, at most `0xFFFFFF` |
| `received_seq_auth` | object, address string to integer | Replay floor for segmented messages, IV Index and SeqAuth |
| `received_network_sequence` | object, address string to integer | Replay floor for unsegmented network messages, IV Index and SEQ |

The record is validated strictly on load: a missing field, a malformed value or sequence history without an IV Index throws a `FormatException`, and storage does not fall back to defaults.
Legacy installations are migrated once from the four legacy keys and the node `sequenceNumber` fields into this record, and the legacy keys are removed after the write is acknowledged.
Epochs, replay claims, migration rules and the failure behavior are specified in [IV Update and sequence ownership](./iv_update.md).

## Caching, refresh and clear

The first access loads all keys into memory under a reentrant lock, and every getter then reads from the cache.
Setters update the cache and write through to `SharedPreferences`.
A malformed JSON value in a metadata key (network key, device keys, app keys, provisioned devices, groups) is logged and replaced by an empty value, in contrast to the strict handling of `mesh_iv_state`.

| Method | Description |
|---|---|
| `refresh()` | Reloads `SharedPreferences` and rebuilds the cache; runs under the security lock, so a pending security write completes first and its sequence is not rolled back |
| `clear()` | Removes all twelve own keys, resets the cache and increments `networkGeneration` |
| `networkGeneration` | Counter that changes whenever this instance clears its network |

`MeshNetworkManager.initialize` calls `refresh()` first, generates the network key, app key 0 and the initial IV state when they are absent, then ensures the provisioner address and node.

`clear()` removes the legacy keys before `mesh_iv_state`, so a partially completed reset cannot be migrated back in.
If any removal is not acknowledged, preferences are reloaded and a `StateError` is thrown with the in-memory state unchanged.

### networkGeneration

`networkGeneration` identifies the network lifetime of a storage instance.
`MeshNetworkContext` captures it when it is created and disposes itself, closing its transports, on the first use after the value changed.
`storeIvState` and `storeNodeSequenceNumber` accept `expectedNetworkGeneration` and throw a `StateError` when the network was reset, so a coordinator from the old network cannot write state or sequences into the new one.
`MockMeshStorage` exposes the generation as a plain field and increments it in `clear()`.

## Write guarantees

| Data | Guarantee |
|---|---|
| `mesh_iv_state` | The write must return `true` from `SharedPreferences.setString`, otherwise `StateError`, a `prefs.reload()` and a rethrow; memory is updated only after the acknowledgement |
| `mesh_unicast_exclusions` | Same acknowledgement check as the security record |
| Keys, nodes, groups, provisioner address | The cache is updated first and the write is awaited; an exception is logged and rethrown as an `Exception`, the return value of `setString` is not checked |

All operations on the security record, the cache initialization and the replay claims run inside one reentrant `Lock`.
The simple key setters do not take the lock.

## Public API

### Keys, nodes and groups

| Method | Description |
|---|---|
| `getNetworkKey()` / `storeNetworkKey(key)` | Read and write the network key |
| `getAppKey(index)` / `storeAppKey(index, key)` | Read and write one app key |
| `getDeviceKey(dst)` / `storeDeviceKey(dst, key)` | Read and write the device key of the node at the two address bytes `dst` |
| `getProvisionedDevices()` / `storeProvisionedDevice(node)` / `removeDevice(node)` | List, upsert and remove nodes |
| `getProvisionerUnicastAddress()` / `storeProvisionerUnicastAddress(address)` | Read and write the provisioner address |
| `getGroups()` / `storeGroup(group)` / `removeGroup(address)` | List, upsert and remove groups |

### Security record

| Method | Description |
|---|---|
| `getIvState()` / `storeIvState(state, {resetSequenceNumbers, expectedNetworkGeneration})` | Read the IV state and persist it, optionally resetting outgoing sequences in a newer transmit epoch |
| `getIvIndex()` / `storeIvIndex(ivIndex)` | Read and write the IV Index without changing the procedure phase |
| `getIvUpdateInProgress()` / `storeIvUpdateInProgress(flag)` | Read and write the IV Update phase |
| `getIvUpdateStartTime()` / `storeIvUpdateStartTime(ms)` / `clearIvUpdateStartTime()` | Read, write and clear the IV Update start time |
| `getNodeSequenceNumber(address)` / `storeNodeSequenceNumber(address, seq, {expectedNetworkGeneration})` | Read the last allocated SEQ and persist a new one before it is used in a nonce; throws when the address has no node, when the value moves backwards or when it exceeds `0xFFFFFF` |
| `getLastReceivedSeqAuth(source)` / `storeLastReceivedSeqAuth(source, seqAuth)` | Read and advance the segmented replay floor |
| `claimReceivedSeqAuth(source, fullSeqAuth, {networkSequence})` | Atomically claim a completed segmented message, returns whether it is new |
| `claimReceivedNetworkSequence(source, ivSeq)` | Atomically claim an unsegmented message, returns whether it is new |
| `deleteLastReceivedSeqAuth(source)` | Delete both replay floors of a source |
| `resetReceivedSource(source, fullSeqAuth)` | Reset a source's segmented floor within its epoch without lowering the network floor |

## MockMeshStorage

`MockMeshStorage` in the `ble_meshkit_testing` package is an in-memory `MeshStorage` for tests.
It keeps keys, nodes, groups, the IV fields and the sequence counters in public or private fields instead of preferences.

| Member | Behavior |
|---|---|
| `networkKey`, `appKeys`, `deviceKeys`, `ivIndex`, `ivUpdateInProgress`, `ivUpdateStartTime` | Public fields that tests assign directly; `deviceKeys` is keyed like the real storage, by the address digits without separator |
| `setKeys()` | Seeds an example app key and network key |
| `claimReceivedSeqAuth`, `claimReceivedNetworkSequence`, `resetReceivedSource` | Always acknowledge, no replay policy is applied |
| `storeNodeSequenceNumber` | Accepts any value, without the node and monotonicity checks of the real storage |
| `getProvisionerUnicastAddress` | Returns `0x0001` until a different address is stored |
| `networkGeneration` | Plain field, incremented by `clear()` |
| `clear()`, `removeDevice()` | Run the real `MeshStorage` logic first, so address exclusions behave as in production |
| `nextUnicastAddress()`, `reserveUnicastAddresses()` | Not overridden; the real logic reads the nodes and the provisioner address through the mock's getters and the exclusions from `SharedPreferences` |

Because `clear()`, `removeDevice()` and address allocation use `SharedPreferences`, a test that calls them needs a binding and mock values:

```dart
TestWidgetsFlutterBinding.ensureInitialized();
SharedPreferences.setMockInitialValues({});
```

Replay handling, migration and persistence failures must be tested against the real `MeshStorage`, see [Testing](./testing.md).

## Known limitations

- `MeshStorage` is not an interface and `MeshNetworkManager` creates its own instance, so an application cannot supply a different storage to the manager or to `MeshService`.
  The workable seam is the `shared_preferences` platform store.
- `getNetworkKey()` of `MockMeshStorage` returns an empty list rather than `null` when no key is set, unlike the real storage.
- Device keys and app keys are stored unencrypted in `SharedPreferences`, and a node entry can carry its device key a second time in `provisioned_devices`.
- For keys, nodes, groups and the provisioner address, the cache is updated before the write, so a failed write leaves memory ahead of the persisted state until `refresh()` runs.
- The `sequenceNumber` field of a stored node looks like a counter, but only the `sequences` map of `mesh_iv_state` is authoritative.

## Important conventions

- Production code and tests use the real `MeshStorage` for anything involving replay, migration or persistence failure, and `MockMeshStorage` only for transport-level data.
- Persist an outgoing sequence number before it is used in a nonce, through `storeNodeSequenceNumber` or `IvUpdateManager`, never by writing the node entry.
- Reserve the full element range with `reserveUnicastAddresses` before the Provisioning Data is sent, and keep the reservation when provisioning fails.
- Keep replay floors when removing a node.
- Compare `networkGeneration` before writing from a long-lived coordinator.
- Run `refresh()` after another writer, such as a second instance or an external reset, may have changed the preferences.
- Do not add keys to `SharedPreferences` for security state outside the `mesh_iv_state` record, so transitions stay atomic.
