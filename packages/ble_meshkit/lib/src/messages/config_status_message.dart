import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/opcodes/config_message_opcodes.dart';
import 'package:ble_meshkit/src/opcodes/directed_forwarding_opcodes.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/mesh_utils.dart';

/// Base class for Config status messages whose first parameter byte is a status code.
///
/// Subclasses parse the remaining parameters in [parseStatusParameters]. Their fields stay `null` until it has
/// run, and when the parameter list is shorter than the message requires.
abstract class ConfigStatusMessage extends StatusMessage {
  /// Wraps a received Config status message.
  ConfigStatusMessage(super.receivedMessage);

  /// Status code of the Config message, the first parameter byte (0x00 is success).
  ///
  /// Throws an [Exception] if the parameters hold no more than two bytes.
  int get statusCode {
    if ((receivedMessage.parameters?.length ?? 0) <= 2) {
      throw Exception('Parameters are too short');
    }
    return receivedMessage.parameters![0];
  }

  @override
  String toString() {
    return 'ConfigStatusMessage(statusCode: ${statusCode.toByteString()})';
  }
}

/// Config AppKey Status (0x8003), the response to Config AppKey Add, Update and Delete.
///
/// Parameters are the status code followed by the NetKey and AppKey index packed into three bytes.
class ConfigAppKeyStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config AppKey Status.
  ConfigAppKeyStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configAppkeyStatus);
  }

  /// Index of the NetKey the AppKey is bound to (12-bit).
  int? netKeyIndex;

  /// Index of the AppKey the status refers to (12-bit).
  int? appKeyIndex;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length != 4) {
      return;
    }
    final indexes = MeshUtils.parseCombinedKeyIndex(params.sublist(1, 4));
    netKeyIndex = indexes.keyIndex1;
    appKeyIndex = indexes.keyIndex2;
  }

  @override
  String toString() {
    return 'ConfigAppKeyStatusMessage('
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'}, '
        'appKeyIndex: ${appKeyIndex == null ? 'null' : '0x${appKeyIndex!.toByteString(3)}'})';
  }
}

/// Config Composition Data Status (0x02).
///
/// Carries one page of the Composition Data of a node. The multi-byte fields are little-endian.
class ConfigCompositionDataStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Composition Data Status.
  ConfigCompositionDataStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configCompositionDataStatus);
  }

  /// Number of the Composition Data page in this message.
  int? page;

  /// Company identifier (CID) of the node, assigned by the Bluetooth SIG.
  int? companyId;

  /// Product identifier (PID) of the node, assigned by the vendor.
  int? productId;

  /// Product version identifier (VID) of the node, assigned by the vendor.
  int? versionId;

  /// Minimum number of replay protection list entries the node supports (CRPL).
  int? crpl;

  /// Bit field of the node features: relay, proxy, friend and low power.
  int? features;

  /// Remaining Composition Data bytes after the first 10 header bytes of the page, such as the element list.
  List<int> extraData = const <int>[];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 11) {
      return;
    }
    page = p[0];
    companyId = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    productId = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);
    versionId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);
    crpl = (p[7] & 0xFF) | ((p[8] & 0xFF) << 8);
    features = (p[9] & 0xFF) | ((p[10] & 0xFF) << 8);
    extraData = p.length > 11 ? p.sublist(11) : const <int>[];
  }

  @override
  String toString() {
    return 'ConfigCompositionDataStatusMessage('
        'page: ${page == null ? 'null' : '0x${page!.toByteString()}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'}, '
        'productId: ${productId == null ? 'null' : '0x${productId!.toByteString(4)}'}, '
        'versionId: ${versionId == null ? 'null' : '0x${versionId!.toByteString(4)}'}, '
        'crpl: ${crpl == null ? 'null' : '0x${crpl!.toByteString(4)}'}, '
        'features: ${features == null ? 'null' : '0x${features!.toByteString(4)}'}, '
        'extraDataLen: ${extraData.length})';
  }
}

/// Config Model App Status (0x803E)
///
/// | Field           | Size (octets) | Description                           |
/// |-----------------|---------------|---------------------------------------|
/// | Status          | 1             | Status code                           |
/// | Element Address | 2             | Address of the element                |
/// | AppKey Index    | 2             | Index of the application key (12-bit) |
/// | Model ID        | 2 or 4        | SIG Model ID (2) or Vendor (4)        |
///
/// For Vendor models the Model ID field is 4 bytes: CompanyID (2) + ModelID (2).
class ConfigModelAppStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Model App Status.
  ConfigModelAppStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configModelAppStatus);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// Model ID of the model the AppKey was bound to or unbound from.
  int? modelId;

  /// Whether the model is a SIG model (2-byte Model ID) or a vendor model (4-byte Model ID).
  bool? isSigModel;

  /// Index of the AppKey that was bound to the model (12-bit).
  int? appKeyIndex;

  /// Company identifier of a vendor model, `null` for a sig model.
  int? companyId;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length != 7 && p.length != 9) {
      return;
    }

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    appKeyIndex = (p[3] & 0xFF) | ((p[4] & 0x0F) << 8);

    if (p.length == 7) {
      modelId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);
      isSigModel = true;
      companyId = null;
      return;
    }

    companyId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);
    modelId = (p[7] & 0xFF) | ((p[8] & 0xFF) << 8);
    isSigModel = false;
  }

  @override
  String toString() {
    return 'ConfigModelAppStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'isSigModel: $isSigModel, '
        'appKeyIndex: ${appKeyIndex == null ? 'null' : '0x${appKeyIndex!.toByteString(3)}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'})';
  }
}

