import 'package:ble_meshkit/src/opcodes/transport_layer_opcodes.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';

/// Base class for messages that carry an Access PDU (CTL = 0).
///
/// Access messages are encrypted with an application key or, when [akf] is 0, with the device key.
abstract class AccessMessage extends Message {
  /// Sets the network PDU type, CTL = 0 and the default TTL of 7.
  AccessMessage() {
    // All access messages use network PDU type
    pduType = ProxyPduType.networkPdu;
    ctl = 0x00;
    ttl = 7;
  }

  /// Use device key for encryption if akf = 0 or application key otherwise
  late final int akf;

  /// Used to identify the application key generated using k4 function
  /// Will be set in the upper transport layer
  late final int aid;

  /// Virtual Address
  List<int>? labelUUID;

  /// Access PDU
  List<int>? accessPdu;

  /// Builds the Access PDU
  void build() {
    assert(opcode != null, 'Opcode must be set');
    assert(parameters != null, 'Parameters must be set');
    _verifyOpcode(opcode!, parameters!.length);

    accessPdu = [...opcode!.toBytes(), ...parameters!];
  }

  /// Parses a received Access PDU into opcode, parameters and optional company identifier
  /// Returns a record with parsed fields
  static ({int opcode, List<int> parameters, int? companyIdentifier}) parseFromPdu(List<int> accessPdu) {
    assert(accessPdu.isNotEmpty, 'Access PDU must not be empty');
    final int first = accessPdu[0];

    // 1-octet opcode: 0xxxxxxx (excluding 0x7F reserved)
    if ((first & 0x80) == 0x00) {
      final int opcode = first;
      final params = accessPdu.length > 1 ? accessPdu.sublist(1) : const <int>[];
      return (opcode: opcode, parameters: params, companyIdentifier: null);
    }

    // 2-octet opcode: 10xxxxxx xxxxxxxx
    if ((first & 0xC0) == 0x80) {
      assert(accessPdu.length >= 2, 'Access PDU too short for 2-octet opcode');
      final int opcode = (first << 8) | accessPdu[1];
      final params = accessPdu.length > 2 ? accessPdu.sublist(2) : const <int>[];
      return (opcode: opcode, parameters: params, companyIdentifier: null);
    }

    // 3-octet opcode: 11xxxxxx zzzzzzzz zzzzzzzz (Vendor-specific)
    assert(accessPdu.length >= 3, 'Access PDU too short for 3-octet opcode');
    final int opcode = (first << 16) | (accessPdu[1] << 8) | accessPdu[2];
    final params = accessPdu.length > 3 ? accessPdu.sublist(3) : const <int>[];
    final int companyId = (accessPdu[2] << 8) | accessPdu[1];
    return (opcode: opcode, parameters: params, companyIdentifier: companyId);
  }

  /// [opcode] is the opcode of the Access Message
  /// Opcode Format:
  /// | Opcode Format                | Description             |
  /// |------------------------------|-------------------------|
  /// | 0xxxxxxx (excluding 01111111)| 1-octet Opcodes         |
  /// | 01111111                     | Reserved for Future Use |
  /// | 10xxxxxx xxxxxxxx            | 2-octet Opcodes         |
  /// | 11xxxxxx zzzzzzzz zzzzzzzz   | 3-octet Opcodes         |
  ///
  /// [parameterLength] is the length of the parameters of the Access Message
  void _verifyOpcode(int opcode, int parameterLength) {
    final opcodeBytes = opcode.toBytes();
    final opcodeLength = opcodeBytes.length;

    assert(opcodeLength == 1 || opcodeLength == 2 || opcodeLength == 3, 'Opcode must be 1, 2 or 3 bytes');
    assert(opcodeBytes[0] & 0x7F != 0x7F, 'Opcode must not be reserved for future use');
    if (opcodeLength == 2) {
      assert(opcodeBytes[0] & 0x3FFF != 0x3FFF, 'Opcode must not be reserved for future use');
    }
    if (opcodeLength == 3) {
      assert(opcodeBytes[0] & 0x1FFFFFFF != 0x1FFFFFFF, 'Opcode must not be reserved for future use');
    }

    assert(parameterLength <= 380 - opcodeLength, 'Parameters must be at most 379 bytes');
  }
}

/// Transport Control Message
///
/// A Transport Control Message is a special type of mesh message used for network control and management.
/// Unlike Access Messages, Control Messages are encrypted using only the Network Key and do not use
/// Application or Device Keys.
///
/// Control Messages are identified by CTL=1 in the Network PDU and are used for:
/// - Segmentation acknowledgments
/// - Friend feature control
/// - Heartbeat messages
/// - Other network management functions
///
/// Control Messages have a simplified structure compared to Access Messages:
/// - No AKF/AID fields (always encrypted with Network Key)
/// - Smaller opcodes (1 byte)
/// - Limited parameter space
class ControlMessage extends Message {
  /// Creates a custom transport control message
  /// [pduType] is the PDU type of the transport control message
  /// [opcode] is the opcode of the transport control message
  /// [parameters] are the parameters of the transport control message
  ControlMessage({required int pduType, required int opcode, required List<int> parameters}) {
    ctl = 0x01;

    // Control messages are direct messages to the destination node
    ttl = 0;

    this.pduType = pduType;
    this.opcode = opcode;
    this.parameters = parameters;
  }

  /// Creates a block acknowledgment message
  factory ControlMessage.blockAcknowledgment(List<int> payload) {
    return ControlMessage(
      pduType: ProxyPduType.networkPdu,
      opcode: TransportLayerOpcodes.sarAckOpcode,
      parameters: payload,
    );
  }

  /// Opcode of the transport layer
  int? transportLayerOpCodes;

  /// Transport Control PDU
  List<int>? transportControlPdu;
}

