import 'dart:typed_data';

import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';

/// Class definition of an unprovisioned mesh node
class UnprovisionedMeshNode {
  /// Creates a node for the device with [deviceUuid].
  UnprovisionedMeshNode({required this.deviceUuid});

  /// UUID of the unprovisioned device.
  String deviceUuid;
  bool _isProvisioned = false;

  /// Whether the node has been configured after provisioning; `false` until then.
  bool isConfigured = false;

  /// Human-readable name of the node.
  String? nodeName;

  /// Public key of the provisioner (X and Y coordinates) sent during public key exchange.
  Uint8List? provisionerPublicKeyXY;

  /// Public key of the device (X and Y coordinates) received during public key exchange.
  Uint8List? provisioneePublicKeyXY;

  /// ECDH shared secret computed from the provisioner and device public keys.
  Uint8List? sharedECDHSecret;

  /// Random value the provisioner sent in its provisioning random PDU.
  Uint8List? provisionerRandom;

  /// Confirmation value received from the device.
  Uint8List? provisioneeConfirmation;

  /// Authentication value used for confirmation, derived from the authentication method in use.
  Uint8List? authenticationValue;

  /// Random value received from the device in its provisioning random PDU.
  Uint8List? provisioneeRandom;

  /// Network key sent to the device in the provisioning data.
  Uint8List? networkKey;

  /// Identity key of the node; not set by this package yet.
  Uint8List? identityKey;

  /// Index of the network key sent to the device in the provisioning data.
  int? keyIndex;

  /// Flags byte of the provisioning data, as a list: bit 0 is Key Refresh, bit 1 is IV Update.
  List<int>? flags;

  /// IV Index sent to the device in the provisioning data, 4 bytes.
  List<int>? ivIndex;

  /// Unicast address assigned to the primary element of the device.
  int? unicastAddress;

  /// Device key derived during provisioning.
  Uint8List? deviceKey;

  /// Default TTL for the node, 0 to 127. Defaults to 5.
  int ttl = 5;

  /// Raw Provisioning Invite PDU; not set by this package yet.
  Uint8List? provisioningInvitePdu;

  /// Raw Provisioning Capabilities PDU received from the device.
  Uint8List? provisioningCapabilitiesPdu;

  /// Raw Provisioning Start PDU sent to the device.
  Uint8List? provisioningStartPdu;

  /// Parsed capabilities the device reported, including its number of elements.
  ProvisioningCapabilities? provisioningCapabilities;

  /// Authentication method chosen in the Provisioning Start PDU.
  int? authMethodUsed;

  /// Authentication action chosen in the Provisioning Start PDU.
  int? authActionUsed;

  /// Value the user entered for input out-of-band authentication; not set by this package yet.
  Uint8List? inputAuthentication;

  /// Number of elements the device reported in its capabilities.
  int? numberOfElements;

  /// Time the provisioning data was sent, in milliseconds since the Unix epoch.
  int? timeStampInMillis;

  /// Whether provisioning of the node has completed, see [setAsProvisioned].
  bool get isProvisioned => _isProvisioned;

  /// Marks the node as provisioned.
  void setAsProvisioned() {
    _isProvisioned = true;
    if (networkKey != null) {
      // TODO: Calculate identity key using CryptoFunctions
      // _identityKey = CryptoFunctions.calculateIdentityKey(_networkKey!);
    }
  }
}
