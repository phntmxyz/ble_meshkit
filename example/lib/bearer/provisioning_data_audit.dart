import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/network/mesh_network_identity.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:flutter/foundation.dart';

/// Checks the encrypted provisioning payload reported by successful native writes.
///
/// This observes the active session without changing its cryptographic state or
/// treating a successful local write as confirmation from the lamp.
class ProvisioningDataAudit {
  ProvisioningDataAudit({
    required List<int> expectedNetworkKey,
    required List<int> expectedIvIndex,
    required int expectedUnicastAddress,
    required MeshTrafficStore traffic,
    required String deviceId,
  }) : _expectedNetworkKey = List<int>.of(expectedNetworkKey),
       _expectedIvIndex = List<int>.of(expectedIvIndex),
       _expectedUnicastAddress = expectedUnicastAddress,
       _traffic = traffic,
       _deviceId = deviceId;

  final List<int> _expectedNetworkKey;
  final List<int> _expectedIvIndex;
  final int _expectedUnicastAddress;
  final MeshTrafficStore _traffic;
  final String _deviceId;
  final SARHelper _sar = SARHelper();
  bool _dataSeen = false;
  bool _dataVerified = false;

  /// Whether a complete Provisioning Data PDU was observed, even if invalid.
  bool get dataSeen => _dataSeen;

  /// Whether its authenticated payload matches the expected key, IV and address.
  bool get dataVerified => _dataVerified;

  /// Observes a successful write to this attempt's PB-GATT Data In characteristic.
  void observeWrite(List<int> value) {
    if (value.isEmpty || (value.first & 0x3f) != 0x03) {
      return;
    }
    try {
      final pdu = _sar.processPduSegment(0x03, value);
      if (pdu == null || pdu.isEmpty || pdu.first != 0x07) {
        return;
      }
      _dataSeen = true;
      _dataVerified = false;
      if (pdu.length != 34) {
        _reportFailure('invalid Provisioning Data length');
        return;
      }
      final plaintext = ECDHHelper.instance().decryptData(pdu.sublist(1));
      if (plaintext.length != 25) {
        _reportFailure('invalid authenticated payload length');
        return;
      }
      final networkKey = plaintext.sublist(0, 16);
      final keyIndex = (plaintext[16] << 8) | plaintext[17];
      final flags = plaintext[18];
      final ivIndex = plaintext.sublist(19, 23);
      final address = (plaintext[23] << 8) | plaintext[24];
      final identity = MeshNetworkIdentity.fromNetworkKey(networkKey);
      final expectedIdentity = MeshNetworkIdentity.fromNetworkKey(_expectedNetworkKey);
      final keyMatches = listEquals(networkKey, _expectedNetworkKey);
      final ivMatches = listEquals(ivIndex, _expectedIvIndex);
      final addressMatches = address == _expectedUnicastAddress;
      _dataVerified = keyMatches && ivMatches && addressMatches;
      _traffic.add(
        'NETWORK',
        'PB-GATT data audit for $_deviceId: authenticated local write; '
            'Network ID ${identity.networkIdHex}; managed NID ${_hex(identity.nid, 2)}; '
            'key index ${_hex(keyIndex, 4)}; flags ${_hex(flags, 2)}; '
            'IV Index ${HexUtils.toHex(ivIndex)}; address ${_hex(address, 4)}; '
            'expected Network ID ${expectedIdentity.networkIdHex}; '
            'NetKey ${_result(keyMatches)}; IV Index ${_result(ivMatches)}; address ${_result(addressMatches)}',
        isError: !_dataVerified,
      );
    } catch (_) {
      // Crypto exceptions can contain sensitive input. Keep this observer inert
      // and report only a fixed diagnostic, without exception text or plaintext.
      _dataVerified = false;
      _sar.clearAllReassembly();
      _reportFailure('could not authenticate or decode the local write');
    }
  }

  /// Releases any incomplete SAR payload when this attempt ends.
  void clear() {
    _sar.clearAllReassembly();
  }

  void _reportFailure(String reason) {
    _traffic.add('NETWORK', 'PB-GATT data audit for $_deviceId: FAILED; $reason', isError: true);
  }

  static String _result(bool matches) => matches ? 'MATCH' : 'MISMATCH';

  static String _hex(int value, int width) => '0x${value.toRadixString(16).padLeft(width, '0')}';
}
