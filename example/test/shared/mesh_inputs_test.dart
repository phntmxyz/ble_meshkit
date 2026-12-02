import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Label UUID input accepts canonical and byte forms without changing order', () {
    final canonical = parseMeshLabelUuid('00112233-4455-6677-8899-aabbccddeeff');
    expect(canonical, parseMeshLabelUuid('00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff'));
    expect(canonical?.first, 0);
    expect(canonical?.last, 255);
    expect(parseMeshLabelUuid('00 11'), isNull);
    expect(parseMeshLabelUuid('00112233445566778899aabbccddeefg'), isNull);
  });

  test('publication destinations allow disabling and unicast but require UUIDs for virtual addresses', () {
    for (final address in ['0', '1', '0xC000', '0xFFFF']) {
      expect(meshPublicationAddressValidator(address), isNull);
    }
    for (final address in ['-1', '0x8000', '0xBFFF', '65536']) {
      expect(meshPublicationAddressValidator(address), isNotNull);
    }
  });

  test('accepts signed model values while hexadecimal addresses require a prefix', () {
    expect(parseMeshNumber('-32768'), -32768);
    expect(parseMeshNumber(' 0xC000 '), 0xC000);
    expect(parseMeshNumber('0XFFFF'), 0xFFFF);
    expect(parseMeshNumber('C000'), isNull);
    expect(parseMeshNumber('0x'), isNull);
  });

  test('does not accept an out-of-range or missing protocol value', () {
    expect(meshNumberValidator('0x7FFF', minimum: 1, maximum: 0x7FFF), isNull);
    expect(meshNumberValidator('0x8000', minimum: 1, maximum: 0x7FFF), isNotNull);
    expect(meshNumberValidator('0', minimum: 1), isNotNull);
    expect(meshNumberValidator(null), isNotNull);
    expect(meshNumberValidator('-32768', minimum: -32768, maximum: 32767), isNull);
    expect(meshNumberValidator('32768', minimum: -32768, maximum: 32767), isNotNull);
  });
}
