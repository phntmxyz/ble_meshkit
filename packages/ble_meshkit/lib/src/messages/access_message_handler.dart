import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/config_status_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/vendor_status_message.dart';
import 'package:ble_meshkit/src/models/sig_messages.dart';
import 'package:ble_meshkit/src/opcodes/config_message_opcodes.dart';
import 'package:ble_meshkit/src/opcodes/directed_forwarding_opcodes.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:chirp/chirp.dart';

/// Routes Access Messages to specialized status message classes.
/// Handler only parses the Access PDU header and dispatches by opcode.
class AccessMessageHandler {
  final _logger = meshLogger.child(name: 'AccessMessageHandler');

  /// Parses the Access PDU of [message] and returns the matching status message.
  ///
  /// Fills the opcode, parameters and company identifier of [message] as a side effect.
  /// Returns `null` if the PDU is empty, malformed or its opcode has no status message class.
  StatusMessage? handle(ReceivedMessage message) {
    final payload = message.accessPdu;
    if (payload == null || payload.isEmpty) {
      _logger.rx('Access PDU empty or null', level: ChirpLogLevel.warning);
      return null;
    }

    if (!_isValidPduLength(payload)) {
      // Warning is visible in release logs: dump only the opcode octet and length,
      // the payload is a decrypted access PDU and could carry secrets.
      _logger.rx(
        'Malformed access PDU – too short for its opcode format: first octet 0x${payload[0].toByteString()}, '
        'length ${payload.length}',
        level: ChirpLogLevel.warning,
      );
      _logger.rx('Malformed access PDU: ${payload.toByteString()}', level: ChirpLogLevel.trace);
      return null;
    }

    final parsed = AccessMessage.parseFromPdu(payload);
    message.opcode = parsed.opcode;
    message.parameters = parsed.parameters;
    message.companyIdentifier = parsed.companyIdentifier;

    // Vendor: 0b11xxxxxx header → high 2 bits 0xC0. We route anything with companyIdentifier set.
    if (message.companyIdentifier != null && (message.opcode ?? 0) >= 0xC00000) {
      return VendorAccessStatusMessage(message);
    }

    switch (message.opcode) {
      // ── Config ─────────────────────────────────────────────────────────────
      case ConfigMessageOpcodes.configAppkeyStatus:
        return ConfigAppKeyStatusMessage(message);
      case ConfigMessageOpcodes.configCompositionDataStatus:
        return ConfigCompositionDataStatusMessage(message);
      case ConfigMessageOpcodes.configModelAppStatus:
        return ConfigModelAppStatusMessage(message);
      case ConfigMessageOpcodes.configAppkeyList:
        return ConfigAppKeyListStatusMessage(message);
      case ConfigMessageOpcodes.configBeaconStatus:
        return ConfigBeaconStatusMessage(message);
      case ConfigMessageOpcodes.configDefaultTtlStatus:
        return ConfigDefaultTtlStatusMessage(message);
      case ConfigMessageOpcodes.configFriendStatus:
        return ConfigFriendStatusMessage(message);
      case ConfigMessageOpcodes.configGattProxyStatus:
        return ConfigGattProxyStatusMessage(message);
      case ConfigMessageOpcodes.configKeyRefreshPhaseStatus:
        return ConfigKeyRefreshPhaseStatusMessage(message);
      case ConfigMessageOpcodes.configModelPublicationStatus:
        return ConfigModelPublicationStatusMessage(message);
      case ConfigMessageOpcodes.configModelSubscriptionStatus:
        return ConfigModelSubscriptionStatusMessage(message);
      case ConfigMessageOpcodes.configNetworkTransmitStatus:
        return ConfigNetworkTransmitStatusMessage(message);
      case ConfigMessageOpcodes.configRelayStatus:
        return ConfigRelayStatusMessage(message);
      case ConfigMessageOpcodes.configSigModelSubscriptionList:
        return ConfigSigModelSubscriptionListMessage(message);
      case ConfigMessageOpcodes.configVendorModelSubscriptionList:
        return ConfigVendorModelSubscriptionListMessage(message);
      case ConfigMessageOpcodes.configLowPowerNodePollTimeoutStatus:
        return ConfigLowPowerNodePollTimeoutStatusMessage(message);
      case ConfigMessageOpcodes.configHeartbeatPublicationStatus:
        return ConfigHeartbeatPublicationStatusMessage(message);
      case ConfigMessageOpcodes.configHeartbeatSubscriptionStatus:
        return ConfigHeartbeatSubscriptionStatusMessage(message);
      case ConfigMessageOpcodes.configNetKeyStatus:
        return ConfigNetKeyStatusMessage(message);
      case ConfigMessageOpcodes.configNodeIdentityStatus:
        return ConfigNodeIdentityStatusMessage(message);
      case ConfigMessageOpcodes.configSigModelAppList:
        return ConfigSigModelAppListMessage(message);
      case ConfigMessageOpcodes.configVendorModelAppList:
        return ConfigVendorModelAppListMessage(message);
      case ConfigMessageOpcodes.configNodeResetStatus:
        return ConfigNodeResetStatusMessage(message);

      // ── SAR Configuration (Mesh 1.1) ───────────────────────────────────────
      case ConfigMessageOpcodes.sarTransmitterStatus:
        return SarTransmitterStatusMessage(message);

      // ── Directed Forwarding (Mesh 1.1) ─────────────────────────────────────
      case DirectedForwardingOpcodes.directedForwardingControlStatus:
        return DirectedForwardingControlStatusMessage(message);

      // ── Generic ────────────────────────────────────────────────────────────
      case SigMessageOpcodes.genericOnOffStatus:
        return GenericOnOffStatusMessage(message);
      case SigMessageOpcodes.genericLevelStatus:
        return GenericLevelStatusMessage(message);

      // ── Light Lightness ────────────────────────────────────────────────────
      case SigMessageOpcodes.lightLightnessStatus:
        return LightLightnessStatusMessage(message);

      // ── Light CTL ──────────────────────────────────────────────────────────
      case SigMessageOpcodes.lightCtlStatus:
        return LightCtlStatusMessage(message);
      case SigMessageOpcodes.lightCtlTemperatureStatus:
        return LightCtlTemperatureStatusMessage(message);

      // ── Light HSL ──────────────────────────────────────────────────────────
      case SigMessageOpcodes.lightHslStatus:
        return LightHslStatusMessage(message);

      default:
        _logger.rx('Unknown access message opcode: ${message.opcode?.toByteString()}', level: ChirpLogLevel.warning);
        return null;
    }
  }

  /// Returns false if [pdu] is too short to contain a valid opcode header.
  ///
  /// Called before [AccessMessage.parseFromPdu] so that its asserts are only
  /// reached with well-formed input (asserts = internal contract, not network guard).
  bool _isValidPduLength(List<int> pdu) {
    if (pdu.isEmpty) return false;
    final int first = pdu[0];
    if ((first & 0xC0) == 0xC0) return pdu.length >= 3; // 3-octet vendor opcode
    if ((first & 0xC0) == 0x80) return pdu.length >= 2; // 2-octet SIG opcode
    return true; // 1-octet opcode needs only 1 byte
  }
}
