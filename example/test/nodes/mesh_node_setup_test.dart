import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/nodes/mesh_node_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads composition, adds key once, binds SIG and vendor models on their own elements', () async {
    final requests = <ConfigMessage>[];
    final progress = <String>[];
    var stored = false;
    final responses = [
      _composition(),
      _appKey([0, 0, 0, 0]),
      _binding([0, 0x00, 0x01, 0, 0, 0x00, 0x10]),
      _binding([0, 0x00, 0x01, 0, 0, 0xAB, 0xCD, 0x02, 0x01]),
      _binding([0, 0x01, 0x01, 0, 0, 0x02, 0x00]),
      _binding([0, 0x01, 0x01, 0, 0, 0x02, 0x10]),
    ];
    final setup = MeshNodeSetup(
      exchange: (message, opcode, matches) async {
        if (requests.isNotEmpty) {
          expect(stored, isTrue, reason: 'Composition must be persisted before adding keys');
        }
        requests.add(message);
        final response = responses.removeAt(0);
        expect(response.receivedMessage.opcode, opcode);
        expect(matches(response), isTrue);
        if (response is ConfigAppKeyStatusMessage) {
          expect(matches(_appKey([0, 1, 0, 0])), isFalse);
          expect(matches(_appKey([0, 0, 0x10, 0])), isFalse);
        }
        if (response is ConfigModelAppStatusMessage) {
          final bytes = response.receivedMessage.parameters!;
          for (final index in [1, 3, bytes.length - 1]) {
            final different = List<int>.of(bytes);
            different[index]++;
            expect(matches(_binding(different)), isFalse);
          }
          if (bytes.length == 9) {
            final differentCompany = List<int>.of(bytes)..[5] = 0xAC;
            expect(matches(_binding(differentCompany)), isFalse);
          }
        }
        return response;
      },
      storeComposition: (_) async => stored = true,
      onProgress: progress.add,
    );

    final key = List<int>.generate(16, (index) => index);
    final result = await setup.run(primaryAddress: 0x100, appKey: key);

    expect(result.bound, 4);
    expect(result.skipped, 2);
    expect(result.failures, isEmpty);
    expect(requests.map((request) => request.accessPdu), [
      [0x80, 0x08, 0],
      [0x00, 0, 0, 0, ...key],
      [0x80, 0x3D, 0x00, 0x01, 0, 0, 0x00, 0x10],
      [0x80, 0x3D, 0x00, 0x01, 0, 0, 0xAB, 0xCD, 0x02, 0x01],
      [0x80, 0x3D, 0x01, 0x01, 0, 0, 0x02, 0x00],
      [0x80, 0x3D, 0x01, 0x01, 0, 0, 0x02, 0x10],
    ]);
    expect(progress.where((entry) => entry.startsWith('Bound ')), hasLength(4));
  });

  test('continues after a rejected binding and reports the element, model and status', () async {
    final responses = [
      _composition(),
      _appKey([0, 0, 0, 0]),
      _binding([0x0D, 0, 1, 0, 0, 0, 0x10]),
      _binding([0, 0, 1, 0, 0, 0xAB, 0xCD, 0x02, 0x01]),
      _binding([0, 1, 1, 0, 0, 2, 0]),
      _binding([0, 1, 1, 0, 0, 2, 0x10]),
    ];
    final setup = MeshNodeSetup(
      exchange: (_, _, matches) async {
        final response = responses.removeAt(0);
        expect(matches(response), isTrue);
        return response;
      },
      storeComposition: (_) async {},
      onProgress: (_) {},
    );

    final result = await setup.run(primaryAddress: 0x100, appKey: List.filled(16, 1));

    expect(result.bound, 3);
    expect(result.failures.single, '0x0100 · SIG 0x1000 · status 0x0D');
    expect(responses, isEmpty);
  });

  test('does not bind when AppKey Add fails, including an existing index with a different key', () async {
    for (final code in [0x01, 0x06]) {
      var sends = 0;
      final setup = MeshNodeSetup(
        exchange: (_, _, _) async => sends++ == 0 ? _composition() : _appKey([code, 0, 0, 0]),
        storeComposition: (_) async {},
        onProgress: (_) {},
      );
      await expectLater(setup.run(primaryAddress: 0x100, appKey: List.filled(16, 1)), throwsStateError);
      expect(sends, 2);
    }
  });

  test('waits for composition persistence and stops on persistence or timeout failures', () async {
    final stored = Completer<void>();
    var sends = 0;
    final setup = MeshNodeSetup(
      exchange: (_, _, _) async {
        sends++;
        return _composition();
      },
      storeComposition: (_) async => await stored.future,
      onProgress: (_) {},
    );
    final result = setup.run(primaryAddress: 0x100, appKey: List.filled(16, 1));
    final assertion = expectLater(result, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(sends, 1);
    stored.completeError(StateError('Element range mismatch'));
    await assertion;
    expect(sends, 1);

    final timedOut = MeshNodeSetup(
      exchange: (_, _, _) async => throw TimeoutException('No status received'),
      storeComposition: (_) async => fail('No composition to store'),
      onProgress: (_) {},
    );
    await expectLater(
      timedOut.run(primaryAddress: 0x100, appKey: List.filled(16, 1)),
      throwsA(isA<TimeoutException>()),
    );
  });
}

ConfigCompositionDataStatusMessage _composition() => ConfigCompositionDataStatusMessage(
  ReceivedMessage()
    ..opcode = 0x02
    ..parameters = [
      0, 0x34, 0x12, 0, 0, 0, 0, 8, 0, 3, 0, // Page 0 header
      0, 0, 3, 1, // Primary: Configuration, SAR Configuration, OnOff, vendor
      0, 0, 0x0E, 0, 0, 0x10, 0xAB, 0xCD, 2, 1,
      0, 0, 2, 0, // Secondary: Health Server, Generic Level
      2, 0, 2, 0x10,
    ],
);

ConfigAppKeyStatusMessage _appKey(List<int> parameters) => ConfigAppKeyStatusMessage(
  ReceivedMessage()
    ..opcode = 0x8003
    ..parameters = parameters,
);

ConfigModelAppStatusMessage _binding(List<int> parameters) => ConfigModelAppStatusMessage(
  ReceivedMessage()
    ..opcode = 0x803E
    ..parameters = parameters,
);
