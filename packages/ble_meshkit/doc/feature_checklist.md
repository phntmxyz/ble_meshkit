# Feature checklist

This checklist tracks `ble_meshkit` against the [Bluetooth Mesh Protocol Specification 1.1 (MshPRT v1.1)](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html) and, separately, against the SIG models the package knows about.
The section numbers in brackets refer to the chapters of that specification.
The [glossary](./GLOSSARY.md) explains the terms, and the [documentation index](./README.md) links the design documents behind each feature.
Its goal is to make "what is still missing for 100 %" explicit and measurable.

<!-- progress:start -->
## Progress

**Provisioner scope (Profile spec, without node-role items):** `███████████████░░░░░` **73 %** (83 done, 12 partial, 27 missing of 122)

**Whole Profile spec (MshPRT v1.1):** `████████████░░░░░░░░` **62 %** (83 done, 12 partial, 48 missing of 143)

**SIG models (Part B):** `████████░░░░░░░░░░░░` **38 %** (8 done, 0 partial, 13 missing of 21)

| Section | Done | Partial | Missing | Total | Progress |
|---|---|---|---|---|---|
| 1. Bearers (3.3, 5.2, 7) | 3 | 0 | 6 | 9 | `███░░░░░░░` 33 % |
| 2. Network layer (3.4) | 6 | 1 | 4 | 11 | `██████░░░░` 59 % |
| 3. Lower transport layer (3.5) | 7 | 1 | 1 | 9 | `████████░░` 83 % |
| 4. Upper transport layer (3.6) | 4 | 2 | 4 | 10 | `█████░░░░░` 50 % |
| 5. Access and model layer (3.7, 3.8) | 6 | 1 | 2 | 9 | `███████░░░` 72 % |
| 6. Mesh security (3.9) | 9 | 1 | 1 | 11 | `█████████░` 86 % |
| 7. Mesh beacons (3.10) | 3 | 0 | 3 | 6 | `█████░░░░░` 50 % |
| 8. Network management procedures (3.11) | 3 | 2 | 3 | 8 | `█████░░░░░` 50 % |
| 9. Foundation models: Configuration (4.3.2, 4.4.1, 4.4.2) | 20 | 2 | 2 | 24 | `█████████░` 88 % |
| 10. Foundation models: Mesh 1.1 additions (4.3.3 to 4.3.12) | 2 | 1 | 10 | 13 | `██░░░░░░░░` 19 % |
| 11. Provisioning (5) | 14 | 1 | 4 | 19 | `████████░░` 76 % |
| 12. Proxy protocol (6) | 5 | 0 | 5 | 10 | `█████░░░░░` 50 % |
| 13. Low power, friend and relay features (2.2.5, node features) | 1 | 0 | 3 | 4 | `██░░░░░░░░` 25 % |
| 14. Generic and Lighting models | 8 | 0 | 13 | 21 | `████░░░░░░` 38 % |
<!-- progress:end -->

## How to read this document

- Items are grouped by specification chapter.
  The section numbers in brackets point to the chapter in MshPRT v1.1.
- `[x]` means the feature is implemented.
  `[ ] 🟡` means it is partially implemented and the note says what is missing.
  `[ ]` means no implementation was found.
- A trailing `(node role)` marks behavior that only a mesh node (server side) needs.
  `ble_meshkit` is built as a provisioner and client stack, so these items are tracked but also reported separately in the progress table.
- Weights for the progress numbers: implemented = 1, partial = 0.5, missing = 0.
- Status was determined by scanning the code under `lib/src/` (opcode tables, message classes, access message dispatch, transport and provisioning code) and the test directory.
  "Implemented" means the code exists and is wired in.
  It does **not** mean spec conformance was verified field by field, or that the feature was tested against hardware.
- Keep this file in sync with the code: when a feature is added, flip its box and regenerate the progress block.

## Updating the progress block

The numbers between the `progress:` markers come from the checkboxes below.
Run this from the `doc/` directory to print the per-section table:

