# Glossary

The shared vocabulary of the `ble_meshkit` documentation: Bluetooth Mesh terms as the package uses them, and terms that exist only in this package.
Definitions follow the [Bluetooth Mesh Protocol Specification 1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html).

Back to the [documentation index](./README.md).

## Network and addressing

| Term | Meaning |
|---|---|
| **Node** | A provisioned device that is part of a mesh network. |
| **Element** | An addressable part of a node. Each element has its own unicast address. |
| **Provisioner** | The device that adds an unprovisioned device to the network and configures it. `ble_meshkit` implements this role. |
| **Unicast address** | Address of one element, range `0x0001` to `0x7FFF`. |
| **Group address** | Address that several elements subscribe to, range `0xC000` to `0xFEFF`. |
| **Virtual address** | A 16-bit hash of a 128-bit **Label UUID**. Used as a group address that is not limited to the group range. |
| **Subnet** | The part of the network that shares one NetKey. |
| **TTL** | Time To Live. The remaining hop count of a Network PDU. |
| **Composition Data** | The node's description of its elements and models, read with Config Composition Data Get. |

## Keys and security

| Term | Meaning |
|---|---|
| **NetKey** | Network key. Secures the network layer and defines a subnet. |
| **AppKey** | Application key. Secures access messages and is bound to models. |
| **DevKey** | Device key. Unique per node, shared with the provisioner. Secures configuration messages. |
| **AKF / AID** | Application Key Flag and Application Key Identifier. Tell the receiver which key decrypts an access message. |
| **NID** | Network Identifier derived from the NetKey. Lets a receiver pick candidate keys. |
| **MIC** | Message Integrity Check. `NetMIC` protects the Network PDU, `TransMIC` the Upper Transport PDU. |
| **Nonce** | The unique value fed to AES-CCM. The package builds network, application, device and proxy nonces. |
| **Obfuscation** | Hiding CTL, TTL, SEQ and SRC in the Network PDU with the privacy key. |
| **Key Refresh** | The three-phase procedure that replaces a NetKey and its AppKeys. Not implemented, see the [feature checklist](./feature_checklist.md). |
| **IV Index** | 32-bit value shared by the network. Together with SEQ it makes nonces unique and orders replay protection. |
| **IVI** | The least significant bit of the IV Index, carried in the Network PDU. |
| **IV Update** | The procedure that increments the IV Index. See [IV Update](./architecture/iv_update.md). |
| **Replay protection** | Rejecting PDUs whose IV Index and SEQ are not higher than the last accepted ones from the same source. |

## Transport

| Term | Meaning |
|---|---|
| **Network PDU** | The packet that travels over a bearer. Carries SRC, DST, TTL, SEQ and an encrypted transport PDU. |
| **Lower Transport PDU** | Segmented or unsegmented piece of an upper transport PDU, or a transport control message. |
| **Upper Transport PDU** | An encrypted access message or a control message before segmentation. |
| **Access message** | A model-level message with an opcode and parameters. |
| **SEQ** | 24-bit sequence number of a node, increased for every Network PDU it originates. |
| **SeqAuth** | The IV Index and SEQ of the first segment of a segmented message. Identifies the message for replay protection. |
| **SeqZero** | The least significant 13 bits of `SeqAuth`, carried in every segment. |
| **SegO / SegN** | Segment offset and index of the last segment. |
| **SAR** | Segmentation and reassembly. The package uses the term for lower transport SAR and for proxy PDU SAR. |
| **Block acknowledgment** | Control message with a bit mask that tells the sender which segments arrived. |
| **Heartbeat** | Control message a node publishes periodically to show it is alive and to report its features. |

## Foundation models and messages

| Term | Meaning |
|---|---|
| **Model** | A set of states and messages. Identified by a SIG model ID or a vendor model ID with a company ID. |
| **Config Client** | The model through which a provisioner configures a node. The package builds `ConfigMessage` objects for it. |
| **Status message** | A response to a Get or Set message. Parsed into `StatusMessage` subclasses. |
| **Publish / Subscribe** | A model publishes to an address and receives messages sent to the addresses it subscribes to. |
| **Model binding** | Linking an AppKey to a model so the model can use that key. |
| **Opcode** | One, two or three octets at the start of an access message that identify the message. |

## Provisioning and proxy

| Term | Meaning |
|---|---|
| **Provisioning** | The protocol that turns an unprovisioned device into a node. |
| **PB-GATT** | Provisioning over the Mesh Provisioning GATT service (`0x1827`). |
| **Mesh Proxy Service** | GATT service (`0x1828`) through which a client reaches the mesh over one connection. |
| **Proxy PDU** | The envelope for Network PDUs, beacons, proxy configuration messages and provisioning PDUs on a GATT connection. |
| **Proxy filter** | The accept list or reject list that decides which addresses a proxy forwards to its client. |
| **Secure Network Beacon** | Authenticated beacon carrying the IV Index and the IV Update and Key Refresh flags. |
| **Bearer** | The layer that moves bytes between devices. The package exchanges bytes with a bearer through callbacks. |

## Package terms

| Term | Meaning |
|---|---|
| **Network context** | `MeshNetworkContext`. Owns the shared IV coordinator and the live proxy transports of one network. |
| **Epoch** | The IV Index used with SEQ for a transmission or reception. |
| **Retained transmission** | A handle that pins the transmit epoch while a message is being prepared, written or acknowledged. |
| **Network generation** | In-memory counter that changes when the stored network is cleared. Guards against late writes from an old network. |
| **Callback bearer** | A bearer supplied by the caller through callback interfaces instead of a BLE library. |
