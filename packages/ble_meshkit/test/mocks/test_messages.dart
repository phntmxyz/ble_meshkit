import 'package:ble_meshkit/src/utils/hex_utils.dart';

/// Company identifier of the specification sample data, used for vendor messages in tests
const testCompanyId = 0x000A;

/// 8.3 Mesh message sample data Page 668

/// This file contains test vectors for Bluetooth Mesh messages based on examples from the specification.
/// The test vectors include the full message flow from Access/Control layer down to Network layer,
/// showing the transformation of the message at each layer.
class TestKeys {
  /// Application key used for encrypting application data
  static final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');

  /// Network key used for network layer encryption
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');

  /// Device key for node 0x1201 used for device-specific encryption
  static final devKey = HexUtils.fromHex('9d6dd0e96eb25dc19a40ed9914f8f03f');
}

/// TestMessage01 shows an example of a Friend Request message sent by a new Low Power Node (LPN)
/// attempting to establish a friendship with a Friend node. The LPN sends this request to the
/// all-friends group address (0xFFFC) with TTL=0 to find potential Friend nodes within direct
/// radio range. The message includes the LPN's friendship criteria and capabilities.
class TestMessage01 {
  // Transport Control message
  static const opcode = 0x03; // Friend Request
  static final criteria = HexUtils.fromHex('4b');
  static final receiveDelay = HexUtils.fromHex('50');
  static final pollTimeout = HexUtils.fromHex('057e40');
  static final previousAddress = HexUtils.fromHex('0000');
  static final numElements = HexUtils.fromHex('01');
  static final lpnCounter = HexUtils.fromHex('0000');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('000001');
  static final src = HexUtils.fromHex('1201');
  static final dst = HexUtils.fromHex('fffd');
  static final upperTransportPdu = HexUtils.fromHex('4b50057e400000010000');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('03');
  static final lowerTransportPdu = HexUtils.fromHex('034b50057e400000010000');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('00800000011201000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('b5e5bfdacbaf6cb7fb6bff871f');
  static final netMic = HexUtils.fromHex('035444ce83a670df');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('000000000012345678b5e5bfdacbaf6c');
  static final pecb = HexUtils.fromHex('6ca487507564');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800000011201');
  static final networkPdu = HexUtils.fromHex('68eca487516765b5e5bfdacbaf6cb7fb6bff871f035444ce83a670df');
}

/// TestMessage02 shows an example of a Friend Offer message sent in response to a Friend Request.
/// A node that supports the Friend feature responds with this message containing its friendship
/// capabilities and parameters.
class TestMessage02 {
  // Transport Control message
  static const opcode = 0x04; // Friend Offer
  static final receiveWindow = HexUtils.fromHex('32');
  static final queueSize = HexUtils.fromHex('03');
  static final subListSize = HexUtils.fromHex('08');
  static final rssi = HexUtils.fromHex('ba'); // -70 dBm
  static final friendCounter = HexUtils.fromHex('072f');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('014820');
  static final src = HexUtils.fromHex('2345');
  static final dst = HexUtils.fromHex('1201');
  static final upperTransportPdu = HexUtils.fromHex('320308ba072f');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('04');
  static final lowerTransportPdu = HexUtils.fromHex('04320308ba072f');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('00800148202345000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('79d7dbc0c9b4d43eeb');
  static final netMic = HexUtils.fromHex('ec129d20a620d01e');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('00000000001234567879d7dbc0c9b4d4');
  static final pecb = HexUtils.fromHex('54c96e094e3c');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800148202345');
  static final networkPdu = HexUtils.fromHex('68d4c826296d7979d7dbc0c9b4d43eebec129d20a620d01e');
}

/// TestMessage03 shows another example of a Friend Offer message from a different Friend node.
/// This offer has less favorable parameters (smaller queue size and worse RSSI) compared to TestMessage02.
class TestMessage03 {
  // Transport Control message
  static const opcode = 0x04; // Friend Offer
  static final receiveWindow = HexUtils.fromHex('fa');
  static final queueSize = HexUtils.fromHex('02');
  static final subListSize = HexUtils.fromHex('05');
  static final rssi = HexUtils.fromHex('a6'); // -90 dBm
  static final friendCounter = HexUtils.fromHex('000a');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('2b3832');
  static final src = HexUtils.fromHex('2fe3');
  static final dst = HexUtils.fromHex('1201');
  static final upperTransportPdu = HexUtils.fromHex('fa0205a6000a');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('04');
  static final lowerTransportPdu = HexUtils.fromHex('04fa0205a6000a');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('00802b38322fe3000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('53273086b8c5ee00bd');
  static final netMic = HexUtils.fromHex('d9cfcc62a2ddf572');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('00000000001234567853273086b8c5ee');
  static final pecb = HexUtils.fromHex('5a2d13fb4211');
  static final ctlTtlSeqSrc = HexUtils.fromHex('802b38322fe3');
  static final networkPdu = HexUtils.fromHex('68da062bc96df253273086b8c5ee00bdd9cfcc62a2ddf572');
}

/// TestMessage04 shows a Friend Poll message sent by the LPN to confirm friendship with
/// one of the Friend nodes that responded with a Friend Offer.
class TestMessage04 {
  // Transport Control message
  static const opcode = 0x01; // Friend Poll
  static final fsn = HexUtils.fromHex('0');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('000002');
  static final src = HexUtils.fromHex('1201');
  static final dst = HexUtils.fromHex('2345');
  static final upperTransportPdu = HexUtils.fromHex('00');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('01');
  static final lowerTransportPdu = HexUtils.fromHex('0100');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final lpnAddress = HexUtils.fromHex('1201');
  static final friendAddress = HexUtils.fromHex('2345');
  static final lpnCounter = HexUtils.fromHex('0000');
  static final friendCounter = HexUtils.fromHex('072f');
  static final encryptionKey = HexUtils.fromHex('be635105434859f484fc798e043ce40e');
  static final privacyKey = HexUtils.fromHex('5d396d4b54d3cbafe943e051fe9a4eb8');
  static final networkNonce = HexUtils.fromHex('00800000021201000012345678');
  static const nid = 0x5e;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('b0e5d0ad');
  static final netMic = HexUtils.fromHex('970d579a4e88051c');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('000000000012345678b0e5d0ad970d57');
  static final pecb = HexUtils.fromHex('04eba0902a0e');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800000021201');
  static final networkPdu = HexUtils.fromHex('5e84eba092380fb0e5d0ad970d579a4e88051c');
}

/// TestMessage05 shows a Friend Update message sent by the Friend node to confirm the friendship
/// establishment. After this message, the friendship is established between the two nodes.
class TestMessage05 {
  // Transport Control message
  static const opcode = 0x02; // Friend Update
  static final flags = HexUtils.fromHex('00');
  static final ivIndexMsg = HexUtils.fromHex('12345678');
  static final md = HexUtils.fromHex('00');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('014834');
  static final src = HexUtils.fromHex('2345');
  static final dst = HexUtils.fromHex('1201');
  static final upperTransportPdu = HexUtils.fromHex('001234567800');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('02');
  static final lowerTransportPdu = HexUtils.fromHex('02001234567800');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final lpnAddress = HexUtils.fromHex('1201');
  static final friendAddress = HexUtils.fromHex('2345');
  static final lpnCounter = HexUtils.fromHex('0000');
  static final friendCounter = HexUtils.fromHex('072f');
  static final encryptionKey = HexUtils.fromHex('be635105434859f484fc798e043ce40e');
  static final privacyKey = HexUtils.fromHex('5d396d4b54d3cbafe943e051fe9a4eb8');
  static final networkNonce = HexUtils.fromHex('00800148342345000012345678');
  static const nid = 0x5e;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('5c39da1792b1fee9ec');
  static final netMic = HexUtils.fromHex('74b786c56d3a9dee');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('0000000000123456785c39da1792b1fe');
  static final pecb = HexUtils.fromHex('2fd7bd08609e');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800148342345');
  static final networkPdu = HexUtils.fromHex('5eafd6f53c43db5c39da1792b1fee9ec74b786c56d3a9dee');
}

/// TestMessage06 shows a Config AppKey Add message sent by a Configuration Client to a Low Power node.
/// This message demonstrates segmentation of a larger PDU into multiple network segments.
/// The message adds AppKey with index 123 linked to NetKey with index 456.
class TestMessage06 {
  // Access message
  static const opcode = 0x00; // Config AppKey Add
  static const appKeyIndex = 0x123; // 12 Bit
  static const netKeyIndex = 0x0456; // 12 Bit
  static final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
  static final accessMessage = HexUtils.fromHex('0056341263964771734fbd76e3b40519d1d94a48');

