/// Access Layer of the Bluetooth Mesh stack.
class AccessLayer {
  /// Builds the access payload from the encoded [opcode] followed by the [parameters].
  static List<int> createAccessMessage({required List<int> opcode, required List<int> parameters}) {
    return [...opcode, ...parameters];
  }
}
