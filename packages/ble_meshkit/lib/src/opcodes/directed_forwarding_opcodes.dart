/// Directed Forwarding Configuration message opcodes as defined in the
/// Bluetooth Mesh Protocol Specification v1.1, Section 4.3.9
class DirectedForwardingOpcodes {
  /// Directed Forwarding Control Get (0x807B), acknowledged by [directedForwardingControlStatus].
  static const int directedForwardingControlGet = 0x807B;

  /// Directed Forwarding Control Set (0x807C), acknowledged by [directedForwardingControlStatus].
  static const int directedForwardingControlSet = 0x807C;

  /// Directed Forwarding Control Status (0x807D), the response to Get and Set.
  static const int directedForwardingControlStatus = 0x807D;
}
