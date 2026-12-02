import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/test_messages.dart';

void main() {
  group('Full Control Message Test', () {
    late UpperTransportLayer upperTransportLayer;
    late LowerTransportLayer lowerTransportLayer;
    late NetworkLayer networkLayer;
    late MockMeshStorage mockStorage;

    setUp(() {
      mockStorage = MockMeshStorage();

      lowerTransportLayer = LowerTransportLayer(
        callback: LowerTransportLayerDelegator(
          sendSegmentAcknowledgementMessage: (_) async {},
          onIncompleteTimerExpired: (src, segO) {},
        ),
        storage: mockStorage,
      );

      mockStorage.networkKey = TestMessage01.netKey;
      mockStorage.ivIndex = TestMessage01.ivIndex;
      final ivUpdateManager = IvUpdateManager(storage: mockStorage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: mockStorage);
    });

    test('Test Message 01: friend request - control message', () async {
      mockStorage.storeNodeSequenceNumber(
        HexUtils.int16fromBytes(TestMessage01.src),
        HexUtils.int24fromBytes(TestMessage01.seq) - 1,
      );

      upperTransportLayer = UpperTransportLayer(
        callback: UpperTransportLayerDelegator(
          getStorage: () => mockStorage,
          getSequenceNumber: (dst) async => TestMessage01.seq,
        ),
      );

      final controlMessage = ControlMessage(
        pduType: ProxyPduType.networkPdu,
        opcode: TestMessage01.opcode,
        parameters: [
          ...TestMessage01.criteria,
          ...TestMessage01.receiveDelay,
          ...TestMessage01.pollTimeout,
          ...TestMessage01.previousAddress,
          ...TestMessage01.numElements,
          ...TestMessage01.lpnCounter,
        ],
      );

      controlMessage.src = TestMessage01.src;
      controlMessage.dst = TestMessage01.dst;
      controlMessage.ttl = HexUtils.int8fromBytes(TestMessage01.ttl);

      await upperTransportLayer.createUpperTransportPdu(
        message: controlMessage,
        transmitIvIndex: TestMessage01.ivIndex,
      );
      expect(controlMessage.upperTransportLayerPdu!.toByteString(), TestMessage01.upperTransportPdu.toByteString());

      lowerTransportLayer.createMeshMessage(message: controlMessage);
      expect(controlMessage.lowerTransportLayerPdu![0].toByteString(), TestMessage01.lowerTransportPdu.toByteString());

      await networkLayer.createNetworkPdu(message: controlMessage);
      expect(controlMessage.networkLayerPdu[0].toByteString(), TestMessage01.networkPdu.toByteString());
    });

    test('Test Message 06: Config AppKey Add - access message', () async {
      mockStorage.storeDeviceKey(TestMessage06.dst, TestMessage06.devKey);
      // Initialize storage so that first segment gets TestMessage06.seq and second gets seq+1
      // The test vector uses seq for the upper transport nonce and seq, seq+1 for network PDUs
      mockStorage.storeNodeSequenceNumber(
        HexUtils.int16fromBytes(TestMessage06.src),
        HexUtils.int24fromBytes(TestMessage06.seq) - 1,
      );

      mockStorage.networkKey = TestMessage06.netKey;
      mockStorage.ivIndex = TestMessage06.ivIndex;
      final ivUpdateManager = IvUpdateManager(storage: mockStorage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: mockStorage);

      // Use networkLayer.getNextSequenceNumber to allocate SEQ, matching production behavior
      upperTransportLayer = UpperTransportLayer(
        callback: UpperTransportLayerDelegator(
          getStorage: () => mockStorage,
          getSequenceNumber: (unicastAddress) async => await networkLayer.getNextSequenceNumber(unicastAddress),
        ),
      );

      final configMessage = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );

      expect(configMessage.accessPdu!.toByteString(), TestMessage06.accessMessage.toByteString());

      configMessage.src = TestMessage06.src;
      configMessage.dst = TestMessage06.dst;
      configMessage.ttl = HexUtils.int8fromBytes(TestMessage06.ttl);

      await upperTransportLayer.createUpperTransportPdu(message: configMessage, transmitIvIndex: TestMessage06.ivIndex);
      expect(configMessage.upperTransportLayerPdu!.toByteString(), TestMessage06.upperTransportPdu.toByteString());

      lowerTransportLayer.createMeshMessage(message: configMessage);
      expect(configMessage.lowerTransportLayerPdu!.length, 2);
      expect(configMessage.lowerTransportLayerPdu![0].toByteString(), TestMessage06.lowerTransportPdu0.toByteString());
      expect(configMessage.lowerTransportLayerPdu![1].toByteString(), TestMessage06.lowerTransportPdu1.toByteString());

      await networkLayer.createNetworkPdu(message: configMessage);
      expect(configMessage.networkLayerPdu.length, 2);
      expect(configMessage.networkLayerPdu[0].toByteString(), TestMessage06.networkPdu0.toByteString());
      expect(configMessage.networkLayerPdu[1].toByteString(), TestMessage06.networkPdu1.toByteString());
    });
  });
}
