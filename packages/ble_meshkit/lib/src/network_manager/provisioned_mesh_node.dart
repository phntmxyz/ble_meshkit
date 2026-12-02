import 'dart:typed_data';

import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/models/sig_model_parser.dart';
import 'package:ble_meshkit/src/network_manager/node_feature.dart';
import 'package:ble_meshkit/src/network_manager/provisioner.dart';
import 'package:ble_meshkit/src/network_manager/unprovisioned_mesh_node.dart';
import 'package:json_annotation/json_annotation.dart';

part 'provisioned_mesh_node.g.dart';

/// Converter for Uint8List to handle JSON serialization as hex string
class Uint8ListConverter implements JsonConverter<Uint8List, String> {
  /// Creates the converter.
  const Uint8ListConverter();

  @override
  Uint8List fromJson(String json) {
    if (json.isEmpty) return Uint8List(0);
    // Split the hex string into bytes and convert each to an integer
    return Uint8List.fromList(json.split(':').map((byte) => int.parse(byte, radix: 16)).toList());
  }

  @override
  String toJson(Uint8List object) {
    if (object.isEmpty) return '';
    // Convert each byte to a hex string and join with colons
    return object.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(':');
  }
}

/// A node that completed provisioning, as stored by the network manager.
///
/// Fields are nullable so a partially known node can be stored and restored; they are filled as provisioning and
/// configuration progress. The whole object is persisted through [toJson] and [ProvisionedMeshNode.fromJson].
@JsonSerializable(createFactory: true)
class ProvisionedMeshNode {
  /// Creates a node from the given values; every value is optional.
  ProvisionedMeshNode({
    this.uuid,
    this.nodeName,
    this.meshUuid,
    this.unicastAddress,
    this.deviceKey,
    this.ttl,
    this.sequenceNumber,
    this.companyIdentifier,
    this.productIdentifier,
    this.versionIdentifier,
    this.crpl,
    this.elements,
    this.addedNetKeys,
    this.addedAppKeys,
    this.timestampInMillis,
    this.seqAuth,
    this.secureNetworkBeaconSupported,
    this.networkTransmitSettings,
    this.relaySettings,
    this.excluded,
    this.nodeFeatures,
    this.flags,
    this.isConfigured,
  });

  /// Creates a ProvisionedMeshNode from a JSON map
  factory ProvisionedMeshNode.fromJson(Map<String, dynamic> json) => _$ProvisionedMeshNodeFromJson(json);

  /// Creates the node record for a device that has just been provisioned with [node].
  ///
  /// Creates one empty [Element] per element the device reported in its provisioning capabilities, starting at the
  /// node's unicast address. The sequence number starts at 1 and the node is marked as not yet configured.
  factory ProvisionedMeshNode.fromUnprovisionedNode({required UnprovisionedMeshNode node}) {
    final elements = <int, Element>{};

    // Create empty elements for each address based on capabilities
    for (int i = 0; i < node.provisioningCapabilities!.numberOfElements; i++) {
      elements[node.unicastAddress! + i] = Element(
        elementAddress: node.unicastAddress! + i,
        locationDescriptor: 0,
        meshModels: {},
      );
    }

    return ProvisionedMeshNode(
      uuid: node.deviceUuid,
      nodeName: node.nodeName ?? 'Unknown Device',
      unicastAddress: node.unicastAddress,
      deviceKey: node.deviceKey,
      ttl: node.ttl,
      sequenceNumber: 1,
      elements: elements,
      addedNetKeys: [NodeKey(index: node.keyIndex)],
      addedAppKeys: [],
      timestampInMillis: node.timeStampInMillis,
      seqAuth: {},
      secureNetworkBeaconSupported: false,
      excluded: false,
      nodeFeatures: NodeFeatures(feature: 0),
      flags: node.flags ?? [],
      isConfigured: false,
    );
  }

