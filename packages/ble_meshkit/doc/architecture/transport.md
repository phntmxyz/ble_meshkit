# Transport Pipeline

This document describes how `ble_meshkit` turns an access or control message into proxy PDUs and back again: upper transport, lower transport (segmentation), network layer, acknowledged-message tracking, pacing and the receive path.

**Related documents**

- [Package overview](./overview.md) places the transport in the whole stack.
- [Segmentation, SEQ and SeqAuth](./segmentation.md) answers the conceptual questions about segmentation, SeqZero and replay floors with a worked example.
- [IV Update and sequence ownership](./iv_update.md) covers IV Index epochs, SEQ allocation, persistence and replay claims, which this document only references.
- [Network manager](./network_manager.md) owns the `MeshNetworkContext` and the proxy connections that create each `MeshTransport`.
- [Security](./security.md) describes the keys, nonces and CCM/CMAC primitives used by the layers below.
- [Messages and models](./messages_and_models.md) describes the `Message` classes and the `AccessMessageHandler` that consumes decrypted access PDUs.
- [Proxy and bearers](./proxy_and_bearers.md) describes the proxy protocol SAR and the bearers behind `DataTransportDelegator`.
- [Opcode reference](../reference/opcodes.md) lists the opcodes carried by the PDUs described here.
- [Feature checklist](../feature_checklist.md) lists which spec features are implemented.

## Contents

