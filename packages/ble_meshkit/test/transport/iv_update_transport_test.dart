import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/beacon/secure_network_beacon.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_manager.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager_custom.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MeshStorage storage;
  late MeshNetworkContext networkContext;
  final iv = HexUtils.int32toBytes(1);
  final now = DateTime.utc(2026, 10, 8);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = MeshStorage();
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
    await storage.storeNetworkKey(TestKeys.netKey);
    await storage.storeAppKey(0, TestKeys.appKey);
    await storage.storeProvisionerUnicastAddress(1);
    await storage.storeProvisionedDevice(
      ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1, sequenceNumber: 0),
    );
    await storage.storeNodeSequenceNumber(1, 0);
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: iv));
  });

  tearDown(() {});

  MeshTransport transport(
    List<List<int>> writes, {
    Future<void> Function(List<int>)? send,
    Duration minimumInterval = Duration.zero,
  }) {
    final value = MeshTransport(
      networkContext: networkContext,
      dataTransportDelegator: NoOpTransportDelegator(
        sendData:
            send ??
            (pdu) async {
              writes.add(pdu);
            },
        onIncompleteTimerExpired: (_, _) {},
      ),
      minPduSendInterval: minimumInterval,
      ackTimeout: const Duration(hours: 1),
    );
    addTearDown(value.cancelAllTransactions);
    return value;
  }

  CustomAccessMessage message({int destination = 0xC001, int length = 1}) {
    return CustomAccessMessage(opcode: 0x01, parameters: List.filled(length, 0x42))
      ..src = [0, 1]
      ..dst = HexUtils.int16toBytes(destination)
      ..applicationKey = TestKeys.appKey;
  }

  List<int> beacon(int index, bool inProgress) {
    return [
      ProxyPduType.meshBeacon,
      ...SecureNetworkBeacon.create(
        networkKey: TestKeys.netKey,
        ivIndex: HexUtils.int32toBytes(index),
        keyRefreshFlag: false,
        ivUpdateFlag: inProgress,
      ).toPdu(),
    ];
  }

  test('two transports and a reconnect reserve unique persisted source sequences', () async {
    final writes = <List<int>>[];
    final first = transport(writes);
    final second = transport(writes);
    expect(first.ivUpdateManager, same(networkContext.ivUpdateManager));
    expect(second.ivUpdateManager, same(networkContext.ivUpdateManager));
    final messages = List.generate(40, (_) => message());
    await Future.wait(
      messages.indexed.map((entry) {
        return (entry.$1.isEven ? first : second).sendMessage(entry.$2);
      }),
    );
    final sequences = messages.map((value) => HexUtils.int24fromBytes(value.sequenceNumber!)).toSet();
    expect(sequences.length, messages.length);
    expect(sequences, containsAll(List.generate(40, (index) => index + 1)));
    first.cancelAllTransactions();
    final reconnected = transport(writes);
    final next = message();
    await reconnected.sendMessage(next);
    expect(HexUtils.int24fromBytes(next.sequenceNumber!), 41);
    final reloaded = MeshStorage();
    expect(await reloaded.getNodeSequenceNumber(1), 41);
  });

  test('parallel proxy PDU starts share pacing while a native write remains blocked', () {
    withClock(
      Clock.fixed(now),
      () => fakeAsync((async) {
        final starts = <DateTime>[];
        final blockedWrite = Completer<void>();
        final first = transport(
          [],
          minimumInterval: const Duration(milliseconds: 60),
          send: (_) async {
            starts.add(clock.now());
            await blockedWrite.future;
          },
        );
        final second = transport(
          [],
          minimumInterval: const Duration(milliseconds: 60),
          send: (_) async {
            starts.add(clock.now());
          },
        );
        var firstCompleted = false;
        var secondCompleted = false;
        first.sendMessage(message()).then((_) => firstCompleted = true);
        second.sendMessage(message()).then((_) => secondCompleted = true);
        async.flushMicrotasks();
        expect(starts, [now]);
        async.elapse(const Duration(milliseconds: 59));
        expect(starts, [now]);
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(starts, [now, now.add(const Duration(milliseconds: 60))]);
        expect(firstCompleted, false);
        expect(secondCompleted, true);
        blockedWrite.complete();
        async.flushMicrotasks();
        expect(firstCompleted, true);
      }),
    );
  });

  test('network initialization starts at IV zero and reset invalidates retained recovery', () async {
    SharedPreferences.setMockInitialValues({});
    final network = MeshNetworkManager();
    await network.initialize();
    final owner = network.getStorage();
    final previousKey = await owner.getNetworkKey();
    final oldContext = network.networkContext;
    final oldManager = oldContext.ivUpdateManager;
    final oldTransport = MeshTransport(
      networkContext: oldContext,
      dataTransportDelegator: NoOpTransportDelegator(sendData: (_) async {}, onIncompleteTimerExpired: (_, _) {}),
      minPduSendInterval: Duration.zero,
    );
    await oldTransport.sendMessage(message(destination: 2, length: 20));
    expect(oldTransport.activeTransactionCount, 1);
    expect((await oldManager.getState()).ivIndex, [0, 0, 0, 0]);
    final pending = await oldManager.retainTransmission();
    expect(await oldManager.processBeacon(beaconIvIndex: [0, 0, 0, 3], beaconIvUpdateFlag: false), false);
    await network.resetNetwork();
    final newContext = network.networkContext;
    addTearDown(newContext.dispose);
    final newManager = newContext.ivUpdateManager;
    expect(newContext, isNot(same(oldContext)));
    expect(oldContext.isDisposed, isTrue);
    expect(oldTransport.activeTransactionCount, 0);
    await expectLater(oldTransport.sendMessage(message()), throwsStateError);
    expect(newManager, isNot(same(oldManager)));
    await pending.release();
    await expectLater(oldManager.allocateSequenceNumber(1), throwsStateError);
    expect((await newManager.getState()).ivIndex, [0, 0, 0, 0]);
    expect(await owner.getNetworkKey(), isNot(previousKey));
    expect(await owner.getNodeSequenceNumber(1), 0);
  });

  test('one authenticated recovery beacon is applied only after a retained write settles', () async {
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    final writes = <List<int>>[];
    final first = transport(
      writes,
      send: (pdu) async {
        if (pdu.first == ProxyPduType.networkPdu && !writeStarted.isCompleted) {
          writeStarted.complete();
          await releaseWrite.future;
        }
        writes.add(pdu);
      },
    );
    final second = transport(writes);
    final oldMessage = message();
    final sending = first.sendMessage(oldMessage);
    await writeStarted.future;
    await second.receiveData(beacon(3, false));
    expect(await storage.getIvIndex(), iv);
    releaseWrite.complete();
    await sending;
    await first.ivUpdateManager.maintain();
    expect(await storage.getIvIndex(), HexUtils.int32toBytes(3));
    final next = message();
    await second.sendMessage(next);
    expect(next.ivIndex, HexUtils.int32toBytes(3));
    expect(HexUtils.int24fromBytes(next.sequenceNumber!), 0);
    expect(oldMessage.ivIndex, iv);
  });

  test('completion waits for ACK and retransmission retains the original upper nonce epoch', () async {
    var instant = now;
    await withClock(Clock(() => instant), () async {
      await storage.storeIvState(
        IvUpdateState(isInProgress: true, ivIndex: HexUtils.int32toBytes(2), startTime: instant),
      );
      final writes = <List<int>>[];
      final value = transport(writes);
      final outgoing = message(destination: 2, length: 20);
      await value.sendMessage(outgoing);
      expect(value.activeTransactionCount, 1);
      expect(outgoing.ivIndex, iv);
      instant = instant.add(const Duration(hours: 96));
      await value.receiveData(beacon(2, false));
      expect(await storage.getIvUpdateInProgress(), isTrue);
      final upperPdu = List<int>.of(outgoing.upperTransportLayerPdu!);
      final retransmit = await value.networkLayer.createRetransmitNetworkLayerPdu(message: outgoing, segmentIndex: 0);
      expect(retransmit, isNotNull);
      expect(retransmit!.first >> 7, 1);
      expect(outgoing.upperTransportLayerPdu, upperPdu);
      // A native link close releases the ACK wait, then permits the new transmit epoch.
      value.cancelAllTransactions();
      await value.ivUpdateManager.maintain();
      expect(await storage.getIvUpdateInProgress(), isFalse);
      expect(await storage.getNodeSequenceNumber(1), isNull);
    });
  });

  test('normal and in-progress receivers decrypt both current and previous IVI epochs', () async {
    final writes = <List<int>>[];
    final value = transport(writes);
    await value.sendMessage(message());
    for (final inProgress in [false, true]) {
      final index = inProgress ? 2 : 1;
      await storage.storeIvState(
        IvUpdateState(isInProgress: inProgress, ivIndex: HexUtils.int32toBytes(index), startTime: now),
      );
      for (final epoch in [index - 1, index]) {
        final pdu = await value.networkLayer.wrap(
          pduType: ProxyPduType.networkPdu,
          ttl: 0,
          ctl: 1,
          seq: [0, 0, epoch + 1],
          src: [0, 2],
          dst: [0, 1],
          transportPdu: [0x0A, 0, 0],
          ivIndex: HexUtils.int32toBytes(epoch),
        );
        final result = await value.networkLayer.unwrap(pdu, pduType: ProxyPduType.networkPdu);
        expect(result?.ivIndex, HexUtils.int32toBytes(epoch));
      }
    }
  });

  test('failed upper preparation consumes its reserved sequence before the next send', () async {
    final writes = <List<int>>[];
    final value = transport(writes);
    final invalid = message()..applicationKey = null;
    await expectLater(value.sendMessage(invalid), throwsA(anything));
    final reserved = HexUtils.int24fromBytes(invalid.sequenceNumber!);
    final valid = message();
    await value.sendMessage(valid);
    expect(HexUtils.int24fromBytes(valid.sequenceNumber!), reserved + 1);
    expect(writes.where((pdu) => pdu.first == ProxyPduType.networkPdu).length, 1);
  });

  test('disconnect cancels queued proxy writes and keeps an active write fenced', () async {
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    final writes = <List<int>>[];
    final value = transport(
      writes,
      send: (pdu) async {
        if (!writeStarted.isCompleted) {
          writeStarted.complete();
          await releaseWrite.future;
        }
        writes.add(pdu);
      },
    );
    final sending = value.sendMessage(message(length: 20));
    final expectation = expectLater(sending, throwsStateError);
    await writeStarted.future;
    await value.receiveData(beacon(3, false));
    value.cancelAllTransactions();
    expect(await storage.getIvIndex(), iv);
    releaseWrite.complete();
    await expectation;
    await value.ivUpdateManager.maintain();
    expect(writes.length, 1);
    expect(await storage.getIvIndex(), HexUtils.int32toBytes(3));
  });

  test('write timeout ends the physical link before releasing the IV fence', () async {
    final writeStarted = Completer<void>();
    final blockedWrite = Completer<List<int>?>();
    final abortStarted = Completer<void>();
    final physicalClose = Completer<void>();
    final proxy = ProxyConnectionManagerCustom(
      networkContext: networkContext,
      mtu: 512,
      minPduSendInterval: Duration.zero,
      writeTimeout: const Duration(milliseconds: 1),
      callback: ProxyConnectionManagerCallback(
        connect: () async {},
        disconnect: () async {},
        onSendData: (_) async {
          writeStarted.complete();
          return await blockedWrite.future;
        },
        abortPendingWrite: () async {
          abortStarted.complete();
          await physicalClose.future;
        },
      ),
    );
    await proxy.connect();
    addTearDown(proxy.disconnect);
    final value = proxy.meshTransport!;
    final sending = value.sendMessage(message());
    final expectation = expectLater(sending, throwsA(isA<TimeoutException>()));
    await writeStarted.future;
    await value.receiveData(beacon(3, false));
    await abortStarted.future;
    expect(await storage.getIvIndex(), iv);
    physicalClose.complete();
    await expectation;
    await value.ivUpdateManager.maintain();
    expect(await storage.getIvIndex(), HexUtils.int32toBytes(3));
    expect(proxy.isConnected, isFalse);
    blockedWrite.complete(null);
  });

  test('a write timeout is reported when the bearer fails to close afterwards', () async {
    final blockedWrite = Completer<List<int>?>();
    final proxy = ProxyConnectionManagerCustom(
      networkContext: networkContext,
      mtu: 512,
      minPduSendInterval: Duration.zero,
      writeTimeout: const Duration(milliseconds: 1),
      callback: ProxyConnectionManagerCallback(
        connect: () async {},
        disconnect: () async => throw StateError('Simulated close failure'),
        onSendData: (_) async => await blockedWrite.future,
        abortPendingWrite: () async {},
      ),
    );
    await proxy.connect();

    await expectLater(proxy.meshTransport!.sendMessage(message()), throwsA(isA<TimeoutException>()));

    expect(proxy.isConnected, isFalse);
    expect(proxy.meshTransport, isNull);
    blockedWrite.complete(null);
  });

  test('a failed abort retains the IV fence until the original write settles', () async {
    final writeStarted = Completer<void>();
    final blockedWrite = Completer<List<int>?>();
    final abortStarted = Completer<void>();
    final proxy = ProxyConnectionManagerCustom(
      networkContext: networkContext,
      mtu: 512,
      minPduSendInterval: Duration.zero,
      writeTimeout: const Duration(milliseconds: 1),
      callback: ProxyConnectionManagerCallback(
        connect: () async {},
        disconnect: () async {},
        onSendData: (_) async {
          writeStarted.complete();
          return await blockedWrite.future;
        },
        abortPendingWrite: () {
          abortStarted.complete();
          return Future<void>.error(StateError('Native disconnect failed'));
        },
      ),
    );
    await proxy.connect();
    addTearDown(proxy.disconnect);
    final value = proxy.meshTransport!;
    var completed = false;
    final sending = value.sendMessage(message()).whenComplete(() => completed = true);
    final expectation = expectLater(sending, throwsStateError);
    await writeStarted.future;
    await value.receiveData(beacon(3, false));
    await abortStarted.future;
    await value.ivUpdateManager.maintain();
    expect(completed, false);
    expect(await storage.getIvIndex(), iv);
    blockedWrite.complete(null);
    await expectation;
    await value.ivUpdateManager.maintain();
    expect(await storage.getIvIndex(), HexUtils.int32toBytes(3));
    expect(proxy.isConnected, false);
  });
}
