import 'dart:async';

import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final isAccessMessage in [true, false]) {
    group('Segmented ${isAccessMessage ? 'Access' : 'Control'} IV epochs', () {
      late MeshStorage storage;
      late LowerTransportLayer layer;
      late FakePreferencesStore preferences;
      final layers = <LowerTransportLayer>[];
      final payload = List<int>.generate(32, (index) => index);
      final otherPayload = List<int>.generate(32, (index) => 255 - index);
      final source = [0, 3];
      final destination = [0, 1];
      Completer<void>? ackGate;
      var failAcknowledgement = false;

      LowerTransportLayer createLayer() {
        final result = LowerTransportLayer(
          storage: storage,
          callback: LowerTransportLayerDelegator(
            sendSegmentAcknowledgementMessage: (_) async {
              if (failAcknowledgement) {
                throw StateError('Failed acknowledgement write');
              }
              final gate = ackGate;
              if (gate != null) {
                await gate.future;
              }
            },
            onIncompleteTimerExpired: (_, _) {},
          ),
        );
        layers.add(result);
        return result;
      }

      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        preferences = FakePreferencesStore();
        SharedPreferencesStorePlatform.instance = preferences;
        storage = MeshStorage();
        await storage.clear();
        await storage.storeNetworkKey(List<int>.generate(16, (index) => index));
        await storage.storeIvIndex(HexUtils.int32toBytes(10));
        ackGate = null;
        failAcknowledgement = false;
        layer = createLayer();
      });

      tearDown(() {
        for (final current in layers) {
          current.dispose();
        }
        layers.clear();
      });

      List<List<int>> segments(LowerTransportLayer receiver, int sequence, List<int> message) {
        if (isAccessMessage) {
          return receiver.wrapAccessMessage(
            upperTransportPdu: message,
            akf: 0,
            aid: null,
            transMicLength: 4,
            seq: HexUtils.int24toBytes(sequence),
          );
        }
        return receiver.wrapControlMessage(opcode: 7, upperTransportPdu: message, seq: HexUtils.int24toBytes(sequence));
      }

      Future<({List<int> payload, int sequence})?> receive(
        LowerTransportLayer receiver,
        int index, {
        int sequence = 100,
        int epoch = 10,
        List<int>? message,
      }) async {
        final pdus = segments(receiver, sequence, message ?? payload);
        if (isAccessMessage) {
          final result = await receiver.unwrapAccessMessage(
            lowerTransportPdu: pdus[index],
            src: source,
            dst: destination,
            ttl: 4,
            seq: HexUtils.int24toBytes(sequence + index),
            ivIndex: HexUtils.int32toBytes(epoch),
          );
          return result == null ? null : (payload: result.upperTransportPdu, sequence: result.sequenceNumber);
        }
        final result = await receiver.unwrapControlMessage(
          lowerTransportPdu: pdus[index],
          src: source,
          dst: destination,
          ttl: 4,
          seq: HexUtils.int24toBytes(sequence + index),
          ivIndex: HexUtils.int32toBytes(epoch),
        );
        return result == null ? null : (payload: result.upperTransportPdu, sequence: result.sequenceNumber);
      }

      Future<({List<int> payload, int sequence})?> receiveComplete(
        LowerTransportLayer receiver, {
        int sequence = 100,
        int epoch = 10,
      }) async {
        final count = segments(receiver, sequence, payload).length;
        ({List<int> payload, int sequence})? result;
        for (var index = 0; index < count; index++) {
          result = await receive(receiver, index, sequence: sequence, epoch: epoch);
          if (index < count - 1) {
            expect(result, isNull);
          }
        }
        return result;
      }

      test('keeps equal SeqAuth reassemblies separate across old and current IV epochs', () async {
        final count = segments(layer, 100, payload).length;
        expect(await receive(layer, 0), isNull);
        for (var index = 1; index < count; index++) {
          expect(await receive(layer, index, epoch: 11, message: otherPayload), isNull);
        }
        for (var index = 1; index < count; index++) {
          final received = await receive(layer, index);
          expect(received?.payload, index == count - 1 ? payload : isNull);
        }
        final current = await receive(layer, 0, epoch: 11, message: otherPayload);
        expect(current?.payload, otherPayload);
        if (isAccessMessage) {
          expect(current?.sequence, 100, reason: 'Upper Transport nonce uses reconstructed 24-bit SeqAuth');
        }
        expect(await storage.getLastReceivedSeqAuth(3), (11 << 24) | 100);
      });

      test('accepts a lower sequence in a new epoch and cannot reset its floor with old traffic', () async {
        expect((await receiveComplete(layer, sequence: 500))?.payload, payload);
        expect((await receiveComplete(layer, sequence: 10, epoch: 11))?.payload, payload);
        for (var attempt = 0; attempt < 8; attempt++) {
          expect(await receive(layer, 0, sequence: 1), isNull);
        }
        expect(await storage.getLastReceivedSeqAuth(3), (11 << 24) | 10);
        expect(await receiveComplete(layer, sequence: 10, epoch: 11), isNull);
        expect((await receiveComplete(layer, sequence: 20, epoch: 11))?.payload, payload);
      });

      test('persists every completed message and rejects replay after rebuilding the receiver', () async {
        expect((await receiveComplete(layer))?.payload, payload);
        layer.dispose();
        layer = createLayer();
        expect(await receiveComplete(layer), isNull);
        expect(await storage.getLastReceivedSeqAuth(3), (10 << 24) | 100);
      });

      test('completion records the highest network sequence even with out-of-order segments', () async {
        final count = segments(layer, 100, payload).length;
        for (var index = count - 1; index > 0; index--) {
          expect(await receive(layer, index), isNull);
        }
        expect((await receive(layer, 0))?.payload, payload);
        final reloaded = MeshStorage();
        expect(await reloaded.claimReceivedNetworkSequence(3, (10 << 24) | (100 + count - 1)), false);
        expect(await reloaded.claimReceivedNetworkSequence(3, (10 << 24) | (100 + count)), true);
      });

      test('claims a completed message once across two concurrent proxies', () async {
        final otherLayer = createLayer();
        final count = segments(layer, 100, payload).length;
        for (var index = 0; index < count - 1; index++) {
          expect(await receive(layer, index), isNull);
          expect(await receive(otherLayer, index), isNull);
        }
        ackGate = Completer<void>();
        final first = receive(layer, count - 1);
        final second = receive(otherLayer, count - 1);
        // Hold the real final-ACK boundary while both reassemblies finish.
        await Future<void>.delayed(Duration.zero);
        ackGate!.complete();
        final results = await Future.wait([first, second]);
        expect(results.where((message) => message != null), hasLength(1));
        expect(await storage.getLastReceivedSeqAuth(3), (10 << 24) | 100);
      });

      test('retains delivery after a failed final ACK until the acknowledgement can be retried', () async {
        final count = segments(layer, 100, payload).length;
        for (var index = 0; index < count - 1; index++) {
          expect(await receive(layer, index), isNull);
        }
        failAcknowledgement = true;
        await expectLater(receive(layer, count - 1), throwsStateError);
        expect(await storage.getLastReceivedSeqAuth(3), isNull);
        failAcknowledgement = false;
        expect((await receive(layer, count - 1))?.payload, payload);
        expect(await receiveComplete(layer), isNull);
      });

      for (final throwsWrite in [false, true]) {
        test('delivers once when replay persistence ${throwsWrite ? 'throws' : 'returns false'} and retries', () async {
          preferences.failWrites = true;
          preferences.throwsWrite = throwsWrite;
          expect((await receiveComplete(layer))?.payload, payload);
          await storage.refresh();
          layer = createLayer();
          expect(await receiveComplete(layer), isNull);
          expect(await storage.getLastReceivedSeqAuth(3), (10 << 24) | 100);

          preferences.failWrites = false;
          expect(await receiveComplete(layer), isNull);
          // Reopen both application and plugin caches after the retransmission persisted the claim.
          SharedPreferences.resetStatic();
          storage = MeshStorage();
          layer = createLayer();
          expect(await storage.getLastReceivedSeqAuth(3), (10 << 24) | 100);
          expect(await receiveComplete(layer), isNull);
        });
      }
    });
  }
}
