/// Opcodes of the Lower Transport control messages that are handled by this package.
class TransportLayerOpcodes {
  /// Lower transport layer reserved opcode for segment acknowledgment.
  static const int sarAckOpcode = 0x00;

  /// Lower transport layer reserved opcode for heartbeats.
  static const int heartbeatOpcode = 0x0A;
}
