import 'package:ble_meshkit_example/nodes/mesh_addressing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('validates the actual contiguous element range before provisioning', () {
    expect(() => MeshAddressing.validateRange(0x7FFF, numberOfElements: 1, minimumAddress: 2), returnsNormally);
    expect(() => MeshAddressing.validateRange(0x7FFF, numberOfElements: 2, minimumAddress: 2), throwsArgumentError);
    expect(() => MeshAddressing.validateRange(2, numberOfElements: 1, minimumAddress: 3), throwsStateError);
    expect(() => MeshAddressing.validateRange(2, numberOfElements: 0, minimumAddress: 2), throwsArgumentError);
    expect(() => MeshAddressing.validateRange(2, numberOfElements: 256, minimumAddress: 2), throwsArgumentError);
  });
}
