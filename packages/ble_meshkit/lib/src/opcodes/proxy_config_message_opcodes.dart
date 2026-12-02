/// Proxy Configuration Message Opcodes
/// According to Bluetooth Mesh Profile Specification v1.1, Section 6.6
class ProxyConfigMessageOpcodes {
  /// Opcode sent by a Proxy Client to set the proxy filter type.
  static const int setFilterType = 0x00;

  /// Opcode sent by a Proxy Client to add addresses to the proxy filter list.
  static const int addAddress = 0x01;

  /// Opcode sent by a Proxy Client to remove addresses from the proxy filter list.
  static const int removeAddress = 0x02;

  /// Acknowledgment opcode sent by a Proxy Server to a Proxy Client to report the status of the proxy filter list.
  static const int filterStatus = 0x03;

  /// Opcode sent by a Proxy Server to report its directed proxy capabilities, the answer to [directedProxyControl].
  static const int directedProxyCapabilitiesStatus = 0x04;

  /// Opcode sent by a Proxy Client to set whether a Proxy Server uses directed forwarding for it.
  static const int directedProxyControl = 0x05;
}

/// Filter types for proxy configuration
class ProxyConfigMessageFilterType {
  /// Filter type 0x00: only addresses in the list pass the proxy filter (whitelist).
  static const int acceptList = 0x00;

  /// Filter type 0x01: addresses in the list are blocked, all others pass (blacklist).
  static const int rejectList = 0x01;
}
