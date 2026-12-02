# Segmentation, SEQ, SeqZero and SeqAuth

This document answers how segmentation, the sequence number `SEQ`, `SeqZero` and `SeqAuth` work in `ble_meshkit`, with one worked example that follows the specification's sample data.
It deepens the [transport pipeline](./transport.md) and replaces the earlier German `sequence_numbers.md`.

**Related documents**

- [Transport pipeline](./transport.md) describes the layers, PDU formats, retransmission and pacing that this document explains conceptually.
- [IV Update and sequence ownership](./iv_update.md) covers SEQ allocation, persistence, IV epochs and replay claims in storage.
- [Security](./security.md) covers the nonces that contain `SEQ` and the IV Index.
- [Glossary](../GLOSSARY.md) defines the shared terms.

## Fundamentals (briefly)

| Term | Meaning |
|---|---|
| **SEQ** | 24-bit sequence number in every Network PDU; each source address has its own counter |
| **IV Index** | 32-bit network-wide value; only its least significant bit (`IVI`) travels in the Network PDU |
| **Upper Transport PDU** | The encrypted access message or the control parameters, before segmentation |
| **Segment** | One Lower Transport PDU carrying part of an Upper Transport PDU; each segment travels in its own Network PDU |
| **SegO / SegN** | Segment offset (0-based index of this segment) and the index of the last segment |
| **SeqAuth** | 56-bit value `IV Index (32 bits) || SEQ of the first segment (24 bits)` that identifies a segmented message |
| **SeqZero** | The 13 least significant bits of `SeqAuth`, carried in every segment and in the Segment Acknowledgment |
| **Block acknowledgment** | 32-bit mask in a Segment Acknowledgment; bit `n` set means segment `n` was received |
| **Replay floor** | The highest `SeqAuth` or IV Index and SEQ combination accepted from a source; anything not above it is rejected |

Spec references (Mesh Protocol 1.1, [MshPRT v1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html)): `SEQ` in section 3.9.3, segmentation and `SeqAuth` in section 3.5.3.1, reassembly in sections 3.5.3.2 and 3.5.3.4, replay protection in section 3.9.8.

## Sequence numbers

### When is SEQ incremented?

For every Network PDU a node originates.
That includes each segment of a segmented message, each retransmitted segment, each Segment Acknowledgment, heartbeats and proxy configuration messages.
The package allocates it through `NetworkLayer.getNextSequenceNumber()`, which calls `IvUpdateManager.allocateSequenceNumber()`.
The allocation is persisted before it is used, and a SEQ that was allocated is never given out again, even if a later step fails.
Allocation, persistence and the exhaustion rule (`SequenceNumberExhaustedException` at `0xFFFFFF`) are described in [IV Update](./iv_update.md).

### Which SEQ does the first segment use?

`UpperTransportLayer.createUpperTransportPdu()` allocates one SEQ for the message before it encrypts.
That SEQ goes into the application or device nonce, so it must be the SEQ of the first Network PDU.
`NetworkLayer.createNetworkPdu()` therefore reuses `message.sequenceNumber` for segment 0 and allocates new SEQs only for segments 1 and above.
`SeqZero` is derived from the same SEQ.
The spec states this link in section 3.6.4.1: for a segmented message the allocated SEQ equals the lower 24 bits of `SeqAuth`.

### Why does the receiver use the SeqAuth, not the segment's SEQ, for decryption?

The nonce was built from the first segment's SEQ on the sender side, and every other segment carries a different SEQ.
After reassembly `LowerTransportLayer` therefore replaces `message.sequenceNumber` with the lower 24 bits of `SeqAuth` (`SegmentedMessage.firstSequenceNumber`) before the upper transport layer decrypts.

## SeqZero and SeqAuth

### How is SeqZero calculated?

`MeshUtils.calculateSeqZero(sequenceNumber)` returns `sequenceNumber & 0x1FFF`, the lower 13 bits.
For SEQ `0x3129ab` the result is `0x09ab`, because `0x3129ab & 0x1FFF` clears the upper 11 bits (`0x312000`) and leaves `0x09ab`.
The value `0x19ab` is not correct: bit 12 of `0x3129ab` is 0.

| SEQ | SeqZero (lower 13 bits) |
|---|---|
| `0x3129ab` | `0x09ab` |
| `0x3129ac` | `0x09ac` |
| `0x3129ad` | `0x09ad` |
| `0x3129ae` | `0x09ae` |
| `0x313fff` | `0x1fff` |

