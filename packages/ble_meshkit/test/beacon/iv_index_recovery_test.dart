import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('IV Index Recovery', () {
    late MeshStorage storage;
    late IvUpdateManager manager;
    late DateTime now;

    setUp(() async {
      now = DateTime.utc(2026, 10, 8);
      SharedPreferences.setMockInitialValues({});
      storage = MeshStorage();
      await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1));
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(10), isInProgress: false, normalStartTime: now),
      );
      await storage.storeNodeSequenceNumber(1, 321);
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

    testWithClock('a missed completed update accepts +1 and resets transmit sequences', () async {
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(11), beaconIvUpdateFlag: false), true);
      final state = await storage.getIvState();
      expect(state.isInProgress, false);
      expect(state.lastRecoveryTime, now);
      expect(state.phaseTimingExempt, true);
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
    });

    for (final delta in [2, 42]) {
      for (final flag in [false, true]) {
        testWithClock('recovers +$delta with IV Update flag $flag', () async {
          expect(
            await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(10 + delta), beaconIvUpdateFlag: flag),
            true,
          );
          final state = await storage.getIvState();
          expect(state.ivIndex, HexUtils.int32toBytes(10 + delta));
          expect(state.isInProgress, flag);
          expect(state.phaseTimingExempt, true);
          expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
          expect(await manager.getIvIndexForTransmission(), HexUtils.int32toBytes(10 + delta - (flag ? 1 : 0)));
        });
      }
    }

    testWithClock('rejects +43 and stale IV values without clearing sequences', () async {
      for (final index in [9, 53]) {
        expect(
          await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(index), beaconIvUpdateFlag: true),
          false,
        );
      }
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(10));
      expect(await storage.getNodeSequenceNumber(1), 321);
    });

    testWithClock('recovery from progress resets sequences for the newer transmit epoch', () async {
      await storage.storeIvState(
        IvUpdateState(ivIndex: HexUtils.int32toBytes(11), isInProgress: true, startTime: now, lastInitiationTime: now),
      );
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: true), true);
      expect((await storage.getIvState()).isInProgress, true);
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
    });

    testWithClock('recovered progress can complete immediately on a normal beacon', () async {
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: true);
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false), true);
      final state = await storage.getIvState();
      expect(state.isInProgress, false);
      expect(state.phaseTimingExempt, false);
      expect(state.lastRecoveryTime, now);
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(13), beaconIvUpdateFlag: true), false);
    });

    testWithClock('recovery cooldown rejects another jump until exactly 192 hours', () async {
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false);
      now = now.add(const Duration(hours: 191));
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(14), beaconIvUpdateFlag: false), false);
      now = now.add(const Duration(hours: 1));
      expect(await manager.maintain(), false);
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(14), beaconIvUpdateFlag: false), true);
    });

    testWithClock('clock rollback cannot bypass a known recovery cooldown', () async {
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false);
      now = now.subtract(const Duration(days: 1));
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(14), beaconIvUpdateFlag: false), false);
    });

    testWithClock('authenticated recovery survives until both proxy contexts drain', () async {
      final first = await manager.retainTransmission();
      final second = await manager.retainTransmission();
      expect(await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false), false);
      expect(await storage.getNodeSequenceNumber(1), 321);
      await first.release();
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(10));
      await second.release();
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(12));
      expect(await manager.allocateSequenceNumber(1), HexUtils.int24toBytes(0));
    });

    testWithClock('a newer authenticated observation supersedes a deferred older one', () async {
      final context = await manager.retainTransmission();
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: true);
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(13), beaconIvUpdateFlag: false);
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: true);
      await context.release();
      final state = await storage.getIvState();
      expect(state.ivIndex, HexUtils.int32toBytes(13));
      expect(state.isInProgress, false);
    });

    testWithClock('same-index normal evidence is not replaced by an older progress indication', () async {
      final context = await manager.retainTransmission();
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false);
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: true);
      await context.release();
      expect((await storage.getIvState()).isInProgress, false);
    });

    testWithClock('a regular start does not lose a newer recovery waiting for transmit drain', () async {
      await storage.storeIvState(
        IvUpdateState(
          ivIndex: HexUtils.int32toBytes(10),
          isInProgress: false,
          normalStartTime: now.subtract(const Duration(hours: 96)),
        ),
      );
      final context = await manager.retainTransmission();
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(12), beaconIvUpdateFlag: false);
      await manager.processBeacon(beaconIvIndex: HexUtils.int32toBytes(11), beaconIvUpdateFlag: true);
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(11));
      await context.release();
      expect((await storage.getIvState()).ivIndex, HexUtils.int32toBytes(12));
      expect((await storage.getIvState()).isInProgress, false);
    });
  });
}
