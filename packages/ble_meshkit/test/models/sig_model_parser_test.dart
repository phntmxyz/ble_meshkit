import 'package:ble_meshkit/src/models/sig_model_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// Model IDs from the Bluetooth Assigned Numbers, Mesh Model Identifiers.
void main() {
  test('Directed Forwarding Configuration models are 0x0006 and 0x0007 and use the Device Key', () {
    expect(SigModelParser.getSigModel(0x0006).modelName, 'Directed Forwarding Configuration Server');
    expect(SigModelParser.getSigModel(0x0007).modelName, 'Directed Forwarding Configuration Client');
    expect(SigModelParser.usesDeviceKey(0x0006), isTrue);
    expect(SigModelParser.usesDeviceKey(0x0007), isTrue);
  });

  test('Bridge Configuration models are 0x0008 and 0x0009', () {
    expect(SigModelParser.getSigModel(0x0008).modelName, 'Bridge Configuration Server');
    expect(SigModelParser.getSigModel(0x0009).modelName, 'Bridge Configuration Client');
  });

  test('unassigned Model IDs after 0x0015 are unknown', () {
    for (final modelId in [0x0016, 0x0017, 0x0018, 0x0019]) {
      expect(SigModelParser.getSigModel(modelId).modelName, '0x00${modelId.toRadixString(16).toUpperCase()}');
      expect(SigModelParser.usesDeviceKey(modelId), isFalse);
    }
  });
}
