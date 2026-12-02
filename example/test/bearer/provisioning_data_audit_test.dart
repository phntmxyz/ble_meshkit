import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/provisioning_data_audit.dart';
import 'package:ble_meshkit_example/network/mesh_network_identity.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Mesh Protocol specification, provisioning security sample data (8.17.1),
  // also used by the production ECDH helper's tests in packages/ble_meshkit/test.
  final networkKey = HexUtils.fromHex('efb2255e6422d330088e09bb015ed707');
  final ivIndex = HexUtils.fromHex('01020304');
  final encryptedData = HexUtils.fromHex('d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec2973e0ec50783b10c7');
  late MeshTrafficStore traffic;

  ProvisioningDataAudit createAudit({List<int>? key, List<int>? iv, int address = 0x0b0c}) {
    return ProvisioningDataAudit(
      expectedNetworkKey: key ?? networkKey,
      expectedIvIndex: iv ?? ivIndex,
      expectedUnicastAddress: address,
      traffic: traffic,
      deviceId: 'test-device',
    );
  }

  void observeData(ProvisioningDataAudit audit, [List<int>? encrypted]) {
    final segments = SARHelper().segmentPdu(0x03, [0x07, ...encrypted ?? encryptedData]);
    for (final segment in segments) {
      audit.observeWrite(segment);
    }
  }

  setUp(() {
    traffic = MeshTrafficStore();
    final ecdh = ECDHHelper.newInstance();
    ecdh.generateKeysFromBytes(
      HexUtils.fromHex(
        '2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd'
        '919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f',
      ),
      HexUtils.fromHex('06a516693c9aa31a6084545d0c5db641b48572b97203ddffb7ac73f7d0457663'),
    );
    ecdh
      ..devicePublicKey = HexUtils.fromHex(
        'f465e43ff23d3f1b9dc7dfc04da8758184dbc966204796eccf0d6cf5e16500cc'
        '0201d048bcbbd899eeefc424164e33c201c2b010ca6b4d43a8a155cad8ecb279',
      )
      ..deviceRandom = HexUtils.fromHex('55a2a2bca04cd32ff6f346bd0a0c1a3a')
      ..provisionerRandom = HexUtils.fromHex('8b19ac31d58b124c946209b5db1021b9')
      ..invitePdu = HexUtils.fromHex('00')
      ..capabilitiesPdu = HexUtils.fromHex('0100010000000000000000')
      ..startPdu = HexUtils.fromHex('0000000000');
  });

  tearDown(() {
    traffic.dispose();
    ECDHHelper.newInstance();
  });

  test('authenticates actual segmented specification ciphertext and checks its fields', () {
    final audit = createAudit();

    observeData(audit);

    final identity = MeshNetworkIdentity.fromNetworkKey(networkKey);
    expect(audit.dataSeen, isTrue);
    expect(audit.dataVerified, isTrue);
    expect(traffic.entries.single.isError, isFalse);
    final message = traffic.entries.single.message;
    expect(message, contains('Network ID ${identity.networkIdHex}'));
    expect(message, contains('key index 0x0567; flags 0x00; IV Index 01020304; address 0x0b0c'));
    expect(message, contains('NetKey MATCH; IV Index MATCH; address MATCH'));
  });

  test('accepts a complete frame carrying the known specification ciphertext', () {
    final audit = createAudit();

    audit.observeWrite(HexUtils.fromHex('0307d0bd7f4a89a2ff6222af59a90a60ad58acfe3123356f5cec2973e0ec50783b10c7'));

    expect(audit.dataVerified, isTrue);
  });

  test('reports key, IV and address mismatches separately', () {
    final cases = [
      (audit: createAudit(key: [...networkKey]..[0] ^= 1), expected: 'NetKey MISMATCH; IV Index MATCH; address MATCH'),
      (audit: createAudit(iv: [0, 0, 0, 0]), expected: 'NetKey MATCH; IV Index MISMATCH; address MATCH'),
      (audit: createAudit(address: 0x0002), expected: 'NetKey MATCH; IV Index MATCH; address MISMATCH'),
    ];
    for (final entry in cases) {
      observeData(entry.audit);

      expect(entry.audit.dataSeen, isTrue);
      expect(entry.audit.dataVerified, isFalse);
      expect(traffic.entries.first.isError, isTrue);
      expect(traffic.entries.first.message, contains(entry.expected));
    }
  });

  test('contains authentication failures without exposing exceptions or plaintext', () {
    final audit = createAudit();
    final corrupted = [...encryptedData]..[32] ^= 1;

    expect(() => observeData(audit, corrupted), returnsNormally);

    expect(audit.dataSeen, isTrue);
    expect(audit.dataVerified, isFalse);
    expect(traffic.entries.single.isError, isTrue);
    expect(traffic.entries.single.message, endsWith('FAILED; could not authenticate or decode the local write'));
    expect(traffic.entries.single.details, isNull);
  });

  test('rejects a truncated encrypted payload', () {
    final audit = createAudit();

    observeData(audit, encryptedData.sublist(0, 32));

    expect(audit.dataSeen, isTrue);
    expect(audit.dataVerified, isFalse);
    expect(traffic.entries.single.message, endsWith('FAILED; invalid Provisioning Data length'));
  });

  test('ignores other provisioning opcodes and proxy message types', () {
    final audit = createAudit();

    audit.observeWrite([]);
    // Actual Invite frame from the PB-GATT traffic, including proxy type 0x03.
    audit.observeWrite([0x03, 0x00, 0x0a]);
    audit.observeWrite([0x03, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00]);
    audit.observeWrite([0x00, 0x07, ...encryptedData]);

    expect(audit.dataSeen, isFalse);
    expect(audit.dataVerified, isFalse);
    expect(traffic.entries, isEmpty);
  });

  test('copies expected values and leaves observed frames and ECDH state untouched', () {
    final expectedKey = [...networkKey];
    final expectedIv = [...ivIndex];
    final audit = createAudit(key: expectedKey, iv: expectedIv);
    final frames = SARHelper().segmentPdu(0x03, [0x07, ...encryptedData]);
    final frameCopies = frames.map((frame) => [...frame]).toList();
    final sessionKeyBefore = ECDHHelper.instance().calculateSessionKey();
    expectedKey.fillRange(0, expectedKey.length, 0);
    expectedIv.fillRange(0, expectedIv.length, 0);

    frames.forEach(audit.observeWrite);

    expect(audit.dataVerified, isTrue);
    expect(frames, frameCopies);
    expect(ECDHHelper.instance().calculateSessionKey(), sessionKeyBefore);
  });

  test('clear discards incomplete data instead of mixing provisioning attempts', () {
    final audit = createAudit();
    final frames = SARHelper().segmentPdu(0x03, [0x07, ...encryptedData]);
    audit.observeWrite(frames.first);

    audit.clear();
    audit.observeWrite(frames.last);

    expect(audit.dataSeen, isFalse);
    expect(traffic.entries, isEmpty);
    observeData(audit);
    expect(audit.dataVerified, isTrue);
  });

  test('traffic export contains no network key, session key or complete plaintext', () {
    final audit = createAudit();
    observeData(audit);
    observeData(audit, [...encryptedData]..[32] ^= 1);

    final exported = traffic.export();
    for (final secret in [
      networkKey,
      ECDHHelper.instance().calculateSessionKey(),
      HexUtils.fromHex('efb2255e6422d330088e09bb015ed707056700010203040b0c'),
    ]) {
      expect(exported, isNot(contains(HexUtils.toHex(secret))));
      expect(exported, isNot(contains(secret.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' '))));
      expect(exported, isNot(contains(secret.toString())));
    }
  });
}