/// Config Node Reset Status (0x804A)
/// Per spec, this status message contains no parameters.
class ConfigNodeResetStatusMessage extends StatusMessage {
  /// Wraps a received Config Node Reset Status.
  ConfigNodeResetStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configNodeResetStatus);

  @override
  void parseStatusParameters() {
    // No parameters to parse; presence of this message indicates node reset.
  }

  @override
  String toString() {
    return 'ConfigNodeResetStatusMessage()';
  }
}

/// Config AppKey List Status (0x8002)
///
/// | Field         | Size (octets) | Description                             |
/// |---------------|---------------|-----------------------------------------|
/// | Status        | 1             | Status code                             |
/// | NetKey Index  | 2             | Index of the NetKey (12-bit)            |
/// | AppKey Indexes| 3 per 2 keys  | Packed list of AppKey indexes (12-bit)  |
///
/// AppKey indexes are packed 2 per 3 bytes (each 12-bit value).
/// Parsing stops when keyIndex2 == 0xFFF (indicates single key in last triplet).
class ConfigAppKeyListStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config AppKey List Status.
  ConfigAppKeyListStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configAppkeyList);
  }

  /// Index of the NetKey the listed AppKeys are bound to (12-bit).
  int? netKeyIndex;

  /// Indexes of the AppKeys bound to the NetKey.
  ///
  /// Empty until [parseStatusParameters] has run. Each parse appends to the list.
  List<int> appKeyIndexes = [];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 3) return;

    final netKeyIndexBytes = p.sublist(1, 3);
    netKeyIndex = MeshUtils.parseSingleKeyIndex(netKeyIndexBytes);

    appKeyIndexes.addAll(MeshUtils.parseKeyIndexList(p.sublist(3)));
  }

  @override
  String toString() {
    final keyStrings = appKeyIndexes.map((k) => '0x${k.toByteString(3)}').join(', ');
    return 'ConfigAppKeyListStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'}, '
        'appKeyIndexes: [$keyStrings])';
  }
}

/// Config Beacon Status (0x800B)
class ConfigBeaconStatusMessage extends StatusMessage {
  /// Wraps a received Config Beacon Status.
  ConfigBeaconStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configBeaconStatus);

  /// State of the Secure Network Beacon, 0x00 for off and 0x01 for on.
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? beacon;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.isEmpty) return;
    beacon = p[0];
  }

  @override
  String toString() {
    return 'ConfigBeaconStatusMessage(beacon: ${beacon == null ? 'null' : '0x${beacon!.toByteString()}'})';
  }
}

/// Config Default TTL Status (0x800E)
class ConfigDefaultTtlStatusMessage extends StatusMessage {
  /// Wraps a received Config Default TTL Status.
  ConfigDefaultTtlStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configDefaultTtlStatus);

  /// Default TTL of the node used for outgoing messages, 0x00 or 0x02-0x7F.
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? ttl;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.isEmpty) return;
    ttl = p[0];
  }

  @override
  String toString() {
    return 'ConfigDefaultTtlStatusMessage(ttl: ${ttl == null ? 'null' : '0x${ttl!.toByteString()}'})';
  }
}

/// Config Friend Status (0x8011)
class ConfigFriendStatusMessage extends StatusMessage {
  /// Wraps a received Config Friend Status.
  ConfigFriendStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configFriendStatus);

  /// State of the Friend feature, 0x00 for disabled, 0x01 for enabled and 0x02 for not supported.
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? friend;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.isEmpty) return;
    friend = p[0];
  }

  @override
  String toString() {
    return 'ConfigFriendStatusMessage(friend: ${friend == null ? 'null' : '0x${friend!.toByteString()}'})';
  }
}

/// Config GATT Proxy Status (0x8014)
class ConfigGattProxyStatusMessage extends StatusMessage {
  /// Wraps a received Config GATT Proxy Status.
  ConfigGattProxyStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configGattProxyStatus);

  /// State of the GATT Proxy feature, 0x00 for disabled, 0x01 for enabled and 0x02 for not supported.
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? gattProxy;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.isEmpty) return;
    gattProxy = p[0];
  }

  @override
  String toString() {
    return 'ConfigGattProxyStatusMessage(gattProxy: ${gattProxy == null ? 'null' : '0x${gattProxy!.toByteString()}'})';
  }
}

