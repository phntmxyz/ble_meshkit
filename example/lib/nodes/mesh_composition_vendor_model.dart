/// A vendor model identifier for inspection and standard AppKey binding.
class MeshCompositionVendorModel {
  /// Identifies a model within its company namespace.
  const MeshCompositionVendorModel({required this.companyId, required this.modelId});

  /// Bluetooth SIG company identifier.
  final int companyId;

  /// Model identifier assigned by the vendor.
  final int modelId;
}
