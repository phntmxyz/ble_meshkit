import 'package:ble_meshkit/ble_meshkit.dart';

/// Public identifiers derived by the production mesh cryptography helpers.
class MeshNetworkIdentity {
  const MeshNetworkIdentity._({required this.networkIdHex, required this.nid, required this.directedNid});

  /// Derives diagnostic identifiers without retaining the network key.
  factory MeshNetworkIdentity.fromNetworkKey(List<int> networkKey) {
    if (networkKey.length != 16 || networkKey.any((byte) => byte < 0 || byte > 0xff)) {
      throw ArgumentError('A network key must contain exactly 16 bytes.');
    }
    return MeshNetworkIdentity._(
      networkIdHex: HexUtils.toHex(CryptoFunctions.k3(networkKey)),
      nid: CryptoFunctions.k2(networkKey, [0x00]).first & 0x7f,
      directedNid: CryptoFunctions.directedSecurityMaterialFromNetworkKey(networkKey).nid.first & 0x7f,
    );
  }

  /// The public 64-bit identifier advertised by standard Network ID proxies.
  final String networkIdHex;

  /// The seven-bit identifier for fundamental network security credentials.
  final int nid;

  /// The seven-bit identifier for directed network security credentials.
  ///
  /// A matching NID alone does not authenticate an incoming packet.
  final int directedNid;
}
