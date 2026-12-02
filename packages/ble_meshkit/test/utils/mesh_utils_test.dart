import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/mesh_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Build Combined Key Index', () {
    test('should properly combine two 12-bit KeyIndexes to 3 bytes', () {
      final combinedKeyIndex = MeshUtils.buildCombinedKeyIndex(0x0456, 0x0123);
      expect(combinedKeyIndex, [0x56, 0x34, 0x12]); // 563412

      // Test max valid 12-bit value
      final combinedKeyIndex2 = MeshUtils.buildCombinedKeyIndex(0x0FFF, 0x0FFF);
      expect(combinedKeyIndex2, [0xFF, 0xFF, 0xFF]);
    });

    test('should throw assertion error for NetKeyIndex > 12 bits', () {
      expect(() => MeshUtils.buildCombinedKeyIndex(0x1000, 0x0FFF), throwsA(isA<AssertionError>()));
    });

    test('should throw assertion error for negative NetKeyIndex', () {
      expect(() => MeshUtils.buildCombinedKeyIndex(-1, 0x0FFF), throwsA(isA<AssertionError>()));
    });
  });

  group('Parse Key Index List', () {
    test('reads pairs from three bytes each', () {
      expect(MeshUtils.parseKeyIndexList([0x56, 0x34, 0x12, 0x01, 0x20, 0x00]), [0x0456, 0x0123, 0x0001, 0x0002]);
    });

    test('reads the last of an odd number of indexes from two bytes', () {
      expect(MeshUtils.parseKeyIndexList([0x23, 0x01]), [0x0123]);
      expect(MeshUtils.parseKeyIndexList([0x56, 0x34, 0x12, 0x03, 0x00]), [0x0456, 0x0123, 0x0003]);
    });

    test('returns no index for an empty list', () {
      expect(MeshUtils.parseKeyIndexList([]), isEmpty);
    });
  });

  group('Build Single Key Index', () {
    test('should properly pad 12-bit AppKeyIndex to 2 bytes', () {
      final singleKeyIndex = MeshUtils.buildSingleKeyIndex(0x0123);
      expect(singleKeyIndex, [0x23, 0x01]);
    });

    test('should throw assertion error for AppKeyIndex > 12 bits', () {
      expect(() => MeshUtils.buildSingleKeyIndex(0x1000), throwsA(isA<AssertionError>()));
    });
  });

  group('Calculate SeqAuth', () {
    test('7-octet seq auth with IV index example 1', () {
      // Given from ble mesh protocol example 3.5.3.1 Segmentation and Reassembly
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x647262, seqZero: 0x1849, ivIndex: 0x58437AF2);
      const expectedSeqAuth = 0x58437AF2645849;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('7-octet seq auth with IV index example 2', () {
      // Given from ble mesh protocol example 3.5.3.1 Segmentation and Reassembly
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x647262, seqZero: 0x1263, ivIndex: 0x58437AF2);
      const expectedSeqAuth = 0x58437AF2645263;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x000000, 0x0000 (Null, Else)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x000000, seqZero: 0x0000);
      const expectedSeqAuth = 0x000000;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x000ABC, 0x0123 (Else, SeqZero < SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x000ABC, seqZero: 0x0123);
      const expectedSeqAuth = 0x000123;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x000ABC, 0x0ABC (Else, SeqZero == SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x000ABC, seqZero: 0x0ABC);
      const expectedSeqAuth = 0x000ABC;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x000ABC, 0x0ABD (If, SeqZero > SEQ_LSB, SEQ_MSB=0)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x000ABC, seqZero: 0x0ABD);
      const expectedSeqAuth = 0x000ABD;
      expect(seqAuth, expectedSeqAuth);
    });

    test('Case: 0x001FFF, 0x1FFF (Else, Max LSBs)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x001FFF, seqZero: 0x1FFF);
      const expectedSeqAuth = 0x001FFF;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x002000, 0x0000 (Else, At overflow, SeqZero=0)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x002000, seqZero: 0x0000);
      const expectedSeqAuth = 0x002000;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x002000, 0x1FFF (If, At overflow, SeqZero=max)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x002000, seqZero: 0x1FFF);
      const expectedSeqAuth = 0x001FFF;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x002001, 0x1FFF (If, After overflow, SeqZero=max)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x002001, seqZero: 0x1FFF);
      const expectedSeqAuth = 0x001FFF;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x0A4005, 0x1000 (If, Higher bits, SeqZero > SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x0A4005, seqZero: 0x1000);
      const expectedSeqAuth = 0xA3000;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x0A4321, 0x0100 (Else, Higher bits, SeqZero < SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x0A4321, seqZero: 0x0100);
      const expectedSeqAuth = 0xA4100;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0x0A2ABC, 0x0ABD (If, Boundary, SeqZero > SEQ_LSB, SEQ_MSB!= 0)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0x0A2ABC, seqZero: 0x0ABD);
      const expectedSeqAuth = 0xA0ABD;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0xFFFFFF, 0x1000 (Else, Max SEQ, SeqZero < SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0xFFFFFF, seqZero: 0x1000);
      const expectedSeqAuth = 0xFFF000;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });

    test('Case: 0xFFFFFF, 0x1FFF (Else, Max SEQ, SeqZero == SEQ_LSB)', () {
      final seqAuth = MeshUtils.calculateSeqAuth(sequenceNumber: 0xFFFFFF, seqZero: 0x1FFF);
      const expectedSeqAuth = 0xFFFFFF;
      expect(seqAuth.toByteString(), expectedSeqAuth.toByteString());
    });
  });

  group('Calculate SeqZero', () {
    test('should calculate SeqZero correctly for 0x000000', () {
      final seqZero = MeshUtils.calculateSeqZero(0x000000);
      const expectedSeqZero = 0x0000;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x000001', () {
      final seqZero = MeshUtils.calculateSeqZero(0x000001);
      const expectedSeqZero = 0x0001;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x0000FF', () {
      final seqZero = MeshUtils.calculateSeqZero(0x0000FF);
      const expectedSeqZero = 0x00FF;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x000100', () {
      final seqZero = MeshUtils.calculateSeqZero(0x000100);
      const expectedSeqZero = 0x0100;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x001FFE', () {
      final seqZero = MeshUtils.calculateSeqZero(0x001FFE);
      const expectedSeqZero = 0x1FFE;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x001FFF (Boundary)', () {
      final seqZero = MeshUtils.calculateSeqZero(0x001FFF);
      const expectedSeqZero = 0x1FFF;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x002000 (Overflow)', () {
      final seqZero = MeshUtils.calculateSeqZero(0x002000);
      const expectedSeqZero = 0x0000;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x002001 (After overflow)', () {
      final seqZero = MeshUtils.calculateSeqZero(0x002001);
      const expectedSeqZero = 0x0001;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0xABCDEF', () {
      final seqZero = MeshUtils.calculateSeqZero(0xABCDEF);
      const expectedSeqZero = 0x0DEF;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0xFFFFFF (Maximum)', () {
      final seqZero = MeshUtils.calculateSeqZero(0xFFFFFF);
      const expectedSeqZero = 0x1FFF;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x123456', () {
      final seqZero = MeshUtils.calculateSeqZero(0x123456);
      const expectedSeqZero = 0x1456;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x01 (Padding)', () {
      final seqZero = MeshUtils.calculateSeqZero(0x01);
      const expectedSeqZero = 0x0001;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });

    test('should calculate SeqZero correctly for 0x0100 (Padding)', () {
      final seqZero = MeshUtils.calculateSeqZero(0x0100);
      const expectedSeqZero = 0x0100;
      expect(seqZero.toByteString(), expectedSeqZero.toByteString());
    });
  });
}
