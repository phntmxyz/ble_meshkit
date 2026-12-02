// https://www.bluetooth.com/specifications/mesh-specifications/
// Bluetooth SIG Proprietary Page 714 of 867
// Mesh Protocol / Specification

// 8.8 PB-GATT SAR sample data
// The Provisioner is using PB-GATT to transport Provisioning PDU. The ATT_MTU is 23. The Type is
// Provisioning Public Key (0x03) and the value of the Parameters is:

// Provisioning PDU Type : 03 (Provisioning Public Key)
// Public Key X : 2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd
// Public Key Y : 919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f

// 1st segment
// ATT Opcode : 52 (Write Command)
// ATT Handle : 0003
// ATT Value : 43032c31a47b5779809ef44cb5eaaf5c3e43d5f8

// 2nd segment
// ATT Opcode : 52 (Write Command)
// ATT Handle : 0003
// ATT Value : 83faad4a8794cb987e9b03745c78dd9195121838

// 3rd segment
// ATT Opcode : 52 (Write Command)
// ATT Handle : 0003
// ATT Value : 8398dfbecd52e2408e43871fd021109117bd3ed4

// 4th segment
// ATT Opcode : 52 (Write Command)
// ATT Handle : 0003
// ATT Value : c3eaf8437743715d4f

import 'package:ble_meshkit/src/provisioning/sar_helper.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: non_constant_identifier_names
void main() {
  group('SAR Helper Tests', () {
    // Define multiple public keys for testing

    // Proxy PDU bytes for no segment, continuation, and last segment
    const noSegmentProxyByte = '03'; // 0x03 = 00000011
    const firstSegmentProxyByte = '43'; // 0x43 = 01000011
    const continuationProxyByte = '83'; // 0x83 = 10000011
    const lastSegmentProxyByte = 'c3'; // 0xc3 = 11000011

    const pduType = 0x03; // Proxy PDU
    const commandType = 0x03; // Provisioning Public Key

    // Key A - Specification example key (swapped with previous Key C)
    final publicKeyX_A = HexUtils.fromHex('2c31a47b5779809ef44cb5eaaf5c3e43d5f8faad4a8794cb987e9b03745c78dd');
    final publicKeyY_A = HexUtils.fromHex('919512183898dfbecd52e2408e43871fd021109117bd3ed4eaf8437743715d4f');
    final completePdu_A = [commandType, ...publicKeyX_A, ...publicKeyY_A];

    // Key B - Random generated key
    final publicKeyX_B = HexUtils.fromHex('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b');
    final publicKeyY_B = HexUtils.fromHex('c4a6789d14e66fd9963ec9b4e398d2b48f443583bf35bdda722e673c108e3f13');
    final completePdu_B = [commandType, ...publicKeyX_B, ...publicKeyY_B];

    // Key C - NIST P-256 base point (swapped with previous Key A)
    final publicKeyX_C = HexUtils.fromHex('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296');
    final publicKeyY_C = HexUtils.fromHex('4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5');
    final completePdu_C = [commandType, ...publicKeyX_C, ...publicKeyY_C];

    // Expected segments for Key A with MTU=20 (from the specification)
    const competepduaSegment1 = '43032c31a47b5779809ef44cb5eaaf5c3e43d5f8';
    const competepduaSegment2 = '83faad4a8794cb987e9b03745c78dd9195121838';
    const competepduaSegment3 = '8398dfbecd52e2408e43871fd021109117bd3ed4';
    const competepduaSegment4 = 'c3eaf8437743715d4f';

    // Expected segments for Key B with MTU=20 (from the specification)
    final competePduB_Segment1 =
        '$firstSegmentProxyByte${HexUtils.toHex([commandType])}5ac635d8aa3a93e7b3ebbd55769886bc651d';
    const competepdubSegment2 = '${continuationProxyByte}06b0cc53b0f63bce3c3e27d2604bc4a6789d14';
    const competepdubSegment3 = '${continuationProxyByte}e66fd9963ec9b4e398d2b48f443583bf35bdda';
    const competepdubSegment4 = '${lastSegmentProxyByte}722e673c108e3f13';

    // Expected segments for Key C with MTU=20 (from the specification)
    final competePduC_Segment1 =
        '$firstSegmentProxyByte${HexUtils.toHex([commandType])}6b17d1f2e12c4247f8bce6e563a440f27703';
    const competepducSegment2 = '${continuationProxyByte}7d812deb33a0f4a13945d898c2964fe342e2fe';
    const competepducSegment3 = '${continuationProxyByte}1a7f9b8ee7eb4a7c0f9e162bce33576b315ece';
    const competepducSegment4 = '${lastSegmentProxyByte}cbb6406837bf51f5';

    late SARHelper sarHelper;

    setUp(() {
      // Initialize the SAR helper with MTU size 23 (subtract 3 for ATT header = 20)
      sarHelper = SARHelper();
      sarHelper.mtu = 20; // Set to 20 as per the example (23 - 3 for ATT header)
    });

    test('verify the SAR bits are correct', () {
      expect(SarValue.complete, 0x00);
      expect([SarValue.complete | ProxyPduType.provisioningPdu], HexUtils.fromHex(noSegmentProxyByte));

      expect(SarValue.firstSegment, 0x40);
      expect([SarValue.firstSegment | ProxyPduType.provisioningPdu], HexUtils.fromHex(firstSegmentProxyByte));

      expect(SarValue.continuation, 0x80);
      expect([SarValue.continuation | ProxyPduType.provisioningPdu], HexUtils.fromHex(continuationProxyByte));

      expect(SarValue.lastSegment, 0xC0);
      expect([SarValue.lastSegment | ProxyPduType.provisioningPdu], HexUtils.fromHex(lastSegmentProxyByte));
    });

    test('should segment public key A correctly according to specification', () {
      final segments = sarHelper.segmentPdu(pduType, completePdu_A);

      expect(segments.length, 4);
      expect(HexUtils.toHex(segments[0]), competepduaSegment1);
      expect(HexUtils.toHex(segments[1]), competepduaSegment2);
      expect(HexUtils.toHex(segments[2]), competepduaSegment3);
      expect(HexUtils.toHex(segments[3]), competepduaSegment4);
    });

    test('should segment public key B correctly', () {
      final segments = sarHelper.segmentPdu(pduType, completePdu_B);

      expect(segments.length, 4);
      expect(HexUtils.toHex(segments[0]), competePduB_Segment1);
      expect(HexUtils.toHex(segments[1]), competepdubSegment2);
      expect(HexUtils.toHex(segments[2]), competepdubSegment3);
      expect(HexUtils.toHex(segments[3]), competepdubSegment4);
    });

    test('should segment public key C correctly', () {
      final segments = sarHelper.segmentPdu(pduType, completePdu_C);

      expect(segments.length, 4);
      expect(HexUtils.toHex(segments[0]), competePduC_Segment1);
      expect(HexUtils.toHex(segments[1]), competepducSegment2);
      expect(HexUtils.toHex(segments[2]), competepducSegment3);
      expect(HexUtils.toHex(segments[3]), competepducSegment4);
    });

    test('should reassemble public key A segments correctly', () {
      // Process segments in order
      List<int>? result;

      // First segment
      result = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment1));
      expect(result, null);

      // Continuation segments
      result = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment2));
      expect(result, null);
      result = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment3));
      expect(result, null);

      // Last segment
      result = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment4));
      expect(result, isNotNull);
      expect(HexUtils.toHex(result!), HexUtils.toHex(completePdu_A));
    });

    test('should handle complete message without segmentation', () {
      // Create a small message that fits in one segment
      final smallMessage = [pduType, ...List.generate(10, (i) => i)];
      final segments = sarHelper.segmentPdu(pduType, smallMessage);

      expect(segments.length, 1);
      expect(segments[0][0] & SarValue.bitmask, equals(SarValue.complete));

      // Verify reassembly
      final result = sarHelper.processPduSegment(0, segments[0]);
      expect(result, isNotNull);
      expect(listEquals(result, smallMessage), true);
    });

    test('should handle invalid segments', () {
      // Process invalid continuation without first segment
      final result1 = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment2));
      expect(result1, null);

      // Process invalid last segment without first segment
      final result2 = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment4));
      expect(result2, null);

      // Process empty segment
      final result3 = sarHelper.processPduSegment(0, []);
      expect(result3, null);

      // Create a segment with invalid SAR bits (0xAB = 10101011)
      const invalidSarBits = 0xAB;
      final invalidSegment = [invalidSarBits, ...List.generate(5, (i) => i)];
      final result4 = sarHelper.processPduSegment(0, invalidSegment);
      expect(result4, null);
    });

    test('should clear reassembly buffers', () {
      // Start reassembly
      sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment1));
      sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment2));

      // Clear specific PDU
      sarHelper.clearReassembly(0);
      final result1 = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment3));
      expect(result1, null);

      // Clear all reassemblies
      sarHelper.clearAllReassembly();
      final result2 = sarHelper.processPduSegment(0, HexUtils.fromHex(competepduaSegment1));
      expect(result2, null);
    });
  });
}

// Helper function to compare two lists
bool listEquals<T>(List<T>? a, List<T>? b) {
  if (a == null) return b == null;
  if (b == null || a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
