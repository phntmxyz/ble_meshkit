import 'package:ble_meshkit/src/beacon/secure_network_beacon.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SecureNetworkBeacon', () {
    final networkKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
    final ivIndex = HexUtils.fromHex('12345678');

    // Bluetooth Mesh Protocol v1.1, sections 8.4.3–8.4.5. These expected PDUs
    // come from the specification, independently of our beacon implementation.
    final specificationVectors = [
      (
        name: 'normal operation',
        pdu: '01003ecaff672f673370123456788ea261582f364f6f',
        ivIndex: '12345678',
        ivUpdate: false,
      ),
      (
        name: 'IV update in progress',
        pdu: '01023ecaff672f67337012345679c2af80ad072a135c',
        ivIndex: '12345679',
        ivUpdate: true,
      ),
      (
        name: 'IV update complete',
        pdu: '01003ecaff672f67337012345679c62f09e4c957f59d',
        ivIndex: '12345679',
        ivUpdate: false,
      ),
    ];

    for (final vector in specificationVectors) {
      test('should create the specification beacon for ${vector.name}', () {
        final beacon = SecureNetworkBeacon.create(
          networkKey: networkKey,
          ivIndex: HexUtils.fromHex(vector.ivIndex),
          keyRefreshFlag: false,
          ivUpdateFlag: vector.ivUpdate,
        );

        expect(beacon.toPdu(), HexUtils.fromHex(vector.pdu));
      });

      test('should authenticate the specification beacon for ${vector.name}', () {
        final beacon = SecureNetworkBeacon.fromPdu(HexUtils.fromHex(vector.pdu));

        expect(beacon.ivIndex, HexUtils.fromHex(vector.ivIndex));
        expect(beacon.ivUpdateFlag, vector.ivUpdate);
        expect(beacon.authenticate(networkKey), true);
      });
    }

    test('should create beacon with correct structure', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      expect(beacon.ivIndex, ivIndex);
      expect(beacon.keyRefreshFlag, false);
      expect(beacon.ivUpdateFlag, false);
      expect(beacon.flags, 0x00);
      expect(beacon.networkId.length, 8);
      expect(beacon.authenticationValue.length, 8);
    });

    test('should create beacon with IV Update flag set', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: true,
      );

      expect(beacon.ivUpdateFlag, true);
      expect(beacon.keyRefreshFlag, false);
      expect(beacon.flags, 0x02);
    });

    test('should create beacon with Key Refresh flag set', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: true,
        ivUpdateFlag: false,
      );

      expect(beacon.keyRefreshFlag, true);
      expect(beacon.ivUpdateFlag, false);
      expect(beacon.flags, 0x01);
    });

    test('should create beacon with both flags set', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: true,
        ivUpdateFlag: true,
      );

      expect(beacon.keyRefreshFlag, true);
      expect(beacon.ivUpdateFlag, true);
      expect(beacon.flags, 0x03);
    });

    test('should convert to PDU format', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      final pdu = beacon.toPdu();

      // Verify structure
      expect(pdu.length, 22);
      expect(pdu[0], SecureNetworkBeacon.beaconType); // Beacon type
      expect(pdu[1], 0x00); // Flags
      expect(pdu.sublist(10, 14), ivIndex); // IV Index
    });

    test('should parse beacon from PDU', () {
      // Create a beacon and convert to PDU
      final originalBeacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: true,
      );
      final pdu = originalBeacon.toPdu();

      // Parse back from PDU
      final parsedBeacon = SecureNetworkBeacon.fromPdu(pdu);

      expect(parsedBeacon.flags, originalBeacon.flags);
      expect(parsedBeacon.networkId, originalBeacon.networkId);
      expect(parsedBeacon.ivIndex, originalBeacon.ivIndex);
      expect(parsedBeacon.authenticationValue, originalBeacon.authenticationValue);
      expect(parsedBeacon.ivUpdateFlag, true);
      expect(parsedBeacon.keyRefreshFlag, false);
    });

    test('should authenticate valid beacon', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      final isValid = beacon.authenticate(networkKey);
      expect(isValid, true);
    });

    test('should reject beacon with wrong network key', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      final wrongKey = HexUtils.fromHex('ffffffffffffffffffffffffffffffff');
      final isValid = beacon.authenticate(wrongKey);
      expect(isValid, false);
    });

    test('should reject beacon with modified authentication value', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      // Modify the authentication value
      beacon.authenticationValue[0] ^= 0xFF;

      final isValid = beacon.authenticate(networkKey);
      expect(isValid, false);
    });

    test('should reject beacon with modified flags', () {
      final beacon = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      // Save original auth value
      final originalAuthValue = List<int>.from(beacon.authenticationValue);

      // Modify flags without recalculating auth
      beacon.flags = 0x03;

      final isValid = beacon.authenticate(networkKey);
      expect(isValid, false);

      // Restore original
      beacon.flags = 0x00;
      beacon.authenticationValue
        ..clear()
        ..addAll(originalAuthValue);
    });

    test('should throw on invalid PDU length', () {
      final shortPdu = [0x01, 0x00, 0x01, 0x02, 0x03]; // Too short

      expect(() => SecureNetworkBeacon.fromPdu(shortPdu), throwsA(isA<Exception>()));
    });

    test('should throw on invalid beacon type', () {
      final invalidPdu = List<int>.filled(22, 0);
      invalidPdu[0] = 0x00; // Wrong beacon type

      expect(() => SecureNetworkBeacon.fromPdu(invalidPdu), throwsA(isA<Exception>()));
    });

    test('should handle round trip PDU conversion', () {
      final beacon1 = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: true,
        ivUpdateFlag: true,
      );

      final pdu = beacon1.toPdu();
      final beacon2 = SecureNetworkBeacon.fromPdu(pdu);
      final pdu2 = beacon2.toPdu();

      expect(pdu, pdu2);
      expect(beacon2.authenticate(networkKey), true);
    });

    test('should generate different Network IDs for different keys', () {
      final beacon1 = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      final differentKey = HexUtils.fromHex('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
      final beacon2 = SecureNetworkBeacon.create(
        networkKey: differentKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      expect(beacon1.networkId, isNot(equals(beacon2.networkId)));
    });

    test('should generate same Network ID for same key', () {
      final beacon1 = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: ivIndex,
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );

      final beacon2 = SecureNetworkBeacon.create(
        networkKey: networkKey,
        ivIndex: HexUtils.fromHex('87654321'), // Different IV Index
        keyRefreshFlag: true, // Different flags
        ivUpdateFlag: true,
      );

      // Network ID should be same (derived only from network key)
      expect(beacon1.networkId, beacon2.networkId);
    });
  });
}
