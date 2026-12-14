import 'dart:math';

import 'package:ble_meshkit/src/provisioning/auth_value.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/unsupported_provisioning_method_exception.dart';

/// Authentication method a provisioner selects in the Provisioning Start PDU, with what it needs to get the AuthValue.
///
/// The subclasses are [NoOobAuthentication], [StaticOobAuthentication], [OutputOobAuthentication] and
/// [InputOobAuthentication].
sealed class ProvisioningAuthentication {
  const ProvisioningAuthentication();

  /// Largest Authentication Size of Output and Input OOB, sizes from 9 are reserved (MshPRT v1.1, tables 5.33, 5.35).
  static const int maxOobSize = 8;

  /// Value of the Authentication Method field of the Start PDU.
  AuthenticationOOBMethod get method;

  /// Value of the Authentication Action field of the Start PDU.
  int get actionValue;

  /// Value of the Authentication Size field of the Start PDU.
  int get size;

  /// Throws an [UnsupportedProvisioningMethodException] when the device with [capabilities] does not support this
  /// authentication.
  void checkSupportedBy(ProvisioningCapabilities capabilities);
}

/// Provisioning without OOB authentication, the AuthValue is all zeros.
///
/// A device that requires OOB authentication ([ProvisioningCapabilities.isOobAuthenticationRequired]) rejects it.
final class NoOobAuthentication extends ProvisioningAuthentication {
  /// Creates the No OOB authentication.
  const NoOobAuthentication();

  @override
  AuthenticationOOBMethod get method => AuthenticationOOBMethod.noOob;

  @override
  int get actionValue => 0;

  @override
  int get size => 0;

  @override
  void checkSupportedBy(ProvisioningCapabilities capabilities) {
    if (capabilities.isOobAuthenticationRequired) {
      throw UnsupportedProvisioningMethodException('The device only accepts OOB authenticated provisioning');
    }
  }
}

/// Authentication with a static OOB value that the provisioner knows from outside the mesh, such as a QR code.
final class StaticOobAuthentication extends ProvisioningAuthentication {
  /// Creates the authentication with the device's static OOB value [staticOob] of 1 to [maxStaticOobLength] bytes.
  ///
  /// The value is used as binary data (MshPRT v1.1, section 5.4.2.4.1): a shorter value is padded with zeros, a longer
  /// one is cut to the AuthValue length of the algorithm, 16 or 32 bytes.
  /// A static OOB value of the numeric or alphanumeric type is passed as [AuthValue.numeric] or the ASCII codes of its
  /// characters.
  /// Throws an [ArgumentError] when [staticOob] is empty or longer than [maxStaticOobLength] bytes.
  StaticOobAuthentication(List<int> staticOob) : staticOob = List.unmodifiable(staticOob) {
    if (staticOob.isEmpty || staticOob.length > maxStaticOobLength) {
      throw ArgumentError.value(staticOob.length, 'staticOob', 'must be 1 to $maxStaticOobLength bytes');
    }
  }

  /// Largest static OOB value in bytes (MshPRT v1.1, section 5.4.1.2).
  static const int maxStaticOobLength = 32;

  /// Static OOB value of the device.
  final List<int> staticOob;

  /// AuthValue of [staticOob] for the [algorithm].
  List<int> authValueFor(AlgorithmType algorithm) => AuthValue.binary(staticOob, length: algorithm.authValueLength);

  @override
  AuthenticationOOBMethod get method => AuthenticationOOBMethod.staticOob;

  @override
  int get actionValue => 0;

  @override
  int get size => 0;

  @override
  void checkSupportedBy(ProvisioningCapabilities capabilities) {
    if (!capabilities.staticOOBInformationAvailable) {
      throw UnsupportedProvisioningMethodException('The device has no static OOB information');
    }
  }
}

/// Authentication with a value the device outputs, for example by blinking or on a display, and the user enters at
/// the provisioner.
final class OutputOobAuthentication extends ProvisioningAuthentication {
  /// Creates the authentication with the [action] the device performs and the [size] of the value.
  ///
  /// [size] is the number of digits, or of characters for [OutputOOBAction.outputAlphaNumeric].
  /// [readValue] asks the user for the value once the public keys are exchanged and the device outputs it.
  OutputOobAuthentication({required this.action, required this.size, required this.readValue});

  /// Action the device performs to output the value.
  final OutputOOBAction action;

  /// Maximum number of digits or characters of the value.
  @override
  final int size;

  /// Returns the value the user read from the device.
  ///
  /// The value is a decimal number, for blinking, beeping and vibrating the count, or for
  /// [OutputOOBAction.outputAlphaNumeric] the characters as the device showed them.
  final Future<String> Function(OutputOOBAction action, int size) readValue;

