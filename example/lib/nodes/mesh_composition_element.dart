import 'package:ble_meshkit_example/nodes/mesh_composition_vendor_model.dart';

/// One element and its advertised models from Composition Data Page 0.
class MeshCompositionElement {
  /// Keeps the parsed model lists immutable for controller and UI consumers.
  MeshCompositionElement({
    required this.address,
    required this.location,
    required List<int> sigModels,
    required List<MeshCompositionVendorModel> vendorModels,
  }) : sigModels = List.unmodifiable(sigModels),
       vendorModels = List.unmodifiable(vendorModels);

  /// Element unicast address, derived from the node primary address.
  final int address;

  /// Bluetooth Location Descriptor from the composition element header.
  final int location;

  /// Standard model identifiers available on this element.
  final List<int> sigModels;

  /// Vendor identifiers available for display and standard AppKey binding.
  final List<MeshCompositionVendorModel> vendorModels;
}
