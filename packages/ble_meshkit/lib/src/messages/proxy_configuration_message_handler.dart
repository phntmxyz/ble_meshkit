import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_config_message.dart';
import 'package:ble_meshkit/src/opcodes/proxy_config_message_opcodes.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:chirp/chirp.dart';

/// Routes Proxy Configuration PDUs to lightweight parsed objects and logs details.
class ProxyConfigurationMessageHandler {
  final _logger = meshLogger.child(name: 'ProxyConfigurationMessageHandler');

  /// Returns the status message for the Proxy Configuration PDU in [message], or `null`.
  ///
  /// Sets the parameters of [message] from its transport control PDU. Returns `null` if the PDU is missing, the opcode
  /// is not a status message (set filter type, add or remove address, directed proxy control) or the opcode is unknown.
  StatusMessage? handle(ReceivedMessage message) {
    final payload = message.transportControlPdu;
    if (payload == null) {
      _logger.rx('Proxy config opcode missing', level: ChirpLogLevel.warning);
      return null;
    }

    message.parameters = payload;

    switch (message.opcode) {
      case ProxyConfigMessageOpcodes.filterStatus:
        return ProxyFilterStatusMessage(message);
      case ProxyConfigMessageOpcodes.directedProxyCapabilitiesStatus:
        return DirectedProxyCapabilitiesStatusMessage(message);
      case ProxyConfigMessageOpcodes.directedProxyControl:
      case ProxyConfigMessageOpcodes.addAddress:
      case ProxyConfigMessageOpcodes.removeAddress:
      case ProxyConfigMessageOpcodes.setFilterType:
        _logger.rx(
          'Proxy Config opcode=${message.opcode?.toByteString()} is no status message',
          level: ChirpLogLevel.info,
        );
        return null;
      default:
        _logger.rx(
          'Unknown proxy configuration opcode: ${message.opcode?.toByteString()}',
          level: ChirpLogLevel.warning,
        );
        return null;
    }
  }
}
