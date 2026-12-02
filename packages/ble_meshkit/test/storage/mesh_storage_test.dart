import 'dart:async';
import 'dart:convert';

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/network_manager/mesh_group.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_manager.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const legacySecurityKeys = ['iv_index', 'iv_update_in_progress', 'iv_update_start_time', 'last_received_seq_auth'];
  late FakePreferencesStore platform;
  late MeshStorage storage;
  final legacyNode = ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1, sequenceNumber: 42);
  final start = DateTime.fromMillisecondsSinceEpoch(1000);

  void initialize({int iv = 7, bool progress = false}) {
    SharedPreferences.setMockInitialValues({});
    platform = FakePreferencesStore({
      'flutter.iv_index': jsonEncode([0, 0, 0, iv]),
      'flutter.iv_update_in_progress': progress.toString(),
      if (progress) 'flutter.iv_update_start_time': start.millisecondsSinceEpoch.toString(),
      'flutter.provisioned_devices': jsonEncode([legacyNode.toJson()]),
      'flutter.last_received_seq_auth': jsonEncode({'2': 123}),
    });
    SharedPreferencesStorePlatform.instance = platform;
    SharedPreferences.resetStatic();
    storage = MeshStorage();
  }

  Future<void> expectLegacySecurityRemoved() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = await platform.getAll();
    for (final key in legacySecurityKeys) {
      expect(prefs.containsKey(key), false, reason: key);
      expect(stored.containsKey('flutter.$key'), false, reason: 'flutter.$key');
    }
  }

  setUp(initialize);

  test('migrates IV, outgoing SEQ and legacy replay floors in one acknowledged record', () async {
    initialize(progress: true);
    final state = await storage.getIvState();

    expect(state.ivIndex, [0, 0, 0, 7]);
    expect(state.isInProgress, true);
    expect(state.startTime, start);
    expect(await storage.getNodeSequenceNumber(1), 42);
    expect(await storage.getLastReceivedSeqAuth(2), (6 << 24) | 123);
    expect(platform.securityWrites, 1);

    final reloaded = MeshStorage();
    expect((await reloaded.getIvState()).ivIndex, state.ivIndex);
    expect(await reloaded.getLastReceivedSeqAuth(2), (6 << 24) | 123);
    expect(platform.securityWrites, 1);
    await expectLegacySecurityRemoved();
    expect(await reloaded.claimReceivedSeqAuth(2, (6 << 24) | 123), false);
    expect(await reloaded.claimReceivedNetworkSequence(2, (6 << 24) | 123), false);
  });

  for (final throwsWrite in [false, true]) {
    test('failed ${throwsWrite ? 'throwing' : 'unacknowledged'} migration retains legacy data and can retry', () async {
      final before = Map<String, Object>.from(await platform.getAll());
      platform.rejectSecurityWrite = !throwsWrite;
      platform.throwSecurityWrite = throwsWrite;

      await expectLater(storage.getIvState(), throwsStateError);
      expect(await platform.getAll(), before);

      platform.rejectSecurityWrite = false;
      platform.throwSecurityWrite = false;
      expect((await storage.getIvState()).ivIndex, [0, 0, 0, 7]);
      expect(await storage.getLastReceivedSeqAuth(2), (7 << 24) | 123);
      await expectLegacySecurityRemoved();
    });
  }

  test('main upgrade preserves network, sequence and replay history across manager startup and restart', () async {
    const legacyIv = [0x33, 0xc0, 0x81, 0x21];
    const replayFloor = (0x33c08121 << 24) | 123;
    final prefs = await SharedPreferences.getInstance();
    // Add the surrounding main network data to the shared legacy IV fixture.
    final networkPreferences = {
      'network_key': jsonEncode(List<int>.filled(16, 0x12)),
      'app_keys': jsonEncode({'0': List<int>.filled(16, 0x34)}),
      'device_keys': jsonEncode({'0002': List<int>.filled(16, 0x78)}),
      'iv_index': jsonEncode(legacyIv),
      'iv_update_start_time': start.millisecondsSinceEpoch.toString(),
      'provisioner_unicast_address': '1',
      'provisioned_devices': jsonEncode([
        legacyNode.toJson(),
        ProvisionedMeshNode(
          uuid: 'existing-lamp',
          nodeName: 'Existing lamp',
          unicastAddress: 2,
          sequenceNumber: 0,
        ).toJson(),
      ]),
      'mesh_groups': jsonEncode([const MeshGroup(address: 0xc001, name: 'Existing group').toJson()]),
      'unrelated_app_preference': 'preserve me',
    };
    for (final entry in networkPreferences.entries) {
      await prefs.setString(entry.key, entry.value);
    }
    final original = Map<String, Object>.from(await platform.getAll());
    final network = MeshNetworkManager();
    try {
      await network.initialize();
      final manager = network.networkContext.ivUpdateManager;
      expect(await manager.getIvIndexForTransmission(), legacyIv);
      expect(await manager.allocateSequenceNumber(1), [0, 0, 43]);
      expect(await network.getStorage().getLastReceivedSeqAuth(2), replayFloor);
    } finally {
      network.networkContext.dispose();
    }

    final record = jsonDecode(prefs.getString('mesh_iv_state')!) as Map<String, dynamic>;
    expect(record['version'], 1);
    expect(record['received_network_sequence'], {'2': replayFloor});
    await expectLegacySecurityRemoved();
    final after = await platform.getAll();
    for (final entry in original.entries) {
      if (!legacySecurityKeys.any((key) => entry.key == 'flutter.$key')) {
        expect(after[entry.key], entry.value, reason: entry.key);
      }
    }

    final restarted = MeshNetworkManager();
    try {
      await restarted.initialize();
      expect(await restarted.networkContext.ivUpdateManager.getIvIndexForTransmission(), legacyIv);
      expect(await restarted.networkContext.ivUpdateManager.allocateSequenceNumber(1), [0, 0, 44]);
      expect(await restarted.getStorage().claimReceivedSeqAuth(2, replayFloor), false);
      expect(await restarted.getStorage().claimReceivedNetworkSequence(2, replayFloor), false);
    } finally {
      restarted.networkContext.dispose();
    }
  });

  for (final throwsRemoval in [false, true]) {
    test('failed ${throwsRemoval ? 'throwing' : 'unacknowledged'} cleanup keeps storage usable and retries', () async {
      initialize(progress: true);
      final prefs = await SharedPreferences.getInstance();
      final networkKey = List<int>.filled(16, 0x12);
      final appKey = List<int>.filled(16, 0x34);
      final deviceKey = List<int>.filled(16, 0x78);
      await prefs.setString('network_key', jsonEncode(networkKey));
      await prefs.setString('app_keys', jsonEncode({'0': appKey}));
      await prefs.setString('device_keys', jsonEncode({'0002': deviceKey}));
      await prefs.setString('mesh_groups', jsonEncode([const MeshGroup(address: 0xc001, name: 'Existing').toJson()]));
      platform.rejectRemoval = 'flutter.iv_update_in_progress';
      platform.throwRemoval = throwsRemoval;

      expect((await storage.getIvState()).ivIndex, [0, 0, 0, 7]);
      final committed = prefs.getString('mesh_iv_state');
      expect(committed, isNotNull);
      expect((await platform.getAll()).containsKey('flutter.iv_index'), false);
      expect((await platform.getAll()).containsKey('flutter.iv_update_in_progress'), true);
      expect(platform.securityWrites, 1);

      // A valid journal remains usable even when obsolete data is invalid and cleanup still fails.
      await prefs.setString('iv_update_in_progress', 'invalid obsolete flag');
      final restarted = MeshStorage();
      final state = await restarted.getIvState();
      expect(state.ivIndex, [0, 0, 0, 7]);
      expect(state.isInProgress, true);
      expect(state.startTime, start);
      expect(await restarted.getNodeSequenceNumber(1), 42);
      expect(await restarted.getLastReceivedSeqAuth(2), (6 << 24) | 123);
      expect(await restarted.getNetworkKey(), networkKey);
      expect(await restarted.getAppKey(0), appKey);
      expect(await restarted.getDeviceKey([0, 2]), deviceKey);
      expect((await restarted.getGroups()).single.address, 0xc001);

      // remove() cleared the cache entry, but the backend still needs a retry.
      expect(prefs.containsKey('iv_update_in_progress'), false);
      expect((await platform.getAll()).containsKey('flutter.iv_update_in_progress'), true);
      platform.rejectRemoval = null;
      expect((await MeshStorage().getIvState()).ivIndex, state.ivIndex);
      expect((await platform.getAll()).containsKey('flutter.iv_update_in_progress'), false);
      expect(prefs.getString('mesh_iv_state'), committed);
      expect(platform.securityWrites, 1);
      await expectLegacySecurityRemoved();
    });
  }

  test('production manager repairs missing legacy progress time without early completion', () async {
    initialize(progress: true);
    await platform.remove('flutter.iv_update_start_time');
    var now = DateTime.utc(2026, 10, 8);
    await withClock(Clock(() => now), () async {
      final manager = IvUpdateManager(storage: storage);
      try {
        final repaired = await manager.getState();
        expect(repaired.isInProgress, true);
        expect(repaired.startTime, now);
        expect(await storage.getNodeSequenceNumber(1), 42);
        expect(await storage.getLastReceivedSeqAuth(2), (6 << 24) | 123);
        now = now.add(const Duration(hours: 95));
        expect(await manager.processBeacon(beaconIvIndex: [0, 0, 0, 7], beaconIvUpdateFlag: false), false);
        expect((await manager.getState()).isInProgress, true);
        expect(await storage.getNodeSequenceNumber(1), 42);
      } finally {
        manager.dispose();
      }
    });
  });

  test('progress at IV zero is rejected without persisting migration', () async {
    initialize(iv: 0, progress: true);
    await expectLater(storage.getIvState(), throwsFormatException);
    expect(platform.securityWrites, 0);
  });

  test('default state writes preserve sequences and all explicit timing fields', () async {
    final state = IvUpdateState(
      isInProgress: false,
      ivIndex: [0, 0, 0, 7],
      normalStartTime: start,
      lastInitiationTime: start,
      lastRecoveryTime: start,
      phaseTimingExempt: true,
    );
    await storage.storeIvState(state);
    await storage.storeIvIndex([0, 0, 0, 8]);
    final after = await storage.getIvState();
    expect(await storage.getNodeSequenceNumber(1), 42);
    expect(after.normalStartTime, start);
    expect(after.lastInitiationTime, start);
    expect(after.lastRecoveryTime, start);
    expect(after.phaseTimingExempt, true);
    expect(after.isInProgress, false);
  });

  test('transmit epoch rollback and same-epoch reset are rejected before persistence', () async {
    final current = await storage.getIvState();
    final writesBefore = platform.securityWrites;
    await expectLater(storage.storeIvState(current, resetSequenceNumbers: true), throwsStateError);
    await expectLater(
      storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 6])),
      throwsStateError,
    );
    await expectLater(storage.storeIvUpdateInProgress(true), throwsStateError);
    expect(platform.securityWrites, writesBefore);
    expect(await storage.getNodeSequenceNumber(1), 42);
    expect((await storage.getIvState()).ivIndex, [0, 0, 0, 7]);
  });

  test('a direct sequence rollback cannot reuse an outgoing nonce', () async {
    await storage.getIvState();
    final writesBefore = platform.securityWrites;
    await expectLater(storage.storeNodeSequenceNumber(1, 41), throwsStateError);
    expect(platform.securityWrites, writesBefore);
    expect(await MeshStorage().getNodeSequenceNumber(1), 42);
  });

  test('old network generation cannot write state or sequences after reset', () async {
    final generation = storage.networkGeneration;
    await storage.clear();
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 0]));
    await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'new provisioner', unicastAddress: 1));
    final writesBefore = platform.securityWrites;
    await expectLater(
      storage.storeIvState(
        IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 7]),
        expectedNetworkGeneration: generation,
      ),
      throwsStateError,
    );
    await expectLater(storage.storeNodeSequenceNumber(1, 43, expectedNetworkGeneration: generation), throwsStateError);
    expect(platform.securityWrites, writesBefore);
    expect((await storage.getIvState()).ivIndex, [0, 0, 0, 0]);
    expect(await storage.getNodeSequenceNumber(1), isNull);
  });

  for (final corruption in ['invalid IV', 'missing IV', 'invalid replay']) {
    test('legacy $corruption cannot silently migrate to a fresh security state', () async {
      if (corruption == 'invalid IV') {
        await platform.setValue('String', 'flutter.iv_index', '[0, 0]');
      } else if (corruption == 'missing IV') {
        await platform.remove('flutter.iv_index');
      } else {
        await platform.setValue('String', 'flutter.last_received_seq_auth', '{"2":"123"}');
      }
      await expectLater(storage.getIvState(), throwsFormatException);
      expect(platform.securityWrites, 0);
      expect((await platform.getAll()).containsKey('flutter.mesh_iv_state'), false);
    });
  }

  test('legacy low replay value is migrated only once even in IV zero', () async {
    initialize(iv: 0);
    expect(await storage.getLastReceivedSeqAuth(2), 123);
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 5]));
    await storage.refresh();
    expect(await storage.getLastReceivedSeqAuth(2), 123);
  });

  for (final throwsWrite in [false, true]) {
    test('failed ${throwsWrite ? 'throwing' : 'unacknowledged'} write preserves IV and SEQ after refresh', () async {
      await storage.getIvState();
      platform.throwSecurityWrite = throwsWrite;
      platform.rejectSecurityWrite = !throwsWrite;

      await expectLater(
        storage.storeIvState(
          IvUpdateState(isInProgress: true, ivIndex: [0, 0, 0, 8], startTime: start),
          resetSequenceNumbers: true,
        ),
        throwsStateError,
      );
      await expectLater(storage.storeNodeSequenceNumber(1, 43), throwsStateError);
      expect((await storage.getIvState()).ivIndex, [0, 0, 0, 7]);
      expect(await storage.getNodeSequenceNumber(1), 42);
      await storage.refresh();
      expect((await storage.getIvState()).ivIndex, [0, 0, 0, 7]);
      expect(await storage.getNodeSequenceNumber(1), 42);
    });
  }

  test('acknowledged phase change and sequence reset survive reload together', () async {
    await storage.getIvState();
    await storage.storeIvState(
      IvUpdateState(
        isInProgress: false,
        ivIndex: [0, 0, 0, 8],
        normalStartTime: start,
        lastRecoveryTime: start,
        lastInitiationTime: start,
        phaseTimingExempt: true,
      ),
      resetSequenceNumbers: true,
    );
    final reloaded = MeshStorage();
    final state = await reloaded.getIvState();
    expect(state.ivIndex, [0, 0, 0, 8]);
    expect(state.normalStartTime, start);
    expect(state.lastRecoveryTime, start);
    expect(state.lastInitiationTime, start);
    expect(state.phaseTimingExempt, true);
    expect(await reloaded.getNodeSequenceNumber(1), isNull);

    await reloaded.storeProvisionedDevice(
      ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1, sequenceNumber: 42),
    );
    expect(await reloaded.getNodeSequenceNumber(1), isNull);
    expect((await reloaded.getProvisionedDevices()).single.sequenceNumber, 0);
  });

  test('serial setters preserve both concurrent changes', () async {
    await storage.getIvState();
    await Future.wait([
      storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 8], normalStartTime: start)),
      storage.storeNodeSequenceNumber(1, 43),
    ]);
    final reloaded = MeshStorage();
    expect((await reloaded.getIvState()).ivIndex, [0, 0, 0, 8]);
    expect(await reloaded.getNodeSequenceNumber(1), 43);
  });

  test('a pending write cannot expose the new IV or SEQ', () async {
    await storage.getIvState();
    platform.writeGate = Completer<void>();
    final write = storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 8]));
    await Future<void>.delayed(Duration.zero);
    var readCompleted = false;
    final read = storage.getIvState().then((state) {
      readCompleted = true;
      return state;
    });
    await Future<void>.delayed(Duration.zero);
    expect(readCompleted, false);
    platform.writeGate!.complete();
    await write;
    expect((await read).ivIndex, [0, 0, 0, 8]);
  });

  test('concurrent refresh cannot overwrite an acknowledged outgoing sequence with stale preferences', () async {
    await storage.getIvState();
    platform.writeGate = Completer<void>();
    final write = storage.storeNodeSequenceNumber(1, 43);
    await Future<void>.delayed(Duration.zero);
    final refresh = storage.refresh();
    await Future<void>.delayed(Duration.zero);
    platform.writeGate!.complete();
    await Future.wait([write, refresh]);
    expect(await storage.getNodeSequenceNumber(1), 43);
    expect(await MeshStorage().getNodeSequenceNumber(1), 43);
  });

  for (final encoded in ['{"version":1,"iv_index":[0,0]}', '{"version":2}']) {
    test('invalid authoritative state $encoded cannot remigrate, overwrite or clean up legacy data', () async {
      await platform.setValue('String', 'flutter.mesh_iv_state', encoded);
      final before = Map<String, Object>.from(await platform.getAll());
      final writesBefore = platform.securityWrites;
      await expectLater(storage.getIvState(), throwsFormatException);
      expect(platform.securityWrites, writesBefore);
      expect(await platform.getAll(), before);
    });
  }

  for (final corruption in ['missing IV', 'empty IV', 'null IV with history', 'invalid sequence']) {
    test('refresh fails closed for an authoritative record with $corruption', () async {
      await storage.getIvState();
      final encoded = (await platform.getAll())['flutter.mesh_iv_state']! as String;
      final record = jsonDecode(encoded) as Map<String, dynamic>;
      if (corruption == 'missing IV') {
        record.remove('iv_index');
      } else if (corruption == 'empty IV') {
        record['iv_index'] = <int>[];
      } else if (corruption == 'null IV with history') {
        record['iv_index'] = null;
      } else {
        record['sequences'] = {'1': 0x1000000};
      }
      await platform.setValue('String', 'flutter.mesh_iv_state', jsonEncode(record));
      final writesBefore = platform.securityWrites;
      await expectLater(storage.refresh(), throwsFormatException);
      await expectLater(storage.getIvState(), throwsFormatException);
      await expectLater(storage.getNodeSequenceNumber(1), throwsFormatException);
      expect(platform.securityWrites, writesBefore);
    });
  }

  test('state does not share a mutable IV list', () {
    final bytes = [0, 0, 0, 8];
    final state = IvUpdateState(isInProgress: false, ivIndex: bytes);
    bytes[3] = 9;
    expect(state.ivIndex, [0, 0, 0, 8]);
    expect(() => state.ivIndex![3] = 10, throwsUnsupportedError);
  });

  test('failed receive persistence delivers once and retries across refresh', () async {
    await storage.getIvState();
    platform.rejectSecurityWrite = true;
    const sar = (7 << 24) | 124;
    const network = (7 << 24) | 125;
    expect(await storage.claimReceivedSeqAuth(2, sar), true);
    expect(await storage.claimReceivedNetworkSequence(2, network), true);
    await storage.refresh();
    expect(await storage.claimReceivedSeqAuth(2, sar), false);
    expect(await storage.claimReceivedNetworkSequence(2, network), false);

    platform.rejectSecurityWrite = false;
    expect(await storage.claimReceivedSeqAuth(2, sar), false);
    final reloaded = MeshStorage();
    expect(await reloaded.getLastReceivedSeqAuth(2), sar);
    expect(await reloaded.claimReceivedNetworkSequence(2, network), false);
  });

  test('concurrent shared replay claims accept only one completion', () async {
    expect(await Future.wait(List.generate(8, (_) => storage.claimReceivedSeqAuth(2, (7 << 24) | 124))), [
      true,
      false,
      false,
      false,
      false,
      false,
      false,
      false,
    ]);
  });

  test('a newer-IV segmented completion advances the shared network replay epoch', () async {
    expect(await storage.claimReceivedSeqAuth(2, (8 << 24) | 1), true);
    expect(await storage.claimReceivedNetworkSequence(2, (7 << 24) | 0xFFFFFF), false);
    final reloaded = MeshStorage();
    expect(await reloaded.claimReceivedNetworkSequence(2, (7 << 24) | 0xFFFFFF), false);
    expect(await reloaded.claimReceivedNetworkSequence(2, (8 << 24) | 2), true);
  });

  test('newer unsegmented traffic also blocks a previous-epoch segmented completion', () async {
    expect(await storage.claimReceivedNetworkSequence(2, (8 << 24) | 10), true);
    expect(await storage.claimReceivedSeqAuth(2, (7 << 24) | 0xFFFFFF), false);
    // A segmented message already in flight can still complete in the same epoch.
    expect(await storage.claimReceivedSeqAuth(2, (8 << 24) | 1, networkSequence: (8 << 24) | 11), true);
    expect(await MeshStorage().claimReceivedNetworkSequence(2, (8 << 24) | 11), false);
  });

  test('same-epoch source reset cannot lower a floor advanced by another proxy', () async {
    await storage.claimReceivedSeqAuth(2, (7 << 24) | 124);
    await storage.claimReceivedNetworkSequence(2, (8 << 24) | 10);
    expect(await storage.resetReceivedSource(2, (7 << 24) | 1), false);
    expect(await storage.getLastReceivedSeqAuth(2), (7 << 24) | 124);
    expect(await storage.claimReceivedNetworkSequence(2, (7 << 24) | 125), false);
    expect(await storage.resetReceivedSource(2, (8 << 24) | 1), true);
    expect(await MeshStorage().claimReceivedNetworkSequence(2, (8 << 24) | 2), false);
    expect(await storage.claimReceivedNetworkSequence(2, (8 << 24) | 2), false);
    expect(await storage.claimReceivedNetworkSequence(2, (8 << 24) | 11), true);
  });

  test('intentional source reset clears both replay floors', () async {
    await storage.claimReceivedSeqAuth(2, (7 << 24) | 124);
    await storage.claimReceivedNetworkSequence(2, (7 << 24) | 125);
    await storage.deleteLastReceivedSeqAuth(2);
    expect(await storage.claimReceivedNetworkSequence(2, (7 << 24) | 1), true);
    expect(await storage.claimReceivedSeqAuth(2, (7 << 24) | 1), true);
  });

  test('deleted element ranges remain reserved across restart in the same IV', () async {
    final node = ProvisionedMeshNode(
      uuid: 'fixture',
      unicastAddress: 3,
      elements: {3: Element(elementAddress: 3), 4: Element(elementAddress: 4)},
    );
    await storage.storeProvisionedDevice(node);
    await storage.removeDevice(node);
    SharedPreferences.resetStatic();
    expect(await MeshStorage().nextUnicastAddress(), 5);
  });

  test('all reserved elements survive failed provisioning and restart', () async {
    final address = await storage.nextUnicastAddress();
    await storage.reserveUnicastAddresses(address: address, elementCount: 3);
    SharedPreferences.resetStatic();
    expect(await MeshStorage().nextUnicastAddress(), address + 3);
  });

  for (final removedDuringUpdate in [false, true]) {
    test(
      'removed ranges are reused once the IV Index advanced by 2, removed during update: $removedDuringUpdate',
      () async {
        var now = DateTime.utc(2026, 10, 21);
        await withClock(Clock(() => now), () async {
          var current = storage;
          var ivUpdates = IvUpdateManager(storage: current);
          addTearDown(() => ivUpdates.dispose());
          await ivUpdates.getState();
          Future<void> startUpdate() async {
            now = now.add(const Duration(hours: 96));
            await ivUpdates.initiateIvUpdate();
            expect((await ivUpdates.getState()).isInProgress, true);
          }

          Future<void> completeUpdate() async {
            now = now.add(const Duration(hours: 96));
            await ivUpdates.maintain();
            expect((await ivUpdates.getState()).isInProgress, false);
          }

          final node = ProvisionedMeshNode(uuid: 'fixture', unicastAddress: 3);
          await current.storeProvisionedDevice(node);
          if (!removedDuringUpdate) {
            await current.removeDevice(node);
          }
          await startUpdate();
          if (removedDuringUpdate) {
            await current.removeDevice(node);
          }
          expect(await current.nextUnicastAddress(), 4);
          await completeUpdate();

          ivUpdates.dispose();
          SharedPreferences.resetStatic();
          current = MeshStorage();
          ivUpdates = IvUpdateManager(storage: current);
          expect(await current.nextUnicastAddress(), 4, reason: 'Exclusions survive a restart');

          await startUpdate();
          expect(await current.nextUnicastAddress(), removedDuringUpdate ? 4 : 2);
          await completeUpdate();
          expect(await current.nextUnicastAddress(), removedDuringUpdate ? 4 : 2);
          if (removedDuringUpdate) {
            await startUpdate();
            expect(await current.nextUnicastAddress(), 2);
          }
        });
      },
    );
  }

  test('IV advance does not release live node elements', () async {
    await storage.storeProvisionedDevice(
      ProvisionedMeshNode(
        uuid: 'fixture',
        unicastAddress: 3,
        elements: {3: Element(elementAddress: 3), 4: Element(elementAddress: 4)},
      ),
    );
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: [0, 0, 0, 8]), resetSequenceNumbers: true);
    expect(await storage.nextUnicastAddress(), 5);
  });

  test('concurrent reservations cannot consume the same range twice', () async {
    final candidate = await storage.nextUnicastAddress();
    final results = await Future.wait([
      for (var i = 0; i < 2; i++)
        storage
            .reserveUnicastAddresses(address: candidate, elementCount: 2)
            .then((_) => true, onError: (Object _) => false),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
  });

  test('invalid and exhausted ranges fail without wrapping', () async {
    await expectLater(storage.reserveUnicastAddresses(address: 3, elementCount: 0), throwsArgumentError);
    await expectLater(storage.reserveUnicastAddresses(address: 0x7FFF, elementCount: 2), throwsArgumentError);
    await storage.reserveUnicastAddresses(address: 0x7FFF, elementCount: 1);
    await expectLater(storage.nextUnicastAddress(), throwsStateError);
    await storage.clear();
    await storage.storeProvisionerUnicastAddress(1);
    expect(await storage.nextUnicastAddress(), 2);
  });

  test('failed reservation persistence stops allocation and removal', () async {
    final address = await storage.nextUnicastAddress();
    final node = ProvisionedMeshNode(uuid: 'fixture', unicastAddress: address);
    await storage.storeProvisionedDevice(node);
    platform.rejectExclusionWrite = true;
    await expectLater(storage.reserveUnicastAddresses(address: address + 1, elementCount: 1), throwsStateError);
    await expectLater(storage.removeDevice(node), throwsStateError);
    expect(await storage.getProvisionedDevices(), contains(node));
    platform.rejectExclusionWrite = false;
    SharedPreferences.resetStatic();
    expect(await MeshStorage().nextUnicastAddress(), address + 1);
  });

  test('a reservation from a retired network cannot change the new network', () async {
    final generation = storage.networkGeneration;
    await storage.clear();
    await storage.storeProvisionerUnicastAddress(1);

    await expectLater(
      storage.reserveUnicastAddresses(address: 2, elementCount: 3, expectedNetworkGeneration: generation),
      throwsStateError,
    );
    expect(await storage.nextUnicastAddress(), 2);
  });

  test('a malformed exclusion reports the field that failed validation', () async {
    await (await SharedPreferences.getInstance()).setString(
      'mesh_unicast_exclusions',
      '[{"iv_index":7,"addresses":[2,"3"]}]',
    );
    await expectLater(
      storage.nextUnicastAddress(),
      throwsA(isA<FormatException>().having((error) => error.message, 'message', contains('addresses'))),
    );
  });

  test('clear removes the authoritative security record and its in-memory state', () async {
    await storage.getIvState();
    await storage.clear();
    expect((await platform.getAll()).containsKey('flutter.mesh_iv_state'), false);
    expect((await storage.getIvState()).ivIndex, isNull);
    expect(await storage.getNodeSequenceNumber(1), isNull);
    expect(await storage.getLastReceivedSeqAuth(2), isNull);
  });
}