/// Config Key Refresh Phase Status (0x8017)
class ConfigKeyRefreshPhaseStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Key Refresh Phase Status.
  ConfigKeyRefreshPhaseStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configKeyRefreshPhaseStatus);
  }

  /// Index of the NetKey whose key refresh phase is reported (12-bit).
  int? netKeyIndex;

  /// Key refresh phase of the NetKey, 0x00 for normal operation and 0x01 or 0x02 for phase 1 or 2.
  int? phase;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 4) return;

    final netKeyIndexBytes = p.sublist(1, 3);
    netKeyIndex = MeshUtils.parseSingleKeyIndex(netKeyIndexBytes);
    phase = p[3];
  }

  @override
  String toString() {
    return 'ConfigKeyRefreshPhaseStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'}, '
        'phase: ${phase == null ? 'null' : '0x${phase!.toByteString()}'})';
  }
}

/// Config Model Publication Status (0x8019)
///
/// | Field                       | Size (octets) | Description                           |
/// |-----------------------------|---------------|---------------------------------------|
/// | Status                      | 1             | Status code                           |
/// | Element Address             | 2             | Address of the element                |
/// | Publish Address             | 2             | Value of the publish address          |
/// | AppKey Index                | 2             | Index of the application key (12-bit) |
/// | Credential Flag             | 1 bit         | Friendship credential flag (bit 12)   |
/// | RFU                         | 3 bits        | Reserved for Future Use               |
/// | Publish TTL                 | 1             | Default TTL value for published msg   |
/// | Publish Period              | 1             | Period for periodic publishing        |
/// | Publish Retransmit Count    | 3 bits        | Number of retransmissions (bits 0-2)  |
/// | Publish Retransmit Interval | 5 bits        | Interval steps (bits 3-7)             |
/// | Model ID                    | 2 or 4        | SIG Model ID (2) or Vendor (4)        |
class ConfigModelPublicationStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Model Publication Status.
  ConfigModelPublicationStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configModelPublicationStatus);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// Address the model publishes to (little-endian).
  int? publishAddress;

  /// Index of the AppKey used for publishing (12-bit).
  int? appKeyIndex;

  /// Whether publishing uses the friendship security material (bit 12 of the AppKey index field).
  bool? credentialFlag;

  /// TTL used for published messages.
  int? publishTtl;

  /// Raw Publish Period byte: step count in the lower 6 bits, step resolution in the upper 2 bits.
  int? publishPeriod;

  /// Number of retransmissions of a published message (0-7, bits 0-2 of the retransmit byte).
  int? retransmitCount;

  /// Retransmit interval in steps (0-31, bits 3-7 of the retransmit byte).
  int? retransmitIntervalSteps;

  /// Model ID of the model the publication belongs to.
  ///
  /// Stays `null` unless the parameters have exactly the length of a SIG or vendor model status.
  /// For a vendor model it is the vendor-assigned part, see [companyId].
  int? modelId;

  /// Company identifier of a vendor model, `null` for a sig model.
  ///
  /// Also `null` unless [parseStatusParameters] has read a SIG or vendor model status.
  int? companyId;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 12) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    publishAddress = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);

    final appKeyIndexByte0 = p[5];
    final appKeyIndexByte1 = p[6] & 0x0F;
    appKeyIndex = appKeyIndexByte0 | (appKeyIndexByte1 << 8);

    credentialFlag = (p[6] & 0x10) != 0;
    publishTtl = p[7];
    publishPeriod = p[8];

    final retransmitByte = p[9];
    retransmitCount = retransmitByte & 0x07;
    retransmitIntervalSteps = (retransmitByte >> 3) & 0x1F;

    if (p.length == 12) {
      // SIG Model
      modelId = (p[10] & 0xFF) | ((p[11] & 0xFF) << 8);
      companyId = null;
    } else if (p.length == 14) {
      // Vendor Model
      companyId = (p[10] & 0xFF) | ((p[11] & 0xFF) << 8);
      modelId = (p[12] & 0xFF) | ((p[13] & 0xFF) << 8);
    }
  }

  @override
  String toString() {
    return 'ConfigModelPublicationStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'publishAddress: ${publishAddress == null ? 'null' : '0x${publishAddress!.toByteString(4)}'}, '
        'appKeyIndex: ${appKeyIndex == null ? 'null' : '0x${appKeyIndex!.toByteString(3)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'})';
  }
}

