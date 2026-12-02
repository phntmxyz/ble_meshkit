import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:chirp/chirp.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingLogWriter logs;
  late MockMeshStorage storage;
  late MeshNetworkContext networkContext;
  late MeshTransport meshTransport;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    logs = _RecordingLogWriter();
    ChirpLogger()
      ..addWriter(logs)
      ..adopt(meshLogger);
    meshLogger.setMinLogLevel(ChirpLogLevel.debug);
    storage = MockMeshStorage()
      ..networkKey = TestMessage06.netKey
      ..ivIndex = TestMessage06.ivIndex;
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
    await storage.storeDeviceKey(TestMessage06.src, TestMessage06.devKey);
    meshTransport = MeshTransport(
      networkContext: networkContext,
      dataTransportDelegator: NoOpTransportDelegator(
        sendData: (pdu) async {},
        onIncompleteTimerExpired: (src, segO) {},
      ),
    );
  });

  tearDown(() async {
    meshTransport.cancelAllTransactions();
    await storage.clear();
    meshLogger
      ..orphan()
      ..setMinLogLevel(null);
  });

  for (final level in [ChirpLogLevel.debug, ChirpLogLevel.info]) {
    test('should stop processing our own echoed PDU without errors at ${level.name} level', () async {
      meshLogger.setMinLogLevel(level);
      await storage.storeProvisionerUnicastAddress(HexUtils.int16fromBytes(TestMessage06.src));

      final result = await meshTransport.receiveData(TestMessage06.fullPdu0);

      expect(result, isNull);
      expect(logs.entries.where((entry) => entry.level.severity >= ChirpLogLevel.warning.severity), isEmpty);
      expect(logs.entries.any((entry) => entry.message.contains('Failed to unwrap')), false);
      expect(logs.entries.any((entry) => entry.message.contains('No lower transport PDU')), false);
      expect(
        logs.entries.any((entry) => entry.message.contains('Ignoring our own message')),
        level == ChirpLogLevel.debug,
      );
    });

    test('should log the actual authentication error once at ${level.name} level', () async {
      meshLogger.setMinLogLevel(level);
      final corruptedPdu = List<int>.from(TestMessage06.fullPdu0);
      corruptedPdu[corruptedPdu.length - 1] ^= 0x01;

      final result = await meshTransport.receiveData(corruptedPdu);

      expect(result, isNull);
      final errors = logs.entries.where((entry) => entry.level == ChirpLogLevel.error).toList();
      expect(errors, hasLength(1));
      expect(errors.single.message, contains('Failed to unwrap network PDU:'));
      expect(logs.entries.any((entry) => entry.message.contains('No lower transport PDU')), false);
    });
  }

  test('should log waiting for segments as progress and complete the real access message', () async {
    final first = await meshTransport.receiveData(TestMessage06.fullPdu0);

    expect(first, isNotNull);
    expect(first!.rawMessage.upperTransportLayerPdu, isNull);
    final progress = logs.entries.singleWhere((entry) => entry.message.contains('reassembly in progress'));
    expect(progress.level, ChirpLogLevel.debug);
    expect(progress.message, contains('waiting for 1 more'));
    expect(logs.entries.where((entry) => entry.level.severity >= ChirpLogLevel.warning.severity), isEmpty);

    final completed = await meshTransport.receiveData(TestMessage06.fullPdu1);

    expect(completed?.rawMessage.accessPdu, TestMessage06.accessMessage);
    expect(logs.entries.any((entry) => entry.message.contains('Reassembled access message')), true);
    // This specification sample is a configuration request, so the status-only
    // access handler may warn about its opcode after successful reassembly.
    expect(logs.entries.where((entry) => entry.level == ChirpLogLevel.error), isEmpty);
    expect(logs.entries.any((entry) => entry.message.contains('reassembly timed out')), false);
  });

  test('should suppress receive progress at info level and warn only when reassembly times out', () {
    fakeAsync((async) {
      meshLogger.setMinLogLevel(ChirpLogLevel.info);
      var received = false;
      meshTransport.receiveData(TestMessage06.fullPdu0).then((_) {
        received = true;
      });
      async.flushMicrotasks();

      expect(received, true);
      expect(logs.entries, isEmpty);

      // The production SAR Discard timeout is 10 seconds.
      async.elapse(const Duration(seconds: 9));
      expect(logs.entries.where((entry) => entry.level.severity >= ChirpLogLevel.warning.severity), isEmpty);
      async.elapse(const Duration(seconds: 1));

      final warnings = logs.entries.where((entry) => entry.level == ChirpLogLevel.warning).toList();
      expect(warnings, hasLength(1));
      expect(warnings.single.message, contains('Message reassembly timed out:'));
      expect(warnings.single.message, contains('src=00 03'));
      meshTransport.cancelAllTransactions();
    });
  });
}

class _RecordingLogWriter extends ChirpWriter {
  final entries = <({String message, ChirpLogLevel level})>[];

  @override
  void write(LogRecord record) {
    entries.add((message: record.message.toString(), level: record.level));
  }
}
