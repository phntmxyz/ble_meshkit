import 'dart:convert';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_writer.dart';
import 'package:chirp/chirp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MeshTrafficStore', () {
    test('bounds long-running diagnostics and exposes newest entries first', () {
      final store = MeshTrafficStore(capacity: 3);
      addTearDown(store.dispose);
      for (final message in ['first', 'second', 'third', 'fourth']) {
        store.add('MESH', message);
      }

      expect(store.entries.map((entry) => entry.message), ['fourth', 'third', 'second']);
      expect(() => store.entries.clear(), throwsUnsupportedError);
    });

    test('exports chronological JSON lines and filters category, details and error state', () {
      final store = MeshTrafficStore();
      addTearDown(store.dispose);
      store.add('MESH', 'initialized');
      store.add('RX', 'Secure Network Beacon');
      store.add('TX', 'configuration request', details: 'Default TTL Get');
      store.add('RX', 'configuration failure', details: 'Default TTL Status', isError: true);

      final all = _decodeLines(store.export());
      expect(all.map((entry) => entry['message']), [
        'initialized',
        'Secure Network Beacon',
        'configuration request',
        'configuration failure',
      ]);
      expect(all.every((entry) => DateTime.parse(entry['timestamp'] as String).isUtc), isTrue);
      expect(_decodeLines(store.export(query: ' rx ')).length, 2);
      expect(_decodeLines(store.export(query: ' tTl ')).map((entry) => entry['message']), [
        'configuration request',
        'configuration failure',
      ]);
      final errors = _decodeLines(store.export(query: 'ttl', errorsOnly: true));
      expect(errors.single['message'], 'configuration failure');
      expect(errors.single['error'], isTrue);
      expect(store.export(query: 'not present'), isEmpty);
    });

    test('redacts actual mesh key dump formats while preserving missing-key diagnostics', () {
      const key = '00112233445566778899aabbccddeeff';
      for (final label in [
        'Network Key',
        'Device Key',
        'App Key',
        'Application Key',
        'Private Key',
        'Privacy Key',
        'Session Key',
        'Confirmation Key',
        'Beacon Key',
        'Encryption Key',
        'Identity Key',
      ]) {
        expect(MeshTrafficStore.sanitize('$label: $key'), '$label: [redacted]');
      }
      expect(
        MeshTrafficStore.sanitize('  Device Key: 00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff'),
        '  Device Key: [redacted]',
      );
      expect(
        MeshTrafficStore.sanitize('Device key for device 00 02: [0, 1, 2, 3, 4]'),
        'Device key for device 00 02: [redacted]',
      );
      expect(
        MeshTrafficStore.sanitize('ProvisionedMeshNode{deviceKey: [0, 1, 2, 3], ttl: 7}'),
        'ProvisionedMeshNode{deviceKey: [redacted], ttl: 7}',
      );
      expect(MeshTrafficStore.sanitize('ECDH Shared Secret: $key$key'), 'ECDH Shared Secret: [redacted]');
      expect(MeshTrafficStore.sanitize('[MeshStorage] 0002: $key'), '[MeshStorage] 0002: [redacted]');
      const missing = '[->][MeshTransport] Error preparing message: Exception: Device key not found for device 00 02';
      expect(MeshTrafficStore.sanitize(missing), missing);
      expect(
        MeshTrafficStore.sanitize('No device key available for device 00 02'),
        'No device key available for device 00 02',
      );
    });

    test('redacts real key-management Access PDUs before storing and exporting traffic', () {
      final store = MeshTrafficStore();
      addTearDown(store.dispose);
      final logger = ChirpLogger()..addWriter(MeshTrafficWriter(store));
      final key = List.generate(16, (index) => index * 0x11);
      final messages = [
        ConfigMessage.appKeyAdd(netKeyIndex: 0, appKeyIndex: 0, appKey: key),
        ConfigMessage.appKeyUpdate(netKeyIndex: 0, appKeyIndex: 0, appKey: key),
        ConfigMessage.netKeyAdd(netKeyIndex: 0, netKey: key),
        ConfigMessage.netKeyUpdate(netKeyIndex: 0, netKey: key),
      ];

      for (final message in messages) {
        logger.debug('[UpperTransportLayer] Access PDU: ${message.accessPdu!.toByteString()}');
      }

      expect(store.entries, hasLength(messages.length));
      expect(
        store.entries.every((entry) => entry.message.endsWith('Access PDU: [redacted key-management payload]')),
        isTrue,
      );
      expect(store.export(), isNot(contains(key.toByteString())));

      final get = ConfigMessage.defaultTtlGet();
      final diagnostic = '[UpperTransportLayer] Access PDU: ${get.accessPdu!.toByteString()}';
      expect(MeshTrafficStore.sanitize(diagnostic), diagnostic);
      for (final truncated in ['Access PDU:', 'Access PDU: 80', 'Access PDU: c0', 'Access PDU: c0 01']) {
        expect(MeshTrafficStore.sanitize(truncated), truncated);
      }
    });

    test('stores and exports sanitized messages and details', () {
      final store = MeshTrafficStore();
      addTearDown(store.dispose);
      const key = '00112233445566778899aabbccddeeff';

      store.add('MESH', 'Network Key: $key', details: 'Device Key: $key');

      expect(store.entries.single.message, 'Network Key: [redacted]');
      expect(store.entries.single.details, 'Device Key: [redacted]');
      expect(store.export(), isNot(contains(key)));
    });

    test('clear removes diagnostics and invalid capacity is rejected', () {
      final store = MeshTrafficStore();
      addTearDown(store.dispose);
      store.add('MESH', 'test event');

      store.clear();

      expect(store.entries, isEmpty);
      expect(store.export(), isEmpty);
      expect(() => MeshTrafficStore(capacity: 0), throwsArgumentError);
    });
  });

  group('MeshTrafficWriter', () {
    test('retains standard mesh directions and error severity', () {
      final store = MeshTrafficStore();
      addTearDown(store.dispose);
      final logger = ChirpLogger()..addWriter(MeshTrafficWriter(store));

      logger.debug('[<-][MeshNetwork] received network PDU');
      logger.info('[->][MeshTransport] sending access message');
      logger.error('[MeshStorage] write failed');

      expect(store.entries.map((entry) => entry.category), ['MESH', 'TX', 'RX']);
      expect(store.entries.map((entry) => entry.isError), [true, false, false]);
    });

    test('ignores callbacks arriving after the traffic store is disposed', () {
      final store = MeshTrafficStore();
      final logger = ChirpLogger()..addWriter(MeshTrafficWriter(store));
      logger.debug('[<-][MeshNetwork] before shutdown');
      store.dispose();

      expect(() => logger.error('[<-][MeshNetwork] late callback'), returnsNormally);
      expect(store.entries.single.message, '[<-][MeshNetwork] before shutdown');
    });
  });
}

List<Map<String, dynamic>> _decodeLines(String text) {
  return text.split('\n').map((line) => jsonDecode(line) as Map<String, dynamic>).toList();
}