### How is SeqAuth reconstructed from SeqZero?

A receiver sees the IV Index it decrypted with, the SEQ of the segment at hand, and `SeqZero`.
The spec defines the `SeqAuth` as the largest value for which `SeqZero` lies between the segment's SEQ minus 8191 and the SEQ itself, with the same IV Index (section 3.5.3.1).
`MeshUtils.calculateSeqAuth()` implements it in two steps.

1. Take the upper 11 bits of the segment SEQ: `seqHigher = SEQ & 0xFFE000`.
2. If `SeqZero` is greater than the lower 13 bits of the segment SEQ, the lower 13 bits wrapped after the first segment was sent, so use `(seqHigher - 0x2000) | SeqZero`.
   Otherwise use `seqHigher | SeqZero`.

`LowerTransportLayer` then prepends the IV Index: `seqAuth = (ivIndex << 24) | sequenceAuth`.

| IV Index | Segment SEQ | SeqZero | Result `SeqAuth` | Case |
|---|---|---|---|---|
| none | `0x3129ac` | `0x09ab` | `0x3129ab` | No wrap |
| none | `0x3129ad` | `0x09ab` | `0x3129ab` | Retransmission with a newer SEQ |
| `0x00000002` | `0x3129ac` | `0x09ab` | `0x000000023129ab` | IV Index included |
| none | `0x314001` | `0x1fff` | `0x313fff` | The lower 13 bits wrapped after the first segment |
| `0x58437AF2` | `0x647262` | `0x1849` | `0x58437af2645849` | Sample from spec section 3.5.3.1 |
| `0x58437AF2` | `0x647262` | `0x1263` | `0x58437af2645263` | Sample from spec section 3.5.3.1 |

The last two rows are the spec's own examples; the values in this table were computed with `MeshUtils.calculateSeqAuth()`.

### Why is the IV Index part of the SeqAuth?

The same SEQ values restart at 0 after an IV Index update, so SEQ alone is ambiguous across epochs.
Including the IV Index gives a monotonically increasing 56-bit value and lets a receiver reject traffic from an older epoch.
All segments of one message use the IV Index that was retained when the message was prepared, including retransmissions after the network moved on (see [IV Update](./iv_update.md)).
On receive the IV Index comes from `IvUpdateManager.getIvIndexForReception()`, which chooses the current or previous value from the `IVI` bit of the Network PDU.

### Why is SeqZero only 13 bits?

