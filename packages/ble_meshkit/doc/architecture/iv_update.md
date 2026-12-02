# IV Update and Sequence Ownership

This document describes how `ble_meshkit` coordinates **IV Update**, outgoing sequence allocation and received replay state across proxy connections sharing one network owner.

**Related documents**

- [Documentation index](../README.md) lists the package's documents.
- [Package overview](../../README.md) describes the surrounding provisioning and transport layers.
- [Architecture overview](./overview.md) shows where IV Update coordination sits in the stack.
- [Segmentation and sequence numbers](./segmentation.md) explains SEQ, `SeqZero` and `SeqAuth` handling.
- [Transport](./transport.md) describes the pipeline that retains transmit epochs.
- [Storage](./storage.md) lists everything `MeshStorage` persists.

## Contents

1. [Overview](#overview)
2. [Protocol state and timing](#protocol-state-and-timing)
3. [Transmit and receive epochs](#transmit-and-receive-epochs)
4. [Shared coordination and proxy lifecycle](#shared-coordination-and-proxy-lifecycle)
5. [Persistence and migration](#persistence-and-migration)
6. [Replay claims and failure behavior](#replay-claims-and-failure-behavior)
7. [Send flow](#send-flow)
8. [Verification and boundaries](#verification-and-boundaries)

## Overview

`MeshNetworkManager` owns a `MeshNetworkContext` containing its `MeshStorage`, one `IvUpdateManager` and the live proxy transport registrations.
It passes that same context explicitly to every proxy it connects, GATT or caller-supplied bearer, which pass it to their transports.
Constructing an `IvUpdateManager` creates an independent coordinator; sharing is established by the network context rather than by a storage lookup.
Its lock serializes protocol transitions and per-source sequence allocations; `MeshStorage` serializes security-record writes separately.

```mermaid
flowchart TB
  Network["MeshNetworkManager"] --> Owner["MeshNetworkContext"]
  Network --> Gatt["GATT proxy / MeshTransport"]
  Network --> Custom["Custom bearer proxy / MeshTransport"]
  Gatt --> Owner
  Custom --> Owner
  Owner --> Storage["MeshStorage"]
  Owner --> Coordinator["Shared IvUpdateManager"]
  Coordinator --> Storage
  Coordinator --> TxContext["Immutable IvUpdateTxContext"]
  Storage --> Record["SharedPreferences mesh_iv_state"]
```

| Actor | Responsibility |
|---|---|
| `MeshNetworkManager` | Initialize the network, provisioner node and initial IV Index; replace the context on reset |
| `MeshNetworkContext` | Own the shared coordinator, route accepted SAR ACKs and close registered transports on disposal |
| `IvUpdateManager` | Apply authenticated observations and timing rules, allocate SEQs, retain transmit epochs, admit paced PDU starts |
| `IvUpdateState` | Immutable snapshot of the current IV Index, phase, timing history and recovery exemption |
| `IvUpdateTxContext` | Release-once handle retaining an immutable transmit epoch |
| `MeshStorage` | Acknowledged security-record persistence, migration, shared replay claims and generation checks |
| `MeshTransport` | Authenticate beacons, prepare messages with a retained epoch, track SAR transactions, send proxy PDUs |

## Protocol state and timing

A newly initialized network starts at IV Index `0` in Normal Operation.
An absent IV Index is permitted before initialization; IV Update in Progress at IV Index `0` is rejected because its previous transmit epoch would be negative.
The procedure follows [Mesh Protocol 1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html), sections 3.9.4, 3.11.5 and 3.11.6.

| Rule | Implemented behavior |
|---|---|
| Ordinary Normal Operation duration | At least 96 hours before starting the next ordinary update |
| Ordinary IV Update in Progress duration | At least 96 hours before completion |
| Consecutive tracked initiations | At least 192 hours between ordinary procedure starts |
| Recovery interval | At least 192 hours since the last accepted recovery |
| Recovery range | Authenticated forward observations up to 42 IV Index steps; lower indices and larger jumps are ignored |
| Recovery phase | `phaseTimingExempt` records the recovered phase's exemption from the usual phase minimum |
| IV Index exhaustion | No wraparound beyond `0xFFFFFFFF` |

In Normal Operation, an authenticated beacon for current IV Index plus one with its update flag set uses the ordinary procedure and its timing gates.
Other accepted forward observations use recovery after its cooldown and after retained transmissions finish.
A matching beacon with its update flag cleared can complete the current update after the applicable minimum and after retained transmissions finish.
The coordinator also schedules maintenance for ordinary completion at the 96-hour boundary, so completion does not depend on receiving another beacon.
The `maxIvUpdateDuration` constructor option defaults to 144 hours and is validated against the minimum, but it does not schedule an independent deadline or force a transition past retained work.

The manager seeds missing phase timestamps conservatively at `clock.now()` and repairs future phase or cooldown timestamps to the current time.
It persists the repair before using that state for timing decisions.
This avoids treating missing or future timing history as permission for an immediate ordinary transition.

Deferred authenticated observations and local initiation requests are held in memory.
An observation blocked only by timing or retained work can be reconsidered by maintenance.
An observation received during the recovery cooldown requires fresh authenticated evidence later.

`rewindTimingHistory()` moves every recorded phase, initiation and recovery timestamp into the past and then runs maintenance.
It is a hardware-testing aid for exercising these gates without waiting out the minimums.
It never changes the IV Index, phase, exemption or sequence numbers, so the storage epoch guards still apply.

## Transmit and receive epochs

An **epoch** is the IV Index used with SEQ in encryption nonces and replay ordering.
The network's current IV Index and its transmit IV Index differ while an update is in progress.

| Network phase with current IV Index `N` | New transmission epoch | Receive candidates selected from IVI |
|---|---|---|
| Normal Operation | `N` | `N`, or `N - 1` when `N > 0` |
| IV Update in Progress | `N - 1` | `N`, or `N - 1` |
| Normal Operation at IV Index `0` | `0` | `0`; no previous epoch exists |

`getIvIndexForReception()` selects the current or previous candidate from the network PDU's IVI bit.
Successful network authentication is still required; a matching IVI bit alone does not authenticate a packet.
Secure Network Beacons advertise the coherent current network IV Index and update flag, rather than the transmit epoch.

Starting an ordinary update increments the current IV Index while retaining the existing transmit epoch and SEQ space.
Completing that update changes the transmit epoch and clears the outgoing allocation map in the same security-record write.
The first allocation from a cleared map is SEQ `0`; an existing saved SEQ `0` produces SEQ `1` next.

Each new Network PDU uses a fresh 24-bit SEQ, including later segments and retransmissions.
Segments retain the original segmented message's `SeqAuth` and `SeqZero`; they do not share one Network Layer SEQ.
Allocated SEQs are persisted before use and are not rolled back after preparation or write failures.
Storage rejects an outgoing SEQ decrement, a transmit-epoch rollback and an allocation reset without a newer transmit epoch when allocations exist.

## Shared coordination and proxy lifecycle

`retainTransmission()` captures an immutable `IvUpdateTxContext` before upper-transport preparation.
The upper and network layers use that context's IV Index, and retransmissions preserve the same message epoch while allocating new Network Layer SEQs.
Upper transport preparation requires the retained IV Index explicitly; network wrapping requires the prepared message's IV Index and never falls back to the current network state.
Separate retained handles cover pending writes and segmented transactions awaiting ACKs.
Releasing the transaction on an ACK or cancellation does not release its unfinished write handle.
Completion and recovery that would change the transmit epoch wait until all retained handles are released.

`MeshTransport` preserves its per-source preparation ordering and per-link FIFO PDU write chain.
`waitForSendSlot()` additionally spaces PDU starts across all proxies sharing the coordinator.
The default interval is 60 ms; admission releases before the actual link write, so a slow write on one proxy does not hold another proxy's shared admission lock.
Per-link pacing and proxy SAR fragmentation still apply after admission.

`cancelAllTransactions()` closes that transport, cancels its transaction and reassembly timers, clears queued messages and blocks later queued writes from starting.
Already started writes retain their epoch until they settle.
Disconnecting one proxy leaves the shared coordinator available to the other proxies.
The transport unregisters from its context when closed.
Disposing the network context closes all remaining registered transports and disposes the coordinator.
The application releases it with `MeshNetworkManager.networkContext.dispose()`.
Connected transports subscribe to committed state changes and send authenticated beacons; `sendMeshBeacon()` also provides an explicit send entry point.

Writes of `ProxyConnectionManagerCustom` have a configurable timeout, defaulting to five seconds.
On timeout, the transport closes and the callback must stop the underlying write before its retained epoch can release.
A bearer whose native streams can be reused after a logical close must end the physical link in `abortPendingWrite`.
If stopping the link fails, the original write must settle before the context releases; the timeout alone cannot authorize a new epoch.

**Network generation** is an in-memory ownership counter exposed by `MeshStorage.networkGeneration`.
Clearing the owner's network changes that generation.
Reset disposes the old context before clearing storage and installs a fresh context after network initialization succeeds.
Existing coordinators become unusable, and generation checks still reject their delayed IV/SEQ writes into the replacement network.
The generation counter is a process-lifecycle guard, not a persisted wire-protocol value.

## Persistence and migration

`mesh_iv_state` is the authoritative versioned JSON record for IV procedure state, outgoing SEQs and both received replay maps.
Node metadata, keys and group records remain separate.
Node metadata may mirror outgoing SEQs, but a stale node save cannot override the authoritative allocation map or reseed it after an epoch reset.

An illustrative version 1 record is:

```json
{
  "version": 1,
  "iv_index": [0, 0, 0, 2],
  "in_progress": false,
  "update_start": null,
  "normal_start": 1700345600000,
  "last_recovery": null,
  "last_initiation": 1700000000000,
  "phase_timing_exempt": false,
  "sequences": {"1": 42},
  "received_seq_auth": {"2": 33554555},
  "received_network_sequence": {"2": 33554556}
}
```

Times are milliseconds since epoch; map keys are source unicast addresses encoded as strings.
`received_seq_auth` stores `(IV Index << 24) | SeqAuth`, and `received_network_sequence` stores `(IV Index << 24) | Network SEQ`.
These full values preserve ordering when the 24-bit component restarts in a newer epoch.

Security writes serialize through the storage lock.
IV/SEQ caches are published only after `SharedPreferences.setString()` returns `true`.
A `false` result or exception reloads the preferences cache and propagates the failure; no outgoing nonce is authorized by that failed allocation.
`refresh()` reloads the authoritative record, and malformed authoritative data fails closed instead of falling back to legacy values or resetting counters.

When no authoritative record exists, storage strictly reads the legacy IV Index, update flag, phase start, node SEQs and received `SeqAuth` map.
Legacy replay values no greater than `0xFFFFFF` are converted using the legacy transmit epoch before any IV advance.
The migrated replay values seed both received maps.
Migration persists one acknowledged version 1 record before exposing state.
Once that record exists, legacy values are never migrated again, including low values belonging to IV Index `0`.
Legacy sequence history without a usable IV Index is rejected.

This is the one-time migration from the legacy storage format to the first `mesh_iv_state` schema.
Unreleased snapshots and downgrade/re-upgrade combinations are not separate supported migration sources.
After the journal write is acknowledged, storage removes the obsolete `iv_index`, `iv_update_in_progress`, `iv_update_start_time` and `last_received_seq_auth` preferences.
Keys, device metadata, groups and project data are retained.
Cleanup checks removal acknowledgements and logs failures without blocking access to the valid journal or other stored data.
It retries all four removals on the next load or refresh, without relying on the preferences cache or reimporting the remaining legacy fields.

## Replay claims and failure behavior

Completed segmented messages claim the shared SAR floor with `claimReceivedSeqAuth()`.
That claim also advances the shared Network SEQ floor using the highest Network SEQ observed for the completed message.
Unsegmented Network PDUs use `claimReceivedNetworkSequence()` before transport handling.
An authenticated SAR ACK that passes this shared claim is routed to every live transport registered with the same network context.
This lets the transport owning the transaction consume the ACK even when another proxy receives it first, while later replayed copies remain rejected.
The two maps allow SAR duplicate acknowledgements while preventing duplicate application delivery across proxies.
Older-IV segmented completions cannot pass a newer shared Network SEQ epoch.
The existing three-rejection source-restart heuristic is constrained to the same receive epoch and uses an atomic source-floor comparison/reset.
It lowers only the SAR floor to the rejected SeqAuth as an availability policy; repeated rejections are not authenticated proof that a node reset.
The Network SEQ floor never decreases through this heuristic, so older unsegmented PDUs remain rejected.

| Failure or event | Result |
|---|---|
| IV/SEQ persistence returns `false` or throws | The outgoing operation fails; acknowledged IV/SEQ caches remain unchanged |
| Preparation or proxy write fails after allocation | The allocated SEQ remains consumed; retained write handles release when their work settles |
| Received replay-floor persistence fails | The packet can be delivered once; a shared volatile overlay retains its floor and later claims retry persistence |
| Duplicate received while an overlay is pending | Duplicate delivery is rejected and the durable-floor write is retried |
| Refresh within the same owner | Pending receive overlays remain effective |
| Process restart before a receive overlay is persisted | The volatile floor is lost; only acknowledged replay data survives |

The receive overlay deliberately has different failure semantics from outgoing nonce allocation.
It preserves delivery and duplicate rejection during temporary storage failures in the running owner, without promising durable replay rejection for an unacknowledged floor after restart.

## Send flow

```mermaid
sequenceDiagram
  participant Transport as MeshTransport
  participant Coordinator as Shared IvUpdateManager
  participant Storage as MeshStorage
  participant Link as Proxy link
  Transport->>Coordinator: retainTransmission()
  Coordinator-->>Transport: Immutable transmit context
  Transport->>Coordinator: allocateSequenceNumber(source)
  Coordinator->>Storage: Persist next SEQ with expected generation
  Storage-->>Coordinator: Acknowledged security record
  Coordinator-->>Transport: SEQ
  Transport->>Transport: Build upper and network PDUs with retained IV
  Transport->>Coordinator: waitForSendSlot(interval)
  Coordinator-->>Transport: Admit PDU start
  Transport->>Link: Write proxy PDU
  Link-->>Transport: Write settles
  Transport->>Coordinator: Release write handle
  Note over Transport,Coordinator: Segmented TX retains a separate handle until ACK, failure or cancellation
  Transport->>Coordinator: Release transaction handle
  Coordinator->>Storage: Commit any now-permitted transition and SEQ reset
```

## Verification and boundaries

| Production source | Review focus |
|---|---|
| [`mesh_network_context.dart`](../../lib/src/network_manager/mesh_network_context.dart) | Explicit coordinator lifetime, transport registrations, accepted ACK routing and disposal |
| [`iv_update_manager.dart`](../../lib/src/beacon/iv_update_manager.dart) | Timing, recovery, retained epochs, shared allocation, shared PDU admission, generation checks |
| [`iv_update_state.dart`](../../lib/src/beacon/iv_update_state.dart), [`iv_update_tx_context.dart`](../../lib/src/beacon/iv_update_tx_context.dart) | Immutable snapshots and release-once handles |
| [`mesh_storage.dart`](../../lib/src/storage/mesh_storage.dart) | Schema, strict migration, acknowledged writes, replay overlays and reset guards |
| [`mesh_transport.dart`](../../lib/src/transport/mesh_transport.dart) | Beacon authentication, message preparation, write/transaction lifetime, close guards |
| [`network_layer.dart`](../../lib/src/transport/network_layer.dart), [`lower_transport_layer.dart`](../../lib/src/transport/lower_transport_layer.dart) | Receive-IV selection, fresh Network SEQs, full replay ordering and SAR handling |

Tests import production implementations and cover state transitions with controlled clocks, real storage migration and failure injection, retained-write/ACK behavior, shared proxies, pacing, reset generations and authenticated beacon vectors.
They do not provide hardware validation of this new IV Update design.

- Coordination is scoped to one shared `MeshNetworkContext` in one isolate; separate contexts or isolates writing the same preferences are outside this guarantee.
- A `SharedPreferences` acknowledgement is not an `fsync` or sudden-power-loss durability guarantee.
- Storage migration is one-way.
  Older binaries reading only legacy records do not share these allocation guarantees; downgrading requires a fresh network with new keys.
- In-flight messages, deferred beacon observations, local initiation requests and failed receive-floor overlays are volatile; a restarted process must observe fresh evidence where needed.
- The default `0x800000` initiation threshold leaves nominal SEQ headroom for ordinary 96-hour completion at the default shared 60 ms PDU-start interval.
  This is not a capacity promise: preparation reserves SEQs before paced writes, preparation failures consume them, retained work can defer completion, and custom rates or intervals alter the budget.
- At the hard SEQ limit, transmission fails rather than wrapping or bypassing timing restrictions.
- The retained 144-hour configuration value does not override active work with a forced unsafe epoch switch.
- Periodic beacon broadcasting and the firmware behavior of peer nodes require separate validation from the state-change announcements described here.
- Removed and provisioned unicast addresses are excluded per IV Index and reused once the IV Index has increased by at least 2 (§3.11.7), as in Nordic's nRF Mesh libraries.
  Key Refresh is not implemented: a removed node that never received its Node Reset keeps the network key and follows IV Updates, so the IV rule cannot exclude it.