  // Upper Transport Access PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final devKey = HexUtils.fromHex('9d6dd0e96eb25dc19a40ed9914f8f03f');
  static final ttl = HexUtils.fromHex('04');
  static final seq = HexUtils.fromHex('3129ab');
  static final src = HexUtils.fromHex('0003');
  static final dst = HexUtils.fromHex('1201');
  static final applicationNonce = HexUtils.fromHex('02003129ab0003120112345678');
  static final encAccessMessage = HexUtils.fromHex('ee9dddfd2169326d23f3afdfcfdc18c52fdef772');
  static final transMic = HexUtils.fromHex('e0e17308');
  static final upperTransportPdu = HexUtils.fromHex('ee9dddfd2169326d23f3afdfcfdc18c52fdef772e0e17308');
  static final segment0 = HexUtils.fromHex('ee9dddfd2169326d23f3afdf');
  static final segment1 = HexUtils.fromHex('cfdc18c52fdef772e0e17308');

  // Lower Transport Segmented Access PDU - Segment 0
  static const ctl0 = 0x00;
  static const seg0 = 0x01;
  static const akf = 0x00;
  static const aid = 0x00;
  static const szmic = 0x00;
  static final seqZero = HexUtils.fromHex('9ab');
  static final segO0 = HexUtils.fromHex('00');
  static final segN = HexUtils.fromHex('01');
  static final header0 = HexUtils.fromHex('8026ac01');
  static final lowerTransportPdu0 = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');

