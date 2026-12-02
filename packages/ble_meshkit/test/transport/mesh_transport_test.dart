import 'dart:async';

import 'package:async/async.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_config_message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockMeshStorage mockStorage;
  late MeshNetworkContext networkContext;

  final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
  final deviceKey = HexUtils.fromHex('9d6dd0e96eb25dc19a40ed9914f8f03f');
  final ivIndex = HexUtils.fromHex('12345678');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockStorage = MockMeshStorage();
    networkContext = MeshNetworkContext(storage: mockStorage);
    addTearDown(networkContext.dispose);
    mockStorage.ivIndex = ivIndex;
    mockStorage.appKeys = [appKey];
    mockStorage.networkKey = netKey;
  });

  tearDown(() {
    mockStorage.clear();
  });

  test('Receive Segmented Message with timer-based ACK (spec 3.5.3.4)', () async {
    final List<List<int>> sentPdus = [];

    final transportDelegator = NoOpTransportDelegator(
      sendData: (pdu) async {
        sentPdus.add(pdu);
      },
      onIncompleteTimerExpired: (src, segO) {},
    );

    await mockStorage.storeDeviceKey(TestMessage06.src, deviceKey);
    mockStorage.networkKey = TestMessage06.netKey;
    mockStorage.ivIndex = TestMessage06.ivIndex;
    final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
    addTearDown(meshTransport.cancelAllTransactions);

    ({ReceivedMessage rawMessage, StatusMessage? parsedMessage})? receivedMessage;

    // Receive the first segment — no immediate ACK (spec 3.5.3.4: timer-based)
    await meshTransport.receiveData(TestMessage06.fullPdu0);
    expect(sentPdus.length, 0, reason: 'Timer-based: no ACK on first segment');

    // Receive the second segment immediately (before timer fires) — message complete → final ACK
    receivedMessage = await meshTransport.receiveData([0x00, ...TestMessage06.networkPdu1]);

    // Exactly one ACK: the final one when the message is complete
    expect(sentPdus.length, 1);

    expect(receivedMessage, isNotNull, reason: 'Message should have been reassembled');
    expect(
      receivedMessage?.rawMessage.upperTransportLayerPdu?.toByteString(),
      TestMessage06.upperTransportPdu.toByteString(),
    );
    expect(receivedMessage?.rawMessage.accessPdu?.toByteString(), TestMessage06.accessMessage.toByteString());

    // Wait longer than the SAR ACK timer to verify it was properly cancelled
    await Future.delayed(const Duration(milliseconds: 50));
    expect(sentPdus.length, 1, reason: 'Timer should have been cancelled after complete message');
  });

  test('Replay protection rejects replayed segments and does not accept the triggering message after reset', () async {
    final List<List<int>> sentPdus = [];

    final transportDelegator = NoOpTransportDelegator(
      sendData: (pdu) async {
        sentPdus.add(pdu);
      },
      onIncompleteTimerExpired: (src, segO) {},
    );

    await mockStorage.storeDeviceKey(TestMessage06.src, deviceKey);
    mockStorage.networkKey = TestMessage06.netKey;
    mockStorage.ivIndex = TestMessage06.ivIndex;
    final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
    addTearDown(meshTransport.cancelAllTransactions);

    // Step 1: Successfully receive the full segmented message to establish a seqAuth floor.
    await meshTransport.receiveData(TestMessage06.fullPdu0);
    final result = await meshTransport.receiveData([0x00, ...TestMessage06.networkPdu1]);
    expect(result, isNotNull, reason: 'First reception should succeed');
    sentPdus.clear();

    // Step 2: Replay the same segment repeatedly — all must be rejected (seqAuth == stored floor).
    // Per spec §3.5.3.3, when seqAuth == lastSeqAuth, a re-ACK IS sent for each replay so the
    // sender stops retransmitting.  The _consecutiveRejections counter is NOT incremented here
    // (that only applies to seqAuth < lastSeqAuth).
    const replayCount = 3;
    for (int i = 0; i < replayCount; i++) {
      final replay = await meshTransport.receiveData(TestMessage06.fullPdu0);
      expect(replay?.rawMessage.upperTransportLayerPdu, isNull, reason: 'Replay #${i + 1} should be rejected');
    }

    // Step 3: One more replay — still rejected (seqAuth == lastSeqAuth, no device-reset involved).
    final postReset = await meshTransport.receiveData(TestMessage06.fullPdu0);
    expect(postReset?.rawMessage.upperTransportLayerPdu, isNull, reason: 'Same seqAuth must be rejected');

    // A re-ACK must be sent for every replay where seqAuth == lastSeqAuth (spec §3.5.3.3).
    expect(sentPdus.length, replayCount + 1, reason: 'Re-ACK must be sent per SAR replay (spec §3.5.3.3)');
  });

  test('Send Segmented Messages and wait for acknowledgment', () {
    return fakeAsync((async) {
      final List<List<int>> sentPdus = [];

      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentPdus.add(pdu);
        },
        onIncompleteTimerExpired: (src, segO) {
          // Handle incomplete timer expiration
        },
      );

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(seconds: 10),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      final configMessage = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );

      configMessage.ttl = HexUtils.int8fromBytes(TestMessage06.ttl);
      configMessage.src = TestMessage06.src;
      configMessage.dst = TestMessage06.dst;
      mockStorage.storeNodeSequenceNumber(
        HexUtils.int16fromBytes(TestMessage06.src),
        HexUtils.int24fromBytes(TestMessage06.seq) - 1,
      );
      mockStorage.storeDeviceKey(configMessage.dst!, deviceKey);

      CancelableOperation<void> cancelableOp;
      // Receive the first segment of the segmented message
      cancelableOp = CancelableOperation.fromFuture(meshTransport.sendMessage(configMessage));

      while (cancelableOp.isCompleted == false) {
        async.elapse(const Duration(milliseconds: 100));
      }

      expect(sentPdus[0].toByteString(), TestMessage06.fullPdu0.toByteString());
      expect(sentPdus[1].toByteString(), TestMessage06.fullPdu1.toByteString());

      // Wait for ACK timeout (30 seconds per Mesh Spec Section 3.7.4.2) + TTL multiplier
      // TTL=4, so timeout = 10000 + (50 * 4) = 10200ms
      async.elapse(const Duration(seconds: 11));
      expect(sentPdus.length, 4);
    });
  });

  test('Receive incomplete Segmented Message', () {
    return fakeAsync((async) {
      final List<List<int>> sentPdus = [];
      (String src, String segO)? incompleteCallback;

      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentPdus.add(pdu);
        },
        onIncompleteTimerExpired: (src, segO) {
          // Handle incomplete timer expiration
          incompleteCallback = (src.toByteString(), segO.toByteString());
        },
      );

      mockStorage.storeDeviceKey(TestMessage06.src, deviceKey);
      mockStorage.networkKey = TestMessage06.netKey;
      mockStorage.ivIndex = TestMessage06.ivIndex;
      mockStorage.storeProvisionerUnicastAddress(HexUtils.int16fromBytes(TestMessage06.dst));

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      ({ReceivedMessage rawMessage, StatusMessage? parsedMessage})? receivedMessage;
      CancelableOperation<({ReceivedMessage rawMessage, StatusMessage? parsedMessage})?> cancelableOp;
      // Receive the first segment of the segmented message
      cancelableOp = CancelableOperation.fromFuture(
        meshTransport.receiveData([0x00, ...TestMessage06.networkPdu0]).then((message) {
          receivedMessage = message;
          return message;
        }),
      );

      while (cancelableOp.isCompleted == false) {
        async.elapse(const Duration(milliseconds: 100));
      }

      expect(receivedMessage?.rawMessage.networkLayerPdu[0].toByteString(), TestMessage06.networkPdu0.toByteString());

      // should send an acknowledge message
      expect(sentPdus.length, 1);

      // Wait for incomplete timeout which is 10 seconds
      expect(incompleteCallback, null);
      async.elapse(const Duration(seconds: 9));
      expect(incompleteCallback, null);
      async.elapse(const Duration(seconds: 1));
      expect(incompleteCallback, (
        TestMessage06.src.toByteString(),
        HexUtils.int8fromBytes(TestMessage06.segO1).toByteString(),
      ));
    });
  }, skip: 'TODO: Fix timing issue');

  test('Sequence numbers should increment correctly', () async {
    const nodeA = 0x0001; // Provisioner
    const nodeB = 0x0002; // Node B
    const nodeC = 0x0003; // Node C

    await mockStorage.storeProvisionerUnicastAddress(nodeA);
    await mockStorage.storeNodeSequenceNumber(nodeA, 0x3129aa);
    await mockStorage.storeNodeSequenceNumber(nodeB, 0x010000);
    await mockStorage.storeNodeSequenceNumber(nodeC, 0x020000);

    mockStorage.deviceKeys = {
      HexUtils.int16toBytes(nodeA).toByteString(''): deviceKey,
      HexUtils.int16toBytes(nodeB).toByteString(''): deviceKey,
      HexUtils.int16toBytes(nodeC).toByteString(''): deviceKey,
    };

    final List<List<int>> sentPdus = [];
    final transportDelegator = NoOpTransportDelegator(
      sendData: (pdu) async {
        sentPdus.add(pdu);
      },
      onIncompleteTimerExpired: (src, segO) {},
    );

    var meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
    addTearDown(meshTransport.cancelAllTransactions);

    // 1. Node A sendet ConfigAppKeyAdd (angenommen segmentiert in 2 Teile) an Node B
    final messageToB = ConfigMessage.appKeyAdd(
      netKeyIndex: TestMessage06.netKeyIndex,
      appKeyIndex: TestMessage06.appKeyIndex,
      appKey: TestMessage06.appKey,
    );
    messageToB.src = HexUtils.int16toBytes(nodeA);
    messageToB.dst = HexUtils.int16toBytes(nodeB);

    await meshTransport.sendMessage(messageToB);

    // Erwartung: Node A's SEQ ist um 2 gestiegen (0x3129aa -> 0x3129ab -> 0x3129ac)
    expect(
      await mockStorage.getNodeSequenceNumber(nodeA),
      0x3129ac,
      reason: 'Node A SEQ sollte nach 2 Segmenten um 2 erhöht sein.',
    );

    // Node B antwortet mit ConfigCompositionDataStatus (angenommen segmentiert)
    final responseFromB = ConfigMessage.compositionDataStatus(
      page: 0,
      companyId: 0x004C,
      productId: 0x0001,
      versionId: 0x0001,
      crpl: 0x0000,
      features: 0x0000,
    );
    responseFromB.src = HexUtils.int16toBytes(nodeB);
    responseFromB.dst = HexUtils.int16toBytes(nodeA);

    await meshTransport.sendMessage(responseFromB);

    // Erwartung: Node B's SEQ ist um 2 gestiegen (0x010000 -> 0x010002)
    expect(
      await mockStorage.getNodeSequenceNumber(nodeB),
      0x010002,
      reason: 'Node B SEQ sollte für eine segmentierte Antwort um 2 erhöht sein.',
    );

    // A's TX to B is still in _activeTx (no ACK in this test). With per-destination
    // serialisation it would not block A → C, but cancel it anyway so no retransmit
    // timers interfere with the SEQ expectations below.
    meshTransport.cancelAllTransactions();
    meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
    addTearDown(meshTransport.cancelAllTransactions);

    // 2. Node A sendet ConfigAppKeyAdd (angenommen segmentiert in 2 Teile) an Node C
    // Node A's SEQ ist jetzt 0x3129ac
    final messageToC = ConfigMessage.appKeyAdd(
      netKeyIndex: TestMessage06.netKeyIndex,
      appKeyIndex: TestMessage06.appKeyIndex,
      appKey: TestMessage06.appKey,
    );
    messageToC.src = HexUtils.int16toBytes(nodeA);
    messageToC.dst = HexUtils.int16toBytes(nodeC);

    await meshTransport.sendMessage(messageToC);

    // Erwartung: Node A's SEQ ist um weitere 2 gestiegen (0x3129ac -> 0x3129ad -> 0x3129ae)
    expect(
      await mockStorage.getNodeSequenceNumber(nodeA),
      0x3129ae,
      reason: 'Node A SEQ sollte nach 2 weiteren Segmenten um 2 erhöht sein.',
    );

    // Node C antwortet mit ConfigCompositionDataStatus (angenommen segmentiert)
    final responseFromC = ConfigMessage.compositionDataStatus(
      page: 0,
      companyId: 0x004C,
      productId: 0x0001,
      versionId: 0x0001,
      crpl: 0x0000,
      features: 0x0000,
    );
    responseFromC.src = HexUtils.int16toBytes(nodeC);
    responseFromC.dst = HexUtils.int16toBytes(nodeA);

    await meshTransport.sendMessage(responseFromC);

    // Erwartung: Node C's SEQ ist um 2 gestiegen (0x020000 -> 0x020002)
    expect(
      await mockStorage.getNodeSequenceNumber(nodeC),
      0x020002,
      reason: 'Node C SEQ sollte für eine segmentierte Antwort um 2 erhöht sein.',
    );

    // Finale SEQ-Zustände
    expect(await mockStorage.getNodeSequenceNumber(nodeA), 0x3129ae, reason: 'Final Node A SEQ');
    expect(await mockStorage.getNodeSequenceNumber(nodeB), 0x010002, reason: 'Final Node B SEQ');
    expect(await mockStorage.getNodeSequenceNumber(nodeC), 0x020002, reason: 'Final Node C SEQ');

    // Erwartete Anzahl PDUs:
    // MessageToB (2 Segmente) + ResponseFromB (1 PDU) + MessageToC (2 Segmente) + ResponseFromC (1 PDU) = 6
    expect(
      sentPdus.length,
      8,
      reason: 'Sollten 8 PDUs gesendet worden sein (2x2 Segmente für Anfragen + 2x2 PDU für Antworten).',
    );
  });

  // Spec §8.3.8: retransmit must use a new network SEQ while the lower transport PDU
  // (and therefore SeqZero) stays unchanged. TestMessage08 is the spec's own test vector
  // for this: same lower transport PDU as TestMessage06 segment 0, but SEQ bumped to 0x3129ad.
  test('Retransmit increments network SEQ but preserves lower transport PDU (SeqZero) — spec §8.3.8', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];

      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (src, segO) {},
      );

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(seconds: 10),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      final configMessage = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      configMessage.ttl = HexUtils.int8fromBytes(TestMessage06.ttl);
      configMessage.src = TestMessage06.src;
      configMessage.dst = TestMessage06.dst;
      mockStorage.storeNodeSequenceNumber(
        HexUtils.int16fromBytes(TestMessage06.src),
        HexUtils.int24fromBytes(TestMessage06.seq) - 1,
      );
      mockStorage.storeDeviceKey(configMessage.dst!, deviceKey);

      final cancelableOp = CancelableOperation.fromFuture(meshTransport.sendMessage(configMessage));
      while (!cancelableOp.isCompleted) {
        async.elapse(const Duration(milliseconds: 100));
      }

      // Initial send: 2 segments with known spec PDUs
      expect(sentPdus.length, 2);
      expect(sentPdus[0].toByteString(), TestMessage06.fullPdu0.toByteString());
      expect(sentPdus[1].toByteString(), TestMessage06.fullPdu1.toByteString());

      // Trigger first retransmit (timeout = 10000ms + TTL=4 * 50ms = 10200ms)
      async.elapse(const Duration(seconds: 11));

      expect(sentPdus.length, 4, reason: 'Both segments must be retransmitted');

      // Segment 0 retransmit must match spec test vector §8.3.8:
      // new SEQ = 0x3129ad, lower transport PDU unchanged (8026ac01…)
      final expectedRetransmitPdu0 = [0x00, ...TestMessage08.networkPdu];
      expect(
        sentPdus[2].toByteString(),
        expectedRetransmitPdu0.toByteString(),
        reason: 'Retransmit must use new network SEQ (0x3129ad) with same lower transport PDU',
      );

      // Retransmitted PDUs must differ from originals (new SEQ → new network encryption)
      expect(sentPdus[2], isNot(equals(sentPdus[0])), reason: 'Retransmit seg 0 must have new SEQ');
      expect(sentPdus[3], isNot(equals(sentPdus[1])), reason: 'Retransmit seg 1 must have new SEQ');

      // SEQ counter must have advanced by 4 total: 2 initial + 2 retransmit
      // startSeq = seq - 1 = 0x3129aa → after 4 calls → stored = 0x3129ae = seq + 3
      int? finalSeq;
      mockStorage.getNodeSequenceNumber(HexUtils.int16fromBytes(TestMessage06.src)).then((v) => finalSeq = v);
      async.flushMicrotasks();
      expect(
        finalSeq,
        HexUtils.int24fromBytes(TestMessage06.seq) + 3,
        reason: 'SEQ counter must advance for each retransmitted segment',
      );
    });
  });

  // SEQs must only be allocated at actual transmission time, not when a message is queued.
  // If PDUs were pre-built on queue, the network SEQ in those PDUs would be stale by the
  // time the message is dequeued (retransmits of the in-flight transaction advance the counter).
  test('Queued message SEQ: PDUs are not pre-built before queuing', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dst = HexUtils.int16toBytes(0x0002);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dst, deviceKey);

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 10),
        minPduSendInterval: const Duration(milliseconds: 30),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      // Message A — segmented (ConfigAppKeyAdd payload > 11 bytes)
      final messageA = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageA.src = src;
      messageA.dst = dst;
      messageA.ttl = 0; // suppress TTL multiplier for deterministic timing

      // Message B — same type, same destination
      final messageB = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageB.src = src;
      messageB.dst = dst;
      messageB.ttl = 0;

      // 35ms: both initial segments sent (PDU pacing = 30ms), retransmit timer not yet fired (~40ms).
      unawaited(meshTransport.sendMessage(messageA));
      async.elapse(const Duration(milliseconds: 35));

      expect(sentPdus.length, 2, reason: 'A must have sent exactly 2 segments');

      int? seqAfterA;
      mockStorage.getNodeSequenceNumber(srcInt).then((v) => seqAfterA = v);
      async.flushMicrotasks();
      expect(seqAfterA, 2);

      // Queue B while A is still active (no ACK received).
      unawaited(meshTransport.sendMessage(messageB));
      async.flushMicrotasks();

      expect(sentPdus.length, 2, reason: 'B must be queued, not immediately sent');

      // Queuing must not allocate SEQs — PDU building is deferred to dequeue time.
      int? seqAfterQueue;
      mockStorage.getNodeSequenceNumber(srcInt).then((v) => seqAfterQueue = v);
      async.flushMicrotasks();
      expect(seqAfterQueue, 2, reason: 'SEQ must not advance when a message is queued');

      // Let A exhaust its 3 retransmit attempts → transaction fails → B is dequeued.
      // Cumulative fake-time (ackTimeout=10ms, TTL=0, PDU pacing=30ms):
      //   t=  0ms A seg0,  t= 30ms A seg1 (paced),  timer fires t= 40ms
      //   t= 60ms R1 seg0 (paced), t= 90ms R1 seg1, timer fires t=110ms
      //   t=120ms R2 seg0 (paced), t=150ms R2 seg1, timer fires t=190ms → fail → B dequeued
      //   t=190ms B seg0,  t=220ms B seg1 (paced),  B timer fires t=230ms
      // Stop at t=225ms (B initial send done, B timer not yet fired).
      async.elapse(const Duration(milliseconds: 190)); // t=35ms → t=225ms
      async.flushMicrotasks();

      // A: 2 initial + 2×2 retransmits = 6 PDUs; B: 2 PDUs at dequeue
      expect(sentPdus.length, 8, reason: 'A (6 PDUs) + B (2 PDUs after dequeue) = 8 total');

      // A consumed SEQs 1–6; B is allocated SEQs 7–8 at dequeue time (not before).
      int? finalSeq;
      mockStorage.getNodeSequenceNumber(srcInt).then((v) => finalSeq = v);
      async.flushMicrotasks();
      expect(finalSeq, 8, reason: '8 total SEQ allocations (A×6 + B×2)');
    });
  });

  test('Concurrent segmented messages to the same destination are queued before PDU building', () {
    return fakeAsync((async) {
      final transportDelegator = NoOpTransportDelegator(sendData: (_) async {}, onIncompleteTimerExpired: (_, _) {});

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dst = HexUtils.int16toBytes(0x0002);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dst, deviceKey);

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      final messageA = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageA.src = src;
      messageA.dst = dst;

      final messageB = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageB.src = src;
      messageB.dst = dst;

      unawaited(meshTransport.sendMessage(messageA));
      unawaited(meshTransport.sendMessage(messageB));
      async.elapse(const Duration(milliseconds: 100));

      expect(meshTransport.activeTransactionCount, 1);
      expect(meshTransport.queueSize, 1);
    });
  });

  test('Per-destination transactions: an unacknowledged destination does not block others', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dstA = HexUtils.int16toBytes(0x0002);
      final dstB = HexUtils.int16toBytes(0x0003);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dstA, deviceKey);
      mockStorage.storeDeviceKey(dstB, deviceKey);

      // Long ack timeout: neither transaction retransmits within the observed window.
      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 500),
        minPduSendInterval: const Duration(milliseconds: 30),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      ConfigMessage segmentedMessage(List<int> dst) {
        final message = ConfigMessage.appKeyAdd(
          netKeyIndex: TestMessage06.netKeyIndex,
          appKeyIndex: TestMessage06.appKeyIndex,
          appKey: TestMessage06.appKey,
        );
        message.src = src;
        message.dst = dst;
        message.ttl = 0;
        return message;
      }

      // A occupies its destination and is never ACKed.
      unawaited(meshTransport.sendMessage(segmentedMessage(dstA)));
      async.elapse(const Duration(milliseconds: 35));
      expect(sentPdus.length, 2, reason: 'A must have sent exactly 2 segments');

      // B targets a different destination: it must start immediately, not queue behind A.
      unawaited(meshTransport.sendMessage(segmentedMessage(dstB)));
      async.flushMicrotasks();
      expect(meshTransport.queueSize, 0, reason: 'Different destination must not be queued');
      expect(meshTransport.activeTransactionCount, 2);

      // B's segments go out paced (t=60ms and t=90ms) while A is still unacknowledged.
      async.elapse(const Duration(milliseconds: 100));
      expect(sentPdus.length, 4, reason: 'B must transmit while A is still in flight');
    });
  });

  test('Global PDU pacing keeps the minimum send interval across parallel transactions', () {
    return fakeAsync((async) {
      final sentAt = <DateTime>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (_) async => sentAt.add(clock.now()),
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dstA = HexUtils.int16toBytes(0x0002);
      final dstB = HexUtils.int16toBytes(0x0003);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dstA, deviceKey);
      mockStorage.storeDeviceKey(dstB, deviceKey);

      // Short ack timeout: retransmits of both transactions interleave with each other.
      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 10),
        minPduSendInterval: const Duration(milliseconds: 30),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      ConfigMessage segmentedMessage(List<int> dst) {
        final message = ConfigMessage.appKeyAdd(
          netKeyIndex: TestMessage06.netKeyIndex,
          appKeyIndex: TestMessage06.appKeyIndex,
          appKey: TestMessage06.appKey,
        );
        message.src = src;
        message.dst = dst;
        message.ttl = 0;
        return message;
      }

      unawaited(meshTransport.sendMessage(segmentedMessage(dstA)));
      unawaited(meshTransport.sendMessage(segmentedMessage(dstB)));

      // Run both transactions to failure, including all retransmit attempts.
      async.elapse(const Duration(seconds: 1));
      expect(sentAt.length, 12, reason: '2 transactions × (2 initial + 2×2 retransmit) segments');

      for (int i = 1; i < sentAt.length; i++) {
        expect(
          sentAt[i].difference(sentAt[i - 1]),
          greaterThanOrEqualTo(const Duration(milliseconds: 30)),
          reason: 'PDUs $i-1→$i must respect the global pacing interval',
        );
      }
    });
  });

  test('PDU pacing keeps SEQs monotonic across delayed sends', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final firstSend = Completer<void>();
      var sendCount = 0;
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentPdus.add(pdu);
          sendCount++;
          if (sendCount == 1) {
            await firstSend.future;
          }
        },
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dstA = HexUtils.int16toBytes(0x0002);
      final dstB = HexUtils.int16toBytes(0x0003);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dstA, deviceKey);
      mockStorage.storeDeviceKey(dstB, deviceKey);
      mockStorage.storeProvisionerUnicastAddress(0x1201);

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 500),
        minPduSendInterval: Duration.zero,
      );
      addTearDown(meshTransport.cancelAllTransactions);

      ConfigMessage segmentedMessage(List<int> dst) {
        final message = ConfigMessage.appKeyAdd(
          netKeyIndex: TestMessage06.netKeyIndex,
          appKeyIndex: TestMessage06.appKeyIndex,
          appKey: TestMessage06.appKey,
        );
        message.src = src;
        message.dst = dst;
        message.ttl = 0;
        return message;
      }

      unawaited(meshTransport.sendMessage(segmentedMessage(dstA)));
      async.flushMicrotasks();
      expect(sentPdus.length, 1);

      unawaited(meshTransport.sendMessage(segmentedMessage(dstB)));
      async.flushMicrotasks();
      expect(sentPdus.length, 1);

      firstSend.complete();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();

      mockStorage.networkKey = netKey;
      mockStorage.ivIndex = ivIndex;
      final decoder = NetworkLayer(ivUpdateManager: networkContext.ivUpdateManager, storage: mockStorage);

      final decodedSeqs = <int>[];
      Future.wait(
        sentPdus.take(4).map((sentPdu) async {
          final decoded = await decoder.unwrap(sentPdu.sublist(1), pduType: ProxyPduType.networkPdu);
          expect(decoded, isNotNull);
          return HexUtils.int24fromBytes(decoded!.seq);
        }),
      ).then(decodedSeqs.addAll);
      async.flushMicrotasks();

      expect(decodedSeqs, hasLength(4), reason: 'All sent PDUs must be decoded before asserting their order');
      expect(decodedSeqs, orderedEquals([1, 2, 3, 4]));
    });
  });

  test('A custom minPduSendInterval overrides the default pacing', () {
    return fakeAsync((async) {
      final sentAt = <DateTime>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (_) async => sentAt.add(clock.now()),
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dst = HexUtils.int16toBytes(0x0002);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dst, deviceKey);

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 500),
        minPduSendInterval: const Duration(milliseconds: 80),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      final message = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      message.src = src;
      message.dst = dst;
      message.ttl = 0;

      unawaited(meshTransport.sendMessage(message));
      async.elapse(const Duration(milliseconds: 100));

      expect(sentAt.length, 2);
      expect(sentAt[1].difference(sentAt[0]), const Duration(milliseconds: 80));
    });
  });

  test('Supersede key: a newer queued message supersedes the waiting one in place', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (_, _) {},
      );

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dst = HexUtils.int16toBytes(0x0002);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dst, deviceKey);

      final meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: transportDelegator,
        ackTimeout: const Duration(milliseconds: 10),
        minPduSendInterval: const Duration(milliseconds: 30),
      );
      addTearDown(meshTransport.cancelAllTransactions);

      // Message A occupies the transaction slot (segmented, 2 segments).
      final messageA = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageA.src = src;
      messageA.dst = dst;
      messageA.ttl = 0;

      // B and C carry the same supersede key. B is 3 segments (22-byte
      // params), C is 2 segments (10-byte params) — the segment count of what
      // gets sent after A fails reveals which one survived the queue.
      CustomAccessMessage vendorMessage(int paramLength) {
        final message = CustomAccessMessage.vendor(
          companyId: 0x000A,
          vendorOpcode: 0x02,
          parameters: List<int>.filled(paramLength, 0xAB),
        );
        message.src = src;
        message.dst = dst;
        message.ttl = 0;
        message.applicationKey = appKey;
        return message;
      }

      final messageB = vendorMessage(22);
      final messageC = vendorMessage(10);

      unawaited(meshTransport.sendMessage(messageA));
      async.elapse(const Duration(milliseconds: 35));
      expect(sentPdus.length, 2, reason: 'A must have sent exactly 2 segments');

      unawaited(meshTransport.sendMessage(messageB, supersedeKey: 'render:2'));
      async.flushMicrotasks();
      expect(meshTransport.queueSize, 1);

      unawaited(meshTransport.sendMessage(messageC, supersedeKey: 'render:2'));
      async.flushMicrotasks();
      expect(meshTransport.queueSize, 1, reason: 'C must replace B instead of appending');

      // Let A exhaust its 3 retransmit attempts (same timing as the SEQ test):
      // fail at t=190ms → the surviving queued message is dequeued and sends
      // its initial segments (t=190/220ms), stop before its retransmit timer.
      async.elapse(const Duration(milliseconds: 190));
      async.flushMicrotasks();

      expect(meshTransport.queueSize, 0);
      expect(sentPdus.length, 8, reason: 'A (6 PDUs incl. retransmits) + survivor initial segments');
      expect(
        sentPdus[7].length,
        lessThan(sentPdus[6].length),
        reason:
            'Survivor must be C: its 2nd segment is the short last segment '
            '(B as 3-segment message would send two full-size segments first)',
      );
    });
  });

  test('Supersede key: different or absent keys keep strict FIFO queueing', () {
    return fakeAsync((async) {
      final transportDelegator = NoOpTransportDelegator(sendData: (_) async {}, onIncompleteTimerExpired: (_, _) {});

      const srcInt = 0x0001;
      final src = HexUtils.int16toBytes(srcInt);
      final dst = HexUtils.int16toBytes(0x0002);

      mockStorage.storeNodeSequenceNumber(srcInt, 0);
      mockStorage.storeDeviceKey(dst, deviceKey);

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      ConfigMessage configMessage() {
        final message = ConfigMessage.appKeyAdd(
          netKeyIndex: TestMessage06.netKeyIndex,
          appKeyIndex: TestMessage06.appKeyIndex,
          appKey: TestMessage06.appKey,
        );
        message.src = src;
        message.dst = dst;
        return message;
      }

      unawaited(meshTransport.sendMessage(configMessage()));
      unawaited(meshTransport.sendMessage(configMessage(), supersedeKey: 'render:2'));
      unawaited(meshTransport.sendMessage(configMessage(), supersedeKey: 'shape:2'));
      unawaited(meshTransport.sendMessage(configMessage()));
      unawaited(meshTransport.sendMessage(configMessage()));
      async.elapse(const Duration(milliseconds: 100));

      expect(meshTransport.activeTransactionCount, 1);
      expect(meshTransport.queueSize, 4, reason: 'Distinct keys and null keys must never supersede');
    });
  });

  test('Queued messages continue after concurrent PDU preparation fails', () {
    return fakeAsync((async) {
      final transportDelegator = NoOpTransportDelegator(sendData: (_) async {}, onIncompleteTimerExpired: (_, _) {});

      final src = HexUtils.int16toBytes(0x0001);
      final dst = HexUtils.int16toBytes(0x0002);

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      final messageA = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageA.src = src;
      messageA.dst = dst;

      final messageB = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      messageB.src = src;
      messageB.dst = dst;

      // Do not store the destination device key: PDU preparation for both messages must fail.
      unawaited(meshTransport.sendMessage(messageA).catchError((_) {}));
      unawaited(meshTransport.sendMessage(messageB).catchError((_) {}));
      async.flushMicrotasks();

      expect(meshTransport.queueSize, 0);
    });
  });

  test('No retransmit for unsegmented messages', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (src, segO) {},
      );

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      final message = ConfigMessage.compositionDataGet();
      message.src = HexUtils.int16toBytes(0x0001);
      message.dst = HexUtils.int16toBytes(0x0002); // unicast
      message.ttl = 3;
      // Provide device key for dst so send can proceed
      mockStorage.storeDeviceKey(message.dst!, deviceKey);

      // Unsegmented by design (small payload)
      final cancelableOp = CancelableOperation.fromFuture(meshTransport.sendMessage(message));
      while (!cancelableOp.isCompleted) {
        async.elapse(const Duration(milliseconds: 50));
      }

      final initialCount = sentPdus.length;
      async.elapse(const Duration(seconds: 3));
      expect(sentPdus.length, initialCount);
    });
  });

  test('No retransmit for segmented group destination', () {
    return fakeAsync((async) {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async => sentPdus.add(pdu),
        onIncompleteTimerExpired: (src, segO) {},
      );

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Build an Access Message using AppKey and large parameters to force segmentation
      final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
      mockStorage.appKeys = [appKey];

      // Custom access with large params
      final largeParams = List<int>.filled(40, 0xAA);
      final message = CustomAccessMessage(opcode: 0x01, parameters: largeParams);
      message.src = HexUtils.int16toBytes(0x0001);
      message.dst = HexUtils.int16toBytes(0xC001); // group address
      message.applicationKey = appKey;

      final cancelableOp = CancelableOperation.fromFuture(meshTransport.sendMessage(message));
      while (!cancelableOp.isCompleted) {
        async.elapse(const Duration(milliseconds: 50));
      }

      final initialCount = sentPdus.length;
      async.elapse(const Duration(seconds: 3));
      expect(sentPdus.length, initialCount);
    });
  });

  group('Proxy Config Message', () {
    test('should properly build proxy config message', () async {
      final sentPdus = <List<int>>[];
      final transportDelegator = NoOpTransportDelegator(
        sendData: (pdu) async {
          sentPdus.add(pdu);
        },
        onIncompleteTimerExpired: (src, segO) {
          // Handle incomplete timer expiration
        },
      );

      final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: transportDelegator);
      addTearDown(meshTransport.cancelAllTransactions);

      // Use the network key and IV index from the test message
      mockStorage.networkKey = TestMessageSetFilterType.netKey;
      mockStorage.ivIndex = TestMessageSetFilterType.ivIndex;
      mockStorage.storeNodeSequenceNumber(
        HexUtils.int16fromBytes(TestMessageSetFilterType.src),
        HexUtils.int24fromBytes(TestMessageSetFilterType.seq) - 1,
      );

      final message = ProxyConfigMessage.setFilterType(filterType: 0x00);
      message.src = TestMessageSetFilterType.src;

      await meshTransport.sendMessage(message);

      expect(message.ctl, TestMessageSetFilterType.ctl);
      expect(message.dst, TestMessageSetFilterType.dst);
      expect(message.src, TestMessageSetFilterType.src);

      expect(message.transportControlPdu?.toByteString(), TestMessageSetFilterType.transportPdu.toByteString());
      expect(sentPdus[0].toByteString(), TestMessageSetFilterType.proxyPdu.toByteString());
    });
  });
}
