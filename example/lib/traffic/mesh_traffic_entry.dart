/// One diagnostic event; timestamps use wall time even when local time advances.
class MeshTrafficEntry {
  const MeshTrafficEntry({
    required this.timestamp,
    required this.category,
    required this.message,
    this.details,
    this.isError = false,
  });

  final DateTime timestamp;
  final String category;
  final String message;
  final String? details;
  final bool isError;
}
