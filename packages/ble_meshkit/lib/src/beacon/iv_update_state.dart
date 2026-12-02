/// Persisted state of the network's IV Update procedure.
class IvUpdateState {
  /// Creates the state.
  ///
  /// [ivIndex] is copied into an unmodifiable list.
  IvUpdateState({
    required this.isInProgress,
    required List<int>? ivIndex,
    this.startTime,
    this.normalStartTime,
    this.lastRecoveryTime,
    this.lastInitiationTime,
    this.phaseTimingExempt = false,
  }) : ivIndex = ivIndex == null ? null : List<int>.unmodifiable(ivIndex);

  /// Whether the network is in IV Update in Progress.
  final bool isInProgress;

  /// Current network IV Index, absent before network initialization.
  final List<int>? ivIndex;

  /// Beginning of the current IV Update in Progress period.
  final DateTime? startTime;

  /// Beginning of the current Normal Operation period.
  final DateTime? normalStartTime;

  /// Most recent accepted IV Index Recovery.
  final DateTime? lastRecoveryTime;

  /// Most recent ordinary IV Update start, locally requested or observed.
  final DateTime? lastInitiationTime;

  /// Whether the recovered phase is exempt from the usual minimum duration.
  final bool phaseTimingExempt;
}
