import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MeshStorage storage;
  late MeshNetworkContext networkContext;
  final transports = <MeshTransport>[];

  Future<void> initializeStorage(MeshStorage owner, {List<int>? networkKey}) async {
    await owner.storeNetworkKey(networkKey ?? TestKeys.netKey);
    await owner.storeAppKey(0, TestKeys.appKey);
    for (final source in [1, 2]) {
      await owner.storeProvisionedDevice(
        ProvisionedMeshNode(uuid: 'source-$source', unicastAddress: source, sequenceNumber: 0),
      );
    }
    await owner.storeIvIndex([0, 0, 0, 0]);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = MeshStorage();
    await initializeStorage(storage);
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
  });

  tearDown(() {
    for (final transport in transports) {
      transport.cancelAllTransactions();
    }
    transports.clear();
  });

  MeshTransport createTransport({MeshNetworkContext? ownerContext}) {
    final transport = MeshTransport(
      networkContext: ownerContext ?? networkContext,
      dataTransportDelegator: NoOpTransportDelegator(sendData: (_) async {}, onIncompleteTimerExpired: (_, _) {}),
      ackTimeout: const Duration(hours: 1),
      minPduSendInterval: Duration.zero,
    );
    transports.add(transport);
    return transport;
  }

  CustomAccessMessage segmentedMessage() {
    return CustomAccessMessage.vendor(
        companyId: testCompanyId,
        vendorOpcode: 1,
        parameters: List<int>.generate(20, (index) => index),
      )
      ..src = [0, 1]
      ..dst = [0, 2]
      ..ttl = 0
      ..applicationKey = TestKeys.appKey;
  }

  Future<List<int>> finalAcknowledgement(MeshTransport decoder, Message outgoing, {int networkSequence = 100}) async {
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
        seq: HexUtils.int24toBytes(networkSequence),
      );
      final encrypted = await decoder.networkLayer.wrap(
        pduType: ProxyPduType.networkPdu,
        transportPdu: lowerPdu.single,
        ctl: 1,
        ttl: 0,
        src: acknowledgement!.src!,
        dst: acknowledgement!.dst!,
        ivIndex: [0, 0, 0, 0],
        seq: HexUtils.int24toBytes(networkSequence),
      );
      return [ProxyPduType.networkPdu, ...encrypted];
    } finally {
      receiver.dispose();
    }
  }

  test('a final ACK received by its sending proxy completes the transaction', () async {
    final owner = createTransport();
    final otherProxy = createTransport();
    final outgoing = segmentedMessage();
    await owner.sendMessage(outgoing);
    final ack = await finalAcknowledgement(owner, outgoing);
    expect(owner.activeTransactionCount, 1);
    await owner.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
    await otherProxy.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
  });

  test('another proxy receiving the ACK first must not consume the sending proxy acknowledgement', () async {
    final owner = createTransport();
    final otherProxy = createTransport();
    final outgoing = segmentedMessage();
    await owner.sendMessage(outgoing);
    final ack = await finalAcknowledgement(owner, outgoing);
    expect(owner.activeTransactionCount, 1);
    await otherProxy.receiveData(ack);
    await owner.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
  });

  test('an ACK received only through another live proxy reaches the sending proxy', () async {
    final owner = createTransport();
    final otherProxy = createTransport();
    final outgoing = segmentedMessage();
    await owner.sendMessage(outgoing);
    final ack = await finalAcknowledgement(owner, outgoing);
    await otherProxy.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
  });

  test('a replayed cross-proxy ACK cannot complete a later transaction with the same SeqZero', () async {
    final owner = createTransport();
    final otherProxy = createTransport();
    final original = segmentedMessage();
    await owner.sendMessage(original);
    final originalAck = await finalAcknowledgement(owner, original);
    await otherProxy.receiveData(originalAck);
    expect(owner.activeTransactionCount, 0);

    final originalSequence = HexUtils.int24fromBytes(original.sequenceNumber!);
    await storage.storeNodeSequenceNumber(1, originalSequence + 0x1FFF);
    final next = segmentedMessage();
    await owner.sendMessage(next);
    expect(HexUtils.int24fromBytes(next.sequenceNumber!), originalSequence + 0x2000);
    expect(owner.activeTransactionCount, 1);
    await otherProxy.receiveData(originalAck);
    await owner.receiveData(originalAck);
    expect(owner.activeTransactionCount, 1, reason: 'Routing must preserve the shared network replay floor');

    final freshAck = await finalAcknowledgement(owner, next, networkSequence: 101);
    await otherProxy.receiveData(freshAck);
    expect(owner.activeTransactionCount, 0);
  });

  test('ACK routing does not cross network owners even with identical security material', () async {
    final owner = createTransport();
    final outgoing = segmentedMessage();
    await owner.sendMessage(outgoing);
    final ack = await finalAcknowledgement(owner, outgoing);
    final foreignStorage = MeshStorage();
    final foreignContext = MeshNetworkContext(storage: foreignStorage);
    addTearDown(foreignContext.dispose);
    final foreignProxy = createTransport(ownerContext: foreignContext);
    await foreignProxy.receiveData(ack);
    expect(owner.activeTransactionCount, 1);
    await owner.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
  });

  test('closed proxies cannot consume an ACK before a live proxy routes it', () async {
    final owner = createTransport();
    final closedProxy = createTransport();
    final liveProxy = createTransport();
    final outgoing = segmentedMessage();
    await owner.sendMessage(outgoing);
    final ack = await finalAcknowledgement(owner, outgoing);
    closedProxy.cancelAllTransactions();
    expect(await closedProxy.receiveData(ack), isNull);
    expect(owner.activeTransactionCount, 1);
    await liveProxy.receiveData(ack);
    expect(owner.activeTransactionCount, 0);
  });

  test('replacing a network owner closes old transactions before routing new-network ACKs', () async {
    final oldOwner = createTransport();
    final oldOutgoing = segmentedMessage();
    await oldOwner.sendMessage(oldOutgoing);
    expect(oldOwner.activeTransactionCount, 1);

    networkContext.dispose();
    expect(oldOwner.activeTransactionCount, 0);
    await expectLater(oldOwner.sendMessage(segmentedMessage()), throwsStateError);
    await storage.clear();
    await initializeStorage(storage, networkKey: TestKeys.netKey.reversed.toList());
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
    final newOwner = createTransport();
    final newProxy = createTransport();
    final newOutgoing = segmentedMessage();
    await newOwner.sendMessage(newOutgoing);
    expect(newOutgoing.sequenceNumber, oldOutgoing.sequenceNumber);
    final ack = await finalAcknowledgement(newOwner, newOutgoing);
    await newProxy.receiveData(ack);
    expect(newOwner.activeTransactionCount, 0);
    expect(oldOwner.activeTransactionCount, 0);
  });
}
