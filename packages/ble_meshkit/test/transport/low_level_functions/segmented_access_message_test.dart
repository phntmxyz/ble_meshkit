// 8.3.6 Message #6
// Segmented Access Message (Config App Key)

// Opcode : 00 (Config AppKey Add)
// NetKeyIndex : 456
// AppKeyIndex : 123
// AppKey : 63964771734fbd76e3b40519d1d94a48
// Access message : 0056341263964771734fbd76e3b40519d1d94a48

// UpperTransportAccessPDU
// IV Index : 12345678
// DevKey : 9d6dd0e96eb25dc19a40ed9914f8f03f
// TTL : 04
// SEQ : 3129ab
// SRC : 0003
// Bluetooth SIG Proprietary Page 675 of 867
// Mesh Protocol / Specification
// DST : 1201
// Application nonce : 02003129ab0003120112345678
// Enc Acces sMessage : ee9dddfd2169326d23f3afdfcfdc18c52fdef772
// TransMIC Size : 32 bits
// TransMIC : e0e17308

// UpperTransportPDU : ee9dddfd2169326d23f3afdfcfdc18c52fdef772e0e17308

// LowerTransportPDU
// Segment#0 : 8026ac01ee9dddfd2169326d23f3afdf
// Segment#1 : 8026ac21cfdc18c52fdef772e0e17308

// NetworkPDU
// IVindex : 12345678
// NetKey : 7dd7364cd842ad18c17c2b820c84c3d
// Segment#0 : 68cab5c5348a230afba8c63d4e686364979deaf4fd40961145939cda0e
// Segment#1 : 681615b5dd4a846cae0c032bf0746f44f1b8cc8ce5edc57e55beed49c0

