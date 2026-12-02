import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:flutter/foundation.dart';

/// Status message of a vendor model, identified by a 3-octet opcode.
///
/// It does not interpret the payload, which is vendor specific.
class VendorAccessStatusMessage extends StatusMessage {
  /// Wraps a received vendor Access Message and extracts company ID, vendor opcode and payload.
  VendorAccessStatusMessage(super.receivedMessage);

  @visibleForTesting
  /// Builds a status message from its parts without a received PDU.
  ///
  /// [vendorOpcode] is truncated to 6 bits. Only meant for tests.
  factory VendorAccessStatusMessage.fromParameters({
    required int companyId,
    required int vendorOpcode,
    List<int> payload = const <int>[],
  }) {
    final opcodeWithTag = (vendorOpcode & 0x3F) << 16; // Ensure vendorOpcode is 6 bits and shift to correct position
    final receivedMessage = ReceivedMessage();
    receivedMessage.companyIdentifier = companyId;
    receivedMessage.opcode = opcodeWithTag;
    receivedMessage.parameters = payload;
    return VendorAccessStatusMessage(receivedMessage);
  }

  /// Company identifier of the vendor, set by [parseStatusParameters].
  int? companyId;

  /// 6-bit vendor opcode taken from the first opcode octet, set by [parseStatusParameters].
  int? vendorOpcode;

  /// Vendor specific parameters of the message, empty if the message carried none.
  List<int> payload = const <int>[];

  @override
  @mustCallSuper
  void parseStatusParameters() {
    companyId = receivedMessage.companyIdentifier;
    vendorOpcode = (receivedMessage.opcode! >> 16) & 0x3F;
    payload = receivedMessage.parameters ?? const <int>[];
  }

  @override
  String toString() {
    return 'VendorAccessStatusMessage(companyId: 0x${companyId?.toByteString()}, vendorOpcode: 0x${vendorOpcode?.toByteString()}, payloadLen: ${payload.length})';
  }
}