  /// Creates the node record of the local provisioner from [provisioner].
  ///
  /// The provisioner's primary element carries the Configuration Client model. The device key is a new random 16-byte
  /// value. [networkKeys] and [applicationKeys] list the keys the provisioner knows by index. The node is marked as
  /// configured.
  factory ProvisionedMeshNode.fromProvisioner({
    required Provisioner provisioner,
    required List<NodeKey> networkKeys,
    required List<NodeKey> applicationKeys,
  }) {
    final elements = <int, Element>{};
    final models = <int, NodeModel>{};

    // Add configuration client model
    models[SigModelParser.configurationClient] = NodeModel(
      modelId: SigModelParser.configurationClient,
      boundAppKeyIndexes: [],
    );

    // Create element with configuration client model
    elements[provisioner.provisionerAddress!] = Element(
      elementAddress: provisioner.provisionerAddress,
      locationDescriptor: 0,
      meshModels: models,
    );

    return ProvisionedMeshNode(
      uuid: provisioner.provisionerUuid,
      nodeName: provisioner.provisionerName,
      meshUuid: provisioner.meshUuid,
      unicastAddress: provisioner.provisionerAddress,
      deviceKey: Uint8List.fromList(ECDHHelper.generateRandom(16)),
      ttl: provisioner.globalTtl,
      sequenceNumber: 1,
      elements: elements,
      addedNetKeys: networkKeys.map((key) => NodeKey(index: key.index ?? 0)).toList(),
      addedAppKeys: applicationKeys.map((key) => NodeKey(index: key.index ?? 0)).toList(),
      timestampInMillis: DateTime.now().millisecondsSinceEpoch,
      seqAuth: {},
      secureNetworkBeaconSupported: false,
      excluded: false,
      nodeFeatures: NodeFeatures(feature: 0),
      flags: [],
      isConfigured: true,
    );
  }

  /// UUID of the node: the device UUID of the unprovisioned device, or the provisioner UUID for the local provisioner.
  String? uuid;

  /// Human-readable name of the node.
  String? nodeName;

  /// UUID of the mesh network the node belongs to.
  String? meshUuid;

  /// 16-bit unicast address of the first (primary) element of the node.
  int? unicastAddress;

  /// 16-byte device key shared between this node and the provisioner, used to encrypt configuration messages.
  ///
  /// Persisted as colon-separated hex bytes.
  @Uint8ListConverter()
  Uint8List? deviceKey;

  /// Default TTL used for messages sent to this node, 0 to 127.
  int? ttl;

  /// Counter used as the 24-bit sequence number (SEQ) of messages sent from this node's address.
  ///
  /// Starts at 1 after provisioning.
  int? sequenceNumber;

  /// Company identifier from the node's Composition Data Page 0.
  int? companyIdentifier;

  /// Product identifier from the node's Composition Data Page 0.
  int? productIdentifier;

  /// Version identifier from the node's Composition Data Page 0.
  int? versionIdentifier;

  /// Minimum replay protection list size (CRPL) from the node's Composition Data Page 0.
  int? crpl;

  /// Elements of the node keyed by their 16-bit element address.
  Map<int, Element>? elements;

  /// Network keys added to the node, referenced by their key index.
  List<NodeKey>? addedNetKeys;

  /// Application keys added to the node, referenced by their key index.
  List<NodeKey>? addedAppKeys;

  /// Time the node was provisioned, in milliseconds since the Unix epoch.
  int? timestampInMillis;

  /// SeqAuth values stored per int key; this package does not fill it.
  Map<int, int>? seqAuth;

  /// Whether the node sends Secure Network Beacons. `false` after provisioning until the node reports otherwise.
  bool? secureNetworkBeaconSupported;

  /// Network Transmit state of the node; `null` until it has been read from the node.
  NetworkTransmitSettings? networkTransmitSettings;

  /// Relay Retransmit state of the node; `null` until it has been read from the node.
  RelaySettings? relaySettings;

  /// Whether the node is excluded from the network.
  bool? excluded;

  /// Feature states (relay, proxy, friend, low power, directed forwarding) of the node.
  NodeFeatures? nodeFeatures;

  /// Flags byte of the provisioning data, as a list: bit 0 is Key Refresh, bit 1 is IV Update.
  List<int>? flags;

  /// Whether the node has been configured after provisioning; `false` for a freshly provisioned node.
  bool? isConfigured;

  /// Converts the node to a JSON map
  Map<String, dynamic> toJson() => _$ProvisionedMeshNodeToJson(this);

  @override
  String toString() {
    return 'ProvisionedMeshNode{uuid: $uuid, nodeName: $nodeName, meshUuid: $meshUuid, '
        'unicastAddress: $unicastAddress, deviceKey: $deviceKey, ttl: $ttl, '
        'sequenceNumber: $sequenceNumber, companyIdentifier: $companyIdentifier, '
        'productIdentifier: $productIdentifier, versionIdentifier: $versionIdentifier, '
        'crpl: $crpl, elements: $elements, addedNetKeys: $addedNetKeys, '
        'addedAppKeys: $addedAppKeys, timestampInMillis: $timestampInMillis, '
        'seqAuth: $seqAuth, secureNetworkBeaconSupported: $secureNetworkBeaconSupported, '
        'networkTransmitSettings: $networkTransmitSettings, relaySettings: $relaySettings, '
        'excluded: $excluded, nodeFeatures: $nodeFeatures, flags: $flags, '
        'isConfigured: $isConfigured}';
  }
}