```bash
awk '
  /^## [0-9]+\./ { sec=$0; sub(/^## /,"",sec); order[++n]=sec }
  /^- \[x\]/ { d[sec]++; if ($0 ~ /\(node role\)/) nd[sec]++ }
  /^- \[ \] 🟡/ { p[sec]++; if ($0 ~ /\(node role\)/) np[sec]++ }
  /^- \[ \] [^🟡]/ { m[sec]++ }
  END { for (i=1;i<=n;i++) { s=order[i]; t=d[s]+p[s]+m[s]; printf "%s | %d | %d | %d | %d | %.0f%%\n", s, d[s], p[s], m[s], t, t ? 100*(d[s]+p[s]/2)/t : 0 } }
' feature_checklist.md
```

---

## 1. Bearers (3.3, 5.2, 7)

- [x] GATT bearer for Mesh Proxy Service 0x1828 — `ble_meshkit_blue_max`: `proxy_gatt_bearer.dart`
- [x] GATT bearer for Mesh Provisioning Service 0x1827 (PB-GATT) — `ble_meshkit_blue_max`: `provisioning_gatt_bearer.dart`
- [x] Caller-supplied bearers for provisioning and proxy (callback interfaces) — `proxy/`, `provisioning/provisioning_manager_custom.dart`
- [ ] Advertising bearer (3.3.1)
- [ ] PB-ADV provisioning bearer (5.2.1) including the Generic Provisioning layer: link open/ack/close, transaction start/continuation/ack (5.3)
- [ ] PB-Remote provisioning bearer (5.2.3)
- [ ] Matching of Proxy Service advertisements by Network ID / Node Identity hash (7.2)
- [ ] Mesh Proxy Service, server side: advertising and Data In/Data Out peripheral (7.2) (node role)
- [ ] Mesh Provisioning Service, server side (7.1) (node role)

## 2. Network layer (3.4)

- [x] Network PDU encode and decode, obfuscation and NetMIC — `transport/network_layer.dart`
- [x] Network nonce, proxy nonce and obfuscation privacy random — `utils/nonce_builder.dart`
- [x] Fresh SEQ for every Network PDU, including retransmissions — `transport/network_layer.dart`, `doc/architecture/segmentation.md`
- [x] TTL on outgoing PDUs, configurable default TTL
- [x] Unicast, group and virtual destination addresses
- [x] Network PDU replay protection by IV Index and SEQ — `storage/mesh_storage.dart`
- [ ] 🟡 Multiple NetKeys and subnets in the local network — NetKey messages exist, but storage keeps a single network key
- [ ] Network message cache for duplicate suppression (3.4.6.3) (node role)
- [ ] Relay: re-transmit received Network PDUs with decremented TTL (3.4.6.3) (node role)
- [ ] Relay Retransmit and Network Transmit behavior for locally relayed PDUs (node role)
- [ ] Network PDU filtering by the interface input and output filters (3.4.5) (node role)

## 3. Lower transport layer (3.5)

- [x] Unsegmented Access and Control PDUs — `transport/lower_transport_layer.dart`
- [x] Segmentation and reassembly of Access and Control messages
- [x] SeqAuth and SeqZero handling, per-source reassembly and replay floors
- [x] Segment Acknowledgment (block ack) sending and receiving — `control/block_acknowledgement_message.dart`
- [x] Segment retransmission with ack timeout and retry limit — `transport/mesh_transport.dart`
- [x] Receiver-side ack timer and incomplete timer, with rejection handling
- [x] Parallel transactions limited by per-source PDU pacing
- [ ] 🟡 SAR timing parameters from the SAR Transmitter and SAR Receiver states (1.1) — timings are fixed constants; see section 9
- [ ] Friend Queue (3.5.5) (node role)

## 4. Upper transport layer (3.6)

