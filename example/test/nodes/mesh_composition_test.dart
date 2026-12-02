import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/nodes/mesh_composition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MeshComposition.fromStatus', () {
    test('parses all element addresses and separates SIG and vendor models', () {
      final composition = MeshComposition.fromStatus(
        _status([0x34, 0x12, 2, 1, 0x00, 0x10, 0x00, 0x13, 0xAB, 0xCD, 0x02, 0x01, 0x78, 0x56, 1, 0, 0x02, 0x10]),
        primaryAddress: 0x100,
      );

      expect(composition.companyId, 0x1234);
      expect(composition.productId, 0x5678);
      expect(composition.versionId, 0x0102);
      expect(composition.crpl, 0x0080);
      expect(composition.features, 0x0003);
      expect(composition.elements.map((element) => element.address), [0x100, 0x101]);
      expect(composition.elements.first.location, 0x1234);
      expect(composition.elements.first.sigModels, [0x1000, 0x1300]);
      expect(composition.elements.first.vendorModels.single.companyId, 0xCDAB);
      expect(composition.elements.first.vendorModels.single.modelId, 0x0102);
      expect(composition.elements.last.location, 0x5678);
      expect(composition.elements.last.sigModels, [0x1002]);
      expect(composition.elements.last.vendorModels, isEmpty);
      expect(() => composition.elements.clear(), throwsUnsupportedError);
      expect(() => composition.elements.first.sigModels.clear(), throwsUnsupportedError);
    });

    test('accepts an element without models', () {
      final composition = MeshComposition.fromStatus(_status([0, 0, 0, 0]), primaryAddress: 2);

      expect(composition.elements.single.address, 2);
      expect(composition.elements.single.sigModels, isEmpty);
      expect(composition.elements.single.vendorModels, isEmpty);
    });

    test('rejects unsupported pages', () {
      expect(
        () => MeshComposition.fromStatus(_status([0, 0, 0, 0], page: 1), primaryAddress: 2),
        throwsFormatException,
      );
    });

    test('rejects a truncated composition header', () {
      final status = ConfigCompositionDataStatusMessage(
        ReceivedMessage()
          ..opcode = ConfigMessageOpcodes.configCompositionDataStatus
          ..parameters = [0, 1, 2],
      );
      expect(() => MeshComposition.fromStatus(status, primaryAddress: 2), throwsFormatException);
    });

    test('rejects missing primary element and truncated element or model lists', () {
      for (final data in <List<int>>[
        [],
        [0, 0, 0],
        [0, 0, 1, 0, 0],
        [0, 0, 0, 1, 0, 0, 0],
        [0, 0, 0, 0, 0],
      ]) {
        expect(() => MeshComposition.fromStatus(_status(data), primaryAddress: 2), throwsFormatException);
      }
    });

    test('rejects invalid bytes and overflowing element addresses', () {
      expect(() => MeshComposition.fromStatus(_status([0, 0, 0, 0x100]), primaryAddress: 2), throwsFormatException);
      expect(
        () => MeshComposition.fromStatus(_status([0, 0, 0, 0, 0, 0, 0, 0]), primaryAddress: 0x7FFF),
        throwsFormatException,
      );
      expect(() => MeshComposition.fromStatus(_status([0, 0, 0, 0]), primaryAddress: 0), throwsArgumentError);
    });
  });
}

ConfigCompositionDataStatusMessage _status(List<int> elements, {int page = 0}) {
  return ConfigCompositionDataStatusMessage(
    ReceivedMessage()
      ..opcode = ConfigMessageOpcodes.configCompositionDataStatus
      ..parameters = [page, 0x34, 0x12, 0x78, 0x56, 0x02, 0x01, 0x80, 0x00, 0x03, 0x00, ...elements],
  );
}
