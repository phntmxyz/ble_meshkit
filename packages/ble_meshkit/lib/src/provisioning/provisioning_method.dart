import 'dart:async';

import 'package:ble_meshkit/src/provisioning/provisioning_authentication.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/unsupported_provisioning_method_exception.dart';

/// Chooses the [ProvisioningMethod] for a device once its capabilities are known.
///
/// It may ask the user or look the device up, for example to get a static OOB value or an OOB public key.
typedef ProvisioningMethodSelector = FutureOr<ProvisioningMethod> Function(ProvisioningCapabilities capabilities);

/// How a provisioner provisions a device: its authentication and where the device's public key comes from.
class ProvisioningMethod {
  /// Creates a method with [authentication], No OOB by default.
  ///
  /// With [devicePublicKey] the public key of the device is taken from outside the mesh and the device sends none.
  /// The list is copied into an unmodifiable list. Throws an [ArgumentError] when it is not 64 bytes.
  ProvisioningMethod({this.authentication = const NoOobAuthentication(), List<int>? devicePublicKey})
    : devicePublicKey = devicePublicKey == null ? null : List.unmodifiable(devicePublicKey) {
    if (devicePublicKey != null && devicePublicKey.length != 64) {
      throw ArgumentError.value(devicePublicKey.length, 'devicePublicKey', 'must be 64 bytes');
    }
  }

  /// Authentication selected in the Provisioning Start PDU.
  final ProvisioningAuthentication authentication;

  /// Public key of the device from outside the mesh, 64 bytes, the X coordinate followed by the Y coordinate.
  ///
  /// `null` when the device sends its public key in a Provisioning Public Key PDU.
  final List<int>? devicePublicKey;

  /// Whether the device's public key comes from outside the mesh.
  bool get usesPublicKeyOob => devicePublicKey != null;

  /// Throws an [UnsupportedProvisioningMethodException] when the device with [capabilities] does not support this
  /// method.
  void checkSupportedBy(ProvisioningCapabilities capabilities) {
    if (!capabilities.supportedAlgorithmTypes.contains(AlgorithmType.fipsP256EllipticCurve)) {
      // A device that only accepts OOB authenticated provisioning clears this bit (MshPRT v1.1, section 5.4.1.2).
      throw UnsupportedProvisioningMethodException(
        'The device does not offer BTM_ECDH_P256_CMAC_AES128_AES_CCM, the only algorithm of this provisioner',
      );
    }
    if (usesPublicKeyOob) {
      if (!capabilities.isPublicKeyOobSupported) {
        throw UnsupportedProvisioningMethodException('The device does not offer its public key out of band');
      }
    }
    authentication.checkSupportedBy(capabilities);
  }
}