  // Network PDU
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');

  // Network PDU - Segment 0
  static final networkNonce0 = HexUtils.fromHex('00043129ab0003000012345678');
  static const nid = 0x68;
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final encDstAndTransportPdu0 = HexUtils.fromHex('0afba8c63d4e686364979deaf4fd40961145');
  static final netMic0 = HexUtils.fromHex('939cda0e');

  // Obfuscation - Segment 0
  static final privacyPlaintext0 = HexUtils.fromHex('0000000000123456780afba8c63d4e68');
  static final pecb0 = HexUtils.fromHex('ce84ec9f8a20');
  static final ctlTtlSeqSrc0 = HexUtils.fromHex('043129ab0003');
  static final networkPdu0 = HexUtils.fromHex('68cab5c5348a230afba8c63d4e686364979deaf4fd40961145939cda0e');
  static final fullPdu0 = HexUtils.fromHex('0068cab5c5348a230afba8c63d4e686364979deaf4fd40961145939cda0e');

  // Lower Transport Segmented Access PDU - Segment 1
  static const ctl1 = 0x00;
  static final seq1 = HexUtils.fromHex('3129ac');
  static final segO1 = HexUtils.fromHex('01');
  static final header1 = HexUtils.fromHex('8026ac21');
  static final lowerTransportPdu1 = HexUtils.fromHex('8026ac21cfdc18c52fdef772e0e17308');

  // Network PDU - Segment 1
  static final networkNonce1 = HexUtils.fromHex('00043129ac0003000012345678');
  static final encDstAndTransportPdu1 = HexUtils.fromHex('6cae0c032bf0746f44f1b8cc8ce5edc57e55');
  static final netMic1 = HexUtils.fromHex('beed49c0');

