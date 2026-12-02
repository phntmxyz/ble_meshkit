import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/nodes/mesh_composition_element.dart';
import 'package:ble_meshkit_example/nodes/mesh_composition_vendor_model.dart';

/// Validated Composition Data Page 0, including all element addresses.
class MeshComposition {
  MeshComposition._({
    required this.companyId,
    required this.productId,
    required this.versionId,
    required this.crpl,
    required this.features,
    required List<MeshCompositionElement> elements,
  }) : elements = List.unmodifiable(elements);

  /// Rejects unsupported pages and malformed payloads with [FormatException].
  factory MeshComposition.fromStatus(ConfigCompositionDataStatusMessage status, {required int primaryAddress}) {
    if (primaryAddress < 1 || primaryAddress > 0x7FFF) {
      throw ArgumentError.value(primaryAddress, 'primaryAddress', 'Must be a unicast address.');
    }
    final parameters = status.receivedMessage.parameters;
    if (parameters == null || parameters.length < 11 || parameters.any((byte) => byte < 0 || byte > 0xFF)) {
      throw const FormatException('Invalid Composition Data header.');
    }
    if (status.page != 0) {
      throw const FormatException('Only Composition Data Page 0 is supported.');
    }
    final data = status.extraData;
    final elements = <MeshCompositionElement>[];
    var offset = 0;
    int read16(int index) => data[index] | (data[index + 1] << 8);
    while (offset < data.length) {
      if (data.length - offset < 4) {
        throw const FormatException('Truncated Composition Data element header.');
      }
      final location = read16(offset);
      final sigCount = data[offset + 2];
      final vendorCount = data[offset + 3];
      offset += 4;
      if (data.length - offset < sigCount * 2 + vendorCount * 4) {
        throw const FormatException('Truncated Composition Data models.');
      }
      final address = primaryAddress + elements.length;
      if (address > 0x7FFF) {
        throw const FormatException('Composition Data elements exceed the unicast address range.');
      }
      final sigModels = <int>[];
      for (var i = 0; i < sigCount; i++) {
        sigModels.add(read16(offset));
        offset += 2;
      }
      final vendorModels = <MeshCompositionVendorModel>[];
      for (var i = 0; i < vendorCount; i++) {
        vendorModels.add(MeshCompositionVendorModel(companyId: read16(offset), modelId: read16(offset + 2)));
        offset += 4;
      }
      elements.add(
        MeshCompositionElement(address: address, location: location, sigModels: sigModels, vendorModels: vendorModels),
      );
    }
    if (elements.isEmpty) {
      throw const FormatException('Composition Data must contain a primary element.');
    }
    return MeshComposition._(
      companyId: status.companyId!,
      productId: status.productId!,
      versionId: status.versionId!,
      crpl: status.crpl!,
      features: status.features,
      elements: elements,
    );
  }

  /// Restores the display from the library's persisted node, if composition was read.
  static MeshComposition? fromNode(ProvisionedMeshNode node) {
    final primary = node.unicastAddress;
    final storedElements = node.elements;
    if (primary == null ||
        node.companyIdentifier == null ||
        node.productIdentifier == null ||
        node.versionIdentifier == null ||
        node.crpl == null ||
        storedElements == null ||
        storedElements.isEmpty) {
      return null;
    }
    final addresses = storedElements.keys.toList()..sort();
    final elements = <MeshCompositionElement>[];
    for (final address in addresses) {
      final element = storedElements[address]!;
      final models = element.meshModels?.values;
      if (address != primary + elements.length || models == null || models.any((model) => model.modelId == null)) {
        return null;
      }
      elements.add(
        MeshCompositionElement(
          address: address,
          location: element.locationDescriptor ?? 0,
          sigModels: [
            for (final model in models)
              if (!model.isVendorModel) model.modelId!,
          ],
          vendorModels: [
            for (final model in models)
              if (model.isVendorModel) MeshCompositionVendorModel(companyId: model.companyId!, modelId: model.modelId!),
          ],
        ),
      );
    }
    return MeshComposition._(
      companyId: node.companyIdentifier!,
      productId: node.productIdentifier!,
      versionId: node.versionIdentifier!,
      crpl: node.crpl!,
      features: node.nodeFeatures?.toBytes(),
      elements: elements,
    );
  }

  /// Bluetooth SIG company identifier from Page 0.
  final int companyId;

  /// Manufacturer-assigned product identifier.
  final int productId;

  /// Manufacturer-assigned version identifier.
  final int versionId;

  /// Minimum guaranteed replay-protection list capacity.
  final int crpl;

  /// Page 0 feature bits, or null when absent from a legacy stored node.
  final int? features;

  /// Every advertised element in its unicast address order.
  final List<MeshCompositionElement> elements;
}
