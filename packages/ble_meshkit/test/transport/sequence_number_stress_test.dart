import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stress tests for sequence number handling in BLE Mesh.
///
/// These tests verify that the sequence number handling is correct according to
/// the BLE Mesh protocol specification, especially under concurrent access.
///
/// Per the BLE Mesh Profile Specification:
/// - SEQ is a 24-bit value (0x000000 to 0xFFFFFF)
/// - SEQ must ALWAYS increase for each message sent from the same source
/// - SEQ is used for replay protection - receivers reject messages with SEQ <= last received SEQ
/// - For segmented messages, each segment uses a consecutive SEQ value
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sequence Number Stress Tests', () {
    late MeshStorage storage;
    late NetworkLayer networkLayer;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0);

      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);
    });

    test('Sequential getNextSequenceNumber calls return strictly increasing values', () async {
      final sequences = <int>[];

      for (int i = 0; i < 100; i++) {
        final seqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
        final seq = HexUtils.int24fromBytes(seqBytes);
        sequences.add(seq);
      }

      // Verify all sequence numbers are strictly increasing
      for (int i = 1; i < sequences.length; i++) {
        expect(
          sequences[i],
          greaterThan(sequences[i - 1]),
          reason: 'SEQ[$i]=${sequences[i]} must be > SEQ[${i - 1}]=${sequences[i - 1]}',
        );
      }

      // Verify they are consecutive (no gaps)
      for (int i = 1; i < sequences.length; i++) {
        expect(sequences[i], equals(sequences[i - 1] + 1), reason: 'SEQ values should be consecutive');
      }
    });

    test('Concurrent getNextSequenceNumber calls return unique strictly increasing values', () async {
      final sequences = <int>[];
      final futures = <Future<List<int>>>[];

      // Launch 50 concurrent requests
      for (int i = 0; i < 50; i++) {
        futures.add(networkLayer.getNextSequenceNumber(testUnicastAddress));
      }

      // Wait for all to complete
      final results = await Future.wait(futures);

      for (final seqBytes in results) {
        sequences.add(HexUtils.int24fromBytes(seqBytes));
      }

      // Sort to check for duplicates and gaps
      sequences.sort();

      // Check for duplicates
      final uniqueSeqs = sequences.toSet();
      expect(
        uniqueSeqs.length,
        equals(sequences.length),
        reason: 'All sequence numbers must be unique. Found duplicates: ${_findDuplicates(sequences)}',
      );

      // Verify they form a consecutive range (no gaps, no overlaps)
      for (int i = 1; i < sequences.length; i++) {
        expect(
          sequences[i],
          equals(sequences[i - 1] + 1),
          reason:
              'SEQ values should be consecutive after sorting. '
              'Found gap between ${sequences[i - 1]} and ${sequences[i]}',
        );
      }
    });

    test('Rapid fire sequence number requests maintain strict ordering', () async {
      final sequences = <int>[];

      // Fire 200 requests as fast as possible (no await between starts)
      final futures = List.generate(200, (_) => networkLayer.getNextSequenceNumber(testUnicastAddress));

      final results = await Future.wait(futures);

      for (final seqBytes in results) {
        sequences.add(HexUtils.int24fromBytes(seqBytes));
      }

      // Sort and verify uniqueness
      final sortedSeqs = List<int>.from(sequences)..sort();
      final uniqueSeqs = sortedSeqs.toSet();

      expect(
        uniqueSeqs.length,
        equals(sequences.length),
        reason: 'All 200 sequence numbers must be unique. Duplicates found: ${_findDuplicates(sortedSeqs)}',
      );

      // Verify consecutive
      for (int i = 1; i < sortedSeqs.length; i++) {
        expect(sortedSeqs[i], equals(sortedSeqs[i - 1] + 1), reason: 'SEQ values should form consecutive range');
      }
    });

    test('Multiple source addresses can operate concurrently without interference', () async {
      const address1 = 0x0001;
      const address2 = 0x0002;
      const address3 = 0x0003;

      await storage.storeNodeSequenceNumber(address1, 0);
      await storage.storeNodeSequenceNumber(address2, 0);
      await storage.storeNodeSequenceNumber(address3, 0);

      final seqs1 = <int>[];
      final seqs2 = <int>[];
      final seqs3 = <int>[];

      // Interleave requests from different addresses
      final futures = <Future<void>>[];

      for (int i = 0; i < 50; i++) {
        futures.add(
          networkLayer.getNextSequenceNumber(address1).then((bytes) => seqs1.add(HexUtils.int24fromBytes(bytes))),
        );
        futures.add(
          networkLayer.getNextSequenceNumber(address2).then((bytes) => seqs2.add(HexUtils.int24fromBytes(bytes))),
        );
        futures.add(
          networkLayer.getNextSequenceNumber(address3).then((bytes) => seqs3.add(HexUtils.int24fromBytes(bytes))),
        );
      }

      await Future.wait(futures);

      // Each address should have 50 unique consecutive sequence numbers
      for (final (name, seqs) in [('addr1', seqs1), ('addr2', seqs2), ('addr3', seqs3)]) {
        final sorted = List<int>.from(seqs)..sort();
        final unique = sorted.toSet();

        expect(unique.length, equals(50), reason: '$name should have 50 unique SEQs, found ${unique.length}');

        for (int i = 1; i < sorted.length; i++) {
          expect(sorted[i], equals(sorted[i - 1] + 1), reason: '$name SEQs should be consecutive');
        }
      }
    });

    test('Storage value is always consistent with returned sequence numbers', () async {
      // Verify that after each getNextSequenceNumber call,
      // the stored value matches the returned value
      for (int i = 0; i < 50; i++) {
        final seqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
        final returnedSeq = HexUtils.int24fromBytes(seqBytes);
        final storedSeq = await storage.getNodeSequenceNumber(testUnicastAddress);

        expect(
          storedSeq,
          equals(returnedSeq),
          reason: 'Stored SEQ ($storedSeq) must match returned SEQ ($returnedSeq) after call $i',
        );
      }
    });

    test('Concurrent storage reads show monotonically increasing values', () async {
      final storedValues = <int>[];
      final completer = Completer<void>();

      // Start monitoring storage values
      final monitor = Future(() async {
        while (!completer.isCompleted) {
          final stored = await storage.getNodeSequenceNumber(testUnicastAddress);
          if (stored != null) {
            storedValues.add(stored);
          }
          await Future.delayed(Duration.zero); // Yield to allow other operations
        }
      });

      // Fire off many sequence number requests
      final futures = List.generate(100, (_) => networkLayer.getNextSequenceNumber(testUnicastAddress));

      await Future.wait(futures);
      completer.complete();
      await monitor;

      // Verify stored values never decrease
      for (int i = 1; i < storedValues.length; i++) {
        expect(
          storedValues[i],
          greaterThanOrEqualTo(storedValues[i - 1]),
          reason:
              'Stored SEQ should never decrease. '
              'Found ${storedValues[i]} < ${storedValues[i - 1]} at index $i',
        );
      }
    });
  });

  group('Sequence Number Edge Cases', () {
    late MeshStorage storage;
    late NetworkLayer networkLayer;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);
    });

    test('Handles wrap-around near 24-bit maximum correctly', () async {
      // Start near the maximum value
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0xFFFFF0);

      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      final sequences = <int>[];

      // Get sequence numbers up to the warning threshold
      for (int i = 0; i < 15; i++) {
        try {
          final seqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
          sequences.add(HexUtils.int24fromBytes(seqBytes));
        } on SequenceNumberExhaustedException {
          // Expected when reaching maximum
          break;
        }
      }

      // Verify strictly increasing until exhaustion
      for (int i = 1; i < sequences.length; i++) {
        expect(sequences[i], equals(sequences[i - 1] + 1), reason: 'SEQ should increment by 1 near maximum');
        expect(sequences[i], lessThanOrEqualTo(0xFFFFFF), reason: 'SEQ should never exceed 24-bit maximum');
      }
    });

    test('First sequence number starts at 0 for new node', () async {
      // Don't pre-initialize the sequence number
      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      final seqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
      final seq = HexUtils.int24fromBytes(seqBytes);

      expect(seq, equals(0), reason: 'First SEQ for new node should be 0');
    });

    test('Concurrent requests on new node all get unique values starting from 0', () async {
      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      // Fire 10 concurrent requests on a new node
      final futures = List.generate(10, (_) => networkLayer.getNextSequenceNumber(testUnicastAddress));

      final results = await Future.wait(futures);
      final sequences = results.map((bytes) => HexUtils.int24fromBytes(bytes)).toList()..sort();

      // Should be 0, 1, 2, ..., 9
      expect(sequences, equals(List.generate(10, (i) => i)));
    });
  });

  group('Lock Behavior Tests', () {
    late MeshStorage storage;
    late NetworkLayer networkLayer;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0);
    });

    test('Lock prevents concurrent modification of same address', () async {
      // Use a slow storage to exaggerate timing issues
      // ignore: avoid_redundant_argument_values
      final slowStorage = SlowMockMeshStorage(delayMs: 10);
      await slowStorage.storeNetworkKey(testNetworkKey);
      await slowStorage.storeIvIndex(testIvIndex);
      // Don't pre-initialize - getNextSequenceNumber returns 0 for null, then increments

      final ivUpdateManager = IvUpdateManager(storage: slowStorage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: slowStorage);

      // Fire concurrent requests
      final futures = List.generate(20, (_) => networkLayer.getNextSequenceNumber(testUnicastAddress));

      final results = await Future.wait(futures);
      final sequences = results.map((bytes) => HexUtils.int24fromBytes(bytes)).toList()..sort();

      // Even with slow storage, should get unique consecutive values starting from 0
      expect(sequences, equals(List.generate(20, (i) => i)));
    });

    test('Different addresses do not block each other', () async {
      const address1 = 0x0001;
      const address2 = 0x0002;

      await storage.storeNodeSequenceNumber(address1, 0);
      await storage.storeNodeSequenceNumber(address2, 0);

      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);

      // Time how long it takes to get sequence numbers
      final stopwatch = Stopwatch()..start();

      // Get 10 from each address concurrently
      final futures = <Future<List<int>>>[];
      for (int i = 0; i < 10; i++) {
        futures.add(networkLayer.getNextSequenceNumber(address1));
        futures.add(networkLayer.getNextSequenceNumber(address2));
      }

      await Future.wait(futures);
      stopwatch.stop();

      // If addresses blocked each other, this would take much longer
      // This is a rough check - actual timing depends on system
      expect(
        stopwatch.elapsedMilliseconds,
        lessThan(1000),
        reason: 'Concurrent requests to different addresses should complete quickly',
      );
    });
  });

  group('Segmented Message Sequence Number Tests', () {
    late MeshStorage storage;
    late NetworkLayer networkLayer;
    const testUnicastAddress = 0x0001;
    final testNetworkKey = List<int>.filled(16, 0x01);
    final testIvIndex = [0x00, 0x00, 0x00, 0x01];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      storage = MockMeshStorage();
      await storage.storeNetworkKey(testNetworkKey);
      await storage.storeIvIndex(testIvIndex);
      await storage.storeNodeSequenceNumber(testUnicastAddress, 0);

      final ivUpdateManager = IvUpdateManager(storage: storage);
      addTearDown(ivUpdateManager.dispose);
      networkLayer = NetworkLayer(ivUpdateManager: ivUpdateManager, storage: storage);
    });

    /// This test verifies that concurrent segmented messages get unique sequence numbers.
    ///
    /// The fix ensures that each segment calls getNextSequenceNumber() which uses a lock,
    /// preventing race conditions when multiple messages are sent concurrently.
    ///
    /// Per BLE Mesh spec, all sequence numbers MUST be unique per source address.
    test('CRITICAL: Concurrent segmented messages get unique SEQ allocations', () async {
      // This test validates that when multiple segmented messages are sent concurrently,
      // each segment gets a unique sequence number via the locked allocation mechanism.

      final allSequences = <int>[];

      // Simulate the FIXED behavior: each segment calls getNextSequenceNumber (with lock)
      Future<List<int>> simulateFixedSegmentedMessage(int segmentCount) async {
        final sequences = <int>[];

        for (int i = 0; i < segmentCount; i++) {
          // Each segment calls getNextSequenceNumber, which uses the lock
          final seqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
          sequences.add(HexUtils.int24fromBytes(seqBytes));
        }

        return sequences;
      }

      // Fire 5 concurrent "messages", each with 3 segments
      final futures = List.generate(5, (_) => simulateFixedSegmentedMessage(3));

      final results = await Future.wait(futures);

      // Collect all sequence numbers
      for (final msgSeqs in results) {
        allSequences.addAll(msgSeqs);
      }

      // Check for duplicates - with the fix, there should be NONE
      final sorted = List<int>.from(allSequences)..sort();
      final duplicates = _findDuplicates(sorted);

      expect(
        duplicates,
        isEmpty,
        reason:
            'With the fix, concurrent segmented messages must not produce duplicate SEQs. '
            'Duplicates found: $duplicates',
      );

      // Verify total count
      expect(
        allSequences.length,
        equals(15), // 5 messages × 3 segments
        reason: 'Should have 15 sequence numbers total',
      );

      // Verify all SEQs are unique and consecutive when sorted
      expect(sorted, equals(List.generate(15, (i) => i + 1)));
    });

    test('Sequence numbers for segments must be consecutive within a message', () async {
      // Even within a single message, segments should have consecutive SEQs
      final baseSeqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
      final baseSeq = HexUtils.int24fromBytes(baseSeqBytes);

      // Get 4 more sequence numbers (simulating a 5-segment message)
      final sequences = [baseSeq];
      for (int i = 0; i < 4; i++) {
        final nextSeqBytes = await networkLayer.getNextSequenceNumber(testUnicastAddress);
        sequences.add(HexUtils.int24fromBytes(nextSeqBytes));
      }

      // Verify consecutive
      for (int i = 1; i < sequences.length; i++) {
        expect(
          sequences[i],
          equals(sequences[i - 1] + 1),
          reason: 'Segment SEQs must be consecutive: ${sequences[i - 1]} -> ${sequences[i]}',
        );
      }
    });

    test('Storage reflects correct state after concurrent segment allocations', () async {
      // Run concurrent allocations
      final futures = List.generate(10, (_) => networkLayer.getNextSequenceNumber(testUnicastAddress));

      await Future.wait(futures);

      // Check final storage value
      final finalStored = await storage.getNodeSequenceNumber(testUnicastAddress);

      expect(finalStored, equals(10), reason: 'After 10 allocations starting from 0, storage should be 10');
    });
  });
}

/// Helper to find duplicate values in a list
List<int> _findDuplicates(List<int> list) {
  final seen = <int>{};
  final duplicates = <int>[];
  for (final item in list) {
    if (seen.contains(item)) {
      duplicates.add(item);
    }
    seen.add(item);
  }
  return duplicates;
}

/// Mock storage with configurable delay to simulate slow I/O
class SlowMockMeshStorage extends MockMeshStorage {
  SlowMockMeshStorage({this.delayMs = 10});
  final int delayMs;

  @override
  Future<int?> getNodeSequenceNumber(int unicastAddress) async {
    await Future.delayed(Duration(milliseconds: delayMs));
    return await super.getNodeSequenceNumber(unicastAddress);
  }

  @override
  Future<void> storeNodeSequenceNumber(int unicastAddress, int sequenceNumber, {int? expectedNetworkGeneration}) async {
    await Future.delayed(Duration(milliseconds: delayMs));
    return await super.storeNodeSequenceNumber(
      unicastAddress,
      sequenceNumber,
      expectedNetworkGeneration: expectedNetworkGeneration,
    );
  }
}