/// Config Model Subscription Status (0x801F)
class ConfigModelSubscriptionStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Model Subscription Status.
  ConfigModelSubscriptionStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configModelSubscriptionStatus);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// Address that was added to or removed from the subscription list of the model (little-endian).
  int? subscriptionAddress;

  /// Model ID of the model the subscription belongs to.
  ///
  /// Stays `null` unless the parameters have exactly the length of a SIG or vendor model status.
  int? modelId;

  /// Company identifier of a vendor model, `null` for a sig model.
  ///
  /// Also `null` unless [parseStatusParameters] has read a SIG or vendor model status.
  int? companyId;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 7) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    subscriptionAddress = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);

    if (p.length == 7) {
      // SIG Model
      modelId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);
      companyId = null;
    } else if (p.length == 9) {
      // Vendor Model
      companyId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);
      modelId = (p[7] & 0xFF) | ((p[8] & 0xFF) << 8);
    }
  }

  @override
  String toString() {
    return 'ConfigModelSubscriptionStatusMessage(statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'subscriptionAddress: ${subscriptionAddress == null ? 'null' : '0x${subscriptionAddress!.toByteString(4)}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'})';
  }
}

/// Config Network Transmit Status (0x8025)
///
/// | Field                        | Size (octets) | Description                        |
/// |------------------------------|---------------|------------------------------------|
/// | Network Transmit Count       | 3 bits        | Number of transmissions (bits 0-2) |
/// | Network Transmit Interval    | 5 bits        | Interval steps (bits 3-7)          |
///
/// The count and intervalSteps are packed into a single byte:
/// - Bits 2-0: count (0-7)
/// - Bits 7-3: intervalSteps (0-31)
/// - Interval = (intervalSteps + 1) * 10ms
class ConfigNetworkTransmitStatusMessage extends StatusMessage {
  /// Wraps a received Config Network Transmit Status.
  ConfigNetworkTransmitStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configNetworkTransmitStatus);

  /// Number of transmissions of each network message (0-7, bits 0-2).
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? count;

  /// Transmit interval in steps (0-31, bits 3-7); the interval is (intervalSteps + 1) * 10 ms.
  ///
  /// Stays `null` until [parseStatusParameters] has read a parameter byte.
  int? intervalSteps;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.isEmpty) return;

    final transmitByte = p[0];
    count = transmitByte & 0x07;
    intervalSteps = (transmitByte >> 3) & 0x1F;
  }

  @override
  String toString() {
    return 'ConfigNetworkTransmitStatusMessage('
        'count: ${count == null ? 'null' : '0x${count!.toByteString()}'}, '
        'intervalSteps: ${intervalSteps == null ? 'null' : '0x${intervalSteps!.toByteString()}'})';
  }
}

/// Config Relay Status (0x8028)
///
/// | Field                        | Size (octets) | Description                        |
/// |------------------------------|---------------|------------------------------------|
/// | Relay                        | 1             | 0x00 = Off, 0x01 = On              |
/// | Relay Retransmit Count       | 3 bits        | Number of retransmissions (bits 0-2)|
/// | Relay Retransmit Interval    | 5 bits        | Interval steps (bits 3-7)          |
///
/// The retransmitCount and retransmitIntervalSteps are packed into a single byte:
/// - Bits 2-0: retransmitCount (0-7)
/// - Bits 7-3: retransmitIntervalSteps (0-31)
/// - Interval = (retransmitIntervalSteps + 1) * 10ms
class ConfigRelayStatusMessage extends StatusMessage {
  /// Wraps a received Config Relay Status.
  ConfigRelayStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configRelayStatus);

  /// State of the Relay feature, 0x00 for disabled, 0x01 for enabled and 0x02 for not supported.
  ///
  /// Stays `null` until [parseStatusParameters] has read two parameter bytes.
  int? relay;

  /// Number of retransmissions of a relayed message (0-7, bits 0-2 of the retransmit byte).
  ///
  /// Stays `null` until [parseStatusParameters] has read two parameter bytes.
  int? retransmitCount;

  /// Relay retransmit interval in steps (0-31, bits 3-7); the interval is (retransmitIntervalSteps + 1) * 10 ms.
  ///
  /// Stays `null` until [parseStatusParameters] has read two parameter bytes.
  int? retransmitIntervalSteps;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 2) return;
    relay = p[0];
    final retransmitByte = p[1];
    retransmitCount = retransmitByte & 0x07;
    retransmitIntervalSteps = (retransmitByte >> 3) & 0x1F;
  }

  @override
  String toString() {
    return 'ConfigRelayStatusMessage('
        'relay: ${relay == null ? 'null' : '0x${relay!.toByteString()}'}, '
        'retransmitCount: ${retransmitCount == null ? 'null' : '0x${retransmitCount!.toByteString()}'}, '
        'retransmitIntervalSteps: ${retransmitIntervalSteps == null ? 'null' : '0x${retransmitIntervalSteps!.toByteString()}'})';
  }
}