- [x] Access PDU encryption and decryption with AppKey (AKF/AID) — `transport/upper_transport_layer.dart`
- [x] Access PDU encryption with the DevKey
- [ ] 🟡 Virtual address labels — the Label UUID is appended to the plaintext instead of being used as AES-CCM additional data (3.9.7.1), no send path sets a label and the receive side has no virtual address handling
- [x] Control PDU handling for Segment Acknowledgment and Heartbeat
- [x] Heartbeat reception and parsing — `control/heartbeat_message.dart`
- [ ] 🟡 TransMIC size selection (SZMIC) — the 64-bit TransMIC constant exists, but outgoing messages always use 32 bit
- [ ] Heartbeat transmission from the local node (Heartbeat Publication state behavior) (node role)
- [ ] Friendship control messages: Friend Poll, Update, Request, Offer, Clear, Clear Confirm, Subscription List Add/Remove/Confirm (3.6.6) (node role)
- [ ] Directed forwarding control messages: Path Request, Path Reply, Path Confirmation, Path Echo Request/Reply, Dependent Node Update, Path Request Solicitation (3.6.8) (node role)
- [ ] Low Power Node behavior: friendship establishment and polling (3.6.6) (node role)

## 5. Access and model layer (3.7, 3.8)

- [x] Access message building and parsing with 1-, 2- and 3-octet (vendor) opcodes — `messages/message.dart`
- [x] Unacknowledged sending
- [x] Acknowledged sending with response matching and retransmission
- [x] Opcode-based dispatch of status messages — `messages/access_message_handler.dart`
- [x] Vendor access messages — `messages/vendor_status_message.dart`
- [x] Model identifier parsing for SIG and vendor models — `models/sig_model.dart`
- [ ] 🟡 Model publication and subscription as a client (via Config messages) — supported; no local publication state or periodic publishing
- [ ] Local node element and model host: states, bound states, server model instantiation (3.8.4) (node role)
- [ ] Local publish with Publish Period, Publish Retransmit and Publish Policy (3.7.5) (node role)

## 6. Mesh security (3.9)

- [x] ECDH P-256 key agreement — `crypto/ecdh_helper.dart`
- [x] AES-CMAC, AES-CCM, s1, k1, k2, k3 and k4 key derivation functions
- [x] Network, application and device nonces
- [x] Network encryption and privacy obfuscation
- [x] Application and device key encryption with MIC validation
- [x] Persistent storage of network key, application keys and device keys — `storage/mesh_storage.dart`
- [x] Sequence number allocation, persisted before use, with hard limit instead of wrap
- [x] IV Index handling with IVI-based epoch selection (3.9.4)
- [x] Message replay protection (3.9.8)
- [ ] 🟡 Multiple NetKeys and AppKeys per node and per subnet — keys are stored by index, but the network context uses one network key
- [ ] Application of a Key Refresh Phase to message security (use of old and new keys during phases 1 and 2) (3.9.6)

## 7. Mesh beacons (3.10)

- [x] Secure Network Beacon parsing, authentication and serialization — `beacon/secure_network_beacon.dart`
- [x] Secure Network Beacon sending on request
- [x] IV Update and Key Refresh flags in the beacon
- [ ] Unprovisioned device discovery — left to the application, which scans for the PB-GATT service advertisement; Unprovisioned Device beacons are not handled (3.10.2: URI hash, OOB information)
- [ ] Periodic Secure Network Beacon broadcast and beacon interval observation (3.10.3) (node role)
- [ ] Mesh Private Beacon (3.10.4)

## 8. Network management procedures (3.11)

- [x] IV Update procedure with 96 h and 192 h timing rules (3.11.5) — `beacon/iv_update_manager.dart`, `doc/architecture/iv_update.md`
- [x] IV Index Recovery procedure (3.11.6)
- [x] Device UUID handling (3.11.3)
- [ ] 🟡 Mesh Network Creation procedure (3.11.1) — network key, application key and provisioner address are created and stored, single subnet only
- [ ] 🟡 Node Removal procedure (3.11.7) — Node Reset and local removal exist, but the Key Refresh that excludes a removed node does not
- [ ] Key Refresh procedure across all three phases (3.11.4) — messages exist, orchestration is missing
- [ ] Temporary guest access (3.11.2)
- [ ] Node Provisioning Protocol Interface procedure (3.11.8)

## 9. Foundation models: Configuration (4.3.2, 4.4.1, 4.4.2)