import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Lower Transport Layer Segmentation and reassembly - Access Message', () {
    late LowerTransportLayer lowerTransportLayer;
    late MockMeshStorage mockStorage;

    setUp(() {
      mockStorage = MockMeshStorage();
      lowerTransportLayer = LowerTransportLayer(
        callback: LowerTransportLayerDelegator(
          sendSegmentAcknowledgementMessage: (_) => Future.value(),
          onIncompleteTimerExpired: (src, segO) {},
        ),
        storage: mockStorage,
      );
    });

    test('wrap segmented access message', () {
      // Test vector values
      final seq = HexUtils.fromHex('3129ab');
      final upperTransportPdu = HexUtils.fromHex('ee9dddfd2169326d23f3afdfcfdc18c52fdef772e0e17308');

      final result = lowerTransportLayer.wrapAccessMessage(
        upperTransportPdu: upperTransportPdu,
        akf: 0,
        aid: 0,
        transMicLength: 4,
        seq: seq,
      );

      const expectedLowerPdu0 = '8026ac01ee9dddfd2169326d23f3afdf';
      const expectedLowerPdu1 = '8026ac21cfdc18c52fdef772e0e17308';

      expect(result[0].toByteString(''), expectedLowerPdu0);
      expect(result[1].toByteString(''), expectedLowerPdu1);
    });

    test('unwrap segmented access message', () async {
      final seq0 = HexUtils.fromHex('3129ab');
      final lowerTransportPdu0 = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');
      final seq1 = HexUtils.fromHex('3129ac');
      final lowerTransportPdu1 = HexUtils.fromHex('8026ac21cfdc18c52fdef772e0e17308');

      final result = await lowerTransportLayer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu0,
        src: [0x00, 0x03],
        dst: [0x12, 0x01],
        ttl: 0x04,
        seq: seq0,
        ivIndex: [0, 0, 0, 1],
      );
      expect(result, isNull); // Not enough segments to reassemble

      final result2 = await lowerTransportLayer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu1,
        src: [0x00, 0x03],
        dst: [0x12, 0x01],
        ttl: 0x04,
        seq: seq1,
        ivIndex: [0, 0, 0, 1],
      );
      expect(result2, isNotNull); // Enough segments to reassemble

      expect(result2?.upperTransportPdu.toByteString(''), 'ee9dddfd2169326d23f3afdfcfdc18c52fdef772e0e17308');
    });
  });

  // Spec 3.5.3.4: Segment Acknowledgment messages SHALL NOT be sent for messages
  // addressed to a group address, a virtual address, or the all-nodes fixed group address.
  group('Segment ACK suppression for non-unicast destinations (Spec 3.5.3.4)', () {
    test('segmented access message to unicast dst sends ACK', () async {
      int ackCount = 0;
      final mockStorage = MockMeshStorage();
      final layer = LowerTransportLayer(
        callback: LowerTransportLayerDelegator(
          sendSegmentAcknowledgementMessage: (_) async => ackCount++,
          onIncompleteTimerExpired: (_, _) {},
        ),
        storage: mockStorage,
      );

      final seq0 = HexUtils.fromHex('3129ab');
      final lowerTransportPdu0 = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');
      final seq1 = HexUtils.fromHex('3129ac');
      final lowerTransportPdu1 = HexUtils.fromHex('8026ac21cfdc18c52fdef772e0e17308');

      // Unicast dst: 0x1201
      await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu0,
        src: [0x00, 0x03],
        dst: [0x12, 0x01],
        ttl: 0x04,
        seq: seq0,
        ivIndex: [0, 0, 0, 1],
      );

      final result = await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu1,
        src: [0x00, 0x03],
        dst: [0x12, 0x01],
        ttl: 0x04,
        seq: seq1,
        ivIndex: [0, 0, 0, 1],
      );

      expect(result, isNotNull);
      expect(ackCount, 1, reason: 'ACK should be sent for unicast destination');
    });

    test('segmented access message to all-nodes broadcast 0xFFFF does not send ACK', () async {
      int ackCount = 0;
      final mockStorage = MockMeshStorage();
      final layer = LowerTransportLayer(
        callback: LowerTransportLayerDelegator(
          sendSegmentAcknowledgementMessage: (_) async => ackCount++,
          onIncompleteTimerExpired: (_, _) {},
        ),
        storage: mockStorage,
      );

      final seq0 = HexUtils.fromHex('3129ab');
      final lowerTransportPdu0 = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');
      final seq1 = HexUtils.fromHex('3129ac');
      final lowerTransportPdu1 = HexUtils.fromHex('8026ac21cfdc18c52fdef772e0e17308');

      // Broadcast dst: 0xFFFF (all-nodes fixed group address)
      await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu0,
        src: [0x00, 0x03],
        dst: [0xFF, 0xFF],
        ttl: 0x04,
        seq: seq0,
        ivIndex: [0, 0, 0, 1],
      );

      final result = await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu1,
        src: [0x00, 0x03],
        dst: [0xFF, 0xFF],
        ttl: 0x04,
        seq: seq1,
        ivIndex: [0, 0, 0, 1],
      );

      expect(result, isNotNull);
      expect(ackCount, 0, reason: 'ACK must NOT be sent for broadcast destination (Spec 3.5.3.4)');
    });

    test('segmented access message to group address 0xC000 does not send ACK', () async {
      int ackCount = 0;
      final mockStorage = MockMeshStorage();
      final layer = LowerTransportLayer(
        callback: LowerTransportLayerDelegator(
          sendSegmentAcknowledgementMessage: (_) async => ackCount++,
          onIncompleteTimerExpired: (_, _) {},
        ),
        storage: mockStorage,
      );

      final seq0 = HexUtils.fromHex('3129ab');
      final lowerTransportPdu0 = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');
      final seq1 = HexUtils.fromHex('3129ac');
      final lowerTransportPdu1 = HexUtils.fromHex('8026ac21cfdc18c52fdef772e0e17308');

      // Group dst: 0xC000
      await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu0,
        src: [0x00, 0x03],
        dst: [0xC0, 0x00],
        ttl: 0x04,
        seq: seq0,
        ivIndex: [0, 0, 0, 1],
      );

      final result = await layer.unwrapAccessMessage(
        lowerTransportPdu: lowerTransportPdu1,
        src: [0x00, 0x03],
        dst: [0xC0, 0x00],
        ttl: 0x04,
        seq: seq1,
        ivIndex: [0, 0, 0, 1],
      );

      expect(result, isNotNull);
      expect(ackCount, 0, reason: 'ACK must NOT be sent for group destination (Spec 3.5.3.4)');
    });
  });
}