  // Obfuscation - Segment 1
  static final privacyPlaintext1 = HexUtils.fromHex('0000000000123456786cae0c032bf074');
  static final pecb1 = HexUtils.fromHex('12249c714a87');
  static final ctlTtlSeqSrc1 = HexUtils.fromHex('043129ac0003');
  static final networkPdu1 = HexUtils.fromHex('681615b5dd4a846cae0c032bf0746f44f1b8cc8ce5edc57e55beed49c0');
  static final fullPdu1 = HexUtils.fromHex('00681615b5dd4a846cae0c032bf0746f44f1b8cc8ce5edc57e55beed49c0');
}

/// TestMessage07 shows an example of a Segment Acknowledgment message sent by a friend node
/// acknowledging receipt of only one segment from a segmented message.
class TestMessage07 {
  // Transport Control message
  static const opcode = 0x00; // Segment Acknowledgment
  static const obo = 0x01;
  static final seqZero = HexUtils.fromHex('09ab');
  static final blockAck = HexUtils.fromHex('00000002');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('0b');
  static final seq = HexUtils.fromHex('014835');
  static final src = HexUtils.fromHex('2345');
  static final dst = HexUtils.fromHex('0003');
  static final upperTransportPdu = HexUtils.fromHex('a6ac00000002');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('00');
  static final lowerTransportPdu = HexUtils.fromHex('00a6ac00000002');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('008b0148352345000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('8b');
  static final encDstAndTransportPdu = HexUtils.fromHex('0d0d730f94d7f3509d');
  static final netMic = HexUtils.fromHex('f987bb417eb7c05f');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('0000000000123456780d0d730f94d7f3');
  static final pecb = HexUtils.fromHex('6f77fd62bfdd');
  static final ctlTtlSeqSrc = HexUtils.fromHex('8b0148352345');
  static final networkPdu = HexUtils.fromHex('68e476b5579c980d0d730f94d7f3509df987bb417eb7c05f');
}

/// TestMessage08 shows an example of a Configuration Client retransmitting an unacknowledged segment
/// after receiving a segment acknowledgment.
class TestMessage08 {
  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('00043129ad0003000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('04');
  static final seq = HexUtils.fromHex('3129ad');
  static final src = HexUtils.fromHex('0003');
  static final dst = HexUtils.fromHex('1201');
  static final transportPdu = HexUtils.fromHex('8026ac01ee9dddfd2169326d23f3afdf');
  static final encDstAndTransportPdu = HexUtils.fromHex('0e2f91add6f06e66006844cec97f973105ae');
  static final netMic = HexUtils.fromHex('2534f958');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('0000000000123456780e2f91add6f06e');
  static final pecb = HexUtils.fromHex('499b4bcac2cc');
  static final ctlTtlSeqSrc = HexUtils.fromHex('043129ad0003');
  static final networkPdu = HexUtils.fromHex('684daa6267c2cf0e2f91add6f06e66006844cec97f973105ae2534f958');
}

/// TestMessage09 shows an example of a Friend node sending a segment acknowledgment after receiving
/// the last segment of a message.
class TestMessage09 {
  // Transport Control message
  static const opcode = 0x00; // Segment Acknowledgment
  static const obo = 0x01;
  static final seqZero = HexUtils.fromHex('09ab');
  static final blockAck = HexUtils.fromHex('00000003');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('0b');
  static final seq = HexUtils.fromHex('014836');
  static final src = HexUtils.fromHex('2345');
  static final dst = HexUtils.fromHex('0003');
  static final upperTransportPdu = HexUtils.fromHex('a6ac00000003');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('00');
  static final lowerTransportPdu = HexUtils.fromHex('00a6ac00000003');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final encryptionKey = HexUtils.fromHex('0953fa93e7caac9638f58820220a398e');
  static final privacyKey = HexUtils.fromHex('8b84eedec100067d670971dd2aa700cf');
  static final networkNonce = HexUtils.fromHex('008b0148362345000012345678');
  static const nid = 0x68;
  static final ctlTtl = HexUtils.fromHex('8b');
  static final encDstAndTransportPdu = HexUtils.fromHex('d85d806bbed248614f');
  static final netMic = HexUtils.fromHex('938067b0d983bb7b');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('000000000012345678d85d806bbed248');
  static final pecb = HexUtils.fromHex('25c52fdb6a44');
  static final ctlTtlSeqSrc = HexUtils.fromHex('8b0148362345');
  static final networkPdu = HexUtils.fromHex('68aec467ed4901d85d806bbed248614f938067b0d983bb7b');
}

/// TestMessage10 shows a Friend Poll message sent by the LPN to check for stored messages.
/// The FSN bit is set to 1, indicating this is a subsequent poll after establishing friendship.
class TestMessage10 {
  // Transport Control message
  static const opcode = 0x01; // Friend Poll
  static final fsn = HexUtils.fromHex('1');

