import 'package:ble_meshkit/src/messages/access_message_handler.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/config_status_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/opcodes/directed_forwarding_opcodes.dart';
import 'package:flutter_test/flutter_test.dart';

/// Test vectors from Bluetooth Mesh Protocol Specification v1.1
/// Section 8.16.11 DIRECTED_CONTROL_GET
/// Section 8.16.12 DIRECTED_CONTROL_SET
/// Section 8.16.13 DIRECTED_CONTROL_STATUS
void main() {
  test('DirectedForwardingControlGet builds correct access PDU', () {
    final message = ConfigMessage.directedForwardingControlGet(netKeyIndex: 0x0123);

    // Spec: "Access message: 807b2301"
    expect(message.opcode, DirectedForwardingOpcodes.directedForwardingControlGet);
    expect(message.akf, 0);
    expect(message.accessPdu, [0x80, 0x7B, 0x23, 0x01]);
  });

  test('DirectedForwardingControlSet builds correct access PDU', () {
    final message = ConfigMessage.directedForwardingControlSet(
      netKeyIndex: 0x0123,
      directedForwarding: 0x01,
      directedRelay: 0x00,
      directedProxy: 0xFF,
      directedProxyUseDirectedDefault: 0xFF,
      directedFriend: 0x01,
    );

    // Spec: "Access message: 807c23010100ffff01"
    expect(message.opcode, DirectedForwardingOpcodes.directedForwardingControlSet);
    expect(message.akf, 0);
    expect(message.accessPdu, [0x80, 0x7C, 0x23, 0x01, 0x01, 0x00, 0xFF, 0xFF, 0x01]);
  });

  test('DirectedForwardingControlStatus parses spec example correctly', () {
    // Spec: "Access message: 807d0023010100020201"
    const accessPdu = [0x80, 0x7D, 0x00, 0x23, 0x01, 0x01, 0x00, 0x02, 0x02, 0x01];
    final parsed = AccessMessage.parseFromPdu(accessPdu);
    final raw = ReceivedMessage()
      ..opcode = parsed.opcode
      ..parameters = parsed.parameters
      ..accessPdu = accessPdu;

    final result = AccessMessageHandler().handle(raw);

    expect(result, isA<DirectedForwardingControlStatusMessage>());
    final status = result! as DirectedForwardingControlStatusMessage;
    expect(status.statusCode, 0x00);
    expect(status.netKeyIndex, 0x0123);
    expect(status.directedForwarding, 0x01);
    expect(status.directedRelay, 0x00);
    expect(status.directedProxy, 0x02);
    expect(status.directedProxyUseDirectedDefault, 0x02);
    expect(status.directedFriend, 0x01);
  });
}
