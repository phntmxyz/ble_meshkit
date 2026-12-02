import 'package:ble_meshkit/src/models/sig_messages.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opcodes from the Bluetooth Assigned Numbers, Mesh Model Message Opcodes.
void main() {
  test('Scene Recall uses opcode 0x8242', () {
    final message = SceneRecallMessage.set(sceneNumber: 0x0102, transactionId: 0x07);

    expect(message.accessPdu, [0x82, 0x42, 0x02, 0x01, 0x07]);
  });

  test('Scene Recall Unacknowledged uses opcode 0x8243', () {
    final message = SceneRecallUnackMessage.set(sceneNumber: 0x0102, transactionId: 0x07);

    expect(message.accessPdu, [0x82, 0x43, 0x02, 0x01, 0x07]);
  });
}
