import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sequence Number Exhaustion', () {
    late MeshStorage storage;
    late NetworkLayer networkLayer;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      // Initialize SharedPreferences
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);

      // Add a test node
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0);
    });

    test('Exception is thrown when SEQ reaches maximum (0xFFFFFF)', () async {
      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      // Set SEQ to maximum
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0xFFFFFF);

      // This should throw SequenceNumberExhaustedException
      expect(
        () => networkLayer.getNextSequenceNumber(testUnicastAddress),
        throwsA(isA<SequenceNumberExhaustedException>()),
      );
    });

    test('SequenceNumberExhaustedException contains correct information', () async {
      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      await storage.storeNodeSequenceNumber(testUnicastAddress, 0xFFFFFF);

      try {
        await networkLayer.getNextSequenceNumber(testUnicastAddress);
        fail('Should have thrown SequenceNumberExhaustedException');
      } catch (e) {
        expect(e, isA<SequenceNumberExhaustedException>());
        final exception = e as SequenceNumberExhaustedException;
        expect(exception.unicastAddress, testUnicastAddress);
        expect(exception.currentSeq, 0xFFFFFF);
        expect(exception.toString(), contains('0x1'));
        expect(exception.toString(), contains('0xffffff'));
      }
    });

    test('SEQ increments correctly until exhaustion', () async {
      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      // Set SEQ to near maximum
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0xFFFFFD);

      // These should work
      final seq1 = await networkLayer.getNextSequenceNumber(testUnicastAddress);
      expect(HexUtils.int24fromBytes(seq1), 0xFFFFFE);

      final seq2 = await networkLayer.getNextSequenceNumber(testUnicastAddress);
      expect(HexUtils.int24fromBytes(seq2), 0xFFFFFF);

      // This should throw
      expect(
        () => networkLayer.getNextSequenceNumber(testUnicastAddress),
        throwsA(isA<SequenceNumberExhaustedException>()),
      );
    });
  });

  group('MeshTransport SEQ Exhaustion Integration', () {
    late MockMeshStorage storage;
    late MeshTransport meshTransport;
    late MeshNetworkContext networkContext;
    late NoOpTransportDelegator transportDelegator;
    late List<List<int>> sentData;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);
      await storage.storeIvUpdateInProgress(false);
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0);

      sentData = [];
      transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentData.add(pdu);
        },
        onIncompleteTimerExpired: (src, segO) {},
      );

      networkContext = MeshNetworkContext(storage: storage);
      addTearDown(networkContext.dispose);
      meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
    });

    test('IV Update is automatically initiated when SEQ approaches maximum', () async {
      final manager = meshTransport.ivUpdateManager;
      await storage.storeIvState(
        IvUpdateState(
          isInProgress: false,
          ivIndex: testIvIndex,
          normalStartTime: clock.now().subtract(const Duration(hours: 96)),
        ),
      );
      // Set SEQ to trigger warning
      await storage.storeNodeSequenceNumber(testUnicastAddress, manager.sequenceNumberInitiationThreshold);

      // Allocating the next SEQ initiates IV Update.
      await meshTransport.networkLayer.getNextSequenceNumber(testUnicastAddress);

      // Wait a bit for async operations
      await Future.delayed(const Duration(milliseconds: 100));

      // Verify IV Update was initiated
      final ivUpdateInProgress = await storage.getIvUpdateInProgress();
      expect(ivUpdateInProgress, true);

      // Verify IV Index was incremented
      final newIvIndex = await storage.getIvIndex();
      expect(HexUtils.int32fromBytes(newIvIndex!), 2); // Was 1, should be 2 now
    });

    test('IV Update is not initiated twice if already in progress', () async {
      // Manually start IV Update
      await storage.storeIvUpdateInProgress(true);
      await storage.storeIvUpdateStartTime(DateTime.now().millisecondsSinceEpoch);

      final initialIvIndex = await storage.getIvIndex();

      // Set SEQ to trigger warning
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0x800000);

      // This should not initiate another IV Update
      await meshTransport.networkLayer.getNextSequenceNumber(testUnicastAddress);

      await Future.delayed(const Duration(milliseconds: 100));

      // IV Index should not have changed again
      final currentIvIndex = await storage.getIvIndex();
      expect(HexUtils.int32fromBytes(currentIvIndex!), HexUtils.int32fromBytes(initialIvIndex!));
    });

    test('first allocated SEQ is zero after production IV Update completion', () async {
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0x800000);
      final started = clock.now().subtract(const Duration(hours: 96));
      await storage.storeIvState(IvUpdateState(isInProgress: true, ivIndex: testIvIndex, startTime: started));
      final manager = meshTransport.ivUpdateManager;
      await manager.maintain();
      expect(await storage.getIvUpdateInProgress(), isFalse);
      final next = await meshTransport.networkLayer.getNextSequenceNumber(testUnicastAddress);
      expect(HexUtils.int24fromBytes(next), 0);
    });
  });
}