/// Config SIG Model Subscription List (0x802A)
class ConfigSigModelSubscriptionListMessage extends ConfigStatusMessage {
  /// Wraps a received Config SIG Model Subscription List.
  ConfigSigModelSubscriptionListMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configSigModelSubscriptionList);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// SIG Model ID of the model the list belongs to.
  int? modelId;

  /// Addresses in the subscription list of the model, each a 2-byte little-endian value.
  ///
  /// Empty until [parseStatusParameters] has run. Each parse appends to the list.
  List<int> addresses = [];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 5) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    modelId = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);

    // Parse subscription addresses (2 bytes each)
    for (int i = 5; i < p.length; i += 2) {
      if (i + 1 < p.length) {
        final address = (p[i] & 0xFF) | ((p[i + 1] & 0xFF) << 8);
        addresses.add(address);
      }
    }
  }

  @override
  String toString() {
    final addressStrings = addresses.map((a) => '0x${a.toByteString(4)}').join(', ');
    return 'ConfigSigModelSubscriptionListMessage(statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'addresses: (${addresses.length})[$addressStrings])';
  }
}

/// Config Vendor Model Subscription List (0x802C)
class ConfigVendorModelSubscriptionListMessage extends ConfigStatusMessage {
  /// Wraps a received Config Vendor Model Subscription List.
  ConfigVendorModelSubscriptionListMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configVendorModelSubscriptionList);

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// Company identifier of the vendor model.
  int? companyId;

  /// Vendor-assigned Model ID of the model the list belongs to.
  int? modelId;

  /// Addresses in the subscription list of the model, each a 2-byte little-endian value.
  ///
  /// Empty until [parseStatusParameters] has run. Each parse appends to the list.
  List<int> addresses = [];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 7) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    companyId = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);
    modelId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);

    // Parse subscription addresses (2 bytes each)
    for (int i = 7; i < p.length; i += 2) {
      if (i + 1 < p.length) {
        final address = (p[i] & 0xFF) | ((p[i + 1] & 0xFF) << 8);
        addresses.add(address);
      }
    }
  }

  @override
  String toString() {
    final addressStrings = addresses.map((a) => '0x${a.toByteString(4)}').join(', ');
    return 'ConfigVendorModelSubscriptionListMessage(statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'addresses: (${addresses.length})[$addressStrings])';
  }
}

/// Config Low Power Node PollTimeout Status (0x802E)
class ConfigLowPowerNodePollTimeoutStatusMessage extends StatusMessage {
  /// Wraps a received Config Low Power Node PollTimeout Status.
  ConfigLowPowerNodePollTimeoutStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configLowPowerNodePollTimeoutStatus);

  /// Unicast address of the Low Power Node that was queried (little-endian).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least five parameter bytes.
  int? lpnAddress;

  /// PollTimeout of the Low Power Node as a 3-byte little-endian value, in units of 100 ms.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least five parameter bytes.
  int? pollTimeout;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 5) return;

    lpnAddress = (p[0] & 0xFF) | ((p[1] & 0xFF) << 8);
    pollTimeout = (p[2] & 0xFF) | ((p[3] & 0xFF) << 8) | ((p[4] & 0xFF) << 16);
  }

  @override
  String toString() {
    return 'ConfigLowPowerNodePollTimeoutStatusMessage('
        'lpnAddress: ${lpnAddress == null ? 'null' : '0x${lpnAddress!.toByteString(4)}'}, '
        'pollTimeout: ${pollTimeout == null ? 'null' : '0x${pollTimeout!.toByteString(6)}'})';
  }
}

/// Config Heartbeat Publication Status (0x06)
///
/// | Field         | Size (octets) | Description                                  |
/// |---------------|---------------|----------------------------------------------|
/// | Status        | 1             | Status code                                  |
/// | Destination   | 2             | Destination address for heartbeat messages   |
/// | Count Log     | 1             | Number of heartbeat messages (log)           |
/// | Period Log    | 1             | Period between heartbeat messages (log)      |
/// | TTL           | 1             | TTL to be used when sending heartbeat msgs   |
/// | Features      | 2             | Bit field indicating features triggering msg |
/// | NetKey Index  | 2             | Index of the NetKey (12-bit)                 |
///
/// Count Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) messages, 0xFF = indefinitely
/// Period Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) seconds
class ConfigHeartbeatPublicationStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Heartbeat Publication Status.
  ConfigHeartbeatPublicationStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configHeartbeatPublicationStatus);

  /// Destination address of the heartbeat messages (little-endian).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? destination;

  /// Raw Count Log value, see the table of the class.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? countLog;

  /// Raw Period Log value, see the table of the class.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? periodLog;

  /// TTL used when sending heartbeat messages.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? ttl;

  /// Bit field of the features that trigger a heartbeat message (little-endian).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? features;

  /// Index of the NetKey used to send the heartbeat messages (12-bit).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least ten parameter bytes.
  int? netKeyIndex;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 10) return;

    destination = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    countLog = p[3];
    periodLog = p[4];
    ttl = p[5];
    features = (p[6] & 0xFF) | ((p[7] & 0xFF) << 8);

    final netKeyIndexBytes = p.sublist(8, 10);
    netKeyIndex = MeshUtils.parseSingleKeyIndex(netKeyIndexBytes);
  }

  @override
  String toString() {
    return 'ConfigHeartbeatPublicationStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'destination: ${destination == null ? 'null' : '0x${destination!.toByteString(4)}'}, '
        'countLog: ${countLog == null ? 'null' : '0x${countLog!.toByteString()}'}, '
        'periodLog: ${periodLog == null ? 'null' : '0x${periodLog!.toByteString()}'}, '
        'ttl: ${ttl == null ? 'null' : '0x${ttl!.toByteString()}'}, '
        'features: ${features == null ? 'null' : '0x${features!.toByteString(4)}'}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'})';
  }
}