  /// Whether the device outputs characters rather than a number.
  bool get isAlphanumeric => action == OutputOOBAction.outputAlphaNumeric;

  @override
  AuthenticationOOBMethod get method => AuthenticationOOBMethod.outputOob;

  @override
  int get actionValue => action.actionValue;

  @override
  void checkSupportedBy(ProvisioningCapabilities capabilities) {
    if (!capabilities.supportedOutputOOBActions.contains(action)) {
      throw UnsupportedProvisioningMethodException(
        'The device does not support the output OOB action ${action.description}',
      );
    }
    final maxSize = min(capabilities.outputOOBSize, ProvisioningAuthentication.maxOobSize);
    if (size < 1 || size > maxSize) {
      throw UnsupportedProvisioningMethodException('The size $size is not from 1 to $maxSize');
    }
  }

  /// Returns the AuthValue for the [algorithm] of the [value] the user entered.
  ///
  /// Throws a [FormatException] when [value] is empty, longer than [size], for an alphanumeric action not made of
  /// digits and uppercase letters, or for a numeric action not a decimal number.
  List<int> authValueOf(String value, AlgorithmType algorithm) {
    if (value.isEmpty || value.length > size) {
      throw FormatException('The output OOB value must have 1 to $size characters', value);
    }
    if (isAlphanumeric) {
      // The device outputs digits and uppercase letters only (MshPRT v1.1, section 5.4.2.4.3).
      if (!RegExp(r'^[0-9A-Z]+$').hasMatch(value)) {
        throw FormatException('The output OOB value must only contain digits and uppercase letters', value);
      }
      return AuthValue.alphanumeric(value, length: algorithm.authValueLength);
    }
    if (!RegExp(r'^[0-9]+$').hasMatch(value)) {
      throw FormatException('The output OOB value must be a decimal number', value);
    }
    return AuthValue.numeric(BigInt.parse(value), length: algorithm.authValueLength);
  }
}

/// Authentication with a value the provisioner generates and shows, and the user enters at the device, for example
/// by pushing a button that many times.
final class InputOobAuthentication extends ProvisioningAuthentication {
  /// Creates the authentication with the [action] the user performs at the device and the [size] of the value.
  ///
  /// [size] is the number of digits, or of characters for [InputOOBAction.inputAlphaNumeric].
  /// [showValue] receives the generated value to show to the user. The device answers with the Provisioning Input
  /// Complete PDU once the user entered it, the value can be hidden when the step after
  /// `ProvisioningStep.authenticate` begins or provisioning ends.
  InputOobAuthentication({required this.action, required this.size, required this.showValue});

  /// Action the user performs at the device to enter the value.
  final InputOOBAction action;

  /// Number of digits or characters of the value.
  @override
  final int size;

  /// Shows the generated value to the user.
  ///
  /// The value is a decimal number, for pushing and twisting the count, or for [InputOOBAction.inputAlphaNumeric]
  /// [size] characters of [AuthValue.alphanumericCharacters].
  final void Function(InputOOBAction action, String value) showValue;

  /// Whether the user enters characters rather than a number.
  bool get isAlphanumeric => action == InputOOBAction.inputAlphaNumeric;

  @override
  AuthenticationOOBMethod get method => AuthenticationOOBMethod.inputOob;

  @override
  int get actionValue => action.actionValue;

  @override
  void checkSupportedBy(ProvisioningCapabilities capabilities) {
    if (!capabilities.supportedInputOOBActions.contains(action)) {
      throw UnsupportedProvisioningMethodException(
        'The device does not support the input OOB action ${action.description}',
      );
    }
    final maxSize = min(capabilities.inputOOBSize, ProvisioningAuthentication.maxOobSize);
    if (size < 1 || size > maxSize) {
      throw UnsupportedProvisioningMethodException('The size $size is not from 1 to $maxSize');
    }
  }

  /// Generates a random value of [size] digits or characters for the user to enter at the device.
  String generateValue() {
    if (isAlphanumeric) {
      return AuthValue.randomAlphanumeric(size);
    }
    return AuthValue.randomNumeric(size).toString();
  }

  /// Returns the AuthValue for the [algorithm] of a [value] from [generateValue].
  List<int> authValueOf(String value, AlgorithmType algorithm) {
    if (isAlphanumeric) {
      return AuthValue.alphanumeric(value, length: algorithm.authValueLength);
    }
    return AuthValue.numeric(BigInt.parse(value), length: algorithm.authValueLength);
  }
}
