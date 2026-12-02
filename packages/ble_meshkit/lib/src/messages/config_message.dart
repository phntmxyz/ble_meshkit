import 'dart:typed_data';

import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/opcodes/config_message_opcodes.dart';
import 'package:ble_meshkit/src/opcodes/directed_forwarding_opcodes.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/mesh_utils.dart';

/// An outgoing Configuration message, encrypted with the device key of the target node.
///
/// Create one through the named factories. They build the Access PDU and set the opcode and parameters.
class ConfigMessage extends AccessMessage {
  ConfigMessage._(int opcode, List<int> parameters) {
    // All config messages use device key for encryption
    akf = 0; // Use device key for encryption
    aid = 0; // 0 when using device key

    // Default TTL for config messages
    ttl = 7;

    this.opcode = opcode;
    this.parameters = parameters;
  }

  /// Creates a Config Message
  ///
  /// | Field                    | Size (octets) | Description             | Req. |
  /// |--------------------------|---------------|-------------------------|------|
  /// | Opcode                   | 1-3           | The message opcode      | M    |
  /// | Parameters               | 1-380         | The message parameters  | M    |
  factory ConfigMessage.custom({required int opcode, required List<int> parameters}) {
    final message = ConfigMessage._(opcode, parameters);
    message.build();
    return message;
  }

  /// Creates a Config NetKey Add message
  /// [netKeyIndex] is the index of the NetKey to add (12-bit)
  /// [netKey] is the NetKey to add (16 bytes)
  factory ConfigMessage.netKeyAdd({required int netKeyIndex, required List<int> netKey}) {
    assert(netKeyIndex >= 0 && netKeyIndex <= 0xfff, 'NetKeyIndex must be between 0 and 0xfff');
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);

    assert(netKeyIndexBytes.length == 2, 'NetKeyIndex must be 2 bytes');
    assert(netKey.length == 16, 'NetKey must be 16 bytes');