/// Config Heartbeat Subscription Status (0x803C)
///
/// | Field       | Size (octets) | Description                                |
/// |-------------|---------------|--------------------------------------------|
/// | Status      | 1             | Status code                                |
/// | Source      | 2             | Source address for heartbeat messages      |
/// | Destination | 2             | Destination address for heartbeat messages |
/// | Period Log  | 1             | Period for processing heartbeat msgs (log) |
/// | Count Log   | 1             | Number of heartbeats received              |
/// | Min Hops    | 1             | Minimum hops registered                    |
/// | Max Hops    | 1             | Maximum hops registered                    |
///
/// Period Log: 0x00 = disabled, 0x01-0x11 = 2^(n-1) seconds
class ConfigHeartbeatSubscriptionStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Heartbeat Subscription Status.
  ConfigHeartbeatSubscriptionStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configHeartbeatSubscriptionStatus);
  }

  /// Source address of the heartbeat messages to receive (little-endian).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? source;

  /// Destination address of the heartbeat messages to receive (little-endian).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? destination;

  /// Raw Period Log value, see the table of the class.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? periodLog;

  /// Raw Count Log value, the number of heartbeat messages received so far.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? countLog;

  /// Minimum number of hops registered for the received heartbeat messages.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? minHops;

  /// Maximum number of hops registered for the received heartbeat messages.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least nine parameter bytes.
  int? maxHops;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 9) return;

    source = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    destination = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);
    periodLog = p[5];
    countLog = p[6];
    minHops = p[7];
    maxHops = p[8];
  }

  @override
  String toString() {
    return 'ConfigHeartbeatSubscriptionStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'source: ${source == null ? 'null' : '0x${source!.toByteString(4)}'}, '
        'destination: ${destination == null ? 'null' : '0x${destination!.toByteString(4)}'}, '
        'periodLog: ${periodLog == null ? 'null' : '0x${periodLog!.toByteString()}'}, '
        'countLog: ${countLog == null ? 'null' : '0x${countLog!.toByteString()}'}, '
        'minHops: ${minHops == null ? 'null' : '0x${minHops!.toByteString()}'}, '
        'maxHops: ${maxHops == null ? 'null' : '0x${maxHops!.toByteString()}'})';
  }
}

/// Config NetKey List (0x8043)
///
/// | Field          | Size (octets) | Description                            |
/// |----------------|---------------|----------------------------------------|
/// | NetKey Indexes | 3 per 2 keys  | Packed list of NetKey indexes (12-bit) |
///
/// NetKey indexes are packed 2 per 3 bytes (each 12-bit value).
/// Parsing stops when keyIndex2 == 0xFFF (indicates single key in last triplet).
class ConfigNetKeyListMessage {
  /// Wraps a received Config NetKey List and parses its NetKey indexes.
  ConfigNetKeyListMessage(this.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.configNetKeyList) {
    _parseParameters();
  }

  /// Indexes of the NetKeys known to the node.
  ///
  /// Filled while the message is created, empty if the list was empty.
  List<int> netKeyIndexes = [];

  /// The received message this list was parsed from.
  final ReceivedMessage receivedMessage;

  void _parseParameters() {
    final p = receivedMessage.parameters ?? const <int>[];

    netKeyIndexes.addAll(MeshUtils.parseKeyIndexList(p));
  }

  @override
  String toString() {
    final keyStrings = netKeyIndexes.map((k) => '0x${k.toByteString(3)}').join(', ');
    return 'ConfigNetKeyListMessage(netKeyIndexes: [$keyStrings])';
  }
}

/// Config NetKey Status (0x8044)
class ConfigNetKeyStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config NetKey Status.
  ConfigNetKeyStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configNetKeyStatus);
  }

  /// Index of the NetKey the status refers to (12-bit).
  int? netKeyIndex;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 3) return;

    final netKeyIndexBytes = p.sublist(1, 3);
    netKeyIndex = MeshUtils.parseSingleKeyIndex(netKeyIndexBytes);
  }

  @override
  String toString() {
    return 'ConfigNetKeyStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'})';
  }
}

