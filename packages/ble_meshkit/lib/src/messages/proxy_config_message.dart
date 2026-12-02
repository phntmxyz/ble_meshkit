import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/opcodes/proxy_config_message_opcodes.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';

/// Proxy Configuration Messages
///
/// These messages are used to configure the proxy filter on a Proxy Server.
/// They are sent over the Proxy Configuration PDU (PDU Type 0x02).
/// CTL = 1, TTL = 0, DST = 0x0000 (unassigned address)
class ProxyConfigMessage extends ControlMessage {
  ProxyConfigMessage._({required super.opcode, required super.parameters})
    : super(pduType: ProxyPduType.proxyConfiguration) {
    dst = HexUtils.int16toBytes(0x0000);
  }

  /// Creates a Set Filter Type message
  ///
  /// | Field       | Size (octets) | Description                      |
  /// |-------------|---------------|----------------------------------|
  /// | Opcode      | 1             | 0x00                             |
  /// | Filter Type | 1             | 0x00 = Whitelist, 0x01 = Blacklist|
  ///
  /// Sets the proxy filter type to either accept list (whitelist) or reject list (blacklist).
  factory ProxyConfigMessage.setFilterType({required int filterType}) {
    assert(filterType == 0x00 || filterType == 0x01, 'Filter type must be 0x00 (whitelist) or 0x01 (blacklist)');

    return ProxyConfigMessage._(opcode: ProxyConfigMessageOpcodes.setFilterType, parameters: [filterType]);
  }

  /// Creates an Add Address message
  ///
  /// | Field     | Size (octets) | Description                           |
  /// |-----------|---------------|---------------------------------------|
  /// | Opcode    | 1             | 0x01                                  |
  /// | Addresses | 2 per address | List of addresses to add (big-endian)   |
  ///
  /// Adds one or more addresses to the proxy filter list.
  factory ProxyConfigMessage.addAddress({required List<int> addresses}) {
    assert(addresses.isNotEmpty, 'At least one address must be provided');

    final parameters = <int>[];
    for (final address in addresses) {
      parameters.addAll(HexUtils.int16toBytes(address));
    }

    return ProxyConfigMessage._(opcode: ProxyConfigMessageOpcodes.addAddress, parameters: parameters);
  }

  /// Creates a Remove Address message
  ///
  /// | Field     | Size (octets) | Description                              |
  /// |-----------|---------------|------------------------------------------|
  /// | Opcode    | 1             | 0x02                                     |
  /// | Addresses | 2 per address | List of addresses to remove (big-endian)   |
  ///
  /// Removes one or more addresses from the proxy filter list.
  factory ProxyConfigMessage.removeAddress({required List<int> addresses}) {
    assert(addresses.isNotEmpty, 'At least one address must be provided');

    final parameters = <int>[];
    for (final address in addresses) {
      parameters.addAll(HexUtils.int16toBytes(address));
    }

    return ProxyConfigMessage._(opcode: ProxyConfigMessageOpcodes.removeAddress, parameters: parameters);
  }

  /// Builds the complete Proxy Configuration PDU
  /// Returns the opcode byte followed by the parameters.
  List<int> build() {
    return [opcode!, ...parameters ?? []];
  }
}

/// Proxy Filter Status Message
///
/// | Field       | Size (octets) | Description                      |
/// |-------------|---------------|----------------------------------|
/// | Opcode      | 1             | 0x03                             |
/// | Filter Type | 1             | 0x00 = Whitelist, 0x01 = Blacklist|
/// | List Size   | 2             | Address count (big-endian)        |
///
/// Reports the current proxy filter type and the number of addresses in the filter list.
class ProxyFilterStatusMessage extends StatusMessage {
  /// Wraps a received Proxy Filter Status.
  ProxyFilterStatusMessage(super.receivedMessage);

  /// Proxy filter type, [ProxyConfigMessageFilterType.acceptList] or [ProxyConfigMessageFilterType.rejectList].
  ///
  /// Stays `null` until [parseStatusParameters] has run with exactly three parameter bytes.
  int? filterType;

  /// Number of addresses in the proxy filter list, a 16-bit big-endian value.
  ///
  /// Stays `null` until [parseStatusParameters] has run with exactly three parameter bytes.
  int? listSize;

  /// Whether the filter is an accept list, or `null` if [filterType] is not known yet.
  bool? get isAcceptList {
    if (filterType == null) return null;
    return filterType == ProxyConfigMessageFilterType.acceptList;
  }

  @override
  void parseStatusParameters() {
    final parameters = receivedMessage.parameters ?? const <int>[];
    if (parameters.length != 3) {
      return;
    }
    filterType = parameters[0];
    listSize = HexUtils.int16fromBytes(parameters.sublist(1, 3));
  }

  @override
  String toString() {
    return 'ProxyFilterStatusMessage(acceptList: $isAcceptList, listSize: $listSize)';
  }
}

/// Directed Proxy Capabilities Status Message
///
/// | Field         | Size (octets) | Description                                                   |
/// |---------------|---------------|---------------------------------------------------------------|
/// | Opcode        | 1             | 0x04                                                          |
/// | Directed_Proxy| 1             | Current Directed Proxy state                                  |
/// | Use_Directed  | 1             | Indicates if directed forwarding is used for Proxy Client msgs|
///
/// Reports the current directed proxy capabilities (see Bluetooth Mesh Profile v1.1, 6.6.5).
class DirectedProxyCapabilitiesStatusMessage extends StatusMessage {
  /// Wraps a received Directed Proxy Capabilities Status.
  DirectedProxyCapabilitiesStatusMessage(super.receivedMessage);

  /// Current Directed Proxy state, 0x00 is disabled and 0x01 is enabled.
  ///
  /// Stays `null` until [parseStatusParameters] has run with exactly two parameter bytes.
  int? directedProxy;

  /// Whether directed forwarding is used for Proxy Client messages, see [useDirectedDescription].
  ///
  /// Stays `null` until [parseStatusParameters] has run with exactly two parameter bytes.
  int? useDirected;

  /// Whether [directedProxy] is 0x01, or `null` if it is not known yet.
  bool? get isDirectedProxyEnabled {
    if (directedProxy == null) return null;
    return directedProxy == 0x01;
  }

  /// Whether [useDirected] is 0x01, or `null` if it is not known yet.
  bool? get isUseDirectedEnabled {
    if (useDirected == null) return null;
    return useDirected == 0x01;
  }

  @override
  void parseStatusParameters() {
    final parameters = receivedMessage.parameters ?? const <int>[];
    if (parameters.length != 2) {
      return;
    }
    directedProxy = parameters[0];
    useDirected = parameters[1];
  }

  /// Helper to get human-readable meaning for useDirected
  String get useDirectedDescription {
    if (useDirected == null) return 'unknown';
    switch (useDirected) {
      case 0x00:
        return 'Disable (Directed forwarding is not used for Proxy Client messages)';
      case 0x01:
        return 'Enable (Directed forwarding is used for Proxy Client messages)';
      default:
        return 'Prohibited (value: ${useDirected?.toRadixString(16)})';
    }
  }

  @override
  String toString() {
    return 'DirectedProxyCapabilitiesStatusMessage('
        'directedProxy: $directedProxy, '
        'useDirected: $useDirected ($useDirectedDescription))';
  }
}
