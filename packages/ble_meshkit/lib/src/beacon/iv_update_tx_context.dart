/// Retains one immutable transmit epoch until all associated work has finished.
///
/// Writes and segmented transactions use separate handles so they can release
/// their work independently without completing an IV Update too early.
class IvUpdateTxContext {
  /// Created by the network's IV Update coordinator.
  IvUpdateTxContext({
    required List<int> ivIndex,
    required IvUpdateTxContext Function() onRetain,
    required Future<void> Function() onRelease,
  }) : ivIndex = List<int>.unmodifiable(ivIndex),
       _onRetain = onRetain,
       _onRelease = onRelease;

  /// Epoch shared by every layer and retransmission of the retained message.
  final List<int> ivIndex;
  final IvUpdateTxContext Function() _onRetain;
  final Future<void> Function() _onRelease;
  bool _released = false;

  /// Creates another release-once handle for this same epoch.
  IvUpdateTxContext retain() {
    if (_released) {
      throw StateError('Cannot retain a released transmit context');
    }
    return _onRetain();
  }

  /// Releases this handle and rechecks any deferred protocol transition.
  Future<void> release() async {
    if (_released) {
      return;
    }
    _released = true;
    await _onRelease();
  }
}
