/// A command attempt. A matching status is an observation, not a transaction ID.
class MeshCommandRecord {
  MeshCommandRecord({
    required this.label,
    required this.destination,
    required this.proxyLabel,
    required this.timestamp,
    required this.expectedOpcode,
  });

  final String label;
  final int? destination;
  final String proxyLabel;
  final DateTime timestamp;
  final int? expectedOpcode;
  Duration? elapsed;
  String outcome = 'Awaiting status';
  bool failed = false;
}