1. [Overview](#overview)
2. [Layer responsibilities](#layer-responsibilities)
3. [PDU formats](#pdu-formats)
4. [Transmit pipeline](#transmit-pipeline)
5. [Receive pipeline](#receive-pipeline)
6. [Acknowledged messages and retransmission](#acknowledged-messages-and-retransmission)
7. [Send ordering, queueing and pacing](#send-ordering-queueing-and-pacing)
8. [Segment acknowledgment on the receiving side](#segment-acknowledgment-on-the-receiving-side)
9. [Shutdown and error paths](#shutdown-and-error-paths)
10. [Sequence diagrams](#sequence-diagrams)
11. [Other building blocks](#other-building-blocks)
12. [Known limitations](#known-limitations)
13. [Important conventions](#important-conventions)

## Overview

`MeshTransport` is the facade of one proxy connection.
It owns one instance of each layer, drives them in a fixed order for every outgoing message, and feeds every incoming proxy PDU through them in the reverse order.
It follows the layering of the Bluetooth Mesh Protocol Specification 1.1 ([MshPRT v1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html)), sections 3.4 (network layer), 3.5 (lower transport layer) and 3.6 (upper transport layer).

```mermaid
flowchart TB
  App["Caller: Message"] --> MT["MeshTransport.sendMessage()"]
  MT --> Q["Queue / per-source send queue"]
  Q --> UT["UpperTransportLayer: encrypt access PDU"]
  UT --> LT["LowerTransportLayer: segment"]
  LT --> NL["NetworkLayer: encrypt + obfuscate"]
  NL --> TRK["_TxState tracking (segmented unicast)"]
  NL --> SP["MeshTransport.sendPdu(): paced chain"]
  SP --> DD["DataTransportDelegator: proxy SAR"]
  DD --> Bearer["Bearer write"]

  Bearer2["Bearer notification"] --> RD["MeshTransport.receiveData()"]
  RD --> DD2["DataTransportDelegator: proxy reassembly"]
  DD2 --> NL2["NetworkLayer: de-obfuscate + decrypt"]
  NL2 --> RC["Replay claim (unsegmented)"]
  RC --> LT2["LowerTransportLayer: reassemble"]
  LT2 --> UT2["UpperTransportLayer: decrypt"]
  UT2 --> H["AccessMessageHandler / control handling"]
  RD --> BC["Secure Network beacon"]
  H --> ACK["SAR ACK to TRK"]
```

## Layer responsibilities

| Layer | Class | Responsibility |
|---|---|---|
| Access | `AccessLayer` | Concatenates an opcode and parameters into an access PDU, see [Other building blocks](#other-building-blocks) |
| Upper transport | `UpperTransportLayer` | Allocates the message SEQ, selects the key (application key, device key, virtual address label), builds the nonce and encrypts access PDUs with AES-CCM, decrypts on receive |
| Lower transport | `LowerTransportLayer` | Decides between unsegmented and segmented format, splits into segments with `SeqZero`, `SegO`, `SegN`, reassembles, tracks block acknowledgments, SAR Discard and SAR Acknowledgment timers, receive-side replay floor |
| Network | `NetworkLayer` | Allocates SEQ for later segments, builds the nonce, encrypts `DST` and transport PDU (NetMIC), obfuscates `CTL`, `TTL`, `SEQ`, `SRC`, and reverses this on receive |
| Transport facade | `MeshTransport` | Retains an IV epoch per message, orders preparation per source, tracks acknowledged segmented messages, retransmits, queues, paces proxy PDUs, dispatches received PDUs |
| Data transport | `DataTransportDelegator` | Boundary to the bearer: proxy SAR segmentation, `sendData`, and the SAR discard callback |

The layers communicate through the mutable `Message` object (`upperTransportLayerPdu`, `lowerTransportLayerPdu`, `networkLayerPdu`, `ivIndex`, `sequenceNumber`).
The two callback interfaces keep the layers decoupled from `MeshTransport`: `UpperTransportLayerCallback` supplies storage and the SEQ allocator, `LowerTransportLayerCallback` sends segment acknowledgments and reports discarded reassemblies.
`MeshTransport` implements both through `UpperTransportLayerDelegator` and `LowerTransportLayerDelegator`.

## PDU formats

### Network PDU

Spec section 3.4.4, built by `NetworkLayer.wrap()`.

| Field | Size | Notes |
|---|---|---|
| `IVI` | 1 bit | Least significant bit of the transmit IV Index |
| `NID` | 7 bits | Derived from the network key; masked to 7 bits |
| `CTL` | 1 bit | 0 for access, 1 for transport control; obfuscated |
| `TTL` | 7 bits | Obfuscated |
| `SEQ` | 24 bits | Obfuscated |
| `SRC` | 16 bits | Unicast source address; obfuscated |
| `DST` | 16 bits | Encrypted together with the transport PDU |
| `TransportPDU` | 8 to 128 bits | At most 16 bytes when `CTL` is 0 and 12 bytes when `CTL` is 1 (asserted in `wrap()`) |
| `NetMIC` | 32 or 64 bits | 4 bytes when `CTL` is 0, 8 bytes when `CTL` is 1 |

On the wire the order is `IVI|NID`, six obfuscated octets (`CTL|TTL`, `SEQ`, `SRC`), the encrypted `DST` and transport PDU, then `NetMIC`.
The largest Network PDU is therefore 29 octets (1 + 6 + 2 + 16 + 4).

### Lower transport PDUs

Spec section 3.5.2, built by `LowerTransportLayer.wrapAccessMessage()` and `wrapControlMessage()`.

| PDU | First octet | Further fields | Payload limit |
|---|---|---|---|
| Unsegmented access | `SEG`=0, `AKF` (1), `AID` (6) | Upper transport access PDU | 15 octets including TransMIC (`maxUnsegmentedAccessSize`) |
| Segmented access | `SEG`=1, `AKF` (1), `AID` (6) | `SZMIC` (1), `SeqZero` (13), `SegO` (5), `SegN` (5), segment | 12 octets per segment (`accessSegmentSize`), up to 32 segments |
| Unsegmented control | `SEG`=0, `Opcode` (7) | Parameters | 11 octets (`maxUnsegmentedControlSize`) |
| Segmented control | `SEG`=1, `Opcode` (7) | `RFU` (1), `SeqZero` (13), `SegO` (5), `SegN` (5), segment | 8 octets per segment (`controlSegmentSize`) |
| Segment Acknowledgment | `SEG`=0, `Opcode`=`0x00` | `OBO` (1), `SeqZero` (13), `RFU` (2), `AckedSegments` (32) | 6 octets after the opcode |
| Heartbeat | `SEG`=0, `Opcode`=`0x0A` | `RFU` (1), `InitTTL` (7), `Features` (16) | 3 octets after the opcode |

If `AKF` is 0 the device key is used and `AID` is written as 0.
This package always transmits `SZMIC`=0 (a 4-octet TransMIC) and accepts `SZMIC`=1 on receive.
The opcode constants are `TransportLayerOpcodes.sarAckOpcode` and `TransportLayerOpcodes.heartbeatOpcode`.

### Upper transport PDU and nonces

An access message becomes `EncAccessMessage || TransMIC` (spec section 3.6.2).
The nonce type is part of the first octet of the 13-octet nonce (spec section 3.9.5, `NonceBuilder`).

| Use | Nonce type | Contents |
|---|---|---|
| Network PDU (`ProxyPduType.networkPdu`) | `0x00` | `CTL|TTL`, `SEQ`, `SRC`, 2 pad octets, IV Index |
| Application key | `0x01` | `ASZMIC`, `SEQ`, `SRC`, `DST`, IV Index |
| Device key | `0x02` | `ASZMIC`, `SEQ`, `SRC`, `DST`, IV Index |
| Proxy configuration (`ProxyPduType.proxyConfiguration`) | `0x03` | `SEQ`, `SRC`, IV Index |

### Proxy PDU envelope

A Network PDU is handed to the bearer with a one-octet proxy header: two SAR bits and a six-bit PDU type.
`ProxyPduType` defines `networkPdu` (`0x00`), `meshBeacon` (`0x01`), `proxyConfiguration` (`0x02`) and `provisioningPdu` (`0x03`).
`SarTransportDelegator` splits PDUs that exceed the bearer MTU; see [Proxy and bearers](./proxy_and_bearers.md).

## Transmit pipeline

```mermaid
flowchart TB
  S["sendMessage(message, supersedeKey)"] --> P{"Segmented unicast?<br/>_isLikelySegmented + unicast dst"}
  P -- no --> B["_buildAndSendImmediate"]
  P -- yes --> R{"_reserveTransaction(src, dst)"}
  R -- reserved --> B
  R -- busy --> Q["_messageQueue (replace if supersedeKey matches)"]
  Q -. "transaction ends" .-> PQ["_processQueue()"]
  PQ --> B
  B --> SQ["_SourceSendQueue.enqueue(src)"]
  SQ --> M["_submitInitialBurst"]
  M --> RT["retainTransmission(): IV epoch"]
  RT --> U["createUpperTransportPdu: allocate SEQ, encrypt"]
  U --> L["createMeshMessage: unsegmented or segments"]
  L --> N["createNetworkPdu: SEQ per segment, encrypt, obfuscate"]
  N --> T{"More than one segment<br/>and unicast?"}
  T -- yes --> TX["register _TxState in _activeTx"]
  T -- no --> W
  TX --> W["sendPdu() per Network PDU"]
  W --> G["paced chain: interval + waitForSendSlot"]
  G --> D["processDataToSend + sendData"]
  D --> Z["all writes settled: start retransmit timer"]
```

### Segmentation prediction and the queue decision

`sendMessage()` decides before any PDU is built whether the message will be segmented, using `_isLikelySegmented()`.
For an `AccessMessage` the test is `accessPdu.length + UpperTransportLayer.minimumTransmicLength > LowerTransportLayer.maxUnsegmentedAccessSize`, that is an access PDU of more than 11 octets.
For a `ControlMessage` it is `parameters.length > LowerTransportLayer.maxUnsegmentedControlSize`.
Only segmented messages to a unicast address are tracked, because only those are acknowledged (spec section 3.5.3.1).
SEQs are deliberately not allocated at this point: a queued message is built when it is dequeued, so its SEQs are never stale.

After the build, the real segment count is known and tracking is kept only if `networkLayerPdu.length > 1`.
This guards edge-case payloads whose prediction differs from the actual result.

### Preparation steps

`_submitInitialBurst()` runs these steps inside the per-source send queue.

1. `_ivUpdateManager.retainTransmission()` captures an immutable `IvUpdateTxContext`.
   The retained IV Index is used by every later step, including retransmissions; see [IV Update](./iv_update.md).
2. `UpperTransportLayer.createUpperTransportPdu()` allocates the message SEQ through `getSequenceNumber`, which delegates to `NetworkLayer.getNextSequenceNumber()` and `IvUpdateManager.allocateSequenceNumber()`.
   It stores the retained IV Index on the message and encrypts.
3. `LowerTransportLayer.createMeshMessage()` wraps or segments the upper PDU.
   `SeqZero` of a segmented message is computed from the SEQ allocated in step 2.
4. `NetworkLayer.createNetworkPdu()` builds one Network PDU per lower transport PDU.
   Segment 0 reuses the SEQ from step 2, because that SEQ is already part of the upper transport nonce.
   Every further segment allocates a fresh SEQ.
5. For tracked messages `_TxState` is stored in `_activeTx` under the key `src-dst-seqZero`.
6. Each Network PDU is submitted to `sendPdu()` in segment order.

### Upper transport encryption

| Case | Key | Nonce | Notes |
|---|---|---|---|
| `akf` = 1, no label | `message.applicationKey` | Application nonce | `AID` is derived with `CryptoFunctions.k4()` |
| `akf` = 1, `labelUUID` set | `message.applicationKey` | Application nonce | Virtual address; see [Known limitations](#known-limitations) |
| `akf` = 0 | Device key of `message.dst` from storage | Device nonce | Throws if no device key is stored |
| Control message | none | none | The parameters are used unencrypted as the upper PDU (spec section 3.6.4.1) |

The TransMIC is always 4 octets: `aszmic` is the constant 0 on transmit.
Control messages are secured only by the network layer.

### Segmentation decision

The lower transport layer compares the length of the upper transport PDU, including the TransMIC, with the unsegmented limit.

| Message kind | Unsegmented if upper PDU length is at most | Segment size | Maximum segments |
|---|---|---|---|
| Access | 15 octets | 12 octets | 32 (`SegN` is 5 bits) |
| Control | 11 octets | 8 octets | 32 |

`SegN` is `(length - 1) ~/ segmentSize`.
A short message is never sent as a single-segment segmented message; the spec allows this with a send-segmented tag (section 3.5.3.3.1), which this package does not implement.

### Network encryption and obfuscation

`NetworkLayer.wrap()` follows spec sections 3.9.7.2 and 3.9.7.3.

1. Choose the nonce from the PDU type: proxy nonce for `ProxyPduType.proxyConfiguration`, network nonce for `ProxyPduType.networkPdu`, otherwise throw.
2. Encrypt `DST || TransportPDU` with AES-CCM using the `EncryptionKey` and a NetMIC of 4 (access) or 8 (control) octets.
3. Build the privacy plaintext from the IV Index and the first seven octets of the encrypted output, and compute the `PECB` with AES-ECB and the `PrivacyKey`.
4. XOR `CTL|TTL`, `SEQ` and `SRC` with the first six octets of the `PECB`.
5. Prepend `IVI|NID`.

Obfuscation is applied after the NetMIC is calculated, so the receiver must de-obfuscate before it can decrypt.

### Proxy PDU write chain

`MeshTransport.sendPdu()` is the only way PDUs reach the bearer.
It appends each send to `_pduSendChain`, which makes all sends execute strictly in call order, including beacons and retransmissions.
Pacing is described in [Send ordering, queueing and pacing](#send-ordering-queueing-and-pacing).
`_sendPduNow()` asks the `DataTransportDelegator` for the bearer-level segments and writes them.
If the delegator returns several proxy SAR segments, a fixed 20 ms delay separates them.

## Receive pipeline

```mermaid
flowchart TB
  In["receiveData(bytes)"] --> C{"closed?"}
  C -- yes --> X["return null"]
  C -- no --> SAR["processReceivedData: proxy SAR"]
  SAR --> I{"complete PDU?"}
  I -- no --> X
  I -- yes --> TY{"PDU type"}
  TY -- "meshBeacon" --> BC["_handleMeshBeacon: authenticate, processBeacon"]
  TY -- "networkPdu / proxyConfiguration" --> NW["NetworkLayer.processNetworkPdu"]
  NW --> OK{"accepted?"}
  OK -- no --> X
  OK -- yes --> UN{"networkPdu and unsegmented?"}
  UN -- yes --> CL["claimReceivedNetworkSequence"]
  CL --> ACC{"first claim?"}
  ACC -- no --> X
  ACC -- yes --> LT["processLowerTransportPdu"]
  UN -- no --> LT
  LT --> UP{"upper PDU complete?"}
  UP -- no --> RAW["raw message only"]
  UP -- yes --> UT["processUpperTransportPdu: decrypt"]
  UT --> CTL{"CTL"}
  CTL -- 0 --> AH["AccessMessageHandler.handle"]
  CTL -- 1 --> CT{"opcode"}
  CT -- "0x00 ACK, networkPdu" --> DA["dispatchAcknowledgement"]
  CT -- "0x0A" --> HB["HeartbeatMessage.parseFromReceived (log)"]
  CT -- other --> PC["ProxyConfigurationMessageHandler"]
```

### Steps in order

1. `receiveData()` returns `null` immediately after `cancelAllTransactions()`.
2. `DataTransportDelegator.processReceivedData()` reassembles proxy SAR segments and returns `[type, ...payload]`.
   An incomplete PDU makes `receiveData()` return `null`.
3. A `ProxyPduType.meshBeacon` goes to `_handleMeshBeacon()`: parse `SecureNetworkBeacon`, authenticate with the network key, then `IvUpdateManager.processBeacon()`.
   A beacon never produces a message result.
4. `ProxyPduType.networkPdu` and `ProxyPduType.proxyConfiguration` go to `NetworkLayer.processNetworkPdu()`.
   Other types are logged as unknown.
5. Obfuscation removal and IVI epoch selection happen in `NetworkLayer.unwrap()`:
   - `IvUpdateManager.getIvIndexForReception(ivi)` returns the current IV Index if its least significant bit equals `IVI`, otherwise the previous one, or `null` at IV Index 0 (the PDU is dropped).
   - The `NID` must match the network's `NID`.
   - The privacy plaintext is rebuilt from the selected IV Index and the encrypted octets, the `PECB` is computed, and `CTL`, `TTL`, `SEQ`, `SRC` are recovered by XOR.
   - The nonce is built from the PDU type, and `DST || TransportPDU` is decrypted and authenticated with the `EncryptionKey`.
   - Any exception makes `unwrap()` return `null`, which silently drops the PDU after a log line.
6. `processNetworkPdu()` drops PDUs whose `SRC` equals the provisioner's own unicast address.
7. Unsegmented `networkPdu` PDUs (first transport octet has `SEG`=0) claim their IV Index and SEQ with `MeshStorage.claimReceivedNetworkSequence()`.
   A rejected claim ends processing.
   This claim is shared by all proxies of the network; see [IV Update](./iv_update.md#replay-claims-and-failure-behavior).
   Segmented PDUs are not claimed here; the lower transport layer claims the completed message by its `SeqAuth`.
   Proxy configuration PDUs are not claimed at all.
8. `LowerTransportLayer.processLowerTransportPdu()` unwraps the transport PDU.
   For segments it reconstructs `SeqAuth`, checks the replay floors, stores the segment and returns the upper PDU only when the last missing segment arrived.
9. `UpperTransportLayer.processUpperTransportPdu()` decrypts access PDUs.
   Control PDUs are copied to `transportControlPdu` unchanged.
10. Dispatch by `CTL`:
    - Access: `AccessMessageHandler().handle()` produces the optional parsed `StatusMessage`.
    - Control with `Opcode` `0x00` on a `networkPdu`: forwarded through `MeshNetworkContext.dispatchAcknowledgement()` to every registered transport.
      Only one proxy claims a given ACK, while its transaction can belong to another proxy.
    - Control with `Opcode` `0x0A`: `HeartbeatMessage.parseFromReceived()`; the result is only logged.
    - Other control opcodes: `ProxyConfigurationMessageHandler().handle()`.
11. `receiveData()` returns a record with the `rawMessage` and the optional `parsedMessage`.
    Exceptions from steps 3 to 10 are caught, logged and turned into `null`.

### Decryption keys on receive

| Case | Key | Nonce |
|---|---|---|
| `akf` = 1 | Application key with index 0 from `MeshStorage.getAppKey(0)` | Application nonce with the recovered SEQ, the received `SRC` and `DST` |
| `akf` = 0 | Device key of the sender (`SRC`) | Device nonce |

For a segmented message the nonce SEQ is the lower 24 bits of the reconstructed `SeqAuth`, not the SEQ of the last segment (spec section 3.6.4.1).
The `AID` is not compared with the key; see [Known limitations](#known-limitations).

## Acknowledged messages and retransmission

Spec section 3.5.3.3 defines the transmitter side.
`MeshTransport` implements it with its own constants, and does not implement the SAR Transmitter state of the spec (section 4.2.48).

| Constant | Value | Meaning |
|---|---|---|
| `_waitForAckTimeoutMs` | 30000 | Default base ack timeout when the `ackTimeout` constructor argument is not supplied |
| `_ttlMultiplierMs` | 50 | Added once per TTL hop: `ackTimeout + 50 ms * ttl` |
| `_maxRetransmitAttempts` | 3 | The transaction fails when the timeout counter reaches 3 |
| Backoff factor | `1 << attempts.clamp(0, 3)` | Multiplies the timeout: 1, 2 and 4 for attempts 0 to 2 |
| `_defaultMinPduSendInterval` | 60 ms | Minimum interval between two PDUs, see [pacing](#send-ordering-queueing-and-pacing) |

`ackTimeout` and `minPduSendInterval` can be overridden through `MeshTransport`, the proxy connection managers and the network manager.
The 30 second default follows the access layer's acknowledged message timeout, which the spec says should be at least 30 seconds (section 3.7.4.2).
The source comment above the constant says one or two seconds would be realistic, which does not match the constant.
Callers that want the shorter SAR-level interval of the spec (200 ms step in section 4.2.48.4) pass a smaller `ackTimeout`.

### State kept per transaction

`_TxState` holds the original message (with its lower transport PDUs and retained IV Index), `src`, `dst`, `seqZero`, `ttl`, `segmentCount`, `missingSegments`, the retained `IvUpdateTxContext`, the number of timeouts in `attempts`, the `retransmitPending` guard and the timer.
The map key is `'${src hex}-${dst hex}-${seqZero}'`, with `seqZero` in decimal.
A received ACK is matched by swapping its addresses: the ACK's `DST` is the original source and its `SRC` is the original destination.

### Timer schedule

The timer starts when all initial writes have settled.
With the default base timeout and a TTL of 7 the base interval is 30350 ms.

| Event | `attempts` after | Action | Next timer |
|---|---|---|---|
| Initial send finished | 0 | Start timer | base x 1 |
| Timer expires | 1 | Retransmit all missing segments | base x 2 |
| Timer expires | 2 | Retransmit all missing segments | base x 4 |
| Timer expires | 3 | `_failTransaction('Max retransmit attempts exceeded')` | none |

A transaction therefore sends the message at most three times and waits about seven base intervals in total.
This matches the spec default of three transmissions (section 4.2.48.2).
The spec formula for the retransmission interval is `step + increment * (TTL - 1)`; this package uses a different formula and an exponential backoff.

### Block acknowledgment handling

`_handleReceivedControlMessages()` handles an ACK as follows.

1. Require at least six octets of payload.
2. Extract `SeqZero` with `_extractSeqZeroFromAck()` and the four-octet big-endian block acknowledgment.
3. Look up `_activeTx`.
   An unknown key is ignored, which covers late or duplicate ACKs.
4. For each segment index below `segmentCount`, bit `i` cleared means segment `i` is missing.
5. If nothing is missing, `_completeTransaction()` cancels the timer, releases the retained IV context and calls `_processQueue()`.
6. Otherwise cancel the timer and call `_queueRetransmit()` immediately.
   A partial ACK does not increment `attempts`.

### Retransmission

`_queueRetransmit()` enqueues `_submitRetransmitBurst()` on the same per-source send queue as new messages.
For each still-missing segment it calls `NetworkLayer.createRetransmitNetworkLayerPdu()`.
That method allocates a new SEQ, re-wraps the unchanged lower transport PDU (so `SeqZero`, `SegO` and `SegN` are unchanged) and encrypts and obfuscates it again with the retained IV Index.
A fresh SEQ is required because reusing a SEQ would repeat a network nonce and be rejected by receivers; see [Segmentation](./segmentation.md#why-does-every-retransmitted-segment-get-a-new-network-seq).
Retransmitted PDUs go through `sendPdu()` like all others, and the timer restarts after their writes settle.
If an error occurs, `_failTransaction()` removes the state.

### Completion and failure are only logged

`sendMessage()` completes when all PDUs of the message have been written (or, for a queued message, when it was queued).
It does not complete when the message is acknowledged, and `_failTransaction()` only logs a warning, releases the IV context and continues with the queue.
Callers that need the outcome must rely on the access layer response (for example a status message) instead.

## Send ordering, queueing and pacing

### Per-source send queue

`_SourceSendQueue` keeps one future chain per source address.
Preparation (`_submitInitialBurst()` and `_submitRetransmitBurst()`) runs strictly one after another per source.
This keeps SEQ allocation and the order in which PDUs enter the pacing chain consistent, so that SEQs stay monotonic on the wire.
Each job returns a `_SourceSendBurst` with two futures:

| Future | Completes when |
|---|---|
| `submitted` | Preparation is done and all PDUs are handed to `sendPdu()` |
| `sent` | All handed-over PDUs were written, or the first write failed |

### One transaction per source and destination pair

Spec section 3.5.3.3.1 forbids concurrent segmented transmissions to the same destination.
`_reserveTransaction(src, dst)` enforces this for tracked messages using `_activeTx` and the preparation set `_pendingTx`.
Transactions to different destinations run in parallel, so an unreachable node does not hold up other destinations for its whole retransmit budget.

### Queue and supersedeKey

A tracked message whose pair is busy is appended to `_messageQueue`.
`sendMessage()` then returns without waiting for transmission.
The optional `supersedeKey` replaces a message that is still waiting in the queue and has an equal key: the queued entry keeps its position and receives the new message.
Messages already in flight are never replaced.
Without a key the queue is first-in-first-out.
The key is compared with `==`; the caller decides what may supersede what.

`_processQueue()` runs whenever a transaction completes or fails, a preparation ends, or a message is queued.
It keeps entries whose pair is still busy, reserves and starts the others in order, and builds their PDUs only then.
A single guard (`_isProcessingQueue`) prevents re-entry.

### PDU pacing

```mermaid
flowchart LR
  A["sendPdu() call"] --> B["_pduSendChain: wait for previous send"]
  B --> C{"since _lastPduSentAt < 60 ms?"}
  C -- yes --> D["delay the remainder"]
  C -- no --> E
  D --> E["IvUpdateManager.waitForSendSlot(60 ms)"]
  E --> F["_sendPduNow: processDataToSend + sendData"]
  F --> G["_lastPduSentAt = now"]
```

Two limits apply to every proxy PDU.

- The per-transport chain waits until `_minPduSendInterval` has passed since the previous send of this transport finished.
- `IvUpdateManager.waitForSendSlot()` additionally spaces PDU starts across all proxy connections that share one network context.

The default interval of 60 ms is the default segment transmission interval of the SAR Transmitter state (spec section 4.2.48.1, step `0b0101`).
It spaces the segments of one message and caps the total PDU rate when several transactions run in parallel, so interleaved segment streams do not overflow the buffers of a relaying node.
The shared slot also keeps the SEQ headroom assumptions of [IV Update](./iv_update.md) valid with parallel connections.
A failed send does not break the chain: the error reaches the caller of that `sendPdu()` and later sends continue.

## Segment acknowledgment on the receiving side

The receiving lower transport layer follows spec section 3.5.3.4.
All timers are keyed by `(source address, SeqAuth)`.

| Constant | Value | Meaning |
|---|---|---|
| `_sarAcknowledgmentDelayIncrement` | 1 | State value; the delay increment is this value plus 1.5, which is 2.5 (spec section 4.2.49.2) |
| `_sarReceiverSegmentIntervalMs` | 60 | Segment reception interval (spec section 4.2.49.5) |
| `_sarDiscardTimeoutSec` | 10 | SAR Discard timeout (spec section 4.2.49.4) |
| `_maxConsecutiveRejectionsBeforeReset` | 3 | Rejected segments in a row from one source before its SAR floor is reset |

| Timer | Start | Duration | On expiry |
|---|---|---|---|
| SAR Acknowledgment | Restarted on each segment that does not complete the message, unicast destination only | `min(SegN + 0.5, 2.5) * 60 ms`, which is 30 ms for `SegN` 0, 90 ms for 1 and 150 ms for 2 or more | `_sendBlockAck()` with the segments received so far |
| SAR Discard | Restarted on every accepted segment | 10 s | Drop buffers, remember the `SeqAuth` as discarded floor, call `onIncompleteTimerExpired` |

A complete message to a unicast destination sends the block acknowledgment immediately, cancels both timers, then claims the `SeqAuth` and delivers the upper PDU.
Group and virtual destinations are reassembled but never acknowledged.
A repeated segment of an already completed message (equal to the accepted floor) is not delivered again, but the full block acknowledgment is re-sent so that the sender stops retransmitting.
The ACK is sent as an unsegmented control message through `MeshTransport.sendMessage()`, so it uses the normal pipeline and allocates its own SEQ.
It is sent with the TTL of the received segment.

A reassembly that times out is reported through `LowerTransportLayerCallback.onIncompleteTimerExpired(src, segO)`.
`MeshTransport` logs a warning and forwards it to `DataTransportDelegator.onIncompleteTimerExpired`.
A later segment of a discarded `SeqAuth` is ignored by the floor check.
The receive-side replay floors and the three-rejection reset are explained in [Segmentation](./segmentation.md#replay-floors).

## Shutdown and error paths

`cancelAllTransactions()` is called when a proxy connection closes and as the `onClose` callback of the network context.

1. Set `_closed` and unregister from the `MeshNetworkContext`.
2. Cancel the IV state subscription that sends beacons.
3. Cancel every transaction timer, release the retained IV contexts, clear `_activeTx` and `_pendingTx`.
4. Clear `_messageQueue`; queued messages are dropped without notification.
5. Call `LowerTransportLayer.dispose()`, which cancels SAR timers and drops reassembly buffers and discard floors.

Writes already in flight finish or fail at their next `_ensureOpen()` with a `StateError('Mesh transport is closed')`.
Their retained epochs are released when they settle.

| Situation | Behavior |
|---|---|
| `sendMessage()` on a closed transport | `StateError` from `_ensureOpen()` |
| SEQ space exhausted | `SequenceNumberExhaustedException` from `IvUpdateManager.allocateSequenceNumber()`, rethrown by `_submitInitialBurst()`; the tracked state is removed |
| Preparation or key lookup fails | Error is logged and rethrown; an allocated SEQ stays consumed |
| A write of a tracked message fails | The transaction is removed and its context released; the error reaches the caller of `sendMessage()` |
| A retransmit fails | `_failTransaction()` with the error as reason |
| Maximum attempts reached | `_failTransaction()`; the caller is not notified |
| Network PDU fails NID check, decryption or has no receive IV Index | Dropped after a log line |
| Own message echoed back | Dropped in `processNetworkPdu()` |
| Replayed unsegmented PDU | Dropped by the network sequence claim |
| Access PDU decryption fails | `accessPdu` stays `null`; the result carries the raw message and no parsed message |
| ACK shorter than six octets | Warning, ignored |
| ACK without matching transaction | Trace log, ignored |
| Beacon fails authentication | Warning, ignored |
| Beacon send fails | Logged and rethrown by `sendMeshBeacon()`; the listener for IV state changes only logs it |

`SequenceNumberExhaustedException` carries `unicastAddress` and `currentSeq`.
Sending resumes after an IV Index update changes the transmit epoch; see [IV Update](./iv_update.md).

## Sequence diagrams

### 1. Transmit path

```mermaid
sequenceDiagram
  participant App as Caller
  participant MT as MeshTransport
  participant SQ as _SourceSendQueue
  participant IV as IvUpdateManager
  participant UT as UpperTransportLayer
  participant LT as LowerTransportLayer
  participant NL as NetworkLayer
  participant DD as DataTransportDelegator
  App->>MT: sendMessage(message)
  MT->>SQ: enqueue(src, submit)
  SQ->>MT: _submitInitialBurst()
  MT->>IV: retainTransmission()
  IV-->>MT: IvUpdateTxContext
  MT->>UT: createUpperTransportPdu(message, ivIndex)
  UT->>IV: allocateSequenceNumber(src)
  IV-->>UT: SEQ
  UT-->>MT: encrypted upper PDU
  MT->>LT: createMeshMessage(message)
  LT-->>MT: lower transport PDUs
  MT->>NL: createNetworkPdu(message)
  NL->>IV: allocateSequenceNumber(src) per extra segment
  NL-->>MT: network PDUs
  loop each Network PDU
    MT->>MT: sendPdu() on paced chain
    MT->>IV: waitForSendSlot(interval)
    MT->>DD: processDataToSend(pduType, pdu)
    DD-->>MT: proxy segments
    MT->>DD: sendData(segment)
  end
  MT-->>App: sent (all writes settled)
```

### 2. Receive path

```mermaid
sequenceDiagram
  participant B as Bearer
  participant MT as MeshTransport
  participant DD as DataTransportDelegator
  participant NL as NetworkLayer
  participant ST as MeshStorage
  participant LT as LowerTransportLayer
  participant UT as UpperTransportLayer
  participant H as AccessMessageHandler
  B->>MT: receiveData(bytes)
  MT->>DD: processReceivedData(bytes)
  DD-->>MT: [type, pdu] or null
  MT->>NL: processNetworkPdu(message)
  NL->>NL: IVI to IV Index, de-obfuscate, decrypt
  NL-->>MT: CTL, TTL, SEQ, SRC, DST, transport PDU
  alt unsegmented network PDU
    MT->>ST: claimReceivedNetworkSequence(src, ivSeq)
    ST-->>MT: accepted or replay
  end
  MT->>LT: processLowerTransportPdu(message)
  LT-->>MT: upper PDU when complete
  MT->>UT: processUpperTransportPdu(message)
  UT-->>MT: access PDU
  MT->>H: handle(message)
  H-->>MT: StatusMessage or null
  MT-->>B: rawMessage and parsedMessage
```

### 3. Segmented transaction with ACK and retransmit

The numbers follow the sample data of the specification (section 8.3.6 to 8.3.8): two segments, one is lost, the receiver acknowledges the other.
The worked values are explained in [Segmentation](./segmentation.md#worked-example).

```mermaid
sequenceDiagram
  participant A as Sender MeshTransport
  participant P as Mesh network
  participant R as Receiver
  A->>A: _activeTx[src-dst-seqZero] registered
  A->>P: seg 0 (SEQ 3129ab, SeqZero 09ab)
  A->>P: seg 1 (SEQ 3129ac, SeqZero 09ab)
  Note over A: all writes settled, timer = base x 1
  P--xR: seg 0 lost
  P->>R: seg 1
  Note over R: SAR ACK timer 90 ms
  R->>P: Segment ACK (SeqZero 09ab, BlockAck 00000002)
  P->>A: Segment ACK
  A->>A: bit 0 clear, missing [0], cancel timer
  A->>P: seg 0 again (new SEQ 3129ad, SeqZero 09ab)
  Note over A: timer restarts with the current backoff
  P->>R: seg 0
  Note over R: complete, ACK at once, deliver
  R->>P: Segment ACK (BlockAck 00000003)
  P->>A: Segment ACK
  A->>A: nothing missing, _completeTransaction()
  Note over A: if no ACK arrives, timer expiry retransmits and doubles the wait until attempts reaches 3
```

## Other building blocks

| File | Purpose |
|---|---|
| [`access_layer.dart`](../../lib/src/transport/access_layer.dart) | `AccessLayer.createAccessMessage()` concatenates opcode and parameters; the production path builds the access PDU in `AccessMessage.build()` instead, so this class is not used by the pipeline |
| [`data_transport_delegator.dart`](../../lib/src/transport/data_transport_delegator.dart) | `DataTransportDelegator` interface with `sendData`, `onIncompleteTimerExpired`, `processDataToSend`, `processReceivedData`; `SarTransportDelegator` applies proxy SAR with a configurable MTU (default 20 octets); `NoOpTransportDelegator` prefixes a complete-PDU header and does no segmentation |
| [`lower_transport_layer_callback.dart`](../../lib/src/transport/lower_transport_layer_callback.dart) | `LowerTransportLayerCallback` and `LowerTransportLayerDelegator` for ACK sending and discard notification |
| [`upper_transport_layer_callback.dart`](../../lib/src/transport/upper_transport_layer_callback.dart) | `UpperTransportLayerCallback` and `UpperTransportLayerDelegator` for storage and SEQ allocation |
| [`sequence_number_exhausted_exception.dart`](../../lib/src/transport/sequence_number_exhausted_exception.dart) | `SequenceNumberExhaustedException`, re-exported by `network_layer.dart` |
| [`block_acknowledgement_message.dart`](../../lib/src/control/block_acknowledgement_message.dart) | `BlockAcknowledgementMessage` helpers: set the bit of a received `SegO` (used by the lower transport layer), build the all-received mask, list missing segments, test completeness (the last one is used with an endianness mismatch, see [Known limitations](#known-limitations)) |
| [`heartbeat_message.dart`](../../lib/src/control/heartbeat_message.dart) | `HeartbeatMessage`: `initTtl`, `receivedTtl`, `hops` (`initTtl - ttl + 1`, not below 0), source, destination and `NodeFeatures` parsed from the three payload octets |

`MeshTransport` also exposes `queueSize`, `activeTransactionCount`, `ivUpdateManager`, `sendMeshBeacon()` and `sendPdu()`.
`sendMeshBeacon()` builds a `SecureNetworkBeacon` with the current IV Index and update flag and sends it through the paced chain.
It runs automatically whenever `IvUpdateManager.stateChanges` emits.

## Known limitations

- The virtual address path appends the 16-octet label UUID to the plaintext before CCM encryption.
  The spec (section 3.9.7.1) uses the label UUID as additional authenticated data, and `CryptoFunctions.aesCcmEncrypt()` has no additional-data parameter, so the output differs from the spec and is 16 octets longer.
  The source carries a `todo` for this, and the segmentation prediction does not account for the label.
  On receive there is no virtual address handling.
- A Segment Acknowledgment with `AckedSegments` 0 is treated as "all segments missing" and triggers a retransmit; the spec (section 3.5.3.3.2) cancels the transmission instead.
- Block acknowledgments do not check the `OBO` bit or that bits above `SegN` are zero.
- There is no cancel when the SEQ of the newest PDU is 8192 or more above the `SeqAuth` of an unacknowledged message (section 3.5.3.1).
- There is no "retransmissions without progress" counter; partial ACKs never increment `attempts`.
- Segmented messages to group or virtual addresses are sent once and not repeated; the spec's multicast retransmissions (section 3.5.3.3) are not implemented.
- Upper transport access decryption always uses the application key with index 0 and does not compare `AID`.
- Proxy configuration PDUs are not replay-checked, although spec section 3.9.8 asks for it.
- `UpperTransportLayer.createUpperTransportPdu()` compares the access PDU length with `maxUnsegmentedControlPayloadLength` when it computes its local `seg` flag.
  The flag only selects the TransMIC size, which is 4 in both cases, so it has no effect today.
- The `assert` in `wrapAccessMessage()` limits the upper PDU to `384 - transMicLength` octets, which is four octets stricter than the 384 octets that 32 segments allow.
  The check is active only in debug builds.
- The Segment Acknowledgment is sent with the received TTL, not with a default TTL.
  For direct neighbours (TTL 0) this matches the spec recommendation.
- Heartbeats are parsed and logged only; there is no subscription state or callback.
- `AccessLayer` is unused by the pipeline.
- `LowerTransportLayer._sendBlockAck()` passes a little-endian array to `BlockAcknowledgementMessage.hasAllSegmentsBeenReceived()`, which expects big-endian, so the helper returns `false` for typical masks.
  The only effect is a skipped discard-timer cancel, which the complete-message path performs explicitly.
- `SarTransportDelegator` uses `SARHelper.segmentPdu()`, which sizes the last segment too small and throws a `RangeError` when the PDU length is an exact multiple of the per-segment payload above one segment.
  Network PDUs (at most 29 octets) cannot hit this with the minimum payload of 19 octets per segment, but other PDU types or MTUs might.

## Important conventions

- SEQs are allocated at transmission time, never when a message is queued.
- Segment 0 uses the SEQ that already went into the upper transport nonce; every other segment and every retransmission gets a new SEQ.
- All segments and retransmissions of one message use the IV Index retained at the start of its preparation.
- `sendPdu()` is the single exit to the bearer; never write to the delegator directly, or pacing and ordering are bypassed.
- Preparation order is per source address; transmission order is global through `_pduSendChain`.
- Only segmented unicast messages are tracked; their `Future` completes on write, not on acknowledgment.
- A transaction is keyed by source, destination and `SeqZero`; at most one tracked transaction per source and destination pair is active.
- Replay claims for unsegmented PDUs happen before lower transport; claims for segmented messages happen after reassembly.
- Every error on the receive path is swallowed after logging, because untrusted input must never throw into the bearer callback.
- This package is bearer- and device-agnostic: pacing, timeouts and MTU are configured through constructor arguments, not hard-coded to a product.
