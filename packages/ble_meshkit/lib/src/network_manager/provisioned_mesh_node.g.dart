// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'provisioned_mesh_node.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ProvisionedMeshNode _$ProvisionedMeshNodeFromJson(Map<String, dynamic> json) => ProvisionedMeshNode(
  uuid: json['uuid'] as String?,
  nodeName: json['nodeName'] as String?,
  meshUuid: json['meshUuid'] as String?,
  unicastAddress: (json['unicastAddress'] as num?)?.toInt(),
  deviceKey: _$JsonConverterFromJson<String, Uint8List>(json['deviceKey'], const Uint8ListConverter().fromJson),
  ttl: (json['ttl'] as num?)?.toInt(),
  sequenceNumber: (json['sequenceNumber'] as num?)?.toInt(),
  companyIdentifier: (json['companyIdentifier'] as num?)?.toInt(),
  productIdentifier: (json['productIdentifier'] as num?)?.toInt(),
  versionIdentifier: (json['versionIdentifier'] as num?)?.toInt(),
  crpl: (json['crpl'] as num?)?.toInt(),
  elements: (json['elements'] as Map<String, dynamic>?)?.map(
    (k, e) => MapEntry(int.parse(k), Element.fromJson(e as Map<String, dynamic>)),
  ),
  addedNetKeys: (json['addedNetKeys'] as List<dynamic>?)
      ?.map((e) => NodeKey.fromJson(e as Map<String, dynamic>))
      .toList(),
  addedAppKeys: (json['addedAppKeys'] as List<dynamic>?)
      ?.map((e) => NodeKey.fromJson(e as Map<String, dynamic>))
      .toList(),
  timestampInMillis: (json['timestampInMillis'] as num?)?.toInt(),
  seqAuth: (json['seqAuth'] as Map<String, dynamic>?)?.map((k, e) => MapEntry(int.parse(k), (e as num).toInt())),
  secureNetworkBeaconSupported: json['secureNetworkBeaconSupported'] as bool?,
  networkTransmitSettings: json['networkTransmitSettings'] == null
      ? null
      : NetworkTransmitSettings.fromJson(json['networkTransmitSettings'] as Map<String, dynamic>),
  relaySettings: json['relaySettings'] == null
      ? null
      : RelaySettings.fromJson(json['relaySettings'] as Map<String, dynamic>),
  excluded: json['excluded'] as bool?,
  nodeFeatures: json['nodeFeatures'] == null
      ? null
      : NodeFeatures.fromJson(json['nodeFeatures'] as Map<String, dynamic>),
  flags: (json['flags'] as List<dynamic>?)?.map((e) => (e as num).toInt()).toList(),
  isConfigured: json['isConfigured'] as bool?,
);

Map<String, dynamic> _$ProvisionedMeshNodeToJson(ProvisionedMeshNode instance) => <String, dynamic>{
  'uuid': instance.uuid,
  'nodeName': instance.nodeName,
  'meshUuid': instance.meshUuid,
  'unicastAddress': instance.unicastAddress,
  'deviceKey': _$JsonConverterToJson<String, Uint8List>(instance.deviceKey, const Uint8ListConverter().toJson),
  'ttl': instance.ttl,
  'sequenceNumber': instance.sequenceNumber,
  'companyIdentifier': instance.companyIdentifier,
  'productIdentifier': instance.productIdentifier,
  'versionIdentifier': instance.versionIdentifier,
  'crpl': instance.crpl,
  'elements': instance.elements?.map((k, e) => MapEntry(k.toString(), e)),
  'addedNetKeys': instance.addedNetKeys,
  'addedAppKeys': instance.addedAppKeys,
  'timestampInMillis': instance.timestampInMillis,
  'seqAuth': instance.seqAuth?.map((k, e) => MapEntry(k.toString(), e)),
  'secureNetworkBeaconSupported': instance.secureNetworkBeaconSupported,
  'networkTransmitSettings': instance.networkTransmitSettings,
  'relaySettings': instance.relaySettings,
  'excluded': instance.excluded,
  'nodeFeatures': instance.nodeFeatures,
  'flags': instance.flags,
  'isConfigured': instance.isConfigured,
};

Value? _$JsonConverterFromJson<Json, Value>(Object? json, Value? Function(Json json) fromJson) =>
    json == null ? null : fromJson(json as Json);

Json? _$JsonConverterToJson<Json, Value>(Value? value, Json? Function(Value value) toJson) =>
    value == null ? null : toJson(value);

Element _$ElementFromJson(Map<String, dynamic> json) => Element(
  elementAddress: (json['elementAddress'] as num?)?.toInt(),
  locationDescriptor: (json['locationDescriptor'] as num?)?.toInt(),
  meshModels: (json['meshModels'] as Map<String, dynamic>?)?.map(
    (k, e) => MapEntry(int.parse(k), NodeModel.fromJson(e as Map<String, dynamic>)),
  ),
);

Map<String, dynamic> _$ElementToJson(Element instance) => <String, dynamic>{
  'elementAddress': instance.elementAddress,
  'locationDescriptor': instance.locationDescriptor,
  'meshModels': instance.meshModels?.map((k, e) => MapEntry(k.toString(), e)),
};

NodeModel _$NodeModelFromJson(Map<String, dynamic> json) => NodeModel(
  modelId: (json['modelId'] as num?)?.toInt(),
  boundAppKeyIndexes: (json['boundAppKeyIndexes'] as List<dynamic>?)?.map((e) => (e as num).toInt()).toList(),
  companyId: (json['companyId'] as num?)?.toInt(),
);

Map<String, dynamic> _$NodeModelToJson(NodeModel instance) => <String, dynamic>{
  'modelId': instance.modelId,
  'boundAppKeyIndexes': instance.boundAppKeyIndexes,
  'companyId': instance.companyId,
};

NodeKey _$NodeKeyFromJson(Map<String, dynamic> json) =>
    NodeKey(index: (json['index'] as num?)?.toInt(), updated: json['updated'] as bool? ?? false);

Map<String, dynamic> _$NodeKeyToJson(NodeKey instance) => <String, dynamic>{
  'index': instance.index,
  'updated': instance.updated,
};

NetworkTransmitSettings _$NetworkTransmitSettingsFromJson(Map<String, dynamic> json) => NetworkTransmitSettings(
  count: (json['count'] as num?)?.toInt(),
  intervalSteps: (json['intervalSteps'] as num?)?.toInt(),
);

Map<String, dynamic> _$NetworkTransmitSettingsToJson(NetworkTransmitSettings instance) => <String, dynamic>{
  'count': instance.count,
  'intervalSteps': instance.intervalSteps,
};

RelaySettings _$RelaySettingsFromJson(Map<String, dynamic> json) =>
    RelaySettings(count: (json['count'] as num?)?.toInt(), intervalSteps: (json['intervalSteps'] as num?)?.toInt());

Map<String, dynamic> _$RelaySettingsToJson(RelaySettings instance) => <String, dynamic>{
  'count': instance.count,
  'intervalSteps': instance.intervalSteps,
};
