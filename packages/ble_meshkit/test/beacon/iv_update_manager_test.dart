import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/sequence_number_exhausted_exception.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('IV Update procedure', () {
    late MeshStorage storage;
    late IvUpdateManager manager;
    late DateTime now;

    setUp(() async {
      now = DateTime.utc(2026, 10, 8);
      SharedPreferences.setMockInitialValues({});
      storage = MeshStorage();
      await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1));
      await storage.storeIvState(
        IvUpdateState(
          ivIndex: HexUtils.int32toBytes(7),
          isInProgress: false,
          normalStartTime: now.subtract(const Duration(hours: 96)),
        ),
      );
      manager = IvUpdateManager(storage: storage);
    });

    tearDown(() {
      manager.dispose();
    });

    void testWithClock(String name, Future<void> Function() body) {
      test(name, () async {
        await withClock(Clock(() => now), body);
      });
    }

    testWithClock('normal operation transmits current and receives both epochs', () async {
      expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(7));
      expect(await manager.getIvIndexForReception(1), HexUtils.int32toBytes(7));
      expect(await manager.getIvIndexForReception(0), HexUtils.int32toBytes(6));
    });

    testWithClock('progress transmits previous and receives both epochs', () async {
      await manager.initiateIvUpdate();
      expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(7));
      expect(await manager.getIvIndexForReception(0), HexUtils.int32toBytes(8));
      expect(await manager.getIvIndexForReception(1), HexUtils.int32toBytes(7));
    });

    testWithClock('IV zero has no previous receive epoch', () async {
      manager.dispose();
      await storage.clear();
      manager = IvUpdateManager(storage: storage);
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(0), isInProgress: false, normalStartTime: now),
      );
      expect(await manager.getIvIndexForReception(0), HexUtils.int32toBytes(0));
      expect(await manager.getIvIndexForReception(1), isNull);
    });

    testWithClock('a local start waits for 96 hours in normal operation', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false, normalStartTime: now),
      );
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, false);
      now = now.add(const Duration(hours: 96));
      expect(await manager.maintain(), true);
      expect((await storage.getIvState()).isInProgress, true);
    });

    testWithClock('rewinding timing history applies a pending local start at once', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false, normalStartTime: now),
      );
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, false);
      expect(await manager.rewindTimingHistory(const Duration(hours: 200)), true);
      final state = await storage.getIvState();
      expect(state.isInProgress, true);
      expect(state.ivIndex, HexUtils.int32toBytes(8));
    });

    testWithClock('rewinding timing history completes an update in progress', () async {
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, true);
      expect(await manager.rewindTimingHistory(const Duration(hours: 200)), true);
      final state = await storage.getIvState();
      expect(state.isInProgress, false);
      expect(state.ivIndex, HexUtils.int32toBytes(8));
      expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(8));
    });

    testWithClock('rewinding timing history keeps the IV Index, phase and sequence numbers', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false, normalStartTime: now),
      );
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
      expect(await manager.rewindTimingHistory(const Duration(hours: 200)), false);
      final state = await storage.getIvState();
      expect(state.isInProgress, false);
      expect(state.ivIndex, HexUtils.int32toBytes(7));
      expect(state.normalStartTime, now.subtract(const Duration(hours: 200)));
      expect(await storage.getNodeSequenceNumber(1), 0);
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, true);
    });

    testWithClock('rewinding timing history rejects a negative amount', () async {
      expect(() => manager.rewindTimingHistory(const Duration(hours: -1)), throwsArgumentError);
      expect((await storage.getIvState()).normalStartTime, now.subtract(const Duration(hours: 96)));
    });

    testWithClock('a one-step peer update preserves the transmit sequence space', () async {
      await storage.storeNodeSequenceNumber(1, 123);
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(8), beaconIvUpdateFlag: true), true);
      expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(7));
      expect(await storage.getNodeSequenceNumber(1), 123);
      expect((await manager.getState()).lastRecoveryTime, isNull);
    });

    testWithClock('a peer update cannot bypass the normal-state minimum as recovery', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false, normalStartTime: now),
      );
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(8), beaconIvUpdateFlag: true), false);
      now = now.add(const Duration(hours: 95, minutes: 59));
      expect(await manager.maintain(), false);
      now = now.add(const Duration(minutes: 1));
      expect(await manager.maintain(), true);
      expect((await manager.getState()).lastRecoveryTime, isNull);
    });

    testWithClock('completion at 96 hours atomically resets sequences for the new epoch', () async {
      await storage.storeNodeSequenceNumber(1, 456);
      await manager.initiateIvUpdate();
      now = now.add(const Duration(hours: 96));
      expect(await manager.maintain(), true);
      final state = await manager.getState();
      expect(state.isInProgress, false);
      expect(state.ivIndex, HexUtils.int32toBytes(8));
      expect(state.startTime, isNull);
      expect(state.normalStartTime, now);
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
    });

    testWithClock('local starts remain at least 192 hours apart', () async {
      await manager.initiateIvUpdate();
      now = now.add(const Duration(hours: 96));
      await manager.maintain();
      now = now.add(const Duration(hours: 95));
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, false);
      now = now.add(const Duration(hours: 1));
      expect(await manager.maintain(), true);
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(9));
    });

    testWithClock('a context pins completion until every write and ACK handle releases', () async {
      await manager.initiateIvUpdate();
      final context = await manager.retainTransmission();
      final write = context.retain();
      expect(() => context.ivIndex[0] = 1, throwsUnsupportedError);
      now = now.add(const Duration(hours: 96));
      expect(await manager.maintain(), false);
      await context.release();
      await context.release();
      expect((await storage.getIvState()).isInProgress, true);
      expect(write.ivIndex, HexUtils.int32toBytes(7));
      await write.release();
      expect((await storage.getIvState()).isInProgress, false);
      expect(() => write.retain(), throwsStateError);
    });

    testWithClock('early completion evidence is retained until the minimum duration', () async {
      await manager.initiateIvUpdate();
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(8), beaconIvUpdateFlag: false), false);
      now = now.add(const Duration(hours: 96));
      await manager.maintain();
      expect((await storage.getIvState()).isInProgress, false);
    });

    testWithClock('clock rollback does not satisfy normal-state timing', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false, normalStartTime: now),
      );
      now = now.subtract(const Duration(days: 2));
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, false);
    });

    testWithClock('future cooldown timestamps restart conservative waits after a clock rollback', () async {
      await storage.storeIvState(
        IvUpdateState(
          ivIndex: HexUtils.int32toBytes(7),
          isInProgress: false,
          normalStartTime: now.subtract(const Duration(hours: 96)),
          lastRecoveryTime: now.add(const Duration(days: 10)),
          lastInitiationTime: now.add(const Duration(days: 10)),
        ),
      );
      final repaired = await manager.getState();
      expect(repaired.lastRecoveryTime, now);
      expect(repaired.lastInitiationTime, now);
      await manager.initiateIvUpdate();
      expect((await storage.getIvState()).isInProgress, false);
      now = now.add(const Duration(hours: 192));
      expect(await manager.maintain(), true);
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(8));
    });

    test('clock rollback cannot stall shared PDU admission beyond its configured interval', () {
      fakeAsync((async) {
        withClock(Clock(() => now), () {
          var starts = 0;
          manager.waitForSendSlot(const Duration(milliseconds: 60)).then((_) => starts++);
          async.flushMicrotasks();
          expect(starts, 1);
          now = now.subtract(const Duration(days: 2));
          manager.waitForSendSlot(const Duration(milliseconds: 60)).then((_) => starts++);
          async.flushMicrotasks();
          async.elapse(const Duration(milliseconds: 59));
          expect(starts, 1);
          async.elapse(const Duration(milliseconds: 1));
          async.flushMicrotasks();
          expect(starts, 2);
        });
      });
    });

    testWithClock('legacy missing phase timing starts a conservative normal period', () async {
      await storage.storeIvState(IvUpdateState(ivIndex: HexUtils.int32toBytes(7), isInProgress: false));
      await manager.initiateIvUpdate();
      final state = await storage.getIvState();
      expect(state.isInProgress, false);
      expect(state.normalStartTime, now);
    });

    testWithClock('IV exhaustion cannot wrap the index', () async {
      await storage.storeIvState(
        IvUpdateState(
          ivIndex: HexUtils.int32toBytes(0xFFFFFFFF),
          isInProgress: false,
          normalStartTime: now.subtract(const Duration(hours: 96)),
        ),
      );
      await expectLater(manager.initiateIvUpdate(), throwsStateError);
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(0xFFFFFFFF));
    });

    testWithClock('rejects malformed beacon IV before touching the procedure', () async {
      await expectLater(manager.processBeacon(beaconIvIndex: [0, 1], beaconIvUpdateFlag: true), throwsArgumentError);
      await expectLater(
        manager.processBeacon(beaconIvIndex: [0, 0, 0, 256], beaconIvUpdateFlag: true),
        throwsArgumentError,
      );
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(7));
    });

    testWithClock('allocation is unique across simultaneous proxy callers', () async {
      final values = await Future.wait(List.generate(20, (_) => manager.allocateSequenceNumber(1)));
      expect(values.map(HexUtils.int24fromBytes).toSet(), Set<int>.from(List.generate(20, (index) => index)));
    });

    testWithClock('sequence headroom requests an update before exhaustion', () async {
      await storage.storeNodeSequenceNumber(1, manager.sequenceNumberInitiationThreshold - 1);
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(manager.sequenceNumberInitiationThreshold));
      expect((await storage.getIvState()).isInProgress, true);
      expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(7));
    });

    testWithClock('sequence exhaustion fails without wrapping or resetting', () async {
      await storage.storeNodeSequenceNumber(1, 0xFFFFFF);
      await expectLater(manager.allocateSequenceNumber(1), throwsA(isA<SequenceNumberExhaustedException>()));
      expect(await storage.getNodeSequenceNumber(1), 0xFFFFFF);
    });

    test('phase maintenance also runs without incoming traffic', () {
      withClock(
        Clock.fixed(now),
        () => fakeAsync((async) {
          var completed = false;
          manager.initiateIvUpdate().then((_) => completed = true);
          async.flushMicrotasks();
          expect(completed, true);
          async.elapse(const Duration(hours: 96));
          async.flushMicrotasks();
          var inProgress = true;
          storage.getIvState().then((state) => inProgress = state.isInProgress);
          async.flushMicrotasks();
          expect(inProgress, false);
        }),
      );
    });
  });
}
