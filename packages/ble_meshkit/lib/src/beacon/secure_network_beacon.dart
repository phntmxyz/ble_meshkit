import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';

/// Secure Network Beacon as defined in Bluetooth Mesh Profile Specification
///
/// Format (22 bytes total):
/// | Field              | Size     | Description                                    |
/// |--------------------|----------|------------------------------------------------|
/// | Beacon Type        | 1 byte   | 0x01 for Secure Network Beacon                 |
/// | Flags              | 1 byte   | Bit 0: Key Refresh, Bit 1: IV Update           |
/// | Network ID         | 8 bytes  | Derived from Network Key using k3 function     |
/// | IV Index           | 4 bytes  | Current IV Index of the network                |
/// | Authentication Val | 8 bytes  | CMAC-based authentication                      |
///
/// The beacon is used for:
/// - Network discovery
/// - IV Index updates
/// - Key refresh procedures
class SecureNetworkBeacon {
  /// Creates a beacon from its fields.
  ///
  /// Throws an [ArgumentError] if [networkId] is not 8 bytes, [ivIndex] not 4 bytes or [authenticationValue] not
  /// 8 bytes.
  SecureNetworkBeacon({
    required this.flags,
    required this.networkId,
    required this.ivIndex,
    required this.authenticationValue,
  }) {
    _validate();
  }

  /// Parse a Secure Network Beacon from received PDU data
  /// [pduData] should be the beacon payload (without the PDU type byte)
  factory SecureNetworkBeacon.fromPdu(List<int> pduData) {
    if (pduData.isEmpty) {
      throw Exception('Beacon PDU data is empty');
    }

    // First byte should be beacon type
    final beaconTypeValue = pduData[0];
    if (beaconTypeValue != beaconType) {
      throw Exception(
        'Invalid beacon type: expected 0x${beaconType.toRadixString(16)}, '
        'got 0x${beaconTypeValue.toRadixString(16)}',
      );
    }

    if (pduData.length != beaconLength) {
      throw Exception('Invalid beacon length: expected $beaconLength bytes, got ${pduData.length} bytes');
    }

    return SecureNetworkBeacon(
      flags: pduData[1],
      networkId: pduData.sublist(2, 10),
      ivIndex: pduData.sublist(10, 14),
      authenticationValue: pduData.sublist(14, 22),
    );
  }

  /// Create a Secure Network Beacon
  /// [networkKey] is the network key used to derive the Network ID and Beacon Key
  factory SecureNetworkBeacon.create({
    required List<int> networkKey,
    required List<int> ivIndex,
    required bool keyRefreshFlag,
    required bool ivUpdateFlag,
  }) {
    if (networkKey.length != 16) {
      throw ArgumentError('Network key must be 16 bytes');
    }
    if (ivIndex.length != 4) {
      throw ArgumentError('IV Index must be 4 bytes');
    }

    // Calculate Network ID using k3 function
    final networkId = CryptoFunctions.k3(networkKey);

    // Build flags byte
    int flags = 0x00;
    if (keyRefreshFlag) flags |= 0x01;
    if (ivUpdateFlag) flags |= 0x02;

    // Calculate authentication value
    final authenticationValue = _calculateAuthenticationValue(
      networkKey: networkKey,
      flags: flags,
      networkId: networkId,
      ivIndex: ivIndex,
    );

    return SecureNetworkBeacon(
      flags: flags,
      networkId: networkId,
      ivIndex: ivIndex,
      authenticationValue: authenticationValue,
    );
  }

  /// Beacon type byte of a Secure Network Beacon.
  static const int beaconType = 0x01;

  /// Length of a Secure Network Beacon payload in bytes, including the beacon type.
  static const int beaconLength = 22; // Total beacon payload length

  final _logger = meshLogger.child(name: 'SecureNetworkBeacon');

  /// Flags byte containing Key Refresh and IV Update flags
  late int flags;

  /// Network ID derived from Network Key (8 bytes)
  late List<int> networkId;

  /// Current IV Index (4 bytes)
  late List<int> ivIndex;

  /// Authentication value (8 bytes)
  late List<int> authenticationValue;