The package acts as a Configuration Client: it builds Get and Set messages and parses the Status and List responses.

- [x] AppKey Add / Update / Delete / Get / List / Status
- [ ] 🟡 NetKey Add / Update / Delete / Get / List / Status — NetKey List responses are not parsed, `AccessMessageHandler` has no case for them
- [x] Composition Data Get and Status, page 0
- [x] Model App Bind / Unbind / Status
- [x] SIG and Vendor Model App Get / List
- [x] Model Publication Get / Set / Virtual Address Set / Status
- [x] Model Subscription Add / Delete / Delete All / Overwrite / Status
- [x] Model Subscription Virtual Address Add / Delete / Overwrite
- [x] SIG and Vendor Model Subscription Get / List
- [x] Beacon Get / Set / Status
- [x] Default TTL Get / Set / Status
- [x] GATT Proxy Get / Set / Status
- [x] Relay Get / Set / Status
- [x] Friend Get / Set / Status
- [x] Network Transmit Get / Set / Status
- [x] Key Refresh Phase Get / Set / Status
- [x] Node Identity Get / Set / Status
- [x] Heartbeat Publication Get / Set / Status
- [x] Heartbeat Subscription Get / Set / Status
- [x] Low Power Node PollTimeout Get / Status
- [x] Node Reset / Status
- [ ] 🟡 Composition Data pages 1 and 2 — the Get message takes a page number, only page 0 is parsed
- [ ] Config Relay and Network Transmit state reaction on the local node (Configuration Server) (node role)
- [ ] Configuration Server model: answering Config messages with the full state machine (4.4.1) (node role)

## 10. Foundation models: Mesh 1.1 additions (4.3.3 to 4.3.12)

- [x] Directed Forwarding Control Get / Set / Status — `opcodes/directed_forwarding_opcodes.dart`
- [ ] 🟡 Directed Forwarding Configuration: only Control is implemented, 28 further messages are missing (Path Metric, Discovery Table Capabilities, Forwarding Table Add/Delete/Entries, Wanted Lanes, Two Way Path, Path Echo Interval, Directed Network Transmit, Directed Relay Retransmit, RSSI Threshold, Directed Paths, Directed Publish Policy, Path Discovery Timing Control, Directed Control Network Transmit, Directed Control Relay Retransmit, Dependent Node, and so on)
- [x] SAR Transmitter Set / Status — `ConfigMessage.sarTransmitterSet`, `SarTransmitterStatusMessage`
- [ ] SAR Transmitter Get
- [ ] SAR Receiver Get / Set / Status
- [ ] Mesh Private Beacon Get / Set / Status, Private GATT Proxy Get / Set / Status, Private Node Identity Get / Set / Status (4.3.12)
- [ ] On-Demand Private GATT Proxy Get / Set / Status (4.3.6)
- [ ] Opcodes Aggregator Sequence / Status (4.3.9)
- [ ] Large Composition Data Get / Status and Models Metadata Get / Status (4.3.10)
- [ ] Solicitation PDU RPL Items Clear / Status (4.3.7)
- [ ] Subnet Bridge: Bridge Capability, Bridging Table messages (4.3.11, 4.2.41 to 4.2.43)
- [ ] Health Fault Get / Clear / Test, Health Period, Health Attention messages and Health Client/Server models (4.3.3, 4.4.3, 4.4.4)
- [ ] Remote Provisioning messages and Client/Server models (4.3.4, 4.4.5, 4.4.6)

## 11. Provisioning (5)

