import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_config_message.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/test_messages.dart';

void main() {
  group('Control Message', () {
    // replace with specific control message builders as soon as they are implemented
    test('should properly build control message', () {
      final message1 = ControlMessage(
        pduType: ProxyPduType.networkPdu,
        opcode: TestMessage01.opcode,
        parameters: [
          ...TestMessage01.criteria,
          ...TestMessage01.receiveDelay,
          ...TestMessage01.pollTimeout,
          ...TestMessage01.previousAddress,
          ...TestMessage01.numElements,
          ...TestMessage01.lpnCounter,
        ],
      );

      expect(message1.parameters?.toByteString(), TestMessage01.upperTransportPdu.toByteString());
      expect([...HexUtils.int8toBytes(TestMessage01.opcode), ...message1.parameters!], TestMessage01.lowerTransportPdu);
    });
  });

  group('Proxy Config Message', () {
    test('should properly build proxy config message', () {
      final message1 = ProxyConfigMessage.setFilterType(filterType: 0x00);
      expect(message1.build().toByteString(), TestMessageSetFilterType.transportPdu.toByteString());
      expect(message1.pduType, ProxyPduType.proxyConfiguration);
    });
  });
}
