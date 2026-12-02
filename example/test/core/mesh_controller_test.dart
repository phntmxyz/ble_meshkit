import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_mesh_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final wallTime = DateTime.utc(2026, 10, 9, 12);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  MeshController createController({FakeMeshScanner? scanner}) {
    final platform = scanner ?? FakeMeshScanner();
    final controller = MeshController(
      bearer: GattMeshBearer(scanner: platform),
      meshClock: MeshClock(realNow: () => wallTime),
    );
    addTearDown(() async {
      await controller.close();
      await platform.close();
    });
    return controller;
  }

  group('Configuration preset input forwarding', () {
    test('publication presets forward vendor, key, credentials and retransmit settings to the library', () {
      for (final virtual in [false, true]) {
        final label = List.generate(16, (index) => index);
        final action = virtual ? MeshConfigAction.publicationVirtualSet : MeshConfigAction.publicationSet;
        final actual = action.build(
          appKey: const [],
          elementAddress: 2,
          modelId: 3,
          companyId: 0x000A,
          groupAddress: 1,
          appKeyIndex: 0x123,
          credentialFlag: true,
          value: 255,
          secondaryValue: 0x41,
          retransmitCount: 2,
          retransmitIntervalSteps: 17,
          labelUuid: label,
        );
        final expected = virtual
            ? ConfigMessage.modelPublicationVirtualAddressSet(
                elementAddress: 2,
                modelId: 3,
                companyId: 0x000A,
                publishAddress: label,
                appKeyIndex: 0x123,
                credentialFlag: true,
                publishTtl: 255,
                publishPeriod: 0x41,
                retransmitCount: 2,
                retransmitIntervalSteps: 17,
              )
            : ConfigMessage.modelPublicationSet(
                elementAddress: 2,
                modelId: 3,
                companyId: 0x000A,
                publishAddress: 1,
                appKeyIndex: 0x123,
                credentialFlag: true,
                publishTtl: 255,
                publishPeriod: 0x41,
                retransmitCount: 2,
                retransmitIntervalSteps: 17,
              );
        expect(actual.accessPdu, expected.accessPdu);
      }
    });

    test('heartbeat and relay presets preserve the entered settings', () {
      final publication = MeshConfigAction.heartbeatPublicationSet.build(
        appKey: const [],
        elementAddress: 2,
        modelId: 0,
        groupAddress: 1,
        value: 1,
        secondaryValue: 0,
        netKeyIndex: 0x123,
        countLog: 5,
        periodLog: 6,
        heartbeatFeatures: 9,
      );
      expect(
        publication.accessPdu,
        ConfigMessage.heartbeatPublicationSet(
          destination: 1,
          ttl: 1,
          netKeyIndex: 0x123,
          countLog: 5,
          periodLog: 6,
          features: 9,
        ).accessPdu,
      );
      final subscription = MeshConfigAction.heartbeatSubscriptionSet.build(
        appKey: const [],
        elementAddress: 2,
        modelId: 0,
        groupAddress: 0xC123,
        value: 0,
        secondaryValue: 0,
        heartbeatSource: 3,
        periodLog: 8,
      );
      expect(
        subscription.accessPdu,
        ConfigMessage.heartbeatSubscriptionSet(source: 3, destination: 0xC123, periodLog: 8).accessPdu,
      );
      final relay = MeshConfigAction.relaySet.build(
        appKey: const [],
        elementAddress: 2,
        modelId: 0,
        groupAddress: 0,
        value: 1,
        secondaryValue: 0,
        retransmitCount: 4,
        retransmitIntervalSteps: 9,
      );
      expect(
        relay.accessPdu,
        ConfigMessage.relaySet(relay: 1, retransmitCount: 4, retransmitIntervalSteps: 9).accessPdu,
      );
    });

    test('presets reject prohibited heartbeat and virtual publication inputs', () {
      for (final input in [
        (destination: 0x8000, count: 1, period: 1, features: 0),
        (destination: 1, count: 18, period: 1, features: 0),
        (destination: 1, count: 1, period: 18, features: 0),
        (destination: 1, count: 1, period: 1, features: 16),
      ]) {
        expect(
          () => MeshConfigAction.heartbeatPublicationSet.build(
            appKey: const [],
            elementAddress: 2,
            modelId: 0,
            groupAddress: input.destination,
            value: 7,
            secondaryValue: 0,
            countLog: input.count,
            periodLog: input.period,
            heartbeatFeatures: input.features,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => MeshConfigAction.publicationVirtualSet.build(
          appKey: const [],
          elementAddress: 2,
          modelId: 0,
          groupAddress: 0,
          value: 7,
          secondaryValue: 0,
          labelUuid: const [1],
        ),
        throwsArgumentError,
      );
      for (final ttl in [1, 255]) {
        expect(
          () => MeshConfigAction.publicationSet.build(
            appKey: const [],
            elementAddress: 2,
            modelId: 0,
            groupAddress: 0,
            value: ttl,
            secondaryValue: 0,
          ),
          returnsNormally,
        );
      }
      expect(
        () => MeshConfigAction.publicationSet.build(
          appKey: const [],
          elementAddress: 2,
          modelId: 0,
          groupAddress: 0,
          value: 128,
          secondaryValue: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('MeshController with real mesh state', () {
    test('named groups persist locally without mesh commands and reject blank names', () async {
      final controller = createController();
      await controller.initialize();
      expect(await controller.createGroup('   '), isFalse);
      expect(controller.groups, isEmpty);
      expect(await controller.createGroup('  Test lamps  '), isTrue);
      final group = controller.groups.single;
      expect(group.name, 'Test lamps');
      final persisted = await controller.network.getStorage().getGroups();
      expect(persisted.single.name, group.name);
      expect(persisted.single.address, group.address);
      await controller.forgetGroup(group.address);
      expect(controller.groups, isEmpty);
      expect(await controller.network.getStorage().getGroups(), isEmpty);
      expect(controller.commands, isEmpty);
      expect(controller.lastError, isNull);
    });

    test('repeats an initialization that failed', () async {
      final scanner = FakeMeshScanner();
      final meshClock = _FailingClock(realNow: () => wallTime);
      final controller = MeshController(
        bearer: GattMeshBearer(scanner: scanner),
        meshClock: meshClock,
      );
      addTearDown(() async {
        await controller.close();
        await scanner.close();
      });

      await controller.initialize();
      expect(controller.initialized, isFalse);
      expect(controller.lastError, contains('No clock'));
      expect(controller.lastActionSucceeded, isFalse);

      meshClock.failRestore = false;
      await controller.initialize();
      expect(controller.initialized, isTrue);
      expect(controller.lastError, isNull);
      expect(controller.lastActionSucceeded, isTrue);
      expect(controller.snapshot, isNotNull);
    });

    test('a scan error outside an action is shown without failing the last action', () async {
      final scanner = FakeMeshScanner();
      final controller = createController(scanner: scanner);
      await controller.initialize();

      scanner.results.addError(StateError('Scan failed'), StackTrace.current);

      expect(controller.lastError, contains('Scan failed'));
      expect(controller.lastActionSucceeded, isTrue);
    });

    test('creates IV zero and completes the real 96-hour update phases without radio I/O', () async {
      final scanner = FakeMeshScanner();
      final controller = createController(scanner: scanner);
      await controller.initialize();

      expect(controller.initialized, isTrue);
      expect(controller.lastError, isNull);
      expect(controller.snapshot!.ivIndex, 0);
      expect(controller.snapshot!.txIvIndex, 0);
      expect(controller.snapshot!.provisionerAddress, 1);
      expect(controller.snapshot!.sequenceNumber, 0);
      expect(controller.nodes, isEmpty);
      expect(controller.proxies, isEmpty);
      expect(scanner.startScanCalls, 0);
      expect(
        controller.traffic.entries.any((entry) => entry.message == 'Before initialization: no stored Network Key'),
        isTrue,
      );

      await controller.advanceLocalTime(const Duration(hours: 96));
      await controller.requestIvUpdate();
      expect(controller.snapshot!.ivIndex, 1);
      expect(controller.snapshot!.ivState.isInProgress, isTrue);
      expect(controller.snapshot!.txIvIndex, 0);

      // The manager reads the ambient clock, so the retain has to see the same accelerated time as the controller.
      final transmission = await withClock(
        controller.meshClock.clock,
        controller.network.networkContext.ivUpdateManager.retainTransmission,
      );
      try {
        await controller.advanceLocalTime(const Duration(hours: 96));
        expect(
          controller.snapshot!.ivState.isInProgress,
          isTrue,
          reason: 'Local time maintenance must respect transmissions retained by the shared network owner',
        );
      } finally {
        await transmission.release();
      }
      await controller.refresh();
      expect(controller.lastError, isNull);
      expect(controller.snapshot!.ivIndex, 1);
      expect(controller.snapshot!.ivState.isInProgress, isFalse);
      expect(controller.snapshot!.txIvIndex, 1);
      expect(controller.snapshot!.sequenceNumber, 0);
      expect(controller.meshClock.offset, const Duration(hours: 192));
      expect(scanner.startScanCalls, 0);
    });

    test('restores IV phase, source sequence, network identity and accelerated time after restart', () async {
      final original = createController();
      await original.initialize();
      await original.advanceLocalTime(const Duration(hours: 96));
      await original.requestIvUpdate();
      final networkKey = await original.network.getNetworkKey();
      final startTime = original.snapshot!.ivState.startTime;
      final source = original.snapshot!.provisionerAddress;
      await original.network.getStorage().storeNodeSequenceNumber(source, 42);
      await original.close();

      SharedPreferences.resetStatic();

      final restored = createController();
      await restored.initialize();

      expect(restored.lastError, isNull);
      expect(restored.meshClock.offset, const Duration(hours: 96));
      expect(restored.snapshot!.ivIndex, 1);
      expect(restored.snapshot!.ivState.isInProgress, isTrue);
      expect(restored.snapshot!.ivState.startTime!.millisecondsSinceEpoch, startTime!.millisecondsSinceEpoch);
      expect(restored.snapshot!.txIvIndex, 0);
      expect(restored.snapshot!.sequenceNumber, 42);
      expect(await restored.network.getNetworkKey(), networkKey);
      expect(
        restored.traffic.entries.any(
          (entry) =>
              entry.message == 'Before initialization: stored Network ID ${restored.networkIdentity!.networkIdHex}',
        ),
        isTrue,
      );

      await restored.advanceLocalTime(const Duration(hours: 96));
      expect(restored.snapshot!.ivState.isInProgress, isFalse);
      expect(restored.snapshot!.txIvIndex, 1);
      expect(restored.snapshot!.sequenceNumber, 0);
    });

    test('routes signed and invalid-authentication beacons through the real offline receive path', () async {
      final scanner = FakeMeshScanner();
      final controller = createController(scanner: scanner);
      await controller.initialize();
      await controller.advanceLocalTime(const Duration(hours: 96));

      await controller.simulateBeacon(ivIndex: 1, ivUpdateFlag: true, invalidAuthentication: true);

      expect(controller.snapshot!.ivIndex, 0);
      expect(controller.snapshot!.ivState.isInProgress, isFalse);
      expect(controller.traffic.entries.any((entry) => entry.message.contains('Beacon authentication failed')), isTrue);

      await controller.simulateBeacon(ivIndex: 1, ivUpdateFlag: true);

      expect(controller.lastError, isNull);
      expect(controller.snapshot!.ivIndex, 1);
      expect(controller.snapshot!.ivState.isInProgress, isTrue);
      expect(controller.snapshot!.txIvIndex, 0);
      expect(
        controller.traffic.entries.any((entry) => entry.message.contains('Beacon authenticated successfully')),
        isTrue,
      );
      expect(controller.proxies, isEmpty);
      expect(scanner.startScanCalls, 0);
    });

    test('replaces keys and clears IV, sequence, nodes, replay history and local clock offset on reset', () async {
      final controller = createController();
      await controller.initialize();
      final storage = controller.network.getStorage();
      final previousKey = await controller.network.getNetworkKey();
      final generation = storage.networkGeneration;
      final oldContext = controller.network.networkContext;
      await storage.storeProvisionedDevice(
        ProvisionedMeshNode(uuid: 'standard-node', unicastAddress: 2, elements: {2: Element(elementAddress: 2)}),
      );
      await storage.storeDeviceKey([0, 2], List.filled(16, 0xAB));
      await storage.storeLastReceivedSeqAuth(2, 17);
      await controller.network.initialize();
      await controller.refresh();
      expect(controller.nodes.single.uuid, 'standard-node');
      await controller.advanceLocalTime(const Duration(hours: 96));
      await controller.requestIvUpdate();
      await storage.storeNodeSequenceNumber(controller.snapshot!.provisionerAddress, 42);

      await controller.resetNetwork();

      expect(controller.lastError, isNull);
      expect(controller.snapshot!.ivIndex, 0);
      expect(controller.snapshot!.txIvIndex, 0);
      expect(controller.snapshot!.sequenceNumber, 0);
      expect(controller.snapshot!.ivState.isInProgress, isFalse);
      expect(controller.nodes, isEmpty);
      expect(controller.snapshot!.replayFloors, isEmpty);
      expect(await storage.getLastReceivedSeqAuth(2), isNull);
      expect(await storage.getDeviceKey([0, 2]), isNull);
      expect(controller.meshClock.offset, Duration.zero);
      expect(storage.networkGeneration, greaterThan(generation));
      expect(oldContext.isDisposed, isTrue);
      expect(controller.network.networkContext, isNot(same(oldContext)));
      expect(controller.network.networkContext.isDisposed, isFalse);
      expect(await controller.network.getNetworkKey(), isNot(equals(previousKey)));
    });

    test('stages source SEQ forwards to threshold minus one and never lowers it', () async {
      final controller = createController();
      await controller.initialize();
      final target = controller.snapshot!.sequenceThreshold - 1;

      await controller.stageSequenceThreshold();

      expect(controller.lastError, isNull);
      expect(controller.snapshot!.sequenceNumber, target);
      expect(controller.snapshot!.ivIndex, 0);

      await controller.stageSequenceThreshold();

      expect(controller.lastError, contains('will not be lowered'));
      expect(controller.snapshot!.sequenceNumber, target);
    });

    test('reports unsupported and unavailable actions without success or sequence allocation', () async {
      final scanner = FakeMeshScanner();
      final controller = createController(scanner: scanner);
      await controller.initialize();

      await controller.sendRawSig(dst: 2, opcode: 0xC00001, parameters: []);
      expect(controller.lastError, contains('Only one- or two-octet SIG opcodes'));
      await controller.sendConfig(MeshConfigAction.defaultTtlGet);
      expect(controller.lastError, contains('Select a provisioned node first'));
      await controller.sendBeacon();
      expect(controller.lastError, contains('Connect and select a Mesh Proxy GATT link first'));

      expect(controller.snapshot!.sequenceNumber, 0);
      expect(controller.snapshot!.ivIndex, 0);
      expect(controller.traffic.entries.where((entry) => entry.category == 'STATUS'), isEmpty);
      expect(controller.traffic.entries.where((entry) => entry.category == 'ERROR').length, 3);
      expect(scanner.startScanCalls, 0);
    });

    test('waits for pending initialization and closes all streams, log sinks and timers', () async {
      final timers = <Timer>[];
      await runZoned(
        () async {
          final supported = Completer<bool>();
          final scanner = FakeMeshScanner()..supportResult = supported.future;
          final controller = createController(scanner: scanner);
          unawaited(controller.initialize());
          await scanner.supportRequested.future;
          expect(scanner.hasListeners, isTrue);
          meshLogger.info('probe while initializing');
          expect(controller.traffic.entries.map((entry) => entry.message), contains('probe while initializing'));
          var closed = false;

          final closing = controller.close().then((_) => closed = true);
          expect(closed, isFalse);
          supported.complete(true);
          await closing;

          expect(closed, isTrue);
          expect(controller.network.networkContext.isDisposed, isTrue);
          expect(scanner.hasListeners, isFalse);
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
          createPeriodicTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createPeriodicTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
      expect(timers.every((timer) => !timer.isActive), isTrue);
    });
  });
}

/// Clock whose stored offset cannot be read until [failRestore] is cleared.
class _FailingClock extends MeshClock {
  _FailingClock({super.realNow});

  bool failRestore = true;

  @override
  Future<void> restore() async {
    if (failRestore) {
      throw StateError('No clock');
    }
    await super.restore();
  }
}