  // Upper Transport Control PDU
  static final ttl = HexUtils.fromHex('00');
  static final seq = HexUtils.fromHex('000003');
  static final src = HexUtils.fromHex('1201');
  static final dst = HexUtils.fromHex('2345');
  static final upperTransportPdu = HexUtils.fromHex('01');

  // Lower Transport Unsegmented Control PDU
  static const ctl = 0x01;
  static const seg = 0x00;
  static final lowerTransportHeader = HexUtils.fromHex('01');
  static final lowerTransportPdu = HexUtils.fromHex('0101');

  // Network PDU
  static final ivIndex = HexUtils.fromHex('12345678');
  static final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  static final lpnAddress = HexUtils.fromHex('1201');
  static final friendAddress = HexUtils.fromHex('2345');
  static final lpnCounter = HexUtils.fromHex('0000');
  static final friendCounter = HexUtils.fromHex('072f');
  static final encryptionKey = HexUtils.fromHex('be635105434859f484fc798e043ce40e');
  static final privacyKey = HexUtils.fromHex('5d396d4b54d3cbafe943e051fe9a4eb8');
  static final networkNonce = HexUtils.fromHex('00800000031201000012345678');
  static const nid = 0x5e;
  static final ctlTtl = HexUtils.fromHex('80');
  static final encDstAndTransportPdu = HexUtils.fromHex('7777ed35');
  static final netMic = HexUtils.fromHex('5afaf66d899c1e3d');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('0000000000123456787777ed355afaf6');
  static final pecb = HexUtils.fromHex('fb78656b679e');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800000031201');
  static final networkPdu = HexUtils.fromHex('5e7b786568759f7777ed355afaf66d899c1e3d');
}

/// TestMessageSetFilterType shows a Proxy Config Set Filter Type message to configure
/// Proxy to use accept list filtering, as described in the Bluetooth SIG Mesh Profile Specification (Page 715).
class TestMessageSetFilterType {
  // Transport Control message and Proxy Filter Packet
  static const ctl = 0x01;
  static final proxyFilterPkt = HexUtils.fromHex('0000');

  // Keys and parameters
  static final netKey = HexUtils.fromHex('d1aafb2a1a3c281cbdb0e960edfad852');
  static const nid = 0x10;
  static final encryptionKey = HexUtils.fromHex('3a4fe84a6cc2c6a766ea93f1084d4039');
  static final privacyKey = HexUtils.fromHex('f695fcce709ccface4d8b7a1e6e39d25');
  static final ivIndex = HexUtils.fromHex('12345678');

  // Proxy nonce
  static final proxyNonce = HexUtils.fromHex('03000000010001000012345678');

  // Network parameters
  static final iviNid = HexUtils.fromHex('10');
  static final ctlTtl = HexUtils.fromHex('80');
  static final seq = HexUtils.fromHex('000001');
  static final src = HexUtils.fromHex('0001');
  static final dst = HexUtils.fromHex('0000');
  static final transportPdu = HexUtils.fromHex('0000');
  static const netMicSize = 8; // 64 bits / 8 = 8 bytes

  // Encryption result (EncDST || EncTransportPDU)
  static final encDstAndTransportPdu = HexUtils.fromHex('8b8c2851');
  static final netMic = HexUtils.fromHex('2e792d3711f4b526');

  // Obfuscation
  static final privacyPlaintext = HexUtils.fromHex('0000000000123456788b8c28512e792d');
  static final pecb = HexUtils.fromHex('b86bd60ffbba6ca41e7109226f247a16');
  static final ctlTtlSeqSrc = HexUtils.fromHex('800000010001');
  static final proxyMessage = HexUtils.fromHex('10386bd60efbbb8b8c28512e792d3711f4b526');
  static final proxyPdu = HexUtils.fromHex('0210386bd60efbbb8b8c28512e792d3711f4b526');

  // For completeness, parameters field as expected for code tests
  static final parameters = proxyFilterPkt;
}
