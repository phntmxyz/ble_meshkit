import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/models/sig_messages.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/opcodes/transport_layer_opcodes.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MeshStorage storage;
  late MeshNetworkContext networkContext;
  late FakePreferencesStore preferences;
  final transports = <MeshTransport>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = FakePreferencesStore();
    SharedPreferencesStorePlatform.instance = preferences;
    storage = MeshStorage();
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
    await storage.storeNetworkKey(TestKeys.netKey);
    await storage.storeAppKey(0, TestKeys.appKey);
    for (final source in [1, 2]) {
      await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'source-$source', unicastAddress: source));
    }
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: HexUtils.int32toBytes(0)));
  });

  tearDown(() {
    for (final transport in transports) {
      transport.cancelAllTransactions();
    }
    transports.clear();
  });

  MeshTransport createTransport(List<List<int>> writes, {Duration? ackTimeout}) {
    final transport = MeshTransport(
      networkContext: networkContext,
      dataTransportDelegator: NoOpTransportDelegator(
        sendData: (pdu) async {
          writes.add(pdu);
        },
        onIncompleteTimerExpired: (_, _) {},
      ),
      ackTimeout: ackTimeout ?? const Duration(hours: 1),
      minPduSendInterval: Duration.zero,
    );
    transports.add(transport);
    return transport;
  }

  CustomAccessMessage access({required int source, int destination = 0xC001, bool segmented = false}) {
    final message = segmented
        ? CustomAccessMessage.vendor(
            companyId: testCompanyId,
            vendorOpcode: 1,
            parameters: List<int>.generate(20, (index) => index),
          )
        : CustomAccessMessage(opcode: SigMessageOpcodes.genericOnOffStatus, parameters: [1]);
    return message
      ..src = HexUtils.int16toBytes(source)
      ..dst = HexUtils.int16toBytes(destination)
      ..ttl = 0
      ..applicationKey = TestKeys.appKey;
  }

  Future<List<int>> finalAcknowledgement(MeshTransport decoder, Message outgoing, {required int epoch}) async {
    ControlMessage? acknowledgement;
    final receiver = LowerTransportLayer(
      storage: storage,
      callback: LowerTransportLayerDelegator(
        sendSegmentAcknowledgementMessage: (message) async {
          acknowledgement = message;
        },
        onIncompleteTimerExpired: (_, _) {},
      ),
    );
    try {
      // Generate the mask and SeqZero by receiving the real encrypted outgoing segments.
      for (final pdu in outgoing.networkLayerPdu) {
        final decoded = await decoder.networkLayer.unwrap(pdu, pduType: ProxyPduType.networkPdu);
        expect(decoded, isNotNull);
        await receiver.unwrapAccessMessage(
          lowerTransportPdu: decoded!.transportPdu,
          src: decoded.src,
          dst: decoded.dst,
          ttl: decoded.ttl,
          seq: decoded.seq,
          ivIndex: decoded.ivIndex,
        );
      }
      expect(acknowledgement, isNotNull);
      final lowerPdu = decoder.lowerTransportLayer.wrapControlMessage(
        opcode: acknowledgement!.opcode!,
        upperTransportPdu: acknowledgement!.parameters!,
        seq: HexUtils.int24toBytes(100),
      );
      final encrypted = await decoder.networkLayer.wrap(
        pduType: ProxyPduType.networkPdu,
        transportPdu: lowerPdu.single,
        ctl: 1,
        ttl: 0,
        src: acknowledgement!.src!,
        dst: acknowledgement!.dst!,
        ivIndex: HexUtils.int32toBytes(epoch),
        seq: HexUtils.int24toBytes(100),
      );
      return [ProxyPduType.networkPdu, ...encrypted];
    } finally {
      receiver.dispose();
    }
  }

  test('a current segmented status blocks old ACK, status and control after IV reset and reconnect', () async {
    final writes = <List<int>>[];
    final controller = createTransport(writes);
    final original = access(source: 1, destination: 2, segmented: true);
    await controller.sendMessage(original);
    final oldAck = await finalAcknowledgement(controller, original, epoch: 0);

    final peerWrites = <List<int>>[];
    final peer = createTransport(peerWrites);
    await peer.sendMessage(access(source: 2));
    final oldStatus = peerWrites.single;
    peerWrites.clear();
    final heartbeat =
        ControlMessage(
            pduType: ProxyPduType.networkPdu,
            opcode: TransportLayerOpcodes.heartbeatOpcode,
            parameters: [0, 0, 0],
          )
          ..src = [0, 2]
          ..dst = HexUtils.int16toBytes(0xC001);
    await peer.sendMessage(heartbeat);
    final oldControl = peerWrites.single;
    controller.cancelAllTransactions();
    await controller.ivUpdateManager.maintain();

    await storage.storeIvState(
      IvUpdateState(isInProgress: false, ivIndex: HexUtils.int32toBytes(1)),
      resetSequenceNumbers: true,
    );
    final current = createTransport(<List<int>>[]);
    final next = access(source: 1, destination: 2, segmented: true);
    await current.sendMessage(next);
    expect(next.sequenceNumber, original.sequenceNumber, reason: 'The new IV permits SeqZero to repeat');
    expect(current.activeTransactionCount, 1);

    peerWrites.clear();
    await peer.sendMessage(access(source: 2, segmented: true));
    final currentStatus = peerWrites.where((pdu) => pdu.first == ProxyPduType.networkPdu).toList();
    StatusMessage? acceptedStatus;
    for (final pdu in currentStatus) {
      acceptedStatus = (await current.receiveData(pdu))?.parsedMessage ?? acceptedStatus;
    }
    expect(acceptedStatus, isNotNull);
    expect(await current.receiveData(oldAck), isNull);
    expect(current.activeTransactionCount, 1, reason: 'An old-epoch ACK must not match the repeated SeqZero');
    expect(await current.receiveData(oldStatus), isNull);
    expect(await current.receiveData(oldControl), isNull);

    current.cancelAllTransactions();
    await current.ivUpdateManager.maintain();
    networkContext.dispose();
    SharedPreferences.resetStatic();
    storage = MeshStorage();
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
    final reconnected = createTransport(<List<int>>[]);
    for (final pdu in currentStatus) {
      expect((await reconnected.receiveData(pdu))?.parsedMessage, isNull);
    }
    expect(await reconnected.receiveData(oldAck), isNull);
    expect(await reconnected.receiveData(oldStatus), isNull);
    expect(await reconnected.receiveData(oldControl), isNull);
  });

  test('a genuine ACK from the previous receive epoch can acknowledge a current-epoch transmission', () async {
    await storage.storeIvState(IvUpdateState(isInProgress: false, ivIndex: HexUtils.int32toBytes(1)));
    final controller = createTransport(<List<int>>[]);
    final outgoing = access(source: 1, destination: 2, segmented: true);
    await controller.sendMessage(outgoing);
    expect(outgoing.ivIndex, HexUtils.int32toBytes(1));
    final previousEpochAck = await finalAcknowledgement(controller, outgoing, epoch: 0);
    await controller.receiveData(previousEpochAck);
    expect(controller.activeTransactionCount, 0);
  });

  for (final ivAdvance in [0, 1, 2]) {
    test('late removed-node traffic permits low-sequence ACKs after reprovisioning, IV advance: $ivAdvance', () async {
      final controller = createTransport(<List<int>>[]);
      final oldNode = (await storage.getProvisionedDevices()).singleWhere((node) => node.unicastAddress == 2);
      final peerWrites = <List<int>>[];
      final peer = createTransport(peerWrites);
      await storage.storeNodeSequenceNumber(2, 1000);
      await peer.sendMessage(access(source: 2, segmented: true));
      for (final pdu in peerWrites) {
        await controller.receiveData(pdu);
      }
      final floorBeforeRemoval = await storage.getLastReceivedSeqAuth(2);
      expect(floorBeforeRemoval, greaterThanOrEqualTo(1000));
      peerWrites.clear();
      await peer.sendMessage(access(source: 2, segmented: true));

      await storage.removeDevice(oldNode);
      expect(await storage.getLastReceivedSeqAuth(2), floorBeforeRemoval);

      // A removed node still has the network key until it is reset. Deliver its
      // real encrypted status through a remaining proxy after local removal.
      StatusMessage? accepted;
      for (final pdu in peerWrites) {
        accepted = (await controller.receiveData(pdu))?.parsedMessage ?? accepted;
      }
      expect(accepted, isNotNull, reason: 'Removed nodes can refill the replay floors through a remaining proxy');
      final oldFloor = await storage.getLastReceivedSeqAuth(2);
      expect(oldFloor, greaterThan(floorBeforeRemoval!));

      if (ivAdvance > 0) {
        await storage.storeIvState(
          IvUpdateState(isInProgress: false, ivIndex: HexUtils.int32toBytes(ivAdvance)),
          resetSequenceNumbers: true,
        );
      }
      final replacementAddress = await storage.nextUnicastAddress();
      expect(
        replacementAddress,
        ivAdvance >= 2 ? 2 : 3,
        reason: 'Removed addresses return after the IV Index advanced by 2',
      );
      await storage.reserveUnicastAddresses(address: replacementAddress, elementCount: 1);
      await storage.storeProvisionedDevice(
        ProvisionedMeshNode(uuid: 'replacement', unicastAddress: replacementAddress),
      );
      expect(await storage.getLastReceivedSeqAuth(2), oldFloor);
      final outgoing = access(source: 1, destination: replacementAddress, segmented: true);
      await controller.sendMessage(outgoing);
      final lowAck = await finalAcknowledgement(controller, outgoing, epoch: ivAdvance);
      expect(await controller.receiveData(lowAck), isNotNull);
      expect(controller.activeTransactionCount, 0);
      expect(await storage.getLastReceivedSeqAuth(2), oldFloor);
    });
  }

  test('a final ACK retires a TX while its real retransmission timer is preparing', () {
    fakeAsync((async) {
      final writes = <List<int>>[];
      final controller = createTransport(writes, ackTimeout: const Duration(milliseconds: 10));
      final outgoing = access(source: 1, destination: 2, segmented: true);
      late List<int> ack;
      var ready = false;
      unawaited(() async {
        await controller.sendMessage(outgoing);
        ack = await finalAcknowledgement(controller, outgoing, epoch: 0);
        preferences.blockNext();
        ready = true;
      }());
      async.flushMicrotasks();
      expect(ready, isTrue);
      final initialWrites = writes.length;
      var acknowledged = false;
      unawaited(
        controller.receiveData(ack).then((_) {
          acknowledged = true;
        }),
      );
      async.flushMicrotasks();
      expect(preferences.writeStarted.isCompleted, isTrue);
      async.elapse(const Duration(milliseconds: 10));
      async.flushMicrotasks();
      expect(controller.activeTransactionCount, 1);
      expect(writes, hasLength(initialWrites));
      preferences.releaseWrite.complete();
      async.flushMicrotasks();
      expect(acknowledged, isTrue);
      expect(controller.activeTransactionCount, 0);
      expect(writes, hasLength(initialWrites), reason: 'Preparation consumes SEQ without submitting a completed TX');
      int? preparedSequence;
      unawaited(
        storage.getNodeSequenceNumber(1).then((sequence) {
          preparedSequence = sequence;
        }),
      );
      async.flushMicrotasks();
      expect(
        preparedSequence,
        initialWrites,
        reason: 'The real timer allocated the next SEQ before noticing completion',
      );
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      expect(writes, hasLength(initialWrites));
    });
  });
}
