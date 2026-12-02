// Transport Control message
// Opcode : 00 (Segment Acknowledgment)
// OBO : 01
// SeqZero : 09ab
// BlockAck : 00000003

// UpperTransportControlPDU
// TTL : 0b
// SEQ : 014836
// SRC : 2345
// DST : 0003
// UpperTransportPDU : a6ac00000003

// LowerTransportUnsegmentedControlPDU
// CTL : 01
// TTL : 0b
// SEQ : 014836
// SRC : 2345
// DST : 0003
// SEG : 00
// Opcode : 00
// Header : 00
// UpperTransportPDU : a6ac00000003

// LowerTransportPDU : 00a6ac00000003

// NetworkPDU
// IVindex : 12345678
// NetKey : 7dd7364cd842ad18c17c2b820c84c3d6
// CTL : 01
// TTL : 0b
// SEQ : 014836
// SRC : 2345
// DST : 0003
// LowerTransportPDU : 00a6ac00000003
// NID : 68
// EncryptionKey : 0953fa93e7caac9638f58820220a398e
// Bluetooth SIG Proprietary Page 680 of 867
// Mesh Protocol / Specification
// PrivacyKey : 8b84eedec100067d670971dd2aa700cf
// Network nonce : 008b0148362345000012345678
// IVI NID : 68
// CTL TTL : 8b
// SEQ : 014836
// SRC : 2345
// DST : 0003
// Tr ansportPDU : 00a6ac00000003
// NetMIC Size : 64 bits
// EncDST || EncTransportPDU : d85d806bbed248614f
// NetMIC : 938067b0d983bb7b
// Obfuscation
// Privacy P laintext : 000000000012345678d85d806bbed248
// PECB : 25c52fdb6a44
// CTL||TTL||SEQ||SRC : 8b0148362345
// NetworkPDU : 68aec467ed4901d85d806bbed248614f938067b0d983bb7b

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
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

// ignore_for_file: unused_local_variable // todo remove
void main() {
  // Test vector constants from Message #9

  // todo check why this is not working
  group('Upper Transport Layer Tests', () {
    late UpperTransportLayer upperTransportLayer;
    late MockMeshStorage mockStorage;

    setUp(() {
      mockStorage = MockMeshStorage();
      upperTransportLayer = UpperTransportLayer(
        callback: UpperTransportLayerDelegator(
          getStorage: () => mockStorage,
          getSequenceNumber: (dst) async => HexUtils.fromHex('09ab'),
        ),
      );
    });

    // test('wrap control message', () {
    //   final result = upperTransportLayer.wrapControlMessage(
    //     opcode: [0x00],
    //     parameters: [
    //       0x01, // OBO
    //       ...[0x00, 0x00, 0x00, 0x03], // BlockAck
    //     ],
    //   );

    //   // Expected: a6ac00000003
    //   expect(result.toByteString(''), 'a6ac00000003');
    // });

    // test('unwrap control message', () {
    //   final result = upperTransportLayer.unwrapControlMessage(
    //     message: HexUtils.fromHex('a6ac00000003'),
    //   );

    //   expect(result.opcode, 0x00);
    //   // Expected: 04000000010703
    //   expect(result.parameters.toByteString(''), 'no idea');
    // });
  });

  group('Lower Transport Layer Tests', () {
    late LowerTransportLayer lowerTransportLayer;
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
    });

    test('wrap unsegmented control message', () {
      // Test vector values
      final upperTransportPdu = HexUtils.fromHex('a6ac00000003');
      const opcode = 0x00; // Segment Acknowledgment

      final result = lowerTransportLayer.wrapControlMessage(
        upperTransportPdu: upperTransportPdu,
        opcode: opcode,
        seq: [0x01, 0x48, 0x36],
      );

      // Expected: 00a6ac00000003
      expect(result[0].toByteString(''), '00a6ac00000003');
      expect(result[0][0], 0x00); // First byte verification
    });

    test('unwrap unsegmented control message', () async {
      final encrypted = HexUtils.fromHex('00a6ac00000003');
      final result = await lowerTransportLayer.unwrapControlMessage(
        lowerTransportPdu: encrypted,
        src: HexUtils.fromHex('1234'),
        dst: HexUtils.fromHex('ffff'),
        ttl: 3,
        seq: HexUtils.fromHex('014836'),
        ivIndex: [0, 0, 0, 1],
      );

      // Expected: a6ac00000003 (decrypted upper Transport PDU)
      expect(result!.upperTransportPdu.toByteString(''), 'a6ac00000003');
    });
  });

  group('Network Layer Tests', () {
    late NetworkLayer networkLayer;
    final ivIndex = HexUtils.fromHex('12345678');
    late MockMeshStorage mockStorage;

    setUp(() {
      mockStorage = MockMeshStorage();
      mockStorage.networkKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
      mockStorage.ivIndex = ivIndex;
      final ivUpdateManager = IvUpdateManager(storage: mockStorage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: mockStorage);
    });

    test('wrap network PDU', () async {
      // Test vector values
      final transportPdu = HexUtils.fromHex('00a6ac00000003');
      const ctl = 1;
      const ttl = 0x0b;
      final seq = HexUtils.fromHex('014836');
      final src = HexUtils.fromHex('2345');
      final dst = HexUtils.fromHex('0003');

      final result = await networkLayer.wrap(
        pduType: ProxyPduType.networkPdu,
        transportPdu: transportPdu,
        ivIndex: ivIndex,
        ctl: ctl,
        ttl: ttl,
        seq: seq,
        src: src,
        dst: dst,
      );

      // Expected: 68aec467ed4901d85d806bbed248614f938067b0d983bb7b
      expect(result.toByteString(''), '68aec467ed4901d85d806bbed248614f938067b0d983bb7b');
    });

    test('unwrap network PDU', () async {
      final encrypted = HexUtils.fromHex('68aec467ed4901d85d806bbed248614f938067b0d983bb7b');
      final result = await networkLayer.unwrap(encrypted, pduType: ProxyPduType.networkPdu);

      // Expected: 00a6ac00000003 (decrypted lower Transport PDU)
      expect(result?.transportPdu.toByteString(''), '00a6ac00000003');
    });
  });
}