    final message = ConfigMessage._(ConfigMessageOpcodes.configNetKeyAdd, [...netKeyIndexBytes, ...netKey]);
    message.build();
    return message;
  }

  /// Creates a Config AppKey Add message
  /// [netKeyIndex] is the index of the NetKey to add (12-bit)
  /// [appKeyIndex] is the index of the AppKey to add (12-bit)
  /// [appKey] is the AppKey to add (16 bytes)
  factory ConfigMessage.appKeyAdd({required int netKeyIndex, required int appKeyIndex, required List<int> appKey}) {
    assert(appKey.length == 16, 'AppKey must be 16 bytes');

    final combinedIndex = MeshUtils.buildCombinedKeyIndex(netKeyIndex, appKeyIndex);

    final message = ConfigMessage._(ConfigMessageOpcodes.configAppkeyAdd, [...combinedIndex, ...appKey]);
    message.build();
    return message;
  }

  /// Creates a Config Composition Data Get message
  ///
  /// | Field                    | Size (octets) | Description             | Req. |
  /// |--------------------------|---------------|-------------------------|------|
  /// | Opcode                   | 2            | The message opcode      | M    |
  /// | Page                     | 1            | The page number         | M    |
  factory ConfigMessage.compositionDataGet({int page = 0}) {
    final message = ConfigMessage._(ConfigMessageOpcodes.configCompositionDataGet, HexUtils.int8toBytes(page));
    message.build();
    return message;
  }

  /// Creates a Config Composition Data Status message
  ///
  /// | Field                    | Size (octets) | Description             | Req. |
  /// |--------------------------|---------------|-------------------------|------|
  /// | Opcode                   | 2            | The message opcode      | M    |
  /// | Page                     | 1            | The page number         | M    |
  /// | Company ID               | 2            | Company identifier      | M    |
  /// | Product ID               | 2            | Product identifier      | M    |
  /// | Version ID               | 2            | Version identifier      | M    |
  /// | CRPL                     | 2            | Replay protection list  | M    |
  /// | Features                 | 2            | Feature flags           | M    |
  factory ConfigMessage.compositionDataStatus({
    required int page,
    required int companyId,
    required int productId,
    required int versionId,
    required int crpl,
    required int features,
  }) {
    final message = ConfigMessage._(ConfigMessageOpcodes.configCompositionDataStatus, [
      ...HexUtils.int8toBytes(page),
      ...HexUtils.int16toBytes(companyId, endian: Endian.little),
      ...HexUtils.int16toBytes(productId, endian: Endian.little),
      ...HexUtils.int16toBytes(versionId, endian: Endian.little),
      ...HexUtils.int16toBytes(crpl, endian: Endian.little),
      ...HexUtils.int16toBytes(features, endian: Endian.little),
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model App Bind message
  ///
  /// | Field           | Size (octets) | Description                    | Req. |
  /// |-----------------|---------------|--------------------------------|------|
  /// | Opcode          | 2             | 0x803D                         | M    |
  /// | Element Address | 2             | Address of the element         | M    |
  /// | AppKey Index    | 2             | Index of the AppKey (12-bit)   | M    |
  /// | Model ID        | 2 or 4        | SIG Model ID (2) or Vendor (4) | M    |
  ///
  /// [elementAddress] is the address of the element containing the model
  /// [modelId] is the ID of the model to bind the app key to
  /// [appKeyIndex] is the index of the app key to bind
  /// [companyId] is the company ID (for vendor models)
  factory ConfigMessage.modelAppBind({
    required int elementAddress,
    required int appKeyIndex,
    required int modelId,
    int? companyId,
  }) {
    assert(elementAddress >= 0 && elementAddress <= 0xFFFF, 'Element address must be between 0 and 0xFFFF');
    assert(appKeyIndex >= 0 && appKeyIndex <= 0xFFF, 'AppKeyIndex must be between 0 and 0xFFF');

    final elementAddressBytes = [elementAddress & 0xFF, (elementAddress >> 8) & 0xFF];

    final appKeyIndexBytes = MeshUtils.buildSingleKeyIndex(appKeyIndex);

    final cidBytes = (companyId != null) ? [companyId & 0xFF, (companyId >> 8) & 0xFF] : <int>[];

    final modelIdBytes = modelId <= 0xFFFF
        ? [modelId & 0xFF, (modelId >> 8) & 0xFF] // SIG Model (16-bit)
        : [
            modelId & 0xFF,
            (modelId >> 8) & 0xFF,
            (modelId >> 16) & 0xFF,
            (modelId >> 24) & 0xFF,
          ]; // Vendor Model (32-bit)

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelAppBind, [
      ...elementAddressBytes,
      ...appKeyIndexBytes,
      ...cidBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Node Reset message
  ///
  /// | Field    | Size (octets) | Description        | Req. |
  /// |----------|---------------|--------------------|------|
  /// | Opcode   | 2             | The message opcode | M    |
  factory ConfigMessage.nodeReset() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configNodeReset, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config AppKey Update message
  factory ConfigMessage.appKeyUpdate({required int netKeyIndex, required int appKeyIndex, required List<int> appKey}) {
    assert(appKey.length == 16, 'AppKey must be 16 bytes');
    final combinedIndex = MeshUtils.buildCombinedKeyIndex(netKeyIndex, appKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configAppkeyUpdate, [...combinedIndex, ...appKey]);
    message.build();
    return message;
  }

  /// Creates a Config AppKey Delete message
  factory ConfigMessage.appKeyDelete({required int netKeyIndex, required int appKeyIndex}) {
    final combinedIndex = MeshUtils.buildCombinedKeyIndex(netKeyIndex, appKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configAppkeyDelete, combinedIndex);
    message.build();
    return message;
  }

  /// Creates a Config AppKey Get message
  factory ConfigMessage.appKeyGet({required int netKeyIndex}) {
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configAppkeyGet, netKeyIndexBytes);
    message.build();
    return message;
  }

  /// Creates a Config Beacon Get message
  factory ConfigMessage.beaconGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configBeaconGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Beacon Set message
  /// [beacon] 0x00 = Off, 0x01 = On
  factory ConfigMessage.beaconSet({required int beacon}) {
    assert(beacon == 0x00 || beacon == 0x01, 'Beacon must be 0x00 or 0x01');
    final message = ConfigMessage._(ConfigMessageOpcodes.configBeaconSet, [beacon]);
    message.build();
    return message;
  }

  /// Creates a Config Default TTL Get message
  factory ConfigMessage.defaultTtlGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configDefaultTtlGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Default TTL Set message
  /// [ttl] Time To Live value (0x00, 0x02-0x7F)
  factory ConfigMessage.defaultTtlSet({required int ttl}) {
    assert(ttl == 0x00 || (ttl >= 0x02 && ttl <= 0x7F), 'TTL must be 0x00 or 0x02-0x7F');
    final message = ConfigMessage._(ConfigMessageOpcodes.configDefaultTtlSet, [ttl]);
    message.build();
    return message;
  }

  /// Creates a Config Friend Get message
  factory ConfigMessage.friendGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configFriendGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Friend Set message
  /// [friend] 0x00 = Off, 0x01 = On
  factory ConfigMessage.friendSet({required int friend}) {
    assert(friend == 0x00 || friend == 0x01, 'Friend must be 0x00 or 0x01');
    final message = ConfigMessage._(ConfigMessageOpcodes.configFriendSet, [friend]);
    message.build();
    return message;
  }

  /// Creates a Config GATT Proxy Get message
  factory ConfigMessage.gattProxyGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configGattProxyGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config GATT Proxy Set message
  /// [gattProxy] 0x00 = Off, 0x01 = On
  factory ConfigMessage.gattProxySet({required int gattProxy}) {
    assert(gattProxy == 0x00 || gattProxy == 0x01, 'GATT Proxy must be 0x00 or 0x01');
    final message = ConfigMessage._(ConfigMessageOpcodes.configGattProxySet, [gattProxy]);
    message.build();
    return message;
  }

  /// Creates a Config Key Refresh Phase Get message
  factory ConfigMessage.keyRefreshPhaseGet({required int netKeyIndex}) {
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configKeyRefreshPhaseGet, netKeyIndexBytes);
    message.build();
    return message;
  }

  /// Creates a Config Key Refresh Phase Set message
  /// [transition] 0x02 = Phase 2, 0x03 = Phase 3
  factory ConfigMessage.keyRefreshPhaseSet({required int netKeyIndex, required int transition}) {
    assert(transition == 0x02 || transition == 0x03, 'Transition must be 0x02 or 0x03');
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configKeyRefreshPhaseSet, [...netKeyIndexBytes, transition]);
    message.build();
    return message;
  }

  /// Creates a Config Model Publication Get message
  ///
  /// | Field           | Size (octets) | Description                    | Req. |
  /// |-----------------|---------------|--------------------------------|------|
  /// | Opcode          | 2             | 0x8018                         | M    |
  /// | Element Address | 2             | Address of the element         | M    |
  /// | Model ID        | 2 or 4        | SIG Model ID (2) or Vendor (4) | M    |
  factory ConfigMessage.modelPublicationGet({required int elementAddress, required int modelId, int? companyId}) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configModelPublicationGet, [
      ...elementAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Publication Set message
  ///
  /// | Field                       | Size (octets) | Description                           | Req. |
  /// |-----------------------------|---------------|---------------------------------------|------|
  /// | Opcode                      | 1             | 0x03                                  | M    |
  /// | Element Address             | 2             | Address of the element                | M    |
  /// | Publish Address             | 2             | Value of the publish address          | M    |
  /// | AppKey Index                | 2             | Index of the application key (12-bit) | M    |
  /// | Credential Flag             | 1 bit         | Friendship credential flag (bit 12)   | M    |
  /// | RFU                         | 3 bits        | Reserved for Future Use               | M    |
  /// | Publish TTL                 | 1             | Default TTL value for published msg   | M    |
  /// | Publish Period              | 1             | Period for periodic publishing        | M    |
  /// | Publish Retransmit Count    | 3 bits        | Number of retransmissions (bits 0-2)  | M    |
  /// | Publish Retransmit Interval | 5 bits        | Interval steps (bits 3-7)             | M    |
  /// | Model ID                    | 2 or 4        | SIG Model ID (2) or Vendor (4)        | M    |
  factory ConfigMessage.modelPublicationSet({
    required int elementAddress,
    required int publishAddress,
    required int appKeyIndex,
    required bool credentialFlag,
    required int publishTtl,
    required int publishPeriod,
    required int retransmitCount,
    required int retransmitIntervalSteps,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final publishAddressBytes = HexUtils.int16toBytes(publishAddress, endian: Endian.little);
    final appKeyIndexBytes = MeshUtils.buildSingleKeyIndex(appKeyIndex);
    final credentialFlagByte = (credentialFlag ? 0x01 : 0x00) << 4;
    const rfu = 0x00;
    final credentialFlagAndRfu = credentialFlagByte | rfu | (appKeyIndexBytes[1] & 0x0F);
    final publishRetransmit = (retransmitCount & 0x07) | ((retransmitIntervalSteps & 0x1F) << 3);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelPublicationSet, [
      ...elementAddressBytes,
      ...publishAddressBytes,
      appKeyIndexBytes[0],
      credentialFlagAndRfu,
      publishTtl,
      publishPeriod,
      publishRetransmit,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Publication Virtual Address Set message
  ///
  /// | Field                       | Size (octets) | Description                           | Req. |
  /// |-----------------------------|---------------|---------------------------------------|------|
  /// | Opcode                      | 2             | 0x801A                                | M    |
  /// | Element Address             | 2             | Address of the element                | M    |
  /// | Publish Address             | 16            | Virtual address label UUID            | M    |
  /// | AppKey Index                | 2             | Index of the application key (12-bit) | M    |
  /// | Credential Flag             | 1 bit         | Friendship credential flag (bit 12)   | M    |
  /// | RFU                         | 3 bits        | Reserved for Future Use               | M    |
  /// | Publish TTL                 | 1             | Default TTL value for published msg   | M    |
  /// | Publish Period              | 1             | Period for periodic publishing        | M    |
  /// | Publish Retransmit Count    | 3 bits        | Number of retransmissions (bits 0-2)  | M    |
  /// | Publish Retransmit Interval | 5 bits        | Interval steps (bits 3-7)             | M    |
  /// | Model ID                    | 2 or 4        | SIG Model ID (2) or Vendor (4)        | M    |
  factory ConfigMessage.modelPublicationVirtualAddressSet({
    required int elementAddress,
    required List<int> publishAddress,
    required int appKeyIndex,
    required bool credentialFlag,
    required int publishTtl,
    required int publishPeriod,
    required int retransmitCount,
    required int retransmitIntervalSteps,
    required int modelId,
    int? companyId,
  }) {
    assert(publishAddress.length == 16, 'Virtual address must be 16 bytes (UUID)');
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final appKeyIndexBytes = MeshUtils.buildSingleKeyIndex(appKeyIndex);
    final credentialFlagByte = (credentialFlag ? 0x01 : 0x00) << 4;
    const rfu = 0x00;
    final credentialFlagAndRfu = credentialFlagByte | rfu | (appKeyIndexBytes[1] & 0x0F);
    final publishRetransmit = (retransmitCount & 0x07) | ((retransmitIntervalSteps & 0x1F) << 3);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelPublicationVirtualAddressSet, [
      ...elementAddressBytes,
      ...publishAddress,
      appKeyIndexBytes[0],
      credentialFlagAndRfu,
      publishTtl,
      publishPeriod,
      publishRetransmit,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Add message
  ///
  /// | Field                | Size (octets) | Description                    | Req. |
  /// |----------------------|---------------|--------------------------------|------|
  /// | Opcode               | 2             | 0x801B                         | M    |
  /// | Element Address      | 2             | Address of the element         | M    |
  /// | Subscription Address | 2             | Address to add to subscription | M    |
  /// | Model ID             | 2 or 4        | SIG Model ID (2) or Vendor (4) | M    |
  factory ConfigMessage.modelSubscriptionAdd({
    required int elementAddress,
    required int subscriptionAddress,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final subscriptionAddressBytes = HexUtils.int16toBytes(subscriptionAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionAdd, [
      ...elementAddressBytes,
      ...subscriptionAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Delete message
  ///
  /// | Field                | Size (octets) | Description                       | Req. |
  /// |----------------------|---------------|-----------------------------------|------|
  /// | Opcode               | 2             | 0x801C                            | M    |
  /// | Element Address      | 2             | Address of the element            | M    |
  /// | Subscription Address | 2             | Address to delete from subscription| M    |
  /// | Model ID             | 2 or 4        | SIG Model ID (2) or Vendor (4)    | M    |
  factory ConfigMessage.modelSubscriptionDelete({
    required int elementAddress,
    required int subscriptionAddress,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final subscriptionAddressBytes = HexUtils.int16toBytes(subscriptionAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionDelete, [
      ...elementAddressBytes,
      ...subscriptionAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Delete All message
  ///
  /// | Field           | Size (octets) | Description                    | Req. |
  /// |-----------------|---------------|--------------------------------|------|
  /// | Opcode          | 2             | 0x801D                         | M    |
  /// | Element Address | 2             | Address of the element         | M    |
  /// | Model ID        | 2 or 4        | SIG Model ID (2) or Vendor (4) | M    |
  factory ConfigMessage.modelSubscriptionDeleteAll({
    required int elementAddress,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionDeleteAll, [
      ...elementAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Overwrite message
  ///
  /// | Field                | Size (octets) | Description                       | Req. |
  /// |----------------------|---------------|-----------------------------------|------|
  /// | Opcode               | 2             | 0x801E                            | M    |
  /// | Element Address      | 2             | Address of the element            | M    |
  /// | Subscription Address | 2             | Address to overwrite subscription | M    |
  /// | Model ID             | 2 or 4        | SIG Model ID (2) or Vendor (4)    | M    |
  factory ConfigMessage.modelSubscriptionOverwrite({
    required int elementAddress,
    required int subscriptionAddress,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final subscriptionAddressBytes = HexUtils.int16toBytes(subscriptionAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionOverwrite, [
      ...elementAddressBytes,
      ...subscriptionAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Virtual Address Add message
  factory ConfigMessage.modelSubscriptionVirtualAddressAdd({
    required int elementAddress,
    required List<int> virtualAddress,
    required int modelId,
    int? companyId,
  }) {
    assert(virtualAddress.length == 16, 'Virtual address must be 16 bytes (UUID)');
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionVirtualAddressAdd, [
      ...elementAddressBytes,
      ...virtualAddress,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Virtual Address Delete message
  factory ConfigMessage.modelSubscriptionVirtualAddressDelete({
    required int elementAddress,
    required List<int> virtualAddress,
    required int modelId,
    int? companyId,
  }) {
    assert(virtualAddress.length == 16, 'Virtual address must be 16 bytes (UUID)');
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionVirtualAddressDelete, [
      ...elementAddressBytes,
      ...virtualAddress,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model Subscription Virtual Address Overwrite message
  factory ConfigMessage.modelSubscriptionVirtualAddressOverwrite({
    required int elementAddress,
    required List<int> virtualAddress,
    required int modelId,
    int? companyId,
  }) {
    assert(virtualAddress.length == 16, 'Virtual address must be 16 bytes (UUID)');
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelSubscriptionVirtualAddressOverwrite, [
      ...elementAddressBytes,
      ...virtualAddress,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Network Transmit Get message
  factory ConfigMessage.networkTransmitGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configNetworkTransmitGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Network Transmit Set message
  ///
  /// | Field                        | Size (octets) | Description                        | Req. |
  /// |------------------------------|---------------|------------------------------------|------|
  /// | Opcode                       | 2             | 0x8024                             | M    |
  /// | Network Transmit Count       | 3 bits        | Number of transmissions (bits 0-2) | M    |
  /// | Network Transmit Interval    | 5 bits        | Interval steps (bits 3-7)          | M    |
  ///
  /// The count and intervalSteps are packed into a single byte:
  /// - Bits 2-0: count (0-7)
  /// - Bits 7-3: intervalSteps (0-31)
  /// - Interval = (intervalSteps + 1) * 10ms
  factory ConfigMessage.networkTransmitSet({required int count, required int intervalSteps}) {
    assert(count >= 0 && count <= 7, 'Count must be 0-7');
    assert(intervalSteps >= 0 && intervalSteps <= 31, 'Interval steps must be 0-31');
    final networkTransmit = (count & 0x07) | ((intervalSteps & 0x1F) << 3);
    final message = ConfigMessage._(ConfigMessageOpcodes.configNetworkTransmitSet, [networkTransmit]);
    message.build();
    return message;
  }

  /// Creates a Config Relay Get message
  factory ConfigMessage.relayGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configRelayGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Relay Set message
  ///
  /// | Field                        | Size (octets) | Description                        | Req. |
  /// |------------------------------|---------------|------------------------------------|------|
  /// | Opcode                       | 2             | 0x8027                             | M    |
  /// | Relay                        | 1             | 0x00 = Off, 0x01 = On              | M    |
  /// | Relay Retransmit Count       | 3 bits        | Number of retransmissions (bits 0-2)| M    |
  /// | Relay Retransmit Interval    | 5 bits        | Interval steps (bits 3-7)          | M    |
  ///
  /// The retransmitCount and retransmitIntervalSteps are packed into a single byte:
  /// - Bits 2-0: retransmitCount (0-7)
  /// - Bits 7-3: retransmitIntervalSteps (0-31)
  /// - Interval = (retransmitIntervalSteps + 1) * 10ms
  factory ConfigMessage.relaySet({
    required int relay,
    required int retransmitCount,
    required int retransmitIntervalSteps,
  }) {
    assert(relay == 0x00 || relay == 0x01, 'Relay must be 0x00 or 0x01');
    assert(retransmitCount >= 0 && retransmitCount <= 7, 'Retransmit count must be 0-7');
    assert(retransmitIntervalSteps >= 0 && retransmitIntervalSteps <= 31, 'Retransmit interval steps must be 0-31');
    final retransmit = (retransmitCount & 0x07) | ((retransmitIntervalSteps & 0x1F) << 3);
    final message = ConfigMessage._(ConfigMessageOpcodes.configRelaySet, [relay, retransmit]);
    message.build();
    return message;
  }

  /// Creates a Config SIG Model Subscription Get message
  factory ConfigMessage.sigModelSubscriptionGet({required int elementAddress, required int modelId}) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = HexUtils.int16toBytes(modelId, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configSigModelSubscriptionGet, [
      ...elementAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Vendor Model Subscription Get message
  factory ConfigMessage.vendorModelSubscriptionGet({
    required int elementAddress,
    required int companyId,
    required int modelId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final companyIdBytes = HexUtils.int16toBytes(companyId, endian: Endian.little);
    final modelIdBytes = HexUtils.int16toBytes(modelId, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configVendorModelSubscriptionGet, [
      ...elementAddressBytes,
      ...companyIdBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Low Power Node PollTimeout Get message
  factory ConfigMessage.lowPowerNodePollTimeoutGet({required int lpnAddress}) {
    final lpnAddressBytes = HexUtils.int16toBytes(lpnAddress, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configLowPowerNodePollTimeoutGet, lpnAddressBytes);
    message.build();
    return message;
  }

  /// Creates a Config Heartbeat Publication Get message
  factory ConfigMessage.heartbeatPublicationGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configHeartbeatPublicationGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Heartbeat Publication Set message
  ///
  /// | Field         | Size (octets) | Description                                  | Req. |
  /// |---------------|---------------|----------------------------------------------|------|
  /// | Opcode        | 2             | 0x8039                                       | M    |
  /// | Destination   | 2             | Destination address for heartbeat messages   | M    |
  /// | Count Log     | 1             | Number of heartbeat messages (log)           | M    |
  /// | Period Log    | 1             | Period between heartbeat messages (log)      | M    |
  /// | TTL           | 1             | TTL to be used when sending heartbeat msgs   | M    |
  /// | Features      | 2             | Bit field indicating features triggering msg | M    |
  /// | NetKey Index  | 2             | Index of the NetKey (12-bit)                 | M    |
  ///
  /// Count Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) messages, 0xFF = indefinitely
  /// Period Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) seconds
  factory ConfigMessage.heartbeatPublicationSet({
    required int destination,
    required int countLog,
    required int periodLog,
    required int ttl,
    required int features,
    required int netKeyIndex,
  }) {
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configHeartbeatPublicationSet, [
      ...HexUtils.int16toBytes(destination, endian: Endian.little),
      countLog,
      periodLog,
      ttl,
      ...HexUtils.int16toBytes(features, endian: Endian.little),
      ...netKeyIndexBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Heartbeat Subscription Get message
  factory ConfigMessage.heartbeatSubscriptionGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configHeartbeatSubscriptionGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config Heartbeat Subscription Set message
  ///
  /// | Field       | Size (octets) | Description                                  | Req. |
  /// |-------------|---------------|----------------------------------------------|------|
  /// | Opcode      | 2             | 0x803B                                       | M    |
  /// | Source      | 2             | Source address for heartbeat messages        | M    |
  /// | Destination | 2             | Destination address for heartbeat messages   | M    |
  /// | Period Log  | 1             | Period for processing heartbeat msgs (log)   | M    |
  ///
  /// Period Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) seconds
  factory ConfigMessage.heartbeatSubscriptionSet({
    required int source,
    required int destination,
    required int periodLog,
  }) {
    final sourceBytes = HexUtils.int16toBytes(source, endian: Endian.little);
    final destinationBytes = HexUtils.int16toBytes(destination, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configHeartbeatSubscriptionSet, [
      ...sourceBytes,
      ...destinationBytes,
      periodLog,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Model App Unbind message
  ///
  /// | Field           | Size (octets) | Description                    | Req. |
  /// |-----------------|---------------|--------------------------------|------|
  /// | Opcode          | 2             | 0x803F                         | M    |
  /// | Element Address | 2             | Address of the element         | M    |
  /// | AppKey Index    | 2             | Index of the AppKey (12-bit)   | M    |
  /// | Model ID        | 2 or 4        | SIG Model ID (2) or Vendor (4) | M    |
  factory ConfigMessage.modelAppUnbind({
    required int elementAddress,
    required int appKeyIndex,
    required int modelId,
    int? companyId,
  }) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final appKeyIndexBytes = MeshUtils.buildSingleKeyIndex(appKeyIndex);
    final modelIdBytes = companyId != null
        ? [
            ...HexUtils.int16toBytes(companyId, endian: Endian.little),
            ...HexUtils.int16toBytes(modelId, endian: Endian.little),
          ]
        : HexUtils.int16toBytes(modelId, endian: Endian.little);

    final message = ConfigMessage._(ConfigMessageOpcodes.configModelAppUnbind, [
      ...elementAddressBytes,
      ...appKeyIndexBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config NetKey Delete message
  factory ConfigMessage.netKeyDelete({required int netKeyIndex}) {
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configNetKeyDelete, netKeyIndexBytes);
    message.build();
    return message;
  }

  /// Creates a Config NetKey Get message
  factory ConfigMessage.netKeyGet() {
    final message = ConfigMessage._(ConfigMessageOpcodes.configNetKeyGet, const <int>[]);
    message.build();
    return message;
  }

  /// Creates a Config NetKey Update message
  factory ConfigMessage.netKeyUpdate({required int netKeyIndex, required List<int> netKey}) {
    assert(netKey.length == 16, 'NetKey must be 16 bytes');
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configNetKeyUpdate, [...netKeyIndexBytes, ...netKey]);
    message.build();
    return message;
  }

  /// Creates a Config Node Identity Get message
  factory ConfigMessage.nodeIdentityGet({required int netKeyIndex}) {
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configNodeIdentityGet, netKeyIndexBytes);
    message.build();
    return message;
  }

  /// Creates a Config Node Identity Set message
  /// [identity] 0x00 = Stopped, 0x01 = Running
  factory ConfigMessage.nodeIdentitySet({required int netKeyIndex, required int identity}) {
    assert(identity == 0x00 || identity == 0x01, 'Identity must be 0x00 or 0x01');
    final netKeyIndexBytes = MeshUtils.buildSingleKeyIndex(netKeyIndex);
    final message = ConfigMessage._(ConfigMessageOpcodes.configNodeIdentitySet, [...netKeyIndexBytes, identity]);
    message.build();
    return message;
  }

  /// Creates a Config SIG Model App Get message
  factory ConfigMessage.sigModelAppGet({required int elementAddress, required int modelId}) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final modelIdBytes = HexUtils.int16toBytes(modelId, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configSigModelAppGet, [
      ...elementAddressBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Config Vendor Model App Get message
  factory ConfigMessage.vendorModelAppGet({required int elementAddress, required int companyId, required int modelId}) {
    final elementAddressBytes = HexUtils.int16toBytes(elementAddress, endian: Endian.little);
    final companyIdBytes = HexUtils.int16toBytes(companyId, endian: Endian.little);
    final modelIdBytes = HexUtils.int16toBytes(modelId, endian: Endian.little);
    final message = ConfigMessage._(ConfigMessageOpcodes.configVendorModelAppGet, [
      ...elementAddressBytes,
      ...companyIdBytes,
      ...modelIdBytes,
    ]);
    message.build();
    return message;
  }

  /// Creates a Directed Forwarding Control Get message
  ///
  /// | Field         | Size (octets) | Description                   | Req. |
  /// |---------------|---------------|-------------------------------|------|
  /// | Opcode        | 2             | 0x807B                        | M    |
  /// | NetKeyIndex   | 2             | Index of the NetKey (12-bit)  | M    |
  factory ConfigMessage.directedForwardingControlGet({required int netKeyIndex}) {
    assert(netKeyIndex >= 0 && netKeyIndex <= 0xFFF, 'NetKeyIndex must be between 0 and 0xFFF');
    final message = ConfigMessage._(
      DirectedForwardingOpcodes.directedForwardingControlGet,
      MeshUtils.buildSingleKeyIndex(netKeyIndex),
    );
    message.build();
    return message;
  }

  /// Creates a Directed Forwarding Control Set message
  ///
  /// | Field                          | Size (octets) | Notes                          | Req. |
  /// |--------------------------------|---------------|--------------------------------|------|
  /// | Opcode                         | 2             | 0x807C                         | M    |
  /// | NetKeyIndex                    | 2             | Index of the NetKey (12-bit)   | M    |
  /// | Directed_Forwarding            | 1             | 0x00 disable, 0x01 enable      | M    |
  /// | Directed_Relay                 | 1             | 0x00 disable, 0x01 enable      | M    |
  /// | Directed_Proxy                 | 1             | 0x00 disable, 0x01 enable,     | M    |
  /// |                                |               | 0xFF ignored                   |      |
  /// | Directed_Proxy_Use_Directed_   | 1             | 0x00 disable, 0x01 enable,     | M    |
  /// | Default                        |               | 0xFF ignored                   |      |
  /// | Directed_Friend                | 1             | 0x00 disable, 0x01 enable      | M    |
  factory ConfigMessage.directedForwardingControlSet({
    required int netKeyIndex,
    required int directedForwarding,
    required int directedRelay,
    required int directedProxy,
    required int directedProxyUseDirectedDefault,
    required int directedFriend,
  }) {
    assert(netKeyIndex >= 0 && netKeyIndex <= 0xFFF, 'NetKeyIndex must be between 0 and 0xFFF');
    assert(directedForwarding == 0x00 || directedForwarding == 0x01);
    assert(directedRelay == 0x00 || directedRelay == 0x01);
    assert(directedProxy == 0x00 || directedProxy == 0x01 || directedProxy == 0xFF);
    assert(
      directedProxyUseDirectedDefault == 0x00 ||
          directedProxyUseDirectedDefault == 0x01 ||
          directedProxyUseDirectedDefault == 0xFF,
    );
    assert(directedFriend == 0x00 || directedFriend == 0x01);
    final message = ConfigMessage._(DirectedForwardingOpcodes.directedForwardingControlSet, [
      ...MeshUtils.buildSingleKeyIndex(netKeyIndex),
      directedForwarding,
      directedRelay,
      directedProxy,
      directedProxyUseDirectedDefault,
      directedFriend,
    ]);
    message.build();
    return message;
  }

  /// Creates a SAR Transmitter Set message (Mesh 1.1, opcode 0x806D)
  ///
  /// All 7 fields of the SAR Transmitter state are packed into 4 bytes (4 bits each):
  ///
  /// | Byte | Bits 3:0                                            | Bits 7:4                                          |
  /// |------|-----------------------------------------------------|---------------------------------------------------|
  /// | 0    | SAR_Segment_Interval_Step                           | SAR_Unicast_Retransmissions_Count                 |
  /// | 1    | SAR_Unicast_Retransmissions_Without_Progress_Count  | SAR_Unicast_Retransmissions_Interval_Step         |
  /// | 2    | SAR_Unicast_Retransmissions_Interval_Increment      | SAR_Multicast_Retransmissions_Count               |
  /// | 3    | SAR_Multicast_Retransmissions_Interval_Step         | Prohibited (0)                                    |
  ///
  /// Default values per spec: segmentIntervalStep=5, unicastRetransmissionsCount=7,
  /// unicastRetransmissionsWithoutProgressCount=2, unicastRetransmissionsIntervalStep=7,
  /// unicastRetransmissionsIntervalIncrement=1, multicastRetransmissionsCount=2,
  /// multicastRetransmissionsIntervalStep=0.
  factory ConfigMessage.sarTransmitterSet({
    required int segmentIntervalStep,
    required int unicastRetransmissionsCount,
    required int unicastRetransmissionsWithoutProgressCount,
    required int unicastRetransmissionsIntervalStep,
    required int unicastRetransmissionsIntervalIncrement,
    required int multicastRetransmissionsCount,
    required int multicastRetransmissionsIntervalStep,
  }) {
    assert(segmentIntervalStep >= 0 && segmentIntervalStep <= 15);
    assert(unicastRetransmissionsCount >= 0 && unicastRetransmissionsCount <= 15);
    assert(unicastRetransmissionsWithoutProgressCount >= 0 && unicastRetransmissionsWithoutProgressCount <= 15);
    assert(unicastRetransmissionsIntervalStep >= 0 && unicastRetransmissionsIntervalStep <= 15);
    assert(unicastRetransmissionsIntervalIncrement >= 0 && unicastRetransmissionsIntervalIncrement <= 15);
    assert(multicastRetransmissionsCount >= 0 && multicastRetransmissionsCount <= 15);
    assert(multicastRetransmissionsIntervalStep >= 0 && multicastRetransmissionsIntervalStep <= 15);

    final byte0 = (segmentIntervalStep & 0x0F) | ((unicastRetransmissionsCount & 0x0F) << 4);
    final byte1 =
        (unicastRetransmissionsWithoutProgressCount & 0x0F) | ((unicastRetransmissionsIntervalStep & 0x0F) << 4);
    final byte2 = (unicastRetransmissionsIntervalIncrement & 0x0F) | ((multicastRetransmissionsCount & 0x0F) << 4);
    final byte3 = multicastRetransmissionsIntervalStep & 0x0F;

    final message = ConfigMessage._(ConfigMessageOpcodes.sarTransmitterSet, [byte0, byte1, byte2, byte3]);
    message.build();
    return message;
  }
}
