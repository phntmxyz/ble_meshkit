import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/beacon/secure_network_beacon.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('MeshTransport Beacon Integration', () {
    late MeshStorage storage;
    late MeshNetworkContext networkContext;
    late List<List<int>> sentData;
    late NoOpTransportDelegator transportDelegator;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = MeshStorage();
      networkContext = MeshNetworkContext(storage: storage);
      addTearDown(networkContext.dispose);
      await storage.storeNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));
      await storage.storeIvState(
        IvUpdateState(
          isInProgress: false,
          ivIndex: HexUtils.fromHex('00000001'),
          normalStartTime: clock.now().subtract(const Duration(hours: 96)),
        ),
      );
      sentData = [];

      transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentData.add(pdu);
        },
        onIncompleteTimerExpired: (src, segO) {},
      );
    });

    tearDown(() async {
      await storage.clear();
      sentData.clear();
    });

    test('should send the specification beacon', () async {
      await storage.storeIvIndex(HexUtils.fromHex('12345678'));
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);

      addTearDown(meshTransport.cancelAllTransactions);

      await meshTransport.sendMeshBeacon();

      // Bluetooth Mesh Protocol v1.1, section 8.4.3, with a complete Proxy header.
      expect(sentData, [HexUtils.fromHex('0101003ecaff672f673370123456788ea261582f364f6f')]);
    });

    test('should authenticate the specification beacon and start IV update', () async {
      await storage.storeIvIndex(HexUtils.fromHex('12345678'));
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Bluetooth Mesh Protocol v1.1, section 8.4.4, independently supplied PDU.
      final beaconPdu = HexUtils.fromHex('0101023ecaff672f67337012345679c2af80ad072a135c');
      await meshTransport.receiveData(beaconPdu);

      // IV should have been updated
      final newIvIndex = await storage.getIvIndex();
      expect(newIvIndex, HexUtils.fromHex('12345679'));
      expect(await storage.getIvUpdateInProgress(), true);
    });

    test('should reject beacon with invalid authentication', () async {
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Create a beacon with wrong network key
      final wrongKey = HexUtils.fromHex('ffffffffffffffffffffffffffffffff');
      final beacon = SecureNetworkBeacon.create(
        networkKey: wrongKey,
        ivIndex: HexUtils.fromHex('00000002'),
        keyRefreshFlag: false,
        ivUpdateFlag: true,
      );
      // Simulate receiving the beacon (with SAR header)
      final beaconPdu = [0xC0 | ProxyPduType.meshBeacon, ...beacon.toPdu()];
      await meshTransport.receiveData(beaconPdu);

      // IV should NOT have been updated
      final currentIvIndex = await storage.getIvIndex();
      expect(HexUtils.int32fromBytes(currentIvIndex!), 1);
      expect(await storage.getIvUpdateInProgress(), false);
    });

    test('should handle IV Update procedure from beacon', () async {
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Step 1: Receive beacon with higher IV and update flag
      final beacon1 = SecureNetworkBeacon.create(
        networkKey: (await storage.getNetworkKey())!,
        ivIndex: HexUtils.fromHex('00000002'),
        keyRefreshFlag: false,
        ivUpdateFlag: true,
      );

      final beaconPdu1 = [0xC0 | ProxyPduType.meshBeacon, ...beacon1.toPdu()];
      await meshTransport.receiveData(beaconPdu1);

      expect(HexUtils.int32fromBytes((await storage.getIvIndex())!), 2);
      expect(await storage.getIvUpdateInProgress(), true);

      // An early normal beacon cannot complete the ordinary 96-hour phase.
      final normalBeacon = SecureNetworkBeacon.create(
        networkKey: (await storage.getNetworkKey())!,
        ivIndex: [0, 0, 0, 2],
        keyRefreshFlag: false,
        ivUpdateFlag: false,
      );
      await meshTransport.receiveData([ProxyPduType.meshBeacon, ...normalBeacon.toPdu()]);
      final state = await meshTransport.ivUpdateManager.getState();
      expect(state.isInProgress, true);
      expect(HexUtils.int32fromBytes(state.ivIndex!), 2);
    });

    test('should automatically announce IV Update with an authenticated beacon', () async {
      final beaconSent = Completer<List<int>>();
      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: NoOpTransportDelegator(
          sendData: (pdu) async {
            beaconSent.complete(pdu);
          },
          onIncompleteTimerExpired: (src, segO) {},
        ),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      await meshTransport.ivUpdateManager.initiateIvUpdate();
      final sentPdu = await beaconSent.future;
      final sentBeacon = SecureNetworkBeacon.fromPdu(sentPdu.sublist(1));
      expect(sentBeacon.ivUpdateFlag, true);
      expect(sentBeacon.ivIndex, [0, 0, 0, 2]);
      expect(sentBeacon.authenticate((await storage.getNetworkKey())!), true);
    });

    test('should handle multiple sequential beacons', () async {
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Receive multiple beacons with same IV
      for (int i = 0; i < 3; i++) {
        final beacon = SecureNetworkBeacon.create(
          networkKey: (await storage.getNetworkKey())!,
          ivIndex: HexUtils.fromHex('00000001'),
          keyRefreshFlag: false,
          ivUpdateFlag: false,
        );

        final beaconPdu = [0xC0 | ProxyPduType.meshBeacon, ...beacon.toPdu()];
        await meshTransport.receiveData(beaconPdu);
      }

      // IV should remain unchanged
      expect(HexUtils.int32fromBytes((await storage.getIvIndex())!), 1);
      expect(await storage.getIvUpdateInProgress(), false);
    });

    test('should ignore corrupted beacon PDU', () async {
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Create corrupted beacon (too short, with SAR header)
      final corruptedPdu = [0xC0 | ProxyPduType.meshBeacon, 0x01, 0x00, 0x01, 0x02];
      await meshTransport.receiveData(corruptedPdu);

      // IV should remain unchanged
      expect(HexUtils.int32fromBytes((await storage.getIvIndex())!), 1);
      expect(await storage.getIvUpdateInProgress(), false);
    });

    test('should access IV Update manager', () async {
      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Access IV Update manager
      final manager = meshTransport.ivUpdateManager;
      expect(manager, isNotNull);

      // Verify we can get state
      final state = await manager.getState();
      expect(state.isInProgress, false);
      expect(HexUtils.int32fromBytes(state.ivIndex!), 1);
    });
  });
}
