import 'package:ble_meshkit/ble_meshkit.dart';

/// A coherent view of the actual mesh coordinator and persistent security state.
class MeshNetworkSnapshot {
  const MeshNetworkSnapshot({
    required this.ivState,
    required this.ivIndex,
    required this.txIvIndex,
    required this.provisionerAddress,
    required this.sequenceNumber,
    required this.nextUnicastAddress,
    required this.networkGeneration,
    required this.sequenceThreshold,
    required this.queueSize,
    required this.activeTransactionCount,
    required this.replayFloors,
    required this.updatedAt,
  });

  final IvUpdateState ivState;
  final int ivIndex;
  final int txIvIndex;
  final int provisionerAddress;
  final int sequenceNumber;
  final int? nextUnicastAddress;
  final int networkGeneration;
  final int sequenceThreshold;
  final int queueSize;
  final int activeTransactionCount;
  final Map<int, int?> replayFloors;
  final DateTime updatedAt;
}