/// Config Node Identity Status (0x8048)
class ConfigNodeIdentityStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Config Node Identity Status.
  ConfigNodeIdentityStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configNodeIdentityStatus);
  }

  /// Index of the NetKey the node identity state belongs to (12-bit).
  int? netKeyIndex;

  /// State of the node identity advertising, 0x00 for stopped, 0x01 for running and 0x02 for not supported.
  int? identity;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 4) return;

    final netKeyIndexBytes = p.sublist(1, 3);
    netKeyIndex = MeshUtils.parseSingleKeyIndex(netKeyIndexBytes);
    identity = p[3];
  }

  @override
  String toString() {
    return 'ConfigNodeIdentityStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'}, '
        'identity: ${identity == null ? 'null' : '0x${identity!.toByteString()}'})';
  }
}

/// Config SIG Model App List (0x804C)
class ConfigSigModelAppListMessage extends ConfigStatusMessage {
  /// Wraps a received Config SIG Model App List.
  ConfigSigModelAppListMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configSigModelAppList);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// SIG Model ID of the model the list belongs to.
  int? modelId;

  /// Indexes of the AppKeys bound to the model.
  ///
  /// Empty until [parseStatusParameters] has run. Each parse appends to the list.
  List<int> appKeyIndexes = [];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 5) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    modelId = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);

    appKeyIndexes.addAll(MeshUtils.parseKeyIndexList(p.sublist(5)));
  }

  @override
  String toString() {
    final keyStrings = appKeyIndexes.map((k) => '0x${k.toByteString(3)}').join(', ');
    return 'ConfigSigModelAppListMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'appKeyIndexes: [$keyStrings])';
  }
}

/// Config Vendor Model App List (0x804E)
class ConfigVendorModelAppListMessage extends ConfigStatusMessage {
  /// Wraps a received Config Vendor Model App List.
  ConfigVendorModelAppListMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == ConfigMessageOpcodes.configVendorModelAppList);
  }

  /// Address of the element that holds the model (little-endian).
  int? elementAddress;

  /// Company identifier of the vendor model.
  int? companyId;

  /// Vendor-assigned Model ID of the model the list belongs to.
  int? modelId;

  /// Indexes of the AppKeys bound to the model.
  ///
  /// Empty until [parseStatusParameters] has run. Each parse appends to the list.
  List<int> appKeyIndexes = [];

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 7) return;

    elementAddress = (p[1] & 0xFF) | ((p[2] & 0xFF) << 8);
    companyId = (p[3] & 0xFF) | ((p[4] & 0xFF) << 8);
    modelId = (p[5] & 0xFF) | ((p[6] & 0xFF) << 8);

    appKeyIndexes.addAll(MeshUtils.parseKeyIndexList(p.sublist(7)));
  }

  @override
  String toString() {
    final keyStrings = appKeyIndexes.map((k) => '0x${k.toByteString(3)}').join(', ');
    return 'ConfigVendorModelAppListMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'elementAddress: ${elementAddress == null ? 'null' : '0x${elementAddress!.toByteString(4)}'}, '
        'companyId: ${companyId == null ? 'null' : '0x${companyId!.toByteString(4)}'}, '
        'modelId: ${modelId == null ? 'null' : '0x${modelId!.toByteString(4)}'}, '
        'appKeyIndexes: [$keyStrings])';
  }
}

/// Directed Forwarding Control Status (0x807D), the response to Directed Forwarding Control Get and Set.
///
/// Parameters are the status code, the NetKey index and five directed forwarding state bytes.
class DirectedForwardingControlStatusMessage extends ConfigStatusMessage {
  /// Wraps a received Directed Forwarding Control Status.
  DirectedForwardingControlStatusMessage(super.receivedMessage) {
    assert(receivedMessage.opcode == DirectedForwardingOpcodes.directedForwardingControlStatus);
  }

  /// Index of the NetKey the directed forwarding states belong to (12-bit).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? netKeyIndex;

  /// Directed Forwarding state of the node for the NetKey, as received (0x00 is disabled, 0x01 is enabled).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? directedForwarding;

  /// Directed Relay state of the node for the NetKey, as received (0x00 is disabled, 0x01 is enabled).
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? directedRelay;

  /// Directed Proxy state of the node for the NetKey, as received.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? directedProxy;

  /// Directed Proxy Use Directed default state of the node for the NetKey, as received.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? directedProxyUseDirectedDefault;

