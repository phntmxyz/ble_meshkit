# Opcode reference

Lookup tables for every message opcode defined in `ble_meshkit`, whether the package can send it, and whether it parses the response, plus the SIG Model IDs known to `SigModelParser`.

## Related documents

- [Messages and models](../architecture/messages_and_models.md): class hierarchy, message construction and dispatch that these tables summarize.
- [Transport](../architecture/transport.md): how built messages are encrypted, segmented and sent.
- [Proxy and bearers](../architecture/proxy_and_bearers.md): the Proxy Configuration PDU path used by the proxy filter messages.
- [Feature checklist](../feature_checklist.md): implementation status against Mesh Profile 1.1 chapters.

## Contents

1. [How to read the tables](#1-how-to-read-the-tables)
2. [Configuration messages](#2-configuration-messages)
3. [Directed Forwarding messages](#3-directed-forwarding-messages)
4. [SIG model messages](#4-sig-model-messages)
5. [Proxy Configuration messages](#5-proxy-configuration-messages)
6. [Transport control opcodes](#6-transport-control-opcodes)
7. [Vendor opcodes](#7-vendor-opcodes)
8. [SIG Model IDs](#8-sig-model-ids)
9. [Verification status](#9-verification-status)
10. [Known limitations](#10-known-limitations)
11. [Important conventions](#11-important-conventions)

## 1. How to read the tables

An **opcode** identifies the operation inside an access message, for example Get, Set or Status.
A **Model ID** identifies which model a node supports and is not an opcode, see [Messages and models](../architecture/messages_and_models.md#model-ids-versus-opcodes).
The first octet of an opcode selects its length: `0xxxxxxx` is one octet, `10xxxxxx` is two octets and `11xxxxxx` is three octets (Mesh Protocol 1.1, Section 3.7.2.1, Table 3.62).
Opcodes in this document are written as the integer the package stores, so a two-octet opcode such as `0x8003` goes on the wire as the octets `80 03`.

| Column | Meaning |
|---|---|
| Name | Human-readable name derived from the constant, not necessarily the exact specification title |
| Constant | Name of the constant in the opcode class |
| Opcode | Value of the constant in hex |
| Defined in | Source file that declares the constant |
| Send builder | `yes` if a factory or class builds this message for sending, with its name, otherwise `no` |
| Status/parse class | `yes` if `AccessMessageHandler` or `ProxyConfigurationMessageHandler` has a `case` for this opcode and returns a parsed class, otherwise `no` |

The `no` entries are not errors.
A Status opcode normally has no send builder, and a Get/Set opcode normally has no parse class, because the package acts as a Configuration Client.
The tables were generated from the source files by a script that reads the constants, the factory bodies and the `case` labels of both handlers, so a `yes` always means the code references the constant.

## 2. Configuration messages

Defined by `ConfigMessageOpcodes`.
74 opcodes, 49 with a send builder, 24 with a parse class.
`ConfigMessage.custom` builds any opcode and is not listed per row.
Configuration messages are encrypted with the device key of the destination node (Mesh Protocol 1.1, Section 4.3.2).
The SAR Transmitter rows belong to the SAR Configuration messages (Section 4.3.8).

| Name | Constant | Opcode | Defined in | Send builder | Status/parse class |
|---|---|---|---|---|---|
| AppKey Add | `configAppkeyAdd` | `0x00` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.appKeyAdd` | no |
| AppKey Update | `configAppkeyUpdate` | `0x01` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.appKeyUpdate` | no |
| Composition Data Status | `configCompositionDataStatus` | `0x02` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.compositionDataStatus` | yes: `ConfigCompositionDataStatusMessage` |
| Model Publication Set | `configModelPublicationSet` | `0x03` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelPublicationSet` | no |
| Heartbeat Publication Status | `configHeartbeatPublicationStatus` | `0x06` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigHeartbeatPublicationStatusMessage` |
| AppKey Delete | `configAppkeyDelete` | `0x8000` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.appKeyDelete` | no |
| AppKey Get | `configAppkeyGet` | `0x8001` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.appKeyGet` | no |
| AppKey List | `configAppkeyList` | `0x8002` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigAppKeyListStatusMessage` |
| AppKey Status | `configAppkeyStatus` | `0x8003` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigAppKeyStatusMessage` |
| Composition Data Get | `configCompositionDataGet` | `0x8008` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.compositionDataGet` | no |
| Beacon Get | `configBeaconGet` | `0x8009` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.beaconGet` | no |
| Beacon Set | `configBeaconSet` | `0x800A` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.beaconSet` | no |
| Beacon Status | `configBeaconStatus` | `0x800B` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigBeaconStatusMessage` |
| Default TTL Get | `configDefaultTtlGet` | `0x800C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.defaultTtlGet` | no |
| Default TTL Set | `configDefaultTtlSet` | `0x800D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.defaultTtlSet` | no |
| Default TTL Status | `configDefaultTtlStatus` | `0x800E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigDefaultTtlStatusMessage` |
| Friend Get | `configFriendGet` | `0x800F` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.friendGet` | no |
| Friend Set | `configFriendSet` | `0x8010` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.friendSet` | no |
| Friend Status | `configFriendStatus` | `0x8011` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigFriendStatusMessage` |
| GATT Proxy Get | `configGattProxyGet` | `0x8012` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.gattProxyGet` | no |
| GATT Proxy Set | `configGattProxySet` | `0x8013` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.gattProxySet` | no |
| GATT Proxy Status | `configGattProxyStatus` | `0x8014` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigGattProxyStatusMessage` |
| Key Refresh Phase Get | `configKeyRefreshPhaseGet` | `0x8015` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.keyRefreshPhaseGet` | no |
| Key Refresh Phase Set | `configKeyRefreshPhaseSet` | `0x8016` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.keyRefreshPhaseSet` | no |
| Key Refresh Phase Status | `configKeyRefreshPhaseStatus` | `0x8017` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigKeyRefreshPhaseStatusMessage` |
| Model Publication Get | `configModelPublicationGet` | `0x8018` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelPublicationGet` | no |
| Model Publication Status | `configModelPublicationStatus` | `0x8019` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigModelPublicationStatusMessage` |
| Model Publication Virtual Address Set | `configModelPublicationVirtualAddressSet` | `0x801A` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelPublicationVirtualAddressSet` | no |
| Model Subscription Add | `configModelSubscriptionAdd` | `0x801B` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionAdd` | no |
| Model Subscription Delete | `configModelSubscriptionDelete` | `0x801C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionDelete` | no |
| Model Subscription Delete All | `configModelSubscriptionDeleteAll` | `0x801D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionDeleteAll` | no |
| Model Subscription Overwrite | `configModelSubscriptionOverwrite` | `0x801E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionOverwrite` | no |
| Model Subscription Status | `configModelSubscriptionStatus` | `0x801F` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigModelSubscriptionStatusMessage` |
| Model Subscription Virtual Address Add | `configModelSubscriptionVirtualAddressAdd` | `0x8020` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionVirtualAddressAdd` | no |
| Model Subscription Virtual Address Delete | `configModelSubscriptionVirtualAddressDelete` | `0x8021` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionVirtualAddressDelete` | no |
| Model Subscription Virtual Address Overwrite | `configModelSubscriptionVirtualAddressOverwrite` | `0x8022` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelSubscriptionVirtualAddressOverwrite` | no |
| Network Transmit Get | `configNetworkTransmitGet` | `0x8023` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.networkTransmitGet` | no |
| Network Transmit Set | `configNetworkTransmitSet` | `0x8024` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.networkTransmitSet` | no |
| Network Transmit Status | `configNetworkTransmitStatus` | `0x8025` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigNetworkTransmitStatusMessage` |
| Relay Get | `configRelayGet` | `0x8026` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.relayGet` | no |
| Relay Set | `configRelaySet` | `0x8027` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.relaySet` | no |
| Relay Status | `configRelayStatus` | `0x8028` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigRelayStatusMessage` |
| SIG Model Subscription Get | `configSigModelSubscriptionGet` | `0x8029` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.sigModelSubscriptionGet` | no |
| SIG Model Subscription List | `configSigModelSubscriptionList` | `0x802A` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigSigModelSubscriptionListMessage` |
| Vendor Model Subscription Get | `configVendorModelSubscriptionGet` | `0x802B` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.vendorModelSubscriptionGet` | no |
| Vendor Model Subscription List | `configVendorModelSubscriptionList` | `0x802C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigVendorModelSubscriptionListMessage` |
| Low Power Node PollTimeout Get | `configLowPowerNodePollTimeoutGet` | `0x802D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.lowPowerNodePollTimeoutGet` | no |
| Low Power Node PollTimeout Status | `configLowPowerNodePollTimeoutStatus` | `0x802E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigLowPowerNodePollTimeoutStatusMessage` |
| Heartbeat Publication Get | `configHeartbeatPublicationGet` | `0x8038` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.heartbeatPublicationGet` | no |
| Heartbeat Publication Set | `configHeartbeatPublicationSet` | `0x8039` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.heartbeatPublicationSet` | no |
| Heartbeat Subscription Get | `configHeartbeatSubscriptionGet` | `0x803A` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.heartbeatSubscriptionGet` | no |
| Heartbeat Subscription Set | `configHeartbeatSubscriptionSet` | `0x803B` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.heartbeatSubscriptionSet` | no |
| Heartbeat Subscription Status | `configHeartbeatSubscriptionStatus` | `0x803C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigHeartbeatSubscriptionStatusMessage` |
| Model App Bind | `configModelAppBind` | `0x803D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelAppBind` | no |
| Model App Status | `configModelAppStatus` | `0x803E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigModelAppStatusMessage` |
| Model App Unbind | `configModelAppUnbind` | `0x803F` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.modelAppUnbind` | no |
| NetKey Add | `configNetKeyAdd` | `0x8040` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.netKeyAdd` | no |
| NetKey Delete | `configNetKeyDelete` | `0x8041` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.netKeyDelete` | no |
| NetKey Get | `configNetKeyGet` | `0x8042` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.netKeyGet` | no |
| NetKey List | `configNetKeyList` | `0x8043` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | no |
| NetKey Status | `configNetKeyStatus` | `0x8044` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigNetKeyStatusMessage` |
| NetKey Update | `configNetKeyUpdate` | `0x8045` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.netKeyUpdate` | no |
| Node Identity Get | `configNodeIdentityGet` | `0x8046` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.nodeIdentityGet` | no |
| Node Identity Set | `configNodeIdentitySet` | `0x8047` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.nodeIdentitySet` | no |
| Node Identity Status | `configNodeIdentityStatus` | `0x8048` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigNodeIdentityStatusMessage` |
| Node Reset | `configNodeReset` | `0x8049` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.nodeReset` | no |
| Node Reset Status | `configNodeResetStatus` | `0x804A` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigNodeResetStatusMessage` |
| SIG Model App Get | `configSigModelAppGet` | `0x804B` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.sigModelAppGet` | no |
| SIG Model App List | `configSigModelAppList` | `0x804C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigSigModelAppListMessage` |
| Vendor Model App Get | `configVendorModelAppGet` | `0x804D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.vendorModelAppGet` | no |
| Vendor Model App List | `configVendorModelAppList` | `0x804E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `ConfigVendorModelAppListMessage` |
| SAR Transmitter Get | `sarTransmitterGet` | `0x806C` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | no |
| SAR Transmitter Set | `sarTransmitterSet` | `0x806D` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | yes: `ConfigMessage.sarTransmitterSet` | no |
| SAR Transmitter Status | `sarTransmitterStatus` | `0x806E` | [`config_message_opcodes.dart`](../../lib/src/opcodes/config_message_opcodes.dart) | no | yes: `SarTransmitterStatusMessage` |

## 3. Directed Forwarding messages

Defined by `DirectedForwardingOpcodes` (Mesh Protocol 1.1, Section 4.3.5).
3 opcodes, 2 with a send builder, 1 with a parse class.
The builders are `ConfigMessage` factories, so these messages use the device key as well.

| Name | Constant | Opcode | Defined in | Send builder | Status/parse class |
|---|---|---|---|---|---|
| Directed Forwarding Control Get | `directedForwardingControlGet` | `0x807B` | [`directed_forwarding_opcodes.dart`](../../lib/src/opcodes/directed_forwarding_opcodes.dart) | yes: `ConfigMessage.directedForwardingControlGet` | no |
| Directed Forwarding Control Set | `directedForwardingControlSet` | `0x807C` | [`directed_forwarding_opcodes.dart`](../../lib/src/opcodes/directed_forwarding_opcodes.dart) | yes: `ConfigMessage.directedForwardingControlSet` | no |
| Directed Forwarding Control Status | `directedForwardingControlStatus` | `0x807D` | [`directed_forwarding_opcodes.dart`](../../lib/src/opcodes/directed_forwarding_opcodes.dart) | no | yes: `DirectedForwardingControlStatusMessage` |

## 4. SIG model messages

Defined by `SigMessageOpcodes`.
20 opcodes, 14 with a send builder, 6 with a parse class.
Every model message is built as its own `AccessMessage` subclass, the Set and Set Unacknowledged variants are separate classes with separate opcodes.
All of them use `akf = 1`, so they are encrypted with an application key.

| Name | Constant | Opcode | Defined in | Send builder | Status/parse class |
|---|---|---|---|---|---|
| Generic On Off Set | `genericOnOffSet` | `0x8202` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `GenericOnOffMessage` | no |
| Generic On Off Set Unacknowledged | `genericOnOffSetUnack` | `0x8203` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `GenericOnOffSetUnackMessage` | no |
| Generic On Off Status | `genericOnOffStatus` | `0x8204` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `GenericOnOffStatusMessage` |
| Generic Level Set | `genericLevelSet` | `0x8206` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `GenericLevelSetMessage` | no |
| Generic Level Set Unacknowledged | `genericLevelSetUnack` | `0x8207` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `GenericLevelSetUnackMessage` | no |
| Generic Level Status | `genericLevelStatus` | `0x8208` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `GenericLevelStatusMessage` |
| Light Lightness Set | `lightLightnessSet` | `0x824C` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightLightnessSetMessage` | no |
| Light Lightness Set Unacknowledged | `lightLightnessSetUnack` | `0x824D` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightLightnessSetUnackMessage` | no |
| Light Lightness Status | `lightLightnessStatus` | `0x824E` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `LightLightnessStatusMessage` |
| Light CTL Set | `lightCtlSet` | `0x825E` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightCtlSetMessage` | no |
| Light CTL Set Unacknowledged | `lightCtlSetUnack` | `0x825F` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightCtlSetUnackMessage` | no |
| Light CTL Status | `lightCtlStatus` | `0x8260` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `LightCtlStatusMessage` |
| Light CTL Temperature Set | `lightCtlTemperatureSet` | `0x8264` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightCtlTemperatureSetMessage` | no |
| Light CTL Temperature Set Unacknowledged | `lightCtlTemperatureSetUnack` | `0x8265` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightCtlTemperatureSetUnackMessage` | no |
| Light CTL Temperature Status | `lightCtlTemperatureStatus` | `0x8266` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `LightCtlTemperatureStatusMessage` |
| Light HSL Set | `lightHslSet` | `0x8276` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightHslSetMessage` | no |
| Light HSL Set Unacknowledged | `lightHslSetUnack` | `0x8277` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `LightHslSetUnackMessage` | no |
| Light HSL Status | `lightHslStatus` | `0x8278` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | no | yes: `LightHslStatusMessage` |
| Scene Recall | `sceneRecall` | `0x8242` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `SceneRecallMessage` | no |
| Scene Recall Unacknowledged | `sceneRecallUnack` | `0x8243` | [`sig_messages.dart`](../../lib/src/models/sig_messages.dart) | yes: `SceneRecallUnackMessage` | no |

## 5. Proxy Configuration messages

Defined by `ProxyConfigMessageOpcodes` (Mesh Protocol 1.1, Section 6.6, Table 6.5).
6 opcodes, 3 with a send builder, 2 with a parse class.
These are one-octet control opcodes carried in a Proxy Configuration PDU (PDU type `0x02`) and are encrypted with the network key only.
Received request opcodes are not status messages, so `ProxyConfigurationMessageHandler` logs them at info level and returns `null`.

| Name | Constant | Opcode | Defined in | Send builder | Status/parse class |
|---|---|---|---|---|---|
| Set Filter Type | `setFilterType` | `0x00` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | yes: `ProxyConfigMessage.setFilterType` | no (logged and ignored) |
| Add Address | `addAddress` | `0x01` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | yes: `ProxyConfigMessage.addAddress` | no (logged and ignored) |
| Remove Address | `removeAddress` | `0x02` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | yes: `ProxyConfigMessage.removeAddress` | no (logged and ignored) |
| Filter Status | `filterStatus` | `0x03` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | no | yes: `ProxyFilterStatusMessage` |
| Directed Proxy Capabilities Status | `directedProxyCapabilitiesStatus` | `0x04` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | no | yes: `DirectedProxyCapabilitiesStatusMessage` |
| Directed Proxy Control | `directedProxyControl` | `0x05` | [`proxy_config_message_opcodes.dart`](../../lib/src/opcodes/proxy_config_message_opcodes.dart) | no | no (logged and ignored) |

## 6. Transport control opcodes

Defined by `TransportLayerOpcodes`.
These are opcodes of Lower Transport and Upper Transport control messages (CTL = 1), not access opcodes.
They have no send builder in the table sense: the Segment Acknowledgment is built by `ControlMessage.blockAcknowledgment` and the heartbeat is only parsed by `HeartbeatMessage.parseFromReceived`.

| Name | Constant | Opcode | Defined in | Send builder | Status/parse class |
|---|---|---|---|---|---|
| SAR Ack Opcode | `sarAckOpcode` | `0x00` | [`transport_layer_opcodes.dart`](../../lib/src/opcodes/transport_layer_opcodes.dart) | no | no |
| Heartbeat Opcode | `heartbeatOpcode` | `0x0A` | [`transport_layer_opcodes.dart`](../../lib/src/opcodes/transport_layer_opcodes.dart) | no | no |

## 7. Vendor opcodes

Vendor opcodes are three octets: `11xxxxxx` followed by the 16-bit Company Identifier in little-endian order.
They have no constants.
`CustomAccessMessage.vendor` builds them from a company ID and a 6-bit vendor opcode, and `AccessMessageHandler` routes every received three-octet opcode to `VendorAccessStatusMessage`.

| Item | Value |
|---|---|
| First octet | `0xC0` OR-ed with `vendorOpcode`, with `vendorOpcode` in `0x00..0x3F` |
| Second octet | Company ID, low byte |
| Third octet | Company ID, high byte |
| Stored `opcode` integer | `firstOctet` shifted left by 16, plus `companyIdLow` shifted left by 8, plus `companyIdHigh` |
| Send builder | `yes: CustomAccessMessage.vendor`, `ProxyConnectionManager.sendVendorMessage` |
| Status/parse class | `yes: VendorAccessStatusMessage` |

## 8. SIG Model IDs

Defined by `SigModelParser` in [`sig_model_parser.dart`](../../lib/src/models/sig_model_parser.dart).
80 constants, each resolved to a `NamedSigModel` by `SigModelParser.getSigModel`, other IDs become an `UnknownModel`.
The groups below follow the comments in the source.
The **Device key** column is the result of `SigModelParser.usesDeviceKey`.

### Configuration models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Configuration Server | `configurationServer` | `0x0000` | yes |
| Configuration Client | `configurationClient` | `0x0001` | yes |
| Health Server | `healthServerModel` | `0x0002` | no |
| Health Client | `healthClientModel` | `0x0003` | no |

### Remote provisioning models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Remote Provisioning Server | `remoteProvisioningServer` | `0x0004` | no |
| Remote Provisioning Client | `remoteProvisioningClient` | `0x0005` | no |
| Directed Forwarding Configuration Server | `directedForwardingConfigurationServer` | `0x0006` | yes |
| Directed Forwarding Configuration Client | `directedForwardingConfigurationClient` | `0x0007` | yes |
| Bridge Configuration Server | `bridgeConfigurationServer` | `0x0008` | no |
| Bridge Configuration Client | `bridgeConfigurationClient` | `0x0009` | no |
| Mesh Private Beacon Server | `meshPrivateBeaconServer` | `0x000A` | no |
| Mesh Private Beacon Client | `meshPrivateBeaconClient` | `0x000B` | no |
| On-Demand Private Proxy Server | `onDemandPrivateProxyServer` | `0x000C` | no |
| On-Demand Private Proxy Client | `onDemandPrivateProxyClient` | `0x000D` | no |
| SAR Configuration Server | `sarConfigurationServer` | `0x000E` | no |
| SAR Configuration Client | `sarConfigurationClient` | `0x000F` | no |
| Opcodes Aggregator Server | `opcodesAggregatorServer` | `0x0010` | no |
| Opcodes Aggregator Client | `opcodesAggregatorClient` | `0x0011` | no |
| Large Composition Data Server | `largeCompositionDataServer` | `0x0012` | no |
| Large Composition Data Client | `largeCompositionDataClient` | `0x0013` | no |
| Solicitation PDU RPL Configuration Server | `solicitationPduRplConfigurationServer` | `0x0014` | no |
| Solicitation PDU RPL Configuration Client | `solicitationPduRplConfigurationClient` | `0x0015` | no |

### Generic models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Generic OnOff Server | `genericOnOffServer` | `0x1000` | no |
| Generic OnOff Client | `genericOnOffClient` | `0x1001` | no |
| Generic Level Server | `genericLevelServer` | `0x1002` | no |
| Generic Level Client | `genericLevelClient` | `0x1003` | no |
| Generic Default Transition Time Server | `genericDefaultTransitionTimeServer` | `0x1004` | no |
| Generic Default Transition Time Client | `genericDefaultTransitionTimeClient` | `0x1005` | no |
| Generic Power OnOff Server | `genericPowerOnOffServer` | `0x1006` | no |
| Generic Power OnOff Setup Server | `genericPowerOnOffSetupServer` | `0x1007` | no |
| Generic Power OnOff Client | `genericPowerOnOffClient` | `0x1008` | no |
| Generic Power Level Server | `genericPowerLevelServer` | `0x1009` | no |
| Generic Power Level Setup Server | `genericPowerLevelSetupServer` | `0x100A` | no |
| Generic Power Level Client | `genericPowerLevelClient` | `0x100B` | no |
| Generic Battery Server | `genericBatteryServer` | `0x100C` | no |
| Generic Battery Client | `genericBatteryClient` | `0x100D` | no |
| Generic Location Server | `genericLocationServer` | `0x100E` | no |
| Generic Location Setup Server | `genericLocationSetupServer` | `0x100F` | no |
| Generic Location Client | `genericLocationClient` | `0x1010` | no |
| Generic Admin Property Server | `genericAdminPropertyServer` | `0x1011` | no |
| Generic Manufacturer Property Server | `genericManufacturerPropertyServer` | `0x1012` | no |
| Generic User Property Server | `genericUserPropertyServer` | `0x1013` | no |
| Generic Client Property Server | `genericClientPropertyServer` | `0x1014` | no |
| Generic Property Client | `genericPropertyClient` | `0x1015` | no |

### Sensor models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Sensor Server | `sensorServer` | `0x1100` | no |
| Sensor Setup Server | `sensorSetupServer` | `0x1101` | no |
| Sensor Client | `sensorClient` | `0x1102` | no |

### Time and Scene models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Time Server | `timeServer` | `0x1200` | no |
| Time Setup Server | `timeSetupServer` | `0x1201` | no |
| Time Client | `timeClient` | `0x1202` | no |
| Scene Server | `sceneServer` | `0x1203` | no |
| Scene Setup Server | `sceneSetupServer` | `0x1204` | no |
| Scene Client | `sceneClient` | `0x1205` | no |
| Scheduler Server | `schedulerServer` | `0x1206` | no |
| Scheduler Setup Server | `schedulerSetupServer` | `0x1207` | no |
| Scheduler Client | `schedulerClient` | `0x1208` | no |

### Lighting models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Light Lightness Server | `lightLightnessServer` | `0x1300` | no |
| Light Lightness Setup Server | `lightLightnessSetupServer` | `0x1301` | no |
| Light Lightness Client | `lightLightnessClient` | `0x1302` | no |
| Light CTL Server | `lightCtlServer` | `0x1303` | no |
| Light CTL Setup Server | `lightCtlSetupServer` | `0x1304` | no |
| Light CTL Client | `lightCtlClient` | `0x1305` | no |
| Light CTL Temperature Server | `lightCtlTemperatureServer` | `0x1306` | no |
| Light HSL Server | `lightHslServer` | `0x1307` | no |
| Light HSL Setup Server | `lightHslSetupServer` | `0x1308` | no |
| Light HSL Client | `lightHslClient` | `0x1309` | no |
| Light HSL Hue Server | `lightHslHueServer` | `0x130A` | no |
| Light HSL Saturation Server | `lightHslSaturationServer` | `0x130B` | no |
| Light xyL Server | `lightXylServer` | `0x130C` | no |
| Light xyL Setup Server | `lightXylSetupServer` | `0x130D` | no |
| Light xyL Client | `lightXylClient` | `0x130E` | no |
| Light LC Server | `lightLcServer` | `0x130F` | no |
| Light LC Setup Server | `lightLcSetupServer` | `0x1310` | no |
| Light LC Client | `lightLcClient` | `0x1311` | no |

### BLOB Transfer models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| BLOB Transfer Server | `blobTransferServer` | `0x1400` | no |
| BLOB Transfer Client | `blobTransferClient` | `0x1401` | no |

### Firmware Update models

| Name | Constant | Model ID | Device key |
|---|---|---|---|
| Firmware Update Server | `firmwareUpdateServer` | `0x1402` | no |
| Firmware Update Client | `firmwareUpdateClient` | `0x1403` | no |
| Firmware Distribution Server | `firmwareDistributionServer` | `0x1404` | no |
| Firmware Distribution Client | `firmwareDistributionClient` | `0x1405` | no |

## 9. Verification status

The opcode and Model ID values are not tabulated in the Mesh Protocol 1.1 document, which defers to the Bluetooth Assigned Numbers document.
The following were checked against the local specification PDF.

| Item | Result |
|---|---|
| Opcode formats and the reserved `0x7F` first octet | Matches Table 3.62 |
| `configAppkeyAdd` `0x00` and `configAppkeyStatus` `0x8003` | Match the Section 8 sample data |
| `directedForwardingControlGet` `0x807B`, `directedForwardingControlSet` `0x807C` and `directedForwardingControlStatus` `0x807D` | Match sample data 8.16.11, 8.16.12 and 8.16.13 |
| `sceneRecall` `0x8242`, `sceneRecallUnack` `0x8243` and the Directed Forwarding Configuration Model IDs `0x0006` and `0x0007` | Match the Bluetooth Assigned Numbers |
| All six Proxy Configuration opcodes | Match Table 6.5 |
| `sarAckOpcode` `0x00` | Matches the sample data and Section 3.6.5, which reserves opcode `0x00` for the Segment Acknowledgment |
| `heartbeatOpcode` `0x0A` | Not verifiable, Section 3.6.5 defers transport control opcodes to the Assigned Numbers document |
| Every other Config, SAR, SIG model opcode and Model ID | Not verifiable from the PDF, taken as written in the source |

## 10. Known limitations

- `configNetKeyList` (`0x8043`) has no `case` in `AccessMessageHandler`.
  The parser `ConfigNetKeyListMessage` exists but is not a `StatusMessage` and is never constructed by the handler, so a NetKey List response is dropped with an "Unknown access message opcode" warning.
- `sarTransmitterGet` (`0x806C`) is defined but has no builder, only `ConfigMessage.sarTransmitterSet` exists.
- No SIG model has a Get opcode, so the current state of Generic OnOff, Generic Level, Light Lightness, Light CTL and Light HSL cannot be requested.
- `sceneRecall` and `sceneRecallUnack` have builders, but no Scene Status opcode or class exists, so the response to an acknowledged recall is dropped as an unknown opcode.
- Only the Config and Directed Forwarding Control opcodes plus SAR Transmitter exist from the Mesh 1.1 configuration models.
  The Health, Remote Provisioning, Private Beacon, Bridge Configuration, Large Composition Data, Opcodes Aggregator, SAR Receiver, On-Demand Private Proxy and Solicitation PDU RPL Configuration messages have no opcodes.
- The doc comment of `directedProxyCapabilitiesStatus` in the source says the opcode is sent by a Proxy Client to request capabilities, while Table 6.5 defines `0x04` as DIRECTED_PROXY_CAPABILITIES_STATUS, sent by a server.
  The handler treats it as a status, which is the correct reading.
- `TransportLayerOpcodes` is not exported from `package:ble_meshkit/ble_meshkit.dart`.

## 11. Important conventions

- Add an opcode constant to the opcode class of its group, then add the builder or the parser and the handler `case` together, see [How to add a new message](../architecture/messages_and_models.md#how-to-add-a-new-message).
- Keep this document in sync when a constant, a factory or a handler `case` is added, because the `yes` and `no` columns are derived from those three places.
- A Model ID is never an opcode: the package keeps them in separate classes so that `0x1000` (Generic OnOff Server) cannot be confused with an opcode.
- A parse class must be registered in the handler, otherwise the message is logged as an unknown opcode and silently dropped.