- [x] PB-GATT provisioning flow: Invite, Capabilities, Start, Public Key, Confirmation, Random, Data, Complete and Failed — `provisioning/provisioning_manager.dart`
- [x] Algorithm BTM_ECDH_P256_CMAC_AES128_AES_CCM
- [x] Algorithm BTM_ECDH_P256_HMAC_SHA256_AES_CCM (1.1), selected when the device offers it — `crypto/ecdh_helper.dart`
- [x] Capabilities parsing (algorithms, public key type, OOB types) — `provisioning/provisioning_capabilities.dart`
- [x] Authentication without OOB
- [x] Static OOB authentication — `provisioning/provisioning_authentication.dart`
- [x] Output OOB authentication (blink, beep, vibrate, numeric, alphanumeric)
- [x] Input OOB authentication (push, twist, numeric, alphanumeric) with the device's Input Complete PDU
- [x] Public key OOB — `provisioning/provisioning_method.dart`
- [x] Provisioning error codes with retry and self-cleaning failure path — `provisioning/provisioning_types.dart`
- [x] Provisioning timer (5.4.4), 60 s and 120 s with Output or Input OOB — `provisioning/provisioning_manager.dart`
- [x] Unicast address allocation and reservation per element count
- [x] Provisioning over caller-supplied bearers
- [x] SAR of Proxy PDUs for PB-GATT — `provisioning/sar_helper.dart`
- [ ] 🟡 Provisioner address ranges — unicast ranges are used, group and scene ranges exist as data only
- [ ] Provisioning Records (1.1)
- [ ] Certificate-based provisioning with device certificate retrieval (5.5, 5.6)
- [ ] Pre-fetched out-of-band data (5.8)
- [ ] Provisionee role: answering a provisioner (node role)

## 12. Proxy protocol (6)

- [x] Proxy PDU types: Network, Beacon, Configuration, Provisioning — `proxy/proxy_pdu_types.dart`
- [x] Proxy PDU segmentation and reassembly to the bearer MTU
- [x] Proxy Client: Set Filter Type (accept and reject list), Add and Remove Addresses, Filter Status parsing — `messages/proxy_config_message.dart`
- [x] Proxy filter setup for the provisioner's addresses
- [x] Directed Proxy Capabilities Status parsing
- [ ] Directed Proxy Control sending (6.7.1) — opcode defined, no message builder
- [ ] Proxy Privacy parameter (6.5)
- [ ] Proxy Solicitation PDU (6.9)
- [ ] Proxy Server behavior: filter lists, forwarding between bearer and mesh (6.7) (node role)
- [ ] Directed Proxy Server and Client behavior (6.7.1, 6.8.1)

## 13. Low power, friend and relay features (2.2.5, node features)

- [x] Node feature detection from Composition Data (Relay, Proxy, Friend, Low Power, Directed Forwarding) — `network_manager/node_feature.dart`
- [ ] Friend node implementation (node role)
- [ ] Low Power Node implementation (node role)
- [ ] Relay node implementation (node role)

---

# Part B: SIG models

These models belong to the separate Bluetooth Mesh Model Specification, not to MshPRT.
They are tracked here because the package ships message classes for some of them.
`SigModelParser` knows the assigned Model IDs except the IEC 62386-104 Model (`0x1312`); composition data with other IDs is parsed as an unknown model.

## 14. Generic and Lighting models

- [x] Model ID parsing for SIG models — `models/sig_model_parser.dart`
- [x] Generic OnOff Set / Set Unacknowledged / Status — `models/sig_messages.dart`
- [ ] Generic OnOff Get
- [x] Generic Level Set / Set Unacknowledged / Status
- [ ] Generic Level Get, Delta Set, Move Set
- [x] Light Lightness Set / Set Unacknowledged / Status
- [ ] Light Lightness Get, Linear, Last, Default, Range messages
- [x] Light CTL Set / Set Unacknowledged / Status
- [x] Light CTL Temperature Set / Set Unacknowledged / Status
- [ ] Light CTL Get, Temperature Get, Default and Temperature Range messages
- [x] Light HSL Set / Set Unacknowledged / Status
- [ ] Light HSL Get, Hue, Saturation, Target, Default and Range messages
- [x] Scene Recall / Recall Unacknowledged
- [ ] Scene Get, Store, Delete, Register Get and Status messages
- [ ] Light xyL messages
- [ ] Light LC (Lightness Control) messages
- [ ] Generic Default Transition Time, Power OnOff, Power Level, Battery, Location and Property messages
- [ ] Sensor messages
- [ ] Time and Scheduler messages
- [ ] BLOB Transfer messages
- [ ] Firmware Update and Distribution messages
