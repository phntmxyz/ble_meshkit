import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';

/// Uses the library's model catalog while retaining the exact protocol ID.
String sigModelLabel(int modelId) {
  final model = SigModelParser.getSigModel(modelId);
  final id = 'SIG ${meshHex(modelId)}';
  return model is UnknownModel ? id : '${model.modelName} · $id';
}

/// Shows a vendor model by its company and model ID, which are the only facts a Composition Data page establishes.
String vendorModelLabel({required int companyId, required int modelId}) =>
    'Vendor ${meshHex(companyId)}:${meshHex(modelId)}';
