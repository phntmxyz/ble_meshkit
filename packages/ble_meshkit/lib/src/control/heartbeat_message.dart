import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/network_manager/node_feature.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';

/// A Heartbeat transport control message (opcode 0x0A) in parsed form.
///
/// The payload carries the initial TTL (7 bits) and the 16-bit features bit field of the sending node.
class HeartbeatMessage {
  /// Parses the payload of [controlMessage] and derives the hop count from [ttl].
  ///
  /// [ttl] is the TTL the heartbeat was received with, [src] and [dst] are the two address bytes of the Network PDU.
  /// A payload that is empty or shorter than three bytes yields zero for [initTtl] and the features.
  HeartbeatMessage({required ControlMessage controlMessage, int ttl = 0, List<int>? src, List<int>? dst}) {
    final transportControlPdu = controlMessage.transportControlPdu;
    final payload = transportControlPdu ?? const <int>[];

    // Extract initial TTL (lower 7 bits)
    initTtl = payload.isNotEmpty ? (payload[0] & 0x7F) : 0;

    // Extract features from next 2 bytes (big-endian per current implementation)
    final featuresInt = payload.length >= 3 ? ((payload[1] << 8) | payload[2]) : 0;

    // Compute hops = initTTL - currentTTL + 1, clamp to >= 0
    receivedTtl = ttl;
    int computedHops = initTtl - receivedTtl + 1;
    if (computedHops < 0) computedHops = 0;
    hops = computedHops;

    // Parse addresses
    sourceAddress = HexUtils.int16fromBytes(src ?? const <int>[]);
    destinationAddress = HexUtils.int16fromBytes(dst ?? const <int>[]);

    // Build features object
    nodeFeatures = NodeFeatures(feature: featuresInt);
  }

  /// Parses a ReceivedMessage (CTL=1, opcode=0x0A) into HeartbeatMessage
  factory HeartbeatMessage.parseFromReceived(ReceivedMessage message) {
    final payload = message.transportControlPdu;
    if (payload == null || payload.length < 3) {
      throw Exception('Heartbeat payload too short');
    }
    final control = ControlMessage(pduType: message.pduType ?? 0, opcode: message.opcode ?? 0, parameters: payload);
    final hb = HeartbeatMessage(controlMessage: control, ttl: message.ttl, src: message.src, dst: message.dst);
    return hb;
  }

  /// Initial TTL the sender put into the heartbeat (lower 7 bits of the first payload byte).
  late int initTtl;

  /// TTL the heartbeat was received with.
  late int receivedTtl;

  /// Number of hops the heartbeat travelled: [initTtl] - [receivedTtl] + 1, never below 0.
  late int hops;

  /// Unicast address of the node that sent the heartbeat.
  late int sourceAddress;

  /// Address the heartbeat was sent to.
  late int destinationAddress;

  /// Features of the sending node, decoded from the two feature bytes of the payload.
  late NodeFeatures nodeFeatures;

  @override
  String toString() {
    return 'HeartbeatMessage(initTtl: $initTtl, receivedTtl: $receivedTtl, hops: $hops, sourceAddress: 0x${sourceAddress.toByteString(4)}, destinationAddress: 0x${destinationAddress.toByteString(4)}, nodeFeatures: $nodeFeatures)';
  }
}
