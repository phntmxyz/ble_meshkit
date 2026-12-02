/// Confirmed bindings and per-model failures from one node setup attempt.
class MeshNodeSetupResult {
  MeshNodeSetupResult({required this.bound, required this.skipped, required List<String> failures})
    : failures = List.unmodifiable(failures);

  /// Bindings acknowledged with a successful Config Model App Status.
  final int bound;

  /// Device-Key-only models, which cannot be bound to an AppKey.
  final int skipped;

  /// Rejected bindings, including their element/model identifiers and status.
  final List<String> failures;
}