  /// Key Refresh Flag (bit 0 of flags)
  bool get keyRefreshFlag => (flags & 0x01) != 0;
  set keyRefreshFlag(bool value) {
    if (value) {
      flags |= 0x01;
    } else {
      flags &= ~0x01;
    }
  }

  /// IV Update Flag (bit 1 of flags)
  bool get ivUpdateFlag => (flags & 0x02) != 0;
  set ivUpdateFlag(bool value) {
    if (value) {
      flags |= 0x02;
    } else {
      flags &= ~0x02;
    }
  }

  /// Validate the beacon authentication using the network key
  /// Returns true if the authentication is valid
  bool authenticate(List<int> networkKey) {
    if (networkKey.length != 16) {
      _logger.warning('Invalid network key length: ${networkKey.length}');
      return false;
    }

    // Verify Network ID matches
    final expectedNetworkId = CryptoFunctions.k3(networkKey);
    if (!_listEquals(networkId, expectedNetworkId)) {
      _logger.warning(
        'Network ID mismatch: expected ${expectedNetworkId.toByteString()}, '
        'got ${networkId.toByteString()}',
      );
      return false;
    }

    // Calculate expected authentication value
    final expectedAuthValue = _calculateAuthenticationValue(
      networkKey: networkKey,
      flags: flags,
      networkId: networkId,
      ivIndex: ivIndex,
    );

    // Verify authentication value
    if (!_listEquals(authenticationValue, expectedAuthValue)) {
      _logger.warning('Authentication value mismatch');
      _logger.trace(
        'Expected authentication value ${expectedAuthValue.toByteString()}, got ${authenticationValue.toByteString()}',
      );
      return false;
    }

    return true;
  }

  /// Convert the beacon to a PDU format for transmission
  /// Returns the complete beacon payload including beacon type
  List<int> toPdu() {
    return [beaconType, flags, ...networkId, ...ivIndex, ...authenticationValue];
  }

  void _validate() {
    if (networkId.length != 8) {
      throw ArgumentError('Network ID must be 8 bytes, got ${networkId.length}');
    }
    if (ivIndex.length != 4) {
      throw ArgumentError('IV Index must be 4 bytes, got ${ivIndex.length}');
    }
    if (authenticationValue.length != 8) {
      throw ArgumentError('Authentication value must be 8 bytes, got ${authenticationValue.length}');
    }
  }

  /// Calculate the authentication value for a Secure Network Beacon
  ///
  /// Authentication Value = AES-CMAC_BeaconKey(Flags || Network ID || IV Index)[0..7]
  /// where BeaconKey is derived from NetworkKey using k1 function
  /// BeaconKey = k1(NetworkKey, salt, "id128" || 0x01)
  /// where salt = s1("nkbk")
  static List<int> _calculateAuthenticationValue({
    required List<int> networkKey,
    required int flags,
    required List<int> networkId,
    required List<int> ivIndex,
  }) {
    // Derive BeaconKey using k1 function
    // BeaconKey = k1(NetworkKey, salt, "id128" || 0x01)
    // where salt = s1("nkbk")
    final salt = CryptoFunctions.s1([0x6e, 0x6b, 0x62, 0x6b]); // "nkbk" in ASCII
    final beaconKey = CryptoFunctions.k1(networkKey, salt, [0x69, 0x64, 0x31, 0x32, 0x38, 0x01]);

    // Build the message to authenticate: Flags || Network ID || IV Index
    final message = [flags, ...networkId, ...ivIndex];

    // Calculate AES-CMAC and take first 8 bytes
    final cmac = CryptoFunctions.aesCmac(beaconKey, message);
    return cmac.sublist(0, 8);
  }

  bool _listEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() {
    return 'SecureNetworkBeacon('
        'flags: 0x${flags.toRadixString(16).padLeft(2, '0')}, '
        'keyRefresh: $keyRefreshFlag, '
        'ivUpdate: $ivUpdateFlag, '
        'networkId: ${networkId.toByteString()}, '
        'ivIndex: ${HexUtils.int32fromBytes(ivIndex)}, '
        'authValue: ${authenticationValue.toByteString()}'
        ')';
  }
}