The Lower Transport PDU has no room for more.
One consequence is that a segmented message cannot be reconstructed if the segment's SEQ is 8192 or more above the `SeqAuth`, because the 13 bits wrap past the first segment's value.
The spec therefore requires the sender to cancel a transmission that is still unacknowledged when its SEQ is 8192 above `SeqAuth` (section 3.5.3.1).
This package does not implement that cancel; see [Known limitations](#known-limitations).

### Why does every retransmitted segment get a new network SEQ?

Each retransmission is a new Network PDU, and a Network PDU must never reuse a SEQ.
The network nonce contains `SEQ`, `SRC`, `CTL`, `TTL` and the IV Index, and AES-CCM must never encrypt two different plaintexts with the same key and nonce.
Receivers also treat a SEQ that is not above the last valid one as a replay, so a retransmission with an old SEQ would be dropped by the replay check of the network layer or of storage.

`SeqZero` must stay the same, because it identifies the message, not the packet.
The Lower Transport PDU, including `SeqZero`, `SegO` and `SegN`, is therefore kept unchanged and only the Network PDU is rebuilt.
`NetworkLayer.createRetransmitNetworkLayerPdu()` allocates a new SEQ, re-encrypts and re-obfuscates the stored lower transport PDU with the retained IV Index.
The receiver rebuilds the original `SeqAuth` from the new SEQ and the unchanged `SeqZero`, as the third row of the table above shows.
The upper transport nonce is unaffected, because it uses the original first-segment SEQ, which the receiver also recovers from the `SeqAuth`.
The test `Retransmit increments network SEQ but preserves lower transport PDU` in `test/transport/mesh_transport_test.dart` checks this against spec sample 8.3.8.

## Segmentation

### When is a message segmented?

When the Upper Transport PDU, including its TransMIC, does not fit into one Lower Transport PDU.

| Kind | Unsegmented up to | Segment size | Header |
|---|---|---|---|
| Access | 15 octets | 12 octets | 4 octets: `SEG|AKF|AID`, then `SZMIC|SeqZero|SegO|SegN` |
| Control | 11 octets | 8 octets | 4 octets: `SEG|Opcode`, then `RFU|SeqZero|SegO|SegN` |

The package does not segment short messages on request; the spec's send-segmented tag (section 3.5.3.3.1) is not implemented.
`SegN` is `(length - 1) ~/ segmentSize`, so at most 32 segments are possible: 384 octets of access PDU including the TransMIC, 256 octets for control.

### How are SegO, SegN and SeqZero packed?

Three octets after the first one carry `SZMIC` (access only, otherwise `RFU`), `SeqZero`, `SegO` and `SegN`.

| Octet | Bits |
|---|---|
| 1 | `SZMIC` or `RFU` (bit 7), `SeqZero[12:6]` (bits 6 to 0) |
| 2 | `SeqZero[5:0]` (bits 7 to 2), `SegO[4:3]` (bits 1 to 0) |
| 3 | `SegO[2:0]` (bits 7 to 5), `SegN[4:0]` (bits 4 to 0) |

For `SeqZero` `0x09ab` (`0b0100110101011`), `SZMIC` 0, `SegN` 1: segment 0 has the octets `26 ac 01` and segment 1 has `26 ac 21`.
With the first octet `80` (segmented, device key) this gives the spec's lower transport headers `8026ac01` and `8026ac21`.
`LowerTransportLayer.unwrapAccessMessage()` and `unwrapControlMessage()` reverse the packing.

### What does the receiver keep while reassembling?

`LowerTransportLayer` keeps one `SegmentedMessage` per `(source address, full SeqAuth)`, separately for access and control messages.
Because the key contains the IV Index, segments from different epochs never mix.
`SegmentedMessage.segments` maps `SegO` to the segment payload; storing a segment twice overwrites the same entry, so duplicates and out-of-order delivery are harmless.
`isComplete()` is true when `segments.length == segN + 1`, and `reassembledMessage` joins the payloads in `SegO` order.
The message also records `highestNetworkSequence`, the highest Network PDU SEQ seen, which is used for the replay claim.

## Block acknowledgment

### What is the block acknowledgment bitmask?

A 32-bit value in which bit `n` is 1 when segment `n` has been received.
The receiver sets bit `SegO` for each stored segment (`BlockAcknowledgementMessage.calculateBlockAcknowledgementFromSegO()`).
The value `0x1b` (`0b11011`) for a five-segment message means segments 0, 1, 3 and 4 arrived and segment 2 is missing.

On the wire the Segment Acknowledgment is an unsegmented control message with opcode `0x00`.
The first two octets after the opcode carry `OBO`, `SeqZero` and two `RFU` bits, followed by the mask in big-endian order.

| Octet | Content |
|---|---|
| 1 | `OBO` (bit 7), `SeqZero[12:6]` |
| 2 | `SeqZero[5:0]` (bits 7 to 2), `RFU` (bits 1 to 0) |
| 3 to 6 | `AckedSegments`, most significant octet first |

Acknowledging only segment 1 of the example below for `SeqZero` `0x09ab` gives the payload `26 ac 00 00 00 02`.
The spec's sample 8.3.7 uses `OBO` 1 and therefore starts with `a6`.
The package always sends `OBO` 0 and ignores it on receive.

### How does the sender use it?

`MeshTransport._handleReceivedControlMessages()` extracts `SeqZero` and the mask, finds the transaction by `(original source, original destination, SeqZero)` and marks every segment whose bit is 0 as missing.
An empty missing list completes the transaction; otherwise the missing segments are retransmitted immediately (details in [Transport pipeline](./transport.md#acknowledged-messages-and-retransmission)).
Segments are matched only by `SeqZero`, which is enough because only one tracked transaction per source and destination pair is active.

### When does the receiver send an acknowledgment?

Only for messages addressed to a unicast address (spec section 3.5.3.4).

- When the last missing segment arrives, the acknowledgment is sent at once.
- Otherwise the SAR Acknowledgment timer is restarted on every new segment and the acknowledgment is sent when it expires.
  Its duration is `min(SegN + 0.5, 2.5) * 60 ms`.
- When a segment of an already completed message arrives again, the acknowledgment is repeated with all bits set, so the sender stops retransmitting.

## Replay floors

### Which receive-side floors exist?

Three independent values decide whether a segment or message is accepted.

| Floor | Scope | Where | Purpose |
|---|---|---|---|
| Accepted `SeqAuth` | Source address | `_lastSeqAuth` in `LowerTransportLayer`, merged with `MeshStorage.getLastReceivedSeqAuth()` | Rejects segments of messages that are older than or equal to the last completed one |
| Discarded `SeqAuth` | Source and destination | `_discardedSeqAuth` | Remembers the newest reassembly that failed the SAR Discard timer, so its late segments are ignored |
| Network sequence | Source address, full IV Index and SEQ | `claimReceivedNetworkSequence()` in `MeshStorage` | Rejects replayed unsegmented Network PDUs |

Both stored floors are full values that include the IV Index (`(ivIndex << 24) | value`), which keeps the ordering correct when the 24-bit part restarts in a new epoch.
Storage, persistence and the interplay between proxies are documented in [IV Update](./iv_update.md#replay-claims-and-failure-behavior).

### How is a segment checked?

`LowerTransportLayer._isSegmentReplay()` runs before a segment is stored.

1. Merge the shared floor from storage into the in-memory floor.
2. A `SeqAuth` equal to the discarded floor is rejected.
3. A `SeqAuth` equal to the accepted floor is a repeated message: persistence is retried, the full block acknowledgment is re-sent for a unicast destination, and the segment is rejected so the message is not delivered twice.
4. A `SeqAuth` above the highest floor is accepted.
5. A lower `SeqAuth` from an older IV epoch is rejected.
6. A lower `SeqAuth` in the same epoch is rejected and counted.

When the message completes, `_updateSeqAuth()` calls `MeshStorage.claimReceivedSeqAuth()` with the highest Network PDU SEQ of the message.
This is the point at which a message becomes delivered once across all proxy connections; a rejected claim drops the message after the acknowledgment was already sent.

### Why can a floor be lowered, and when?

A node that lost its state restarts with SEQ values below the stored floor, and all its messages would be rejected until the IV Index advances.
After `_maxConsecutiveRejectionsBeforeReset` (3) consecutive rejections from one source in the same epoch, `MeshStorage.resetReceivedSource()` lowers the stored SAR floor to the rejected `SeqAuth`.
The value 3 matches the default number of transmissions of a segmented message (spec section 4.2.48.2), so one full retransmission burst triggers the recovery.
The triggering message is still rejected, and only a newer one is delivered.
The Network sequence floor is never lowered by this recovery, so replayed unsegmented PDUs stay rejected.
This is an availability policy and not authenticated proof of a reset.

### Why does the replay list work per source and not per destination?

Spec section 3.9.8 keeps one replay entry per source address, because the sender's SEQ is increasing across all destinations.
The only per-destination state is the discarded floor, which follows the SAR rule that a reassembly is identified by source and destination.

## Worked example

Three nodes in one network: A (`0x0003`) is the client, B (`0x1201`) and C (`0x1202`) are servers.
The IV Index is `0x12345678` (its least significant bit is 0, so `IVI` is 0).
A's next SEQ is `0x3129ab`, B's is `0x014835`, C's is `0x020000`, all TTL values are 4.
The values for M1 are those of the spec's sample messages 6 to 8 (sections 8.3.6 to 8.3.8), with B's acknowledgment using `OBO` 0.

### 1. A sends M1 to B (two segments)

M1 is an access message of 20 octets (opcode, parameters) plus a 4-octet TransMIC, so the Upper Transport PDU has 24 octets: two segments of 12 octets, `SegN` 1.

| Segment | Network SEQ | SeqZero | SegO | SegN | Lower transport header |
|---|---|---|---|---|---|
| 0 | `0x3129ab` | `0x09ab` | 0 | 1 | `8026ac01` |
| 1 | `0x3129ac` | `0x09ab` | 1 | 1 | `8026ac21` |

`SeqAuth` is `0x123456783129ab`.
A's counter is now `0x3129ad`, and the transaction is stored under A, B and `SeqZero` 2475 (`0x09ab`, the key holds it in decimal).

### 2. B receives only segment 1

B computes `SeqAuth` from SEQ `0x3129ac`, `SeqZero` `0x09ab` and IV Index `0x12345678`, which gives `0x123456783129ab`.
B stores segment 1, the block acknowledgment becomes `0x00000002`, and B restarts its SAR Acknowledgment timer with 90 ms (`SegN` 1).

### 3. B acknowledges

When the timer expires B sends an unsegmented control message with opcode `0x00` and payload `26 ac 00 00 00 02` using its own SEQ `0x014835`.
B's counter becomes `0x014836`.

### 4. A retransmits segment 0

A matches the acknowledgment to its transaction, sees that bit 0 is clear and retransmits segment 0.
The lower transport PDU is unchanged (`8026ac01` and the same payload), but the Network PDU uses a new SEQ `0x3129ad`.
A's counter becomes `0x3129ae`.

### 5. B completes M1

B derives `SeqAuth` from SEQ `0x3129ad` and `SeqZero` `0x09ab`.
The lower 13 bits of the SEQ (`0x09ad`) are not below `SeqZero`, so the result is again `0x123456783129ab` and the segment joins the same reassembly.
B has both segments, sends a block acknowledgment `0x00000003` at once (SEQ `0x014836`, B's counter `0x014837`), decrypts using the SEQ `0x3129ab` taken from the `SeqAuth`, and claims `SeqAuth` `0x123456783129ab` and Network SEQ `0x123456783129ad` for source A.
A receives the acknowledgment, finds no missing segment and completes the transaction.

### 6. A sends M2 to C

A's counter is `0x3129ae`, so the new message gets a new `SeqAuth` and a new `SeqZero`.

| Segment | Network SEQ | SeqZero |
|---|---|---|
| 0 | `0x3129ae` | `0x09ae` |
| 1 | `0x3129af` | `0x09ae` |

`SeqAuth` is `0x123456783129ae`.
C receives both, acknowledges with `0x00000003` using SEQ `0x020000`, and A's counter ends at `0x3129b0`.

### State afterwards

| Node | Own next SEQ | Remembered from others |
|---|---|---|
| A | `0x3129b0` | From B: unsegmented acknowledgments, network floor for B; from C likewise |
| B | `0x014837` | From A: SAR floor `0x123456783129ab`, network floor `0x123456783129ad` |
| C | `0x020001` | From A: SAR floor `0x123456783129ae`, network floor `0x123456783129af` |

A's acknowledgment messages from B and C are unsegmented control PDUs, so A claims each with `claimReceivedNetworkSequence()` using IV Index and SEQ, not `SeqAuth`.

## Known limitations

- `MeshUtils.calculateSeqAuth()` returns `SeqZero` unchanged when the upper SEQ bits are 0 and `SeqZero` is above the lower 13 bits of the SEQ.
  That combination would need a negative value and can only come from an invalid or forged segment.
- The sender does not cancel a segmented transmission once its SEQ passes the `SeqAuth` by 8192 (spec section 3.5.3.1).
- A Segment Acknowledgment with a block mask of 0 is not treated as a rejection by the sender, the spec requires cancel (section 3.5.3.3.2).
- `LowerTransportLayer._sendBlockAck()` passes a little-endian byte array to `BlockAcknowledgementMessage.hasAllSegmentsBeenReceived()`, which expects big-endian.
  For typical masks the helper therefore returns `false`.
  The only effect is that the discard timer is not cancelled at that point, and the complete-message path cancels it explicitly.
- The package does not implement the spec's retransmission rules for group and virtual destinations.
  Such segmented messages are sent once and have no acknowledgment.
- Reassembly is keyed by `(source, SeqAuth)`, whereas the spec keeps one pending reassembly per source and destination pair (section 3.5.3.4).
  Parallel reassemblies from one source to the same destination are therefore not discarded in favor of the newest.

## Summarized design principles

1. Every Network PDU gets its own persisted SEQ, including each segment, each retransmission and each acknowledgment.
2. The SEQ of segment 0 is the SEQ of the upper transport nonce, and `SeqZero` is its lower 13 bits (`SEQ & 0x1FFF`).
3. `SeqAuth` is the IV Index plus the first segment's SEQ, and receivers rebuild it from any segment's SEQ and `SeqZero`.
4. A retransmitted segment keeps its Lower Transport PDU and `SeqZero` and gets a new Network SEQ, so the nonce is never reused and the message identity stays intact.
5. The retained transmit IV Index is used for the whole message and its retransmissions.
6. The block acknowledgment bit `n` stands for segment `n`, and the sender retransmits only the clear bits.
7. Reassembly state is keyed by source and full `SeqAuth`, so duplicates are idempotent and epochs do not mix.
8. Replay floors are full IV-Index-qualified values, shared across proxy connections through storage.
9. A message is delivered once, when it completes and claims its `SeqAuth`; repeated copies only trigger another acknowledgment.
10. Floors are lowered only by the three-rejection recovery within one epoch, never for unsegmented network sequences.