/// An element of a node, identified by its unicast address.
@JsonSerializable(createFactory: true)
class Element {
  /// Creates an element from the given values.
  Element({this.elementAddress, this.locationDescriptor, this.meshModels});

  /// Restores an element from its stored JSON.
  factory Element.fromJson(Map<String, dynamic> json) => _$ElementFromJson(json);

  /// 16-bit unicast address of the element.
  int? elementAddress;

  /// Location descriptor of the element from Composition Data Page 0; 0 when unknown.
  int? locationDescriptor;

  /// Models of the element keyed by model id.
  Map<int, NodeModel>? meshModels;

  /// Converts the element to a JSON map.
  Map<String, dynamic> toJson() => _$ElementToJson(this);

  @override
  String toString() {
    return 'Element{elementAddress: $elementAddress, locationDescriptor: $locationDescriptor, meshModels: $meshModels}';
  }
}

/// A model instance on an [Element] together with the application keys bound to it.
@JsonSerializable(createFactory: true)
class NodeModel {
  /// Creates a model from the given values.
  NodeModel({this.modelId, this.boundAppKeyIndexes, this.companyId});

  /// Restores a model from its stored JSON.
  factory NodeModel.fromJson(Map<String, dynamic> json) => _$NodeModelFromJson(json);

  /// Model identifier: 16-bit for SIG models, 16-bit vendor part for vendor models.
  int? modelId;

  /// Indexes of the application keys bound to the model.
  List<int>? boundAppKeyIndexes;

  /// Company identifier for vendor models (null for SIG models).
  int? companyId;

  /// Whether this is a vendor model, i.e. [companyId] is set.
  bool get isVendorModel => companyId != null;

  /// Converts the model to a JSON map.
  Map<String, dynamic> toJson() => _$NodeModelToJson(this);

  @override
  String toString() {
    return 'NodeModel{modelId: $modelId, companyId: $companyId, boundAppKeyIndexes: $boundAppKeyIndexes}';
  }
}

/// Reference to a network or application key by index, with its key refresh state.
@JsonSerializable(createFactory: true)
class NodeKey {
  /// Creates a key reference for [index].
  NodeKey({this.index, this.updated = false});

  /// Restores a key reference from its stored JSON.
  factory NodeKey.fromJson(Map<String, dynamic> json) => _$NodeKeyFromJson(json);

  /// Key index of the network or application key.
  int? index;

  /// Whether the key was updated during a key refresh; `false` for a key that was just added.
  bool? updated;

  /// Converts the key reference to a JSON map.
  Map<String, dynamic> toJson() => _$NodeKeyToJson(this);

  @override
  String toString() {
    return 'NodeKey{index: $index, updated: $updated}';
  }
}

/// Network Transmit state of a node: how often and how fast it repeats its own network PDUs.
@JsonSerializable(createFactory: true)
class NetworkTransmitSettings {
  /// Creates the settings from the given values.
  NetworkTransmitSettings({this.count, this.intervalSteps});

  /// Restores the settings from their stored JSON.
  factory NetworkTransmitSettings.fromJson(Map<String, dynamic> json) => _$NetworkTransmitSettingsFromJson(json);

  /// Number of transmissions of each network PDU.
  int? count;

  /// Number of 10 ms interval steps between transmissions.
  int? intervalSteps;

  /// Converts the settings to a JSON map.
  Map<String, dynamic> toJson() => _$NetworkTransmitSettingsToJson(this);

  @override
  String toString() {
    return 'NetworkTransmitSettings{count: $count, intervalSteps: $intervalSteps}';
  }
}

/// Relay Retransmit state of a node: how often and how fast it repeats relayed network PDUs.
@JsonSerializable(createFactory: true)
class RelaySettings {
  /// Creates the settings from the given values.
  RelaySettings({this.count, this.intervalSteps});

  /// Restores the settings from their stored JSON.
  factory RelaySettings.fromJson(Map<String, dynamic> json) => _$RelaySettingsFromJson(json);

  /// Number of retransmissions of each relayed network PDU.
  int? count;

  /// Number of 10 ms interval steps between retransmissions.
  int? intervalSteps;

  /// Converts the settings to a JSON map.
  Map<String, dynamic> toJson() => _$RelaySettingsToJson(this);

  @override
  String toString() {
    return 'RelaySettings{count: $count, intervalSteps: $intervalSteps}';
  }
}
