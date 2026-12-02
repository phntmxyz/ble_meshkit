import 'package:ble_meshkit/src/messages/access_message_handler.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/config_status_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/opcodes/config_message_opcodes.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/test_messages.dart';

void main() {
  group('Config NetKey Add', () {
    test('should properly build access message', () {
      final message1 = ConfigMessage.netKeyAdd(netKeyIndex: TestMessage06.netKeyIndex, netKey: TestMessage06.netKey);
      expect(
        message1.accessPdu?.toByteString(),
        [...ConfigMessageOpcodes.configNetKeyAdd.toBytes(), 0x56, 0x04, ...TestMessage06.netKey].toByteString(),
      );
    });

    test('should throw assertion error for NetKeyIndex > 12 bits', () {
      expect(
        () => ConfigMessage.netKeyAdd(
          netKeyIndex: 0x1000, // 13 bits
          netKey: TestMessage06.netKey,
        ),
        throwsA(isA<AssertionError>()),
      );
    });

    test('should throw assertion error for negative NetKeyIndex', () {
      expect(
        () => ConfigMessage.netKeyAdd(netKeyIndex: -1, netKey: TestMessage06.netKey),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('Config AppKey Add', () {
    test('should properly combine 12-bit AppKeyIndex with NetKeyIndex', () {
      // Test small index (requires padding)
      final message1 = ConfigMessage.appKeyAdd(
        netKeyIndex: TestMessage06.netKeyIndex,
        appKeyIndex: TestMessage06.appKeyIndex,
        appKey: TestMessage06.appKey,
      );
      expect(message1.accessPdu, TestMessage06.accessMessage);
    });

    test('should throw assertion error for AppKeyIndex > 12 bits', () {
      expect(
        () => ConfigMessage.appKeyAdd(
          netKeyIndex: TestMessage06.netKeyIndex,
          appKeyIndex: 0x1000,
          appKey: TestMessage06.appKey,
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  // Mesh Protocol v1.1 §4.3.2.48 Config Model App Status (opcode 0x803E)
  // Layout: Status(1) | ElementAddress(2 LE) | AppKeyIndex(2 LE, 12-bit + 4 RFU) | ModelID(2 SIG / 4 Vendor)
  group('Config Model App Status', () {
    test('parses SIG model response (7-byte parameters)', () {
      // Status=0x00, ElementAddress=0x0002, AppKeyIndex=0x000, SIG ModelID=0x1000 (Generic OnOff Server)
      const accessPdu = [0x80, 0x3E, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x10];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.statusCode, 0x00);
      expect(status.elementAddress, 0x0002);
      expect(status.appKeyIndex, 0x000);
      expect(status.modelId, 0x1000);
      expect(status.companyId, isNull);
      expect(status.isSigModel, isTrue);
    });

    test('parses Vendor model response (9-byte parameters)', () {
      // Status=0x00, ElementAddress=0x0002, AppKeyIndex=0x000, CompanyID=0x000A, ModelID=0x0001
      const accessPdu = [0x80, 0x3E, 0x00, 0x02, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x01, 0x00];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.statusCode, 0x00);
      expect(status.elementAddress, 0x0002);
      expect(status.appKeyIndex, 0x000);
      expect(status.companyId, 0x000A);
      expect(status.modelId, 0x0001);
      expect(status.isSigModel, isFalse);
    });

    test('includes a failed binding status code in the log output', () {
      const accessPdu = [0x80, 0x3E, 0x02, 0x02, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.toString(), contains('statusCode: 0x02'));
    });

    test('regression: SIG ModelID 0x0002 is not misread as appKeyIndex', () {
      // Reproduces the original bug: binding to Device Info Server (SIG 0x0002) caused
      // the parser to log appKeyIndex=2 because ModelID and AppKeyIndex offsets were swapped.
      // The wire bytes always carried app_idx 0x0000.
      const accessPdu = [0x80, 0x3E, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x00];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.appKeyIndex, 0x000);
      expect(status.modelId, 0x0002);
    });

    test('masks the 4 RFU bits of AppKeyIndex', () {
      // AppKeyIndex=0x0ABC (12-bit). Spec reserves the top 4 bits of the second octet.
      // Sender sets RFU=0xF; parser must ignore them and still produce 0x0ABC.
      const accessPdu = [0x80, 0x3E, 0x00, 0x01, 0x00, 0xBC, 0xFA, 0x01, 0x00];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.appKeyIndex, 0x0ABC);
      expect(status.modelId, 0x0001);
    });

    test('ignores invalid parameter lengths', () {
      // 6-byte parameters — neither SIG (7) nor Vendor (9). Parser must leave fields null.
      const accessPdu = [0x80, 0x3E, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00];
      final status = _parseStatus(accessPdu) as ConfigModelAppStatusMessage;

      expect(status.elementAddress, isNull);
      expect(status.appKeyIndex, isNull);
      expect(status.modelId, isNull);
    });
  });
  // Fixed Mesh Protocol v1.1 wire vectors; do not derive expectations from
  // encoding helpers or round trips that could hide matching encoder/decoder bugs.
  for (final companyId in [null, 0x000A]) {
    final modelBytes = companyId == null ? [0x00, 0x10] : [0x0A, 0x00, 0x00, 0x10];
    final kind = companyId == null ? 'SIG' : 'vendor';
    group('$kind model configuration', () {
      test('publication get encodes identifiers little endian', () {
        expect(
          ConfigMessage.modelPublicationGet(elementAddress: 0x1234, modelId: 0x1000, companyId: companyId).accessPdu,
          [0x80, 0x18, 0x34, 0x12, ...modelBytes],
        );
      });
      test('app bind encodes identifiers little endian', () {
        expect(
          ConfigMessage.modelAppBind(
            elementAddress: 0x1234,
            appKeyIndex: 0xABC,
            modelId: 0x1000,
            companyId: companyId,
          ).accessPdu,
          [0x80, 0x3D, 0x34, 0x12, 0xBC, 0x0A, ...modelBytes],
        );
      });
      test('app unbind encodes identifiers little endian', () {
        expect(
          ConfigMessage.modelAppUnbind(
            elementAddress: 0x1234,
            appKeyIndex: 0xABC,
            modelId: 0x1000,
            companyId: companyId,
          ).accessPdu,
          [0x80, 0x3F, 0x34, 0x12, 0xBC, 0x0A, ...modelBytes],
        );
      });
      for (final credentialFlag in [false, true]) {
        test('publication set with credential flag $credentialFlag', () {
          expect(
            ConfigMessage.modelPublicationSet(
              elementAddress: 0x1234,
              publishAddress: 0xC567,
              appKeyIndex: 0xABC,
              credentialFlag: credentialFlag,
              publishTtl: 7,
              publishPeriod: 0x45,
              retransmitCount: 2,
              retransmitIntervalSteps: 17,
              modelId: 0x1000,
              companyId: companyId,
            ).accessPdu,
            [0x03, 0x34, 0x12, 0x67, 0xC5, 0xBC, if (credentialFlag) 0x1A else 0x0A, 7, 0x45, 0x8A, ...modelBytes],
          );
        });
      }
      // Label UUIDs are opaque octet arrays, not little-endian integers.
      const label = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15];
      test('virtual publication preserves label byte order', () {
        expect(
          ConfigMessage.modelPublicationVirtualAddressSet(
            elementAddress: 0x1234,
            publishAddress: label,
            appKeyIndex: 0xABC,
            credentialFlag: true,
            publishTtl: 7,
            publishPeriod: 0x45,
            retransmitCount: 2,
            retransmitIntervalSteps: 17,
            modelId: 0x1000,
            companyId: companyId,
          ).accessPdu,
          [0x80, 0x1A, 0x34, 0x12, ...label, 0xBC, 0x1A, 7, 0x45, 0x8A, ...modelBytes],
        );
      });
      test('publication status uses low three bits for count', () {
        final status =
            _parseStatus([0x80, 0x19, 0, 0x34, 0x12, 0x67, 0xC5, 0xBC, 0x1A, 7, 0x45, 0x8A, ...modelBytes])
                as ConfigModelPublicationStatusMessage;
        expect(status.elementAddress, 0x1234);
        expect(status.publishAddress, 0xC567);
        expect(status.appKeyIndex, 0xABC);
        expect(status.credentialFlag, isTrue);
        expect(status.statusCode, 0);
        expect(status.publishTtl, 7);
        expect(status.publishPeriod, 0x45);
        expect(status.retransmitCount, 2);
        expect(status.retransmitIntervalSteps, 17);
        expect(status.modelId, 0x1000);
        expect(status.companyId, companyId);
      });
      for (final operation in [
        (opcode: 0x1B, build: ConfigMessage.modelSubscriptionAdd),
        (opcode: 0x1C, build: ConfigMessage.modelSubscriptionDelete),
        (opcode: 0x1E, build: ConfigMessage.modelSubscriptionOverwrite),
      ]) {
        test('subscription ${operation.opcode} retains correct byte order', () {
          expect(
            operation
                .build(elementAddress: 0x1234, subscriptionAddress: 0xC567, modelId: 0x1000, companyId: companyId)
                .accessPdu,
            [0x80, operation.opcode, 0x34, 0x12, 0x67, 0xC5, ...modelBytes],
          );
        });
      }
      for (final operation in [
        (opcode: 0x20, build: ConfigMessage.modelSubscriptionVirtualAddressAdd),
        (opcode: 0x21, build: ConfigMessage.modelSubscriptionVirtualAddressDelete),
        (opcode: 0x22, build: ConfigMessage.modelSubscriptionVirtualAddressOverwrite),
      ]) {
        test('virtual subscription ${operation.opcode} preserves label order', () {
          expect(
            operation
                .build(elementAddress: 0x1234, virtualAddress: label, modelId: 0x1000, companyId: companyId)
                .accessPdu,
            [0x80, operation.opcode, 0x34, 0x12, ...label, ...modelBytes],
          );
        });
      }
    });
  }

  test('SIG model app query encodes identifiers little endian', () {
    expect(ConfigMessage.sigModelAppGet(elementAddress: 0x1234, modelId: 0x1000).accessPdu, [
      0x80,
      0x4B,
      0x34,
      0x12,
      0,
      0x10,
    ]);
  });
  test('vendor model app query encodes identifiers little endian', () {
    expect(ConfigMessage.vendorModelAppGet(elementAddress: 0x1234, companyId: 0x000A, modelId: 2).accessPdu, [
      0x80,
      0x4D,
      0x34,
      0x12,
      0x0A,
      0x00,
      2,
      0,
    ]);
  });

  for (final vector in [
    (count: 0, steps: 0, byte: 0x00),
    (count: 7, steps: 0, byte: 0x07),
    (count: 0, steps: 31, byte: 0xF8),
    (count: 2, steps: 17, byte: 0x8A),
    (count: 7, steps: 31, byte: 0xFF),
  ]) {
    group('Transmit count ${vector.count}, steps ${vector.steps}', () {
      test('network transmit set matches wire vector', () {
        expect(ConfigMessage.networkTransmitSet(count: vector.count, intervalSteps: vector.steps).accessPdu, [
          0x80,
          0x24,
          vector.byte,
        ]);
      });
      test('relay set matches wire vector', () {
        expect(
          ConfigMessage.relaySet(
            relay: 1,
            retransmitCount: vector.count,
            retransmitIntervalSteps: vector.steps,
          ).accessPdu,
          [0x80, 0x27, 1, vector.byte],
        );
      });
      test('network transmit status decodes peer vector', () {
        final network = _parseStatus([0x80, 0x25, vector.byte]) as ConfigNetworkTransmitStatusMessage;
        expect(network.count, vector.count);
        expect(network.intervalSteps, vector.steps);
      });
      test('relay status decodes peer vector', () {
        final relay = _parseStatus([0x80, 0x28, 1, vector.byte]) as ConfigRelayStatusMessage;
        expect(relay.relay, 1);
        expect(relay.retransmitCount, vector.count);
        expect(relay.retransmitIntervalSteps, vector.steps);
      });
    });
  }

  test('composition metadata encodes numeric fields little endian', () {
    expect(
      ConfigMessage.compositionDataStatus(
        page: 0,
        companyId: 0x1234,
        productId: 0x5678,
        versionId: 0x9ABC,
        crpl: 0xDEF0,
        features: 9,
      ).accessPdu,
      [0x02, 0, 0x34, 0x12, 0x78, 0x56, 0xBC, 0x9A, 0xF0, 0xDE, 9, 0],
    );
  });
  test('LPN poll timeout get encodes its address little endian', () {
    expect(ConfigMessage.lowPowerNodePollTimeoutGet(lpnAddress: 0x1234).accessPdu, [0x80, 0x2D, 0x34, 0x12]);
  });
  test('other single-index requests retain their little-endian encoding', () {
    for (final vector in [
      (opcode: 0x01, build: ConfigMessage.appKeyGet),
      (opcode: 0x15, build: ConfigMessage.keyRefreshPhaseGet),
      (opcode: 0x41, build: ConfigMessage.netKeyDelete),
      (opcode: 0x46, build: ConfigMessage.nodeIdentityGet),
    ]) {
      expect(vector.build(netKeyIndex: 0x123).accessPdu, [0x80, vector.opcode, 0x23, 1]);
    }
    expect(ConfigMessage.keyRefreshPhaseSet(netKeyIndex: 0x123, transition: 2).accessPdu, [0x80, 0x16, 0x23, 1, 2]);
    expect(ConfigMessage.nodeIdentitySet(netKeyIndex: 0x123, identity: 1).accessPdu, [0x80, 0x47, 0x23, 1, 1]);
  });

  group('Heartbeat configuration', () {
    for (final vector in [
      (index: 0x000, bytes: [0x00, 0x00]),
      (index: 0x001, bytes: [0x01, 0x00]),
      (index: 0x123, bytes: [0x23, 0x01]),
      (index: 0xFFF, bytes: [0xFF, 0x0F]),
    ]) {
      test('publication set encodes NetKey index ${vector.index} little endian', () {
        final message = ConfigMessage.heartbeatPublicationSet(
          destination: 0xC123,
          countLog: 0xFF,
          periodLog: 4,
          ttl: 7,
          features: 9,
          netKeyIndex: vector.index,
        );
        expect(message.accessPdu, [0x80, 0x39, 0x23, 0xC1, 0xFF, 4, 7, 9, 0, ...vector.bytes]);
        expect(message.akf, 0);
      });
    }
    test('subscription set encodes source and destination little endian', () {
      expect(ConfigMessage.heartbeatSubscriptionSet(source: 0x1234, destination: 0xC567, periodLog: 4).accessPdu, [
        0x80,
        0x3B,
        0x34,
        0x12,
        0x67,
        0xC5,
        4,
      ]);
    });
    test('disabled heartbeat states retain zero fields', () {
      expect(
        ConfigMessage.heartbeatPublicationSet(
          destination: 0,
          countLog: 0,
          periodLog: 0,
          ttl: 0,
          features: 0,
          netKeyIndex: 0,
        ).accessPdu,
        [0x80, 0x39, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      );
      expect(ConfigMessage.heartbeatSubscriptionSet(source: 0, destination: 0, periodLog: 0).accessPdu, [
        0x80,
        0x3B,
        0,
        0,
        0,
        0,
        0,
      ]);
    });
    test('publication status decodes independent peer vector', () {
      final publication =
          _parseStatus([0x06, 0, 0x23, 0xC1, 0xFF, 4, 7, 9, 0, 0x23, 1]) as ConfigHeartbeatPublicationStatusMessage;
      expect(publication.statusCode, 0);
      expect(publication.destination, 0xC123);
      expect(publication.countLog, 0xFF);
      expect(publication.periodLog, 4);
      expect(publication.ttl, 7);
      expect(publication.features, 9);
      expect(publication.netKeyIndex, 0x123);
    });
    test('subscription status decodes independent peer vector', () {
      final subscription =
          _parseStatus([0x80, 0x3C, 0, 0x34, 0x12, 0x67, 0xC5, 4, 5, 1, 3]) as ConfigHeartbeatSubscriptionStatusMessage;
      expect(subscription.statusCode, 0);
      expect(subscription.source, 0x1234);
      expect(subscription.destination, 0xC567);
      expect(subscription.periodLog, 4);
      expect(subscription.countLog, 5);
      expect(subscription.minHops, 1);
      expect(subscription.maxHops, 3);
    });
  });
}

StatusMessage _parseStatus(List<int> accessPdu) {
  final parsed = AccessMessage.parseFromPdu(accessPdu);
  final raw = ReceivedMessage()
    ..opcode = parsed.opcode
    ..parameters = parsed.parameters
    ..accessPdu = accessPdu;
  final result = AccessMessageHandler().handle(raw);
  return result!;
}
