/// A source cannot send again until its transmission IV Index advances.
class SequenceNumberExhaustedException implements Exception {
  /// Creates the exception for the source [unicastAddress] whose last reserved sequence number is [currentSeq].
  SequenceNumberExhaustedException({required this.unicastAddress, required this.currentSeq});

  /// Source whose 24-bit sequence space is exhausted.
  final int unicastAddress;

  /// Last reserved sequence number.
  final int currentSeq;

  @override
  String toString() {
    return 'SequenceNumberExhaustedException: Node 0x${unicastAddress.toRadixString(16)} '
        'has exhausted its sequence number (SEQ = 0x${currentSeq.toRadixString(16).padLeft(6, '0')}). '
        'An IV Index Update must be performed before this node can send more messages.';
  }
}
