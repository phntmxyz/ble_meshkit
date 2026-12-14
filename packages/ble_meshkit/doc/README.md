# ble_meshkit Documentation

This documentation describes how the `ble_meshkit` package is built and how it works: the layered protocol stack, provisioning, security, messages and models, bearers, persistence and testing.
It covers the package itself and the Bluetooth Mesh Protocol Specification 1.1 behavior it implements.
It does not cover applications built on top of it, vendor models, or any product-specific bearer or workflow.

New to the package?
Read the [architecture overview](./architecture/overview.md) first, then follow its "where to start reading" table.

## Root documents

| Doc | Summary |
|---|---|
| [feature_checklist.md](./feature_checklist.md) | Implementation status against Mesh Profile 1.1 and SIG models, progress per chapter, provisioner scope, node role, partial features, how the numbers are computed |
| [GLOSSARY.md](./GLOSSARY.md) | Mesh vocabulary, NetKey, AppKey, DevKey, IV Index, SEQ, SeqAuth, SeqZero, SAR, proxy, epoch, retained transmission, network generation |

## Architecture

| Doc | Summary |
|---|---|
| [overview.md](./architecture/overview.md) | Layer stack, the libraries of `ble_meshkit` and `ble_meshkit_blue_max`, `lib/src/` map, ownership, TX and RX flow, where to start reading |
| [network_manager.md](./architecture/network_manager.md) | `MeshNetworkManager`, `MeshNetworkContext`, `MeshGroup`, virtual groups, `Provisioner`, `ProvisionedMeshNode`, `NodeFeatures`, `MeshService`, persisted node JSON, network lifecycle |
| [transport.md](./architecture/transport.md) | `MeshTransport`, network, lower and upper transport layers, access layer, PDU formats, retransmission, ack timeout, per-source queue, PDU pacing, SAR timers, shutdown |
| [segmentation.md](./architecture/segmentation.md) | Q&A, SEQ, `SeqZero`, `SeqAuth`, `SegO`, `SegN`, block acknowledgment, reassembly, replay floors, why retransmitted segments get fresh SEQs |
| [iv_update.md](./architecture/iv_update.md) | `IvUpdateManager`, IV Update and recovery procedures, 96 h and 192 h rules, transmit and receive epochs, retained transmissions, `mesh_iv_state`, migration, replay claims |
| [security.md](./architecture/security.md) | Key hierarchy, `s1`, `k1` to `k4`, AES-CMAC, AES-CCM, nonces, obfuscation, NetMIC, TransMIC, ECDH P-256, where each key is used, not implemented parts |
| [provisioning.md](./architecture/provisioning.md) | `ProvisioningManager`, GATT and callback variants, step state machine, Start PDU, OOB authentication, `ProvisioningMethod`, Static/Output/Input OOB, OOB public key, AuthValue, Input Complete, `AlgorithmType`, HMAC-SHA-256 algorithm, confirmation, session key, provisioning data, retries, error cleanup |
| [messages_and_models.md](./architecture/messages_and_models.md) | `Message`, `AccessMessage`, `StatusMessage`, `ConfigMessage`, dispatch by `AccessMessageHandler`, SIG models, vendor messages, how to add a message |
| [proxy_and_bearers.md](./architecture/proxy_and_bearers.md) | Proxy PDU framing, `ProxyConnectionManager`, callback and GATT bearers, proxy filter, write timeout, `MeshService`, how to implement a new bearer |
| [storage.md](./architecture/storage.md) | `MeshStorage`, SharedPreferences keys, node and key records, address allocation, IV and SEQ journal summary, caching, `networkGeneration`, `MockMeshStorage` |
| [testing.md](./architecture/testing.md) | Test directory map, `ble_meshkit_testing`, fake GATT layer, spec sample data, controlled clocks, failure injection, how to run tests |

## Reference

| Doc | Summary |
|---|---|
| [opcodes.md](./reference/opcodes.md) | Config, directed forwarding, SIG model, proxy and transport control opcodes, send builders, parse classes, SIG model IDs, spec checks |

## How the docs relate

```mermaid
flowchart LR
  Overview["overview.md"] --> Transport["transport.md"]
  Overview --> Provisioning["provisioning.md"]
  Overview --> Messages["messages_and_models.md"]
  Overview --> Proxy["proxy_and_bearers.md"]
  Overview --> NetworkManager["network_manager.md"]
  Transport --> Segmentation["segmentation.md"]
  Transport --> IvUpdate["iv_update.md"]
  Transport --> Security["security.md"]
  IvUpdate --> Storage["storage.md"]
  NetworkManager --> Storage
  Messages --> Opcodes["opcodes.md"]
  Overview --> Checklist["feature_checklist.md"]
  Storage --> Testing["testing.md"]
```

## Documentation conventions

- English only, one sentence per line, tables for lookups, mermaid for structure and flows.
- Claims are checked against the source.
  Every architecture doc ends with its known limitations and important conventions.
- When code behavior changes, update the matching doc and the [feature checklist](./feature_checklist.md) in the same change.
- The package follows the specification only.
  Device-specific behavior belongs in the application or in a bearer package, not in these docs.
- The [package README](../README.md) is the short entry point.
  Detailed design lives here.
