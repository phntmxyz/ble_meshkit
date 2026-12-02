import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../mocks/test_messages.dart';

void main() {
  for (final isAccessMessage in [false, true]) {
    group('SAR Discard - ${isAccessMessage ? 'Access' : 'Control'} messages', () {
      late LowerTransportLayer layer;
      late List<ControlMessage> acknowledgements;
      late List<List<int>> expiredSources;
      final payload = List<int>.generate(32, (index) => index);

      setUp(() {
        acknowledgements = [];
        expiredSources = [];
        layer = LowerTransportLayer(
          storage: MockMeshStorage(),
          callback: LowerTransportLayerDelegator(
            sendSegmentAcknowledgementMessage: (message) async {
              acknowledgements.add(message);
            },
            onIncompleteTimerExpired: (src, _) {
              expiredSources.add(src);
            },
          ),
        );
      });

      tearDown(() {
        layer.dispose();
      });

      List<List<int>> segments(int sequence) {
        if (isAccessMessage) {
          return layer.wrapAccessMessage(
            upperTransportPdu: payload,
            akf: 0,
            aid: null,
            transMicLength: 4,
            seq: HexUtils.int24toBytes(sequence),
          );
        }
        // Synthetic payload: only Lower Transport reassembly is under test.
        return layer.wrapControlMessage(opcode: 7, upperTransportPdu: payload, seq: HexUtils.int24toBytes(sequence));
      }

      List<int>? receive(FakeAsync async, int index, {int sequence = 100, List<int>? src, List<int>? dst}) {
        final pdus = segments(sequence);
        final Future<List<int>?> result;
        if (isAccessMessage) {
          result = layer
              .unwrapAccessMessage(
                lowerTransportPdu: pdus[index],
                src: src ?? TestMessage06.src,
                dst: dst ?? TestMessage06.dst,
                ttl: 4,
                seq: HexUtils.int24toBytes(sequence + index),
                ivIndex: TestMessage06.ivIndex,
              )
              .then((message) => message?.upperTransportPdu);
        } else {
          result = layer
              .unwrapControlMessage(
                lowerTransportPdu: pdus[index],
                src: src ?? TestMessage06.src,
                dst: dst ?? TestMessage06.dst,
                ttl: 4,
                seq: HexUtils.int24toBytes(sequence + index),
                ivIndex: TestMessage06.ivIndex,
              )
              .then((message) => message?.upperTransportPdu);
        }
        var finished = false;
        List<int>? received;
        result.then((value) {
          received = value;
          finished = true;
        });
        async.flushMicrotasks();
        expect(finished, true);
        return received;
      }

      test('discards expired reassembly and ignores late segments while accepting newer messages', () {
        fakeAsync((async) {
          final segmentCount = segments(100).length;
          expect(receive(async, 0), isNull);
          async.elapse(const Duration(seconds: 9));
          expect(expiredSources, isEmpty);

          // A new segment restarts the real production discard timer.
          expect(receive(async, 1), isNull);
          async.elapse(const Duration(seconds: 9));
          expect(expiredSources, isEmpty);
          async.elapse(const Duration(seconds: 1));
          expect(expiredSources, [TestMessage06.src]);
          final ackCount = acknowledgements.length;

          // Neither the missing segments nor a complete retransmission may revive this SeqAuth.
          for (var index = 2; index < segmentCount; index++) {
            expect(receive(async, index), isNull);
          }
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index), isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(acknowledgements, hasLength(ackCount));
          expect(expiredSources, hasLength(1));

          final newerSequence = 100 + segmentCount;
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: newerSequence), index == segmentCount - 1 ? payload : isNull);
          }
          // A timeout for one source must not block another source using the same SeqAuth.
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, src: [0, 4]), index == segmentCount - 1 ? payload : isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, hasLength(1));
        });
      });

      test('reset recovery clears discarded messages for all targets of the source', () {
        fakeAsync((async) {
          final segmentCount = segments(200).length;
          final otherDestination = [0, 5];
          final otherSource = [0, 4];
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 200), index == segmentCount - 1 ? payload : isNull);
          }
          expect(receive(async, 0, sequence: 210), isNull);
          expect(receive(async, 0, sequence: 220, dst: otherDestination), isNull);
          expect(receive(async, 0, sequence: 210, src: otherSource), isNull);
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, hasLength(3));

          // The existing reset policy rejects three segments before lowering its source floor.
          for (var attempt = 0; attempt < 3; attempt++) {
            expect(receive(async, 0), isNull);
          }
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 110), index == segmentCount - 1 ? payload : isNull);
          }
          for (var index = 0; index < segmentCount; index++) {
            expect(
              receive(async, index, sequence: 120, dst: otherDestination),
              index == segmentCount - 1 ? payload : isNull,
            );
            expect(receive(async, index, sequence: 210, src: otherSource), isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, hasLength(3));
        });
      });

      test('reset recovery handles SeqAuth above the last success but below a discarded message', () {
        fakeAsync((async) {
          final segmentCount = segments(3).length;
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 3), index == segmentCount - 1 ? payload : isNull);
          }
          expect(receive(async, 0, sequence: 100000), isNull);
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, [TestMessage06.src]);

          // A reset sender can remain above the sparse successful-message floor.
          for (var attempt = 0; attempt < 3; attempt++) {
            expect(receive(async, 0, sequence: 50), isNull);
          }
          // The third rejection must not retain its segment as a new reassembly.
          for (var index = 1; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 50), isNull);
          }
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 60), index == segmentCount - 1 ? payload : isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, hasLength(1));
        });
      });

      test('late discarded segments cannot reset a newer successful message floor', () {
        fakeAsync((async) {
          final segmentCount = segments(100000).length;
          expect(receive(async, 0, sequence: 100000), isNull);
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, [TestMessage06.src]);
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 100010), index == segmentCount - 1 ? payload : isNull);
          }
          final ackCount = acknowledgements.length;

          // Equality is a delayed retransmission, even below the last success.
          for (var attempt = 0; attempt < 3; attempt++) {
            for (var index = 0; index < segmentCount; index++) {
              expect(receive(async, index, sequence: 100000), isNull);
            }
          }
          expect(acknowledgements, hasLength(ackCount));
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 100010), isNull);
          }
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 100020), index == segmentCount - 1 ? payload : isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, hasLength(1));
        });
      });

      test('reset recovery cancels old reassembly timers and buffers only for that source', () {
        fakeAsync((async) {
          final segmentCount = segments(200).length;
          final otherSource = [0, 4];
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 200), index == segmentCount - 1 ? payload : isNull);
          }
          expect(receive(async, 0, sequence: 210), isNull);
          expect(receive(async, 0, sequence: 220, src: otherSource), isNull);
          for (var attempt = 0; attempt < 3; attempt++) {
            expect(receive(async, 0), isNull);
          }
          async.elapse(const Duration(seconds: 10));
          expect(expiredSources, [otherSource]);
          for (var index = 0; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 110), index == segmentCount - 1 ? payload : isNull);
          }
          // Old segment 0 must not complete a reassembly after reset.
          for (var index = 1; index < segmentCount; index++) {
            expect(receive(async, index, sequence: 210), isNull);
          }
        });
      });

      test('dispose releases partial segments and BlockAck state', () {
        fakeAsync((async) {
          final segmentCount = segments(100).length;
          expect(receive(async, 0), isNull);
          layer.dispose();
          async.elapse(const Duration(seconds: 10));
          expect(acknowledgements, isEmpty);
          expect(expiredSources, isEmpty);

          // Probe the disposed layer: its old segment 0 must no longer exist.
          for (var index = 1; index < segmentCount; index++) {
            expect(receive(async, index), isNull);
          }
          async.elapse(const Duration(seconds: 1));
          expect(acknowledgements, hasLength(1));
          final blockAck = HexUtils.int32fromBytes(acknowledgements.single.parameters!.sublist(2));
          expect(blockAck & 1, 0, reason: 'Discarded segment 0 must not remain acknowledged');
          expect(receive(async, 0), payload);
          layer.dispose();
        });
      });
    });
  }
}
