/// One received status, independent of form inputs or saved composition data.
class MeshStatusObservation {
  const MeshStatusObservation({
    required this.source,
    required this.opcode,
    required this.timestamp,
    required this.proxyLabel,
    required this.description,
    required this.parameters,
  });

  final int source;
  final int opcode;
  final DateTime timestamp;
  final String proxyLabel;
  final String description;
  final String parameters;
}