  /// Directed Friend state of the node for the NetKey, as received.
  ///
  /// Stays `null` until [parseStatusParameters] has read at least eight parameter bytes.
  int? directedFriend;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    // status (1) + netKeyIndex (2) + 5 control fields (5) = 8 bytes
    if (p.length < 8) return;
    netKeyIndex = MeshUtils.parseSingleKeyIndex(p.sublist(1, 3));
    directedForwarding = p[3];
    directedRelay = p[4];
    directedProxy = p[5];
    directedProxyUseDirectedDefault = p[6];
    directedFriend = p[7];
  }

  @override
  String toString() {
    return 'DirectedForwardingControlStatusMessage('
        'statusCode: 0x${statusCode.toByteString()}, '
        'netKeyIndex: ${netKeyIndex == null ? 'null' : '0x${netKeyIndex!.toByteString(3)}'}, '
        'directedForwarding: ${directedForwarding == null ? 'null' : '0x${directedForwarding!.toByteString()}'}, '
        'directedRelay: ${directedRelay == null ? 'null' : '0x${directedRelay!.toByteString()}'}, '
        'directedProxy: ${directedProxy == null ? 'null' : '0x${directedProxy!.toByteString()}'}, '
        'directedProxyUseDirectedDefault: ${directedProxyUseDirectedDefault == null ? 'null' : '0x${directedProxyUseDirectedDefault!.toByteString()}'}, '
        'directedFriend: ${directedFriend == null ? 'null' : '0x${directedFriend!.toByteString()}'})';
  }
}

/// SAR Transmitter Status (0x806E, Mesh 1.1)
///
/// Parameters are 4 bytes with the 7 SAR Transmitter state fields packed as 4 bits each:
///
/// | Byte | Bits 3:0                                            | Bits 7:4                                          |
/// |------|-----------------------------------------------------|---------------------------------------------------|
/// | 0    | SAR_Segment_Interval_Step                           | SAR_Unicast_Retransmissions_Count                 |
/// | 1    | SAR_Unicast_Retransmissions_Without_Progress_Count  | SAR_Unicast_Retransmissions_Interval_Step         |
/// | 2    | SAR_Unicast_Retransmissions_Interval_Increment      | SAR_Multicast_Retransmissions_Count               |
/// | 3    | SAR_Multicast_Retransmissions_Interval_Step         | Prohibited (0)                                    |
class SarTransmitterStatusMessage extends StatusMessage {
  /// Wraps a received SAR Transmitter Status.
  SarTransmitterStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == ConfigMessageOpcodes.sarTransmitterStatus);

  /// SAR_Segment_Interval_Step, bits 3-0 of the first parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? segmentIntervalStep;

  /// SAR_Unicast_Retransmissions_Count, bits 7-4 of the first parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? unicastRetransmissionsCount;

  /// SAR_Unicast_Retransmissions_Without_Progress_Count, bits 3-0 of the second parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? unicastRetransmissionsWithoutProgressCount;

  /// SAR_Unicast_Retransmissions_Interval_Step, bits 7-4 of the second parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? unicastRetransmissionsIntervalStep;

  /// SAR_Unicast_Retransmissions_Interval_Increment, bits 3-0 of the third parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? unicastRetransmissionsIntervalIncrement;

  /// SAR_Multicast_Retransmissions_Count, bits 7-4 of the third parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? multicastRetransmissionsCount;

  /// SAR_Multicast_Retransmissions_Interval_Step, bits 3-0 of the fourth parameter byte.
  ///
  /// Stays `null` until [parseStatusParameters] has read four parameter bytes.
  int? multicastRetransmissionsIntervalStep;

  @override
  void parseStatusParameters() {
    final p = receivedMessage.parameters ?? const <int>[];
    if (p.length < 4) return;
    segmentIntervalStep = p[0] & 0x0F;
    unicastRetransmissionsCount = (p[0] >> 4) & 0x0F;
    unicastRetransmissionsWithoutProgressCount = p[1] & 0x0F;
    unicastRetransmissionsIntervalStep = (p[1] >> 4) & 0x0F;
    unicastRetransmissionsIntervalIncrement = p[2] & 0x0F;
    multicastRetransmissionsCount = (p[2] >> 4) & 0x0F;
    multicastRetransmissionsIntervalStep = p[3] & 0x0F;
  }

  @override
  String toString() {
    return 'SarTransmitterStatusMessage('
        'segmentIntervalStep: $segmentIntervalStep, '
        'unicastRetransmissionsCount: $unicastRetransmissionsCount, '
        'unicastRetransmissionsWithoutProgressCount: $unicastRetransmissionsWithoutProgressCount, '
        'unicastRetransmissionsIntervalStep: $unicastRetransmissionsIntervalStep, '
        'unicastRetransmissionsIntervalIncrement: $unicastRetransmissionsIntervalIncrement, '
        'multicastRetransmissionsCount: $multicastRetransmissionsCount, '
        'multicastRetransmissionsIntervalStep: $multicastRetransmissionsIntervalStep)';
  }
}
