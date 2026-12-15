/// Thrown when a device does not support the selected provisioning method, for example an OOB action it does not
/// list in its capabilities.
///
/// The provisioner throws it before it sends the Provisioning Start PDU.
class UnsupportedProvisioningMethodException implements Exception {
  /// Creates the exception with the reason [message].
  UnsupportedProvisioningMethodException(this.message);

  /// Why the device does not support the method.
  final String message;

  @override
  String toString() => 'UnsupportedProvisioningMethodException: $message';
}
