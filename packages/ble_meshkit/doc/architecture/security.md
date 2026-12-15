# Security and Key Handling

This document describes the cryptography `ble_meshkit` implements, how keys are derived and used on the transmit and receive paths, and where key material is stored.

## Related documents

- [Package overview](./overview.md) places the security functions in the layer stack.
- [Provisioning](./provisioning.md) uses ECDH, `s1`, `k1`, AES-CMAC and AES-CCM to derive the device key and protect the Provisioning Data, and `s2`, `k5` and HMAC-SHA-256 for the confirmations of `BTM_ECDH_P256_HMAC_SHA256_AES_CCM`.
- [Transport](./transport.md) describes the upper transport, lower transport and network layers that call the functions documented here.
- [Segmentation](./segmentation.md) describes `SeqZero`, `SeqAuth` and the segment sequence numbers that feed the nonces.
- [IV Update and sequence ownership](./iv_update.md) describes IV Index handling, sequence allocation and replay claims; this document does not repeat it.
- [Storage](./storage.md) describes the persistence layer that holds the keys.
- [Feature checklist](../feature_checklist.md) lists the security features that exist and those that do not.

## Contents

1. [Overview](#overview)
2. [Key hierarchy](#key-hierarchy)
3. [Security toolbox](#security-toolbox)
4. [Nonces](#nonces)
5. [Encryption layers](#encryption-layers)
6. [Where each key is used](#where-each-key-is-used)
7. [ECDH P-256](#ecdh-p-256)
8. [Secure Network Beacon authentication](#secure-network-beacon-authentication)
9. [Replay protection](#replay-protection)
10. [Key storage](#key-storage)
11. [Not implemented](#not-implemented)
12. [Known limitations](#known-limitations)
13. [Important conventions](#important-conventions)

## Overview

Bluetooth Mesh secures every message twice: the upper transport layer authenticates and encrypts Access messages with an application key or a device key, and the network layer authenticates and encrypts the whole network PDU with keys derived from the network key.
The package follows Mesh Protocol 1.1, section 3.9, for a single network key, a single application key at index 0 and per-node device keys.
All primitives are in `CryptoFunctions` in [`ecdh_helper.dart`](../../lib/src/crypto/ecdh_helper.dart), built on `pointycastle`; nonces are built by `NonceBuilder` in [`nonce_builder.dart`](../../lib/src/utils/nonce_builder.dart).

```mermaid
flowchart TB
  App["Access message"] --> UT["UpperTransportLayer: AES-CCM with AppKey or DevKey, TransMIC 4 or 8 bytes"]
  UT --> LT["LowerTransportLayer: segmentation, AKF and AID header bits"]
  LT --> NL["NetworkLayer: AES-CCM with EncryptionKey, NetMIC 4 or 8 bytes, obfuscation with PrivacyKey"]
  NL --> Proxy["Proxy PDU"]
  Beacon["SecureNetworkBeacon: AES-CMAC with BeaconKey"] --> Proxy
  Storage["MeshStorage: NetKey, AppKeys, DevKeys"] --> UT
  Storage --> NL
  Storage --> Beacon
  Crypto["CryptoFunctions, NonceBuilder"] --> UT
  Crypto --> NL
  Crypto --> Beacon
```

| File | Purpose |
|---|---|
| [`ecdh_helper.dart`](../../lib/src/crypto/ecdh_helper.dart) | `ECDHHelper` (key pair, shared secret, provisioning keys) and `CryptoFunctions` (all primitives and key derivation). |
| [`nonce_builder.dart`](../../lib/src/utils/nonce_builder.dart) | `NonceBuilder`: the network, application, device and proxy nonces. |
| [`network_layer.dart`](../../lib/src/transport/network_layer.dart) | Derives NID, EncryptionKey and PrivacyKey; encrypts, obfuscates, deobfuscates and decrypts network PDUs. |
| [`upper_transport_layer.dart`](../../lib/src/transport/upper_transport_layer.dart) | Encrypts and decrypts Access messages; derives the AID. |
| [`secure_network_beacon.dart`](../../lib/src/beacon/secure_network_beacon.dart) | Builds and authenticates Secure Network beacons. |
| [`mesh_storage.dart`](../../lib/src/storage/mesh_storage.dart) | Persists the network key, application keys and device keys. |

## Key hierarchy

```mermaid
flowchart TB
  ECDH["ECDHSecret (provisioning)"] -->|"k1 with ProvisioningSalt and prdk"| DevKey["DevKey (per node)"]
  NetKey["NetKey (16 bytes)"] -->|"k2 with P = 0x00"| K2["33 bytes"]
  K2 --> NID["NID (7 bits)"]
  K2 --> Enc["EncryptionKey (16 bytes)"]
  K2 --> Priv["PrivacyKey (16 bytes)"]
  NetKey -->|"k3"| NetId["Network ID (8 bytes)"]
  NetKey -->|"k1 with salt s1 of nkbk and P id128 || 0x01"| BeaconKey["BeaconKey (16 bytes)"]
  AppKey["AppKey (16 bytes, index 0)"] -->|"k4"| AID["AID (6 bits)"]
  NetKey -.->|"not implemented"| IdKey["IdentityKey"]
  NetKey -.->|"not implemented"| PBK["PrivateBeaconKey"]
```

| Key | Size | Origin | Derived or used by |
|---|---|---|---|
| NetKey | 16 bytes | `ECDHHelper.generateNetworkKey`, random, created once in `MeshNetworkManager.initialize` | `k2`, `k3`, `k1` for the beacon key; delivered to nodes in the Provisioning Data |
| EncryptionKey | 16 bytes | `k2(NetKey, [0x00])`, bytes `[1, 17)` of the 33-byte result | Network layer AES-CCM |
| PrivacyKey | 16 bytes | `k2(NetKey, [0x00])`, last 16 bytes | Network layer obfuscation (`aesEcb`) |
| NID | 7 bits | `k2(NetKey, [0x00])`, first byte masked with `0x7F` by the network layer | Network PDU header, quick key match on receive |
| Network ID | 8 bytes | `k3(NetKey)` | Secure Network beacon |
| BeaconKey | 16 bytes | `k1(NetKey, s1("nkbk"), "id128" \|\| 0x01)` | Secure Network beacon authentication value |
| AppKey | 16 bytes | `ECDHHelper.generateAppKey`, random, index 0 created once in `MeshNetworkManager.initialize` | Upper transport AES-CCM for application messages |
| AID | 6 bits | `k4(AppKey)` | Lower transport header, derived at send time |
| DevKey | 16 bytes | `k1(ECDHSecret, ProvisioningSalt, "prdk")` during provisioning | Upper transport AES-CCM for configuration messages |

The initial NetKey and AppKey are created together, only when no network key is stored yet.
The package acts as the Provisioner and the configuration client, so it holds a DevKey for every node it provisioned and none for itself.

## Security toolbox

All functions are static members of `CryptoFunctions`; byte lists are `List<int>` and results are `List<int>` unless stated otherwise.

| Function | Signature | Description |
|---|---|---|
| `aesCmac` | `List<int> aesCmac(List<int> key, List<int> data)` | AES-CMAC with a 128-bit key, 16-byte result. |
| `aesEcb` | `List<int> aesEcb(List<int> key, List<int> data)` | Single-block AES-ECB encryption (`e` in the spec), used for the privacy value; `data` must be one 16-byte block. |
| `hmacSha256` | `List<int> hmacSha256(List<int> key, List<int> data)` | HMAC-SHA-256 (section 3.9.2.4), 32-byte result. |
| `aesCcmEncrypt` | `List<int> aesCcmEncrypt(List<int> key, List<int> nonce, List<int> data, {int micSize = 8})` | AES-CCM with an empty additional-data field; returns ciphertext followed by the MIC. Requires a 16-byte key and a 13-byte nonce. |
| `aesCcmDecrypt` | `List<int> aesCcmDecrypt(List<int> key, List<int> nonce, List<int> encryptedData, {int micSize = 8})` | Inverse; throws if the MIC does not verify. |
| `s1` | `List<int> s1(List<int> data)` | `AES-CMAC` with an all-zero key (section 3.9.2.5). |
| `k1` | `List<int> k1(List<int> n, List<int> salt, List<int> p)` | `T = AES-CMAC(salt, n)`, result `AES-CMAC(T, p)` (section 3.9.2.7). |
| `s2` | `List<int> s2(List<int> data)` | HMAC-SHA-256 with a 32-byte all-zero key (section 3.9.2.6). |
| `k5` | `List<int> k5(List<int> n, List<int> salt, List<int> p)` | `T = HMAC-SHA-256(salt, n)`, result `HMAC-SHA-256(T, p)`, 32 bytes (section 3.9.2.11). |
| `k2` | `List<int> k2(List<int> n, List<int> p)` | Returns 33 bytes, the low 263 bits of `T1 \|\| T2 \|\| T3` with `salt = s1("smk2")` (section 3.9.2.8). |
| `k3` | `List<int> k3(List<int> n)` | 8 bytes, `AES-CMAC(T, "id64" \|\| 0x01)` with `salt = s1("smk3")` (section 3.9.2.9). |
| `k4` | `int k4(List<int> n)` | 6-bit value, `AES-CMAC(T, "id6" \|\| 0x01) & 0x3F` with `salt = s1("smk4")` (section 3.9.2.10). |
| `securityMaterialFromNetworkKey` | `({nid, encryptionKey, privacyKey}) securityMaterialFromNetworkKey(List<int> networkKey)` | Calls `k2(networkKey, [0x00])` and splits the 33 bytes into NID (first byte), EncryptionKey and PrivacyKey. |

`CryptoFunctions` also has `friendshipSecurityMaterialFromNetworkKey` (`P = 0x01 || LPNAddress || FriendAddress || LPNCounter || FriendCounter`) and `directedSecurityMaterialFromNetworkKey` (`P = 0x02`), which are defined but not called by any transport code.
`networkIdFromKey` is an instance method wrapper around `k3` with no callers.

`k2` returns the 33-byte slice of `T1 || T2 || T3` without clearing the top bit of the first byte, although the modulus is `2^263`; the network layer masks the NID with `0x7F` itself, so any new caller of `k2` or `securityMaterialFromNetworkKey` must do the same.

## Nonces

`NonceBuilder` creates 13-byte nonces (section 3.9.5).
All multi-byte fields are big-endian.

| Nonce | Type byte | Used by |
|---|---|---|
| Network | `0x00` | Network PDUs for Network PDU proxy type |
| Application | `0x01` | Access messages with AKF = 1 |
| Device | `0x02` | Access messages with AKF = 0 |
| Proxy | `0x03` | Proxy configuration PDUs |

Layouts, offsets in bytes:

| Offset | Size | Network | Application | Device | Proxy |
|---|---|---|---|---|---|
| 0 | 1 | Nonce Type `0x00` | Nonce Type `0x01` | Nonce Type `0x02` | Nonce Type `0x03` |
| 1 | 1 | CTL (bit 7) and TTL (bits 6 to 0) | ASZMIC (bit 7) and 7 pad bits | ASZMIC (bit 7) and 7 pad bits | Pad `0x00` |
| 2 | 3 | SEQ | SEQ | SEQ | SEQ |
| 5 | 2 | SRC | SRC | SRC | SRC |
| 7 | 2 | Pad `0x0000` | DST | DST | Pad `0x0000` |
| 9 | 4 | IV Index | IV Index | IV Index | IV Index |

Inputs:

- SEQ for the network nonce is the SEQ of the individual Network PDU.
  For the application and device nonces it is the SEQ the upper transport layer allocated for the message, which the network layer reuses for segment 0 and the lower transport layer uses to derive `SeqZero`.
- The IV Index on transmit is the epoch retained for the message by `IvUpdateManager.retainTransmission`; on receive it is chosen by `IvUpdateManager.getIvIndexForReception` from the IVI bit (see [IV Update and sequence ownership](./iv_update.md)).
- ASZMIC is `0` for every message the package transmits and is taken from the segment header on receive.
- The nonce builders `assert` field lengths; with assertions disabled a wrongly sized input produces a wrong nonce and the later AES-CCM call fails only through its own 13-byte length check.

The Proxy solicitation nonce (type `0x04`) is not implemented.

## Encryption layers

```mermaid
sequenceDiagram
  participant A as Access layer
  participant U as UpperTransportLayer
  participant L as LowerTransportLayer
  participant N as NetworkLayer
  participant P as Proxy bearer

  A->>U: Access PDU, AKF, key selection
  Note over U: app nonce or device nonce, AES-CCM with AppKey or DevKey
  U->>L: EncAccessMessage || TransMIC
  Note over L: segment if needed, add SEG, AKF, AID header
  L->>N: Lower Transport PDU per segment
  Note over N: network nonce, AES-CCM over DST || TransportPDU with EncryptionKey, NetMIC
  Note over N: PECB from PrivacyKey, XOR into CTL, TTL, SEQ, SRC
  N->>P: IVI/NID || obfuscated header || EncDST || EncTransportPDU || NetMIC
```

### TX path

1. `UpperTransportLayer.createUpperTransportPdu` allocates SEQ, stores the retained IV Index on the message and chooses the key from the AKF.
   With AKF = 1 it derives `AID = k4(applicationKey)` and builds the application nonce; with AKF = 0 it loads the DevKey of the destination from storage and builds the device nonce, throwing if none is stored.
2. The access payload is encrypted with AES-CCM; the TransMIC is appended.
3. The lower transport layer segments the upper transport PDU and writes AKF and AID into the header.
4. `NetworkLayer.wrap` builds the network nonce (or the proxy nonce for proxy configuration PDUs), encrypts `DST || TransportPDU` with the EncryptionKey and splits off the NetMIC.
5. The privacy plaintext is `0x00 0x00 0x00 0x00 0x00 || IV Index || first 7 bytes of (EncDST || EncTransportPDU || NetMIC)`, 16 bytes.
6. `aesEcb(PrivacyKey, privacyPlaintext)` gives the PECB; the first six bytes are XORed into `CTL||TTL`, `SEQ` and `SRC`.
7. The PDU is `IVI(1 bit) || NID(7 bits)`, the obfuscated six bytes, `EncDST || EncTransportPDU` and the NetMIC.

Transport Control messages are not encrypted by the upper transport layer; they are only protected by the network layer.
Each retransmitted segment gets a new SEQ and is therefore re-encrypted with a new network nonce (`createRetransmitNetworkLayerPdu`).

### RX path

1. `NetworkLayer.unwrap` splits the IVI bit, asks `getIvIndexForReception` for the matching IV Index and drops the PDU if there is none.
2. A NID that differs from the derived NID is dropped.
3. The same privacy plaintext is rebuilt from the IV Index and the first seven encrypted bytes, and the PECB is XORed back to recover CTL, TTL, SEQ and SRC.
4. The NetMIC size follows from the recovered CTL (4 for access, 8 for control).
5. AES-CCM decryption with the EncryptionKey verifies the NetMIC; any failure is logged and the PDU is discarded.
6. `processNetworkPdu` drops PDUs whose SRC equals the provisioner's own unicast address.
7. After lower transport reassembly, `UpperTransportLayer.processUpperTransportPdu` decrypts Access messages: AKF = 1 uses the application key stored at index 0, AKF = 0 uses the DevKey stored for the SRC.
   The MIC size is 8 bytes when the segment header carried ASZMIC = 1 and 4 bytes otherwise; a failed decryption discards the message.

### MIC sizes

| MIC | Size | Rule in code |
|---|---|---|
| NetMIC | 32 bits for CTL = 0, 64 bits for CTL = 1 | `netMicSize = ctl == 0 ? 4 : 8` in `NetworkLayer`. |
| TransMIC, unsegmented access | 32 bits | Always `UpperTransportLayer.minimumTransmicLength`. |
| TransMIC, segmented access, transmit | 32 bits | The upper transport layer always sets `aszmic = 0`, so the 64-bit size is never chosen. |
| TransMIC, segmented access, receive | 32 or 64 bits | Selected by the ASZMIC bit of the received segment. |

## Where each key is used

| Key | TX path | RX path |
|---|---|---|
| EncryptionKey | `NetworkLayer.wrap`: AES-CCM encryption | `NetworkLayer.unwrap`: AES-CCM decryption |
| PrivacyKey | `NetworkLayer.wrap`: PECB for obfuscation | `NetworkLayer.unwrap`: PECB for deobfuscation |
| NID | `NetworkLayer.wrap`: header byte | `NetworkLayer.unwrap`: quick match, mismatch drops the PDU |
| AppKey (index 0) | `UpperTransportLayer.createUpperTransportPdu`, attached to the message by `ProxyConnectionManager` | `processUpperTransportPdu`, read from storage |
| AID | Derived from the AppKey and written into the lower transport header | Parsed from the header but not compared with the stored key |
| DevKey | Looked up by destination address | Looked up by source address |
| NetKey | `NetworkLayer` initialization, `MeshTransport.sendMeshBeacon` | `NetworkLayer` initialization, `MeshTransport._handleMeshBeacon` |
| BeaconKey, Network ID | `SecureNetworkBeacon.create` | `SecureNetworkBeacon.authenticate` |

`NetworkLayer` derives and caches NID, EncryptionKey and PrivacyKey once, on first use, from the stored network key; a transport instance never re-derives them.

## ECDH P-256

`ECDHHelper` is a process-wide singleton (`ECDHHelper.instance()`); `newInstance()` discards it and creates a fresh one, which the tests use.

| Method | Description |
|---|---|
| `generateKeys` | Generates a P-256 (`prime256v1`) key pair with an `ECKeyGenerator` driven by a `FortunaRandom` seeded once from `Random.secure()`; stores the public key as 64 bytes, X then Y. |
| `provisionerPublicKey` | The stored 64-byte public key; throws if none was generated. |
| `sharedSecret` | Builds the device public point from 64 bytes, runs `ECDHBasicAgreement` and returns the 32-byte X coordinate. |
| `generateKeysFromBytes` | `@visibleForTesting`; installs a known key pair and throws `UnimplementedError` in release mode. |
| `generateRandom(int length)` | Static; random bytes from the same `FortunaRandom`. |
| `generateNetworkKey`, `generateAppKey` | Static; 16 random bytes, the latter also returns the AID. |

Provisioning-specific derivations (confirmation, session key, session nonce, device key, data encryption) are described in [Provisioning](./provisioning.md).
`encryptData` and `decryptData` apply `aesCcmEncrypt` and `aesCcmDecrypt` with the 8-byte MIC the provisioning protocol requires.

## Secure Network Beacon authentication

`SecureNetworkBeacon` (section 3.10.3) is 22 bytes: type `0x01`, flags, Network ID, IV Index and an 8-byte authentication value.
`create` computes `Network ID = k3(NetKey)`, `BeaconKey = k1(NetKey, s1("nkbk"), "id128" || 0x01)` and `AuthValue = AES-CMAC(BeaconKey, Flags || NetworkID || IVIndex)[0..7]`.
`authenticate` recomputes both the Network ID and the authentication value from the stored network key and rejects the beacon on any mismatch.
`MeshTransport._handleMeshBeacon` only hands the IV Index and the IV Update flag to `IvUpdateManager.processBeacon` after a successful authentication.
Transmitted beacons always carry the Key Refresh flag `0`; the Key Refresh bit of received beacons is parsed but not acted on.

## Replay protection

Replay protection follows section 3.9.8 and is split between sequence allocation, the IV Index state machine and per-source receive records.
The full design is in [IV Update and sequence ownership](./iv_update.md); the segmentation side (`SeqAuth`) is in [Segmentation](./segmentation.md).
In summary:

- Outgoing SEQ values are allocated by `IvUpdateManager.allocateSequenceNumber`, persisted before use, and never wrap; exhaustion raises an exception.
- Unsegmented messages are checked on receive with `MeshStorage.claimReceivedNetworkSequence`, which compares the 7-byte `IVISeq` (IV Index and SEQ) per source address and persists the claim.
- Segmented messages are checked with the persisted `SeqAuth` floor per source.
- PDUs whose IV Index cannot be resolved from the IVI bit are discarded before decryption.
- MIC verification alone is never treated as freshness evidence.

## Key storage

`MeshStorage` caches keys in memory and writes them to `SharedPreferences` as JSON.
Only the key-related entries are listed here; see [Storage](./storage.md) for the rest.

| Preference key | Content | Written by |
|---|---|---|
| `network_key` | The NetKey as a JSON list of 16 integers | `storeNetworkKey` |
| `app_keys` | JSON map from the key index (as a string) to a list of 16 integers | `storeAppKey` |
| `device_keys` | JSON map from the unicast address as four lowercase hex digits (for example `0002`) to a list of 16 integers | `storeDeviceKey`, `removeDevice` |
| `provisioned_devices` | JSON list of nodes; each node also holds its `deviceKey` as a colon-separated hex string | `storeProvisionedDevice` |

Notes:

- The key helpers (`getNetworkKey`, `getAppKey`, `getDeviceKey`) all load the cache on first use and return the cached values.
- `storeDeviceKey` and the node record are written by `MeshNetworkManager.provisionDeviceWith` after a successful provisioning run; the device key therefore exists in two places that are kept consistent only by that flow.
- `removeDevice` deletes the node, its `device_keys` entry and excludes its addresses from reuse.
- `clear` removes every preference key listed above, resets the cache and increments `networkGeneration`, which invalidates network contexts created for the old keys.
- `getAvailableAppKeys` probes indexes 0 to 9 only.

The values are plain `SharedPreferences` content and are not encrypted by the package; protecting them is the responsibility of the platform and the embedding application.

## Not implemented

Verified against the current source:

- **Key Refresh.** The Key Refresh flag is parsed and can be set when creating a beacon, but no Key Refresh phase state, no old and new key sets and no use of both keys exist; the Provisioning Data never sets the flag.
- **Multiple NetKeys.** Storage holds one network key, `NetworkLayer` derives one set of keys and receive matches a single NID.
  Config `NetKey Add` messages can be built, but the local network context ignores additional keys.
- **Multiple AppKeys on receive and transmit.** Storage is keyed by index, but every code path reads index 0 and the AID of a received message is not compared with the key.
- **Mesh Private beacons and the private proxy functions**, including the PrivateBeaconKey.
- **Node Identity and Network ID matching for proxy advertisements**, including the IdentityKey (`UnprovisionedMeshNode` has an unused `identityKey` field).
- **Friendship and directed security material in the transport.** The derivation helpers exist but nothing calls them.
- **The Proxy solicitation nonce.**
- **64-bit TransMIC on transmit.**
- **Virtual addresses end to end.** `encryptAccessMessageWithVirtualAddress` and `decryptAccessMessageWithVirtualAddress` exist, but the receive path never calls the latter, and the transmit helper has the defect described below.

See the security section of the [feature checklist](../feature_checklist.md).

## Known limitations

- **Label UUID as plaintext.** For virtual destination addresses, section 3.9.7.1 uses the Label UUID as AES-CCM Additional Data.
  `encryptAccessMessageWithVirtualAddress` appends it to the plaintext and passes no additional data, which does not produce the specified ciphertext; no code in the package sets `Message.labelUUID`, so the path is only reached when a caller sets it.
- **Secrets in trace logs of debug builds.** The network layer logs the network key, EncryptionKey and PrivacyKey at trace level when it initializes, and the upper transport layer logs the application key, device key and nonces.
  Provisioning logs the network key and the derived device key.
  Every key goes through `describeSecret` (`../../lib/src/utils/secret_logging.dart`), which writes the bytes in debug builds only.
  Profile and release builds log a placeholder with the length of the key at every log level.
- **Non-constant-time comparison for beacons.** `SecureNetworkBeacon.authenticate` compares the authentication value with an early-exit loop; the provisioning confirmation comparison is constant-time.
- **Unreferenced non-specified helpers.** `NetworkLayer.processPrivateIdentityPdu` compares an `AES-CMAC(PrivacyKey, NID)` prefix with an identity value, and `NetworkLayer.unwrap` has a `usePrivateKey` option that decrypts with the PrivacyKey; neither is called anywhere and neither corresponds to a procedure in the specification.
- **Single derivation per transport.** Keys cached by `NetworkLayer` are not refreshed when the network key in storage changes; a reset replaces the whole network context instead.
- **Fortuna seeding.** The `FortunaRandom` is seeded once with 32 bytes of `Random.secure()` and never reseeded.
- **Unencrypted key storage.** See [Key storage](#key-storage).
- **Provisioner node device key.** `ProvisionedMeshNode.fromProvisioner` assigns the provisioner node a random device key that is not stored in `device_keys` and is not used for any message; the factory is not called in the package.

## Important conventions

- Never reuse a nonce: a (SEQ, SRC, IV Index) triple must be unique for the lifetime of a key, which is why sequence allocation is persisted before use and retransmitted segments take new sequence numbers.
- Always take the transmit IV Index from the retained transmit epoch, never from the latest observed state.
- The NID returned by `k2` must be masked to seven bits by the caller.
- Derive the AID from the AppKey at send time; do not store it.
- Use `CryptoFunctions` and `NonceBuilder` for every cryptographic operation; do not re-implement a derivation in a layer.
- AES-CCM calls must pass the MIC size explicitly for network and transport use; the default of 8 bytes is only correct for provisioning.
- Decrypt failures on receive are silent discards by design: a MIC failure never raises to the caller.
- Treat the trace logs of a debug build and the `SharedPreferences` backing store as sensitive.
- Log key material through `describeSecret` only, never with `toByteString`.
- New key types (Key Refresh, additional NetKeys) must be added in storage, in the network layer derivation and in the receive NID match together; adding one of the three alone breaks the other two.
