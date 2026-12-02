// 8.3.20 Message #20
// The Low Power node sends the Health Current Status message with the same three faults.
// Access message
// Opcode : 04 ( Health Current Status)
// TestID : 00
// CompanyID : 0000
// Faults : 010703
// Access message : 04000000010703

// UpperTransportAccessPDU
// IV Index : 12345677
// AppKey : 63964771734fbd76e3b40519d1d94a48
// TTL : 03
// SEQ : 070809
// SRC : 1234
// DST : ffff
// Application nonce : 01000708091234ffff12345677
// Enc AccessMessage : 9c9803e110fea9
// TransMIC Size : 32 bits
// TransMIC : 29e9542d
// UpperTransportPDU : 9c9803e110fea929e9542d

// LowerTransportUns egmentedAccessPDU
// CTL : 00
// TTL : 03
// SEQ : 070809
// SRC : 1234
// DST : ffff
// SEG : 00
// AKF : 01
// AID : 26
// Header : 66
// Segment#0 : 9c9803e110fea929e9542d
// LowerTransportPDU : 669c9803e110fea929e9542d

// NetworkPDU
// IVindex : 12345677
// NetKey : 7dd7364cd842ad18c17c2b820c84c3d6
// CTL : 00
// TTL : 03
// SEQ : 070809
// SRC : 1234
// Bluetooth SIG Proprietary Page 692 of 867
// Mesh Protocol / Specification
// DST : ffff
// LowerTransportPDU : 669c9803e110fea929e9542d
// NID : 68
// EncryptionKey : 0953fa93e7caac9638f58820220a398e
// PrivacyKey : 8b84eedec100067d670971dd2aa700cf
// Network nonce : 00030708091234000012345677
// IVI NID : e8
// CTL TTL : 03
// SEQ : 070809
// SRC : 1234
// DST : ffff
// TransportPDU : 669c9803e110fea929e9542d
// NetMIC Size : 32 bits
// EncDST || EncTransportPDU : 8c3dc87344a16c787f6b08cc897c
// NetMIC : 941a5368
// Obfuscation
// Privacy Plaintext : 0000000000123456778c3dc87344a16c
// PECB : 5fcd59ebfaad
// CTL||TTL||SEQ||SRC : 030708091234
// NetworkPDU : e85cca51e2e8998c3dc87344a16c787f6b08cc897c941a5368

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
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

void main() {
  // Test vector constants from Message #20
  final ivIndex = HexUtils.fromHex('12345677');
  final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');

  group('Access Message Tests', () {
    test('create access message', () {
      const opcode = 0x04;
      final testId = HexUtils.fromHex('00');
      final companyId = HexUtils.fromHex('0000');
      final faults = HexUtils.fromHex('010703');

      final message = ConfigMessage.custom(opcode: opcode, parameters: [...testId, ...companyId, ...faults]);

      // Expected: 04000000010703
      expect(message.accessPdu?.toByteString(''), '04000000010703');
    });
  });

  group('Upper Transport Layer Tests', () {
    late UpperTransportLayer upperTransportLayer;
    late MockMeshStorage mockStorage;

    setUp(() {
      mockStorage = MockMeshStorage();
      upperTransportLayer = UpperTransportLayer(
        callback: UpperTransportLayerDelegator(
          getStorage: () => mockStorage,
          getSequenceNumber: (dst) async => HexUtils.fromHex('070809'),
        ),
      );
    });

    test('wrap access message for unicast address', () {
      // Test vector values
      final accessMessage = HexUtils.fromHex('04000000010703');
      final nonce = HexUtils.fromHex('01000708091234ffff12345677');

      final result = upperTransportLayer.encryptAccessMessageWithAppKey(
        message: accessMessage,
        appKey: appKey,
        appNonce: nonce,
        micSize: 4,
      );

      // Expected: 9c9803e110fea929e9542d
      expect(result.toByteString(''), '9c9803e110fea929e9542d');
    });

    test('unwrap access message for unicast address', () {
      final encrypted = HexUtils.fromHex('9c9803e110fea929e9542d');
      final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
      final appNonce = HexUtils.fromHex('01000708091234ffff12345677');

      final result = upperTransportLayer.decryptAccessMessageWithAppKey(
        appKey: appKey,
        appNonce: appNonce,
        encryptedData: encrypted,
        micSize: 4,
      );

      expect(result?.toByteString(''), '04000000010703');
    });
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

    test('wrap unsegmented access message', () {
      // Test vector values
      final upperTransportPdu = HexUtils.fromHex('9c9803e110fea929e9542d');
      const aid = 0x26;

      final result = lowerTransportLayer.wrapAccessMessage(
        upperTransportPdu: upperTransportPdu,
        akf: 1,
        aid: aid,
        transMicLength: 4,
        seq: HexUtils.fromHex('070809'),
      );

      // Expected: 669c9803e110fea929e9542d
      // 66 = SEG(0) | AKF(1) | AID(0x26)
      expect(result[0].toByteString(''), '669c9803e110fea929e9542d');
      expect(result[0][0], 0x66); // First byte verification
    });

    test('unwrap unsegmented access message', () async {
      final encrypted = HexUtils.fromHex('669c9803e110fea929e9542d');
      final result = await lowerTransportLayer.unwrapAccessMessage(
        lowerTransportPdu: encrypted,
        src: HexUtils.fromHex('1234'),
        dst: HexUtils.fromHex('ffff'),
        ttl: 3,
        seq: HexUtils.fromHex('070809'),
        ivIndex: ivIndex,
      );

      // Expected: 9c9803e110fea929e9542d (decrypted upper Transport PDU)
      expect(result?.upperTransportPdu.toByteString(''), '9c9803e110fea929e9542d');
    });
  });

  group('Network Layer Tests', () {
    late NetworkLayer networkLayer;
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
      final transportPdu = HexUtils.fromHex('669c9803e110fea929e9542d');
      const ctl = 0;
      const ttl = 0x03;
      final seq = HexUtils.fromHex('070809');
      final src = HexUtils.fromHex('1234');
      final dst = HexUtils.fromHex('ffff');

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

      // Expected: e85cca51e2e8998c3dc87344a16c787f6b08cc897c941a5368
      expect(result.toByteString(''), 'e85cca51e2e8998c3dc87344a16c787f6b08cc897c941a5368');
    });

    test('unwrap network PDU', () async {
      final encrypted = HexUtils.fromHex('e85cca51e2e8998c3dc87344a16c787f6b08cc897c941a5368');
      final result = await networkLayer.unwrap(encrypted, pduType: ProxyPduType.networkPdu);

      // Expected: 669c9803e110fea929e9542d (decrypted lower Transport PDU)
      expect(result?.transportPdu.toByteString(''), '669c9803e110fea929e9542d');
    });
  });
}
