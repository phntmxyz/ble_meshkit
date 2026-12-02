import 'package:ble_meshkit/src/messages/access_message_handler.dart';
import 'package:ble_meshkit/src/messages/config_status_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:flutter_test/flutter_test.dart';

/// Key index packing from Bluetooth Mesh Protocol Specification v1.1, Section 4.3.1.1.
void main() {
  StatusMessage? handle(List<int> accessPdu) {
    final parsed = AccessMessage.parseFromPdu(accessPdu);
    final raw = ReceivedMessage()
      ..opcode = parsed.opcode
      ..parameters = parsed.parameters
      ..accessPdu = accessPdu;
    return AccessMessageHandler().handle(raw);
  }

  test('SIG Model App List keeps a single AppKey index', () {
    final status = handle([0x80, 0x4C, 0x00, 0x02, 0x00, 0x00, 0x10, 0x01, 0x00]);

    expect(status, isA<ConfigSigModelAppListMessage>());
    expect((status! as ConfigSigModelAppListMessage).appKeyIndexes, [0x0001]);
  });

  test('SIG Model App List keeps the last of three AppKey indexes', () {
    final status = handle([0x80, 0x4C, 0x00, 0x02, 0x00, 0x00, 0x10, 0x56, 0x34, 0x12, 0x03, 0x00]);

    expect((status! as ConfigSigModelAppListMessage).appKeyIndexes, [0x0456, 0x0123, 0x0003]);
  });

  test('Vendor Model App List keeps a single AppKey index', () {
    final status = handle([0x80, 0x4E, 0x00, 0x02, 0x00, 0x0A, 0x00, 0x01, 0x00, 0x01, 0x00]);

    expect(status, isA<ConfigVendorModelAppListMessage>());
    expect((status! as ConfigVendorModelAppListMessage).appKeyIndexes, [0x0001]);
  });
}