/// Base class for all status messages.
/// Status messages are messages that are sent in response to a request and contain a status code or other information.
abstract class StatusMessage {
  /// Creates the status message and parses the parameters of [receivedMessage] through [parseStatusParameters].
  StatusMessage(this.receivedMessage) {
    parseStatusParameters();
  }

  /// The received message this status message was parsed from.
  final ReceivedMessage receivedMessage;

  /// Reads the fields of this status message from the parameters of [receivedMessage].
  ///
  /// Called from the constructor of [StatusMessage]. Fields stay unset when the parameters do not have the expected length.
  void parseStatusParameters();
}

/// A message received from the mesh, to be turned into a [StatusMessage] by a message handler.
class ReceivedMessage extends Message {
  /// Decrypted Access PDU, opcode followed by parameters.
  List<int>? accessPdu;

  /// Payload of a Transport Control PDU, for example a heartbeat or proxy configuration message.
  List<int>? transportControlPdu;

  /// Application Key Flag from the Lower Transport PDU: 0 means the device key was used, 1 an application key.
  int? akf;

  /// Application Key Identifier derived from the application key; 0 when the device key was used.
  int? aid;
}

/// Base class for all mesh messages.
///
/// This class defines the common properties and structure used by both Access Messages
/// and Control Messages in the Bluetooth Mesh protocol.
///
/// The message structure follows the layered approach of the mesh stack:
/// - Network Layer (encrypted with Network Key)
/// - Lower Transport Layer (handles segmentation)
/// - Upper Transport Layer (encrypted with Application/Device Key for Access Messages)
abstract class Message {
  /// Control field that identifies the message type:
  /// - 0: Access Message (encrypted with Application/Device Key)
  /// - 1: Control Message (encrypted with Network Key only)
  int? ctl;

  /// The encrypted Upper Transport PDU containing the message payload
  List<int>? upperTransportLayerPdu;

  /// Segmented Lower Transport PDUs if message requires segmentation
  List<List<int>>? lowerTransportLayerPdu;

  /// Final encrypted Network PDUs ready for transmission
  List<List<int>> networkLayerPdu = [];

  /// PDU type identifier used in segmentation
  int? pduType;

  /// Time To Live value that limits message propagation.
  ///
  /// Outgoing messages override this in their subclass constructor
  /// (`AccessMessage` = 7, `ControlMessage` = 0); this base default only
  /// applies to messages that set no TTL. Kept at the network default (7)
  /// rather than an arbitrarily high value so a missing override can never
  /// ship traffic that floods the mesh for dozens of hops.
  int ttl = 7;

  /// Source address of the sending node (2 bytes)
  List<int>? src;

  /// Destination address of the target node(s) (2 bytes)
  List<int>? dst;

  /// 24-bit sequence number that ensures message uniqueness
  List<int>? sequenceNumber;

  /// Device Key used to encrypt Configuration Messages
  List<int>? deviceKey;

  /// Application Key used to encrypt Application Messages
  List<int>? applicationKey;

  /// Network Key used for Network Layer encryption
  List<int>? networkKey;

  /// Encryption key derived from Network Key using k2 function
  List<int>? encryptionKey;

  /// Privacy key derived from Network Key using k2 function
  List<int>? privacyKey;

  /// Size of the TransMIC:
  /// - 0: 32-bit TransMIC
  /// - 1: 64-bit TransMIC (used for segmented messages)
  int? aszmic;

  /// Operation code that identifies the message type/purpose
  int? opcode;

  /// Message parameters/payload
  List<int>? parameters;

  /// Company identifier for vendor-specific model messages
  int? companyIdentifier;

  /// Current IV Index of the network
  List<int>? ivIndex;

  @override
  String toString() {
    return '$runtimeType(pduType: ${pduType?.toByteString()}, opcode: ${opcode?.toByteString()}, parameters: ${parameters?.toByteString()}, src: ${src?.toByteString()}, dst: ${dst?.toByteString()}, sequenceNumber: ${sequenceNumber?.toByteString()})';
  }
}

/// A custom access message for arbitrary opcodes and parameters
class CustomAccessMessage extends AccessMessage {
  /// Creates an access message with [opcode] and [parameters] and builds its Access PDU.
  ///
  /// Uses an application key (AKF = 1). The opcode must be valid for 1, 2 or 3 octets.
  CustomAccessMessage({required int opcode, required List<int> parameters}) {
    akf = 1;
    this.opcode = opcode;
    this.parameters = parameters;
    build();
  }

  /// Factory for vendor (custom) model opcodes (3-octet opcode)
  ///
  /// Encodes the opcode as:
  /// - Octet 0: 0b11xxxxxx | vendorOpcode(7-bit)
  /// - Octet 1: Company ID LSB
  /// - Octet 2: Company ID MSB
  /// [companyId] is the company ID
  /// [vendorOpcode] is the vendor opcode
  /// [parameters] is the parameters in hex format
  factory CustomAccessMessage.vendor({
    required int companyId,
    required int vendorOpcode,
    required List<int> parameters,
  }) {
    assert(companyId >= 0 && companyId <= 0xFFFF, 'Company ID must be 16-bit');
    assert(vendorOpcode >= 0 && vendorOpcode <= 0x3F, 'Vendor opcode must be 6-bit (0..0x3F)');

    // Build 3-octet vendor opcode: 0b11xxxxxx | Company ID (16-bit)
    final opcodeFirstOctet = 0xC0 | (vendorOpcode & 0x3F);
    final fullOpcode =
        (opcodeFirstOctet << 16) |
        ((companyId & 0xFF) << 8) | // Company ID LSB
        ((companyId >> 8) & 0xFF); // Company ID MSB

    return CustomAccessMessage(opcode: fullOpcode, parameters: parameters);
  }
}
