import 'package:ble_meshkit_example/nodes/mesh_model_labels.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('vendor models are labelled by company and model ID only', () {
    expect(vendorModelLabel(companyId: 0x10E0, modelId: 0x0000), 'Vendor 0x10E0:0x0000');
    expect(vendorModelLabel(companyId: 0x01A8, modelId: 0xFFFF), 'Vendor 0x01A8:0xFFFF');
  });
}
