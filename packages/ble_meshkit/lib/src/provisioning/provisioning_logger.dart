import 'package:ble_meshkit/src/logger.dart';
import 'package:chirp/chirp.dart';

/// Enum for provisioning steps
enum ProvisioningStep {
  /// Provisioner sends the Provisioning Invite PDU.
  sendInvite('Send Invite'),

  /// Provisioner waits for the Provisioning Capabilities PDU of the device.
  receiveCapabilities('Receive Capabilities'),

  /// Provisioner sends the Provisioning Start PDU with the selected provisioning method.
  sendStart('Send Start'),

  /// Provisioner sends its Provisioning Public Key PDU.
  sendPublicKey('Send Public Key'),

  /// Provisioner waits for the Provisioning Public Key PDU of the device.
  receivePublicKey('Receive Public Key'),

  /// Provisioner gets the AuthValue of the selected authentication.
  ///
  /// It asks the user for an Output OOB value, or shows an Input OOB value and waits for the device's Provisioning
  /// Input Complete PDU.
  authenticate('Authenticate'),

  /// Provisioner sends its Provisioning Confirmation PDU.
  sendConfirmation('Send Confirmation'),

  /// Provisioner waits for the Provisioning Confirmation PDU of the device.
  receiveDeviceConfirmation('Receive Device Confirmation'),

  /// Provisioner sends its Provisioning Random PDU.
  sendRandom('Send Random'),

  /// Provisioner waits for the Provisioning Random PDU of the device.
  receiveDeviceRandom('Receive Device Random'),

  /// Provisioner sends the encrypted Provisioning Data PDU with the network key, IV Index and unicast address.
  sendProvisioningData('Send Provisioning Data'),

  /// Provisioner waits for the Provisioning Complete PDU that ends provisioning.
  receiveComplete('Receive Complete');

  /// Creates a step with the human-readable [name] used in logs.
  const ProvisioningStep(this.name);

  /// Human-readable name of the step, also its [toString] value.
  final String name;

  @override
  String toString() => name;
}

/// Utility class for structured logging in BLE Mesh operations
class ProvisioningLogger {
  final _logger = meshLogger.child(name: 'Provisioning');

  // List of steps in order
  static const List<ProvisioningStep> _steps = [
    ProvisioningStep.sendInvite,
    ProvisioningStep.receiveCapabilities,
    ProvisioningStep.sendStart,
    ProvisioningStep.sendPublicKey,
    ProvisioningStep.receivePublicKey,
    ProvisioningStep.authenticate,
    ProvisioningStep.sendConfirmation,
    ProvisioningStep.receiveDeviceConfirmation,
    ProvisioningStep.sendRandom,
    ProvisioningStep.receiveDeviceRandom,
    ProvisioningStep.sendProvisioningData,
    ProvisioningStep.receiveComplete,
  ];

  /// 1-based position of [step] in the provisioning sequence, or 0 when it is not part of it.
  int getStepNumber(ProvisioningStep step) => _steps.indexOf(step) + 1;

  /// Logs [message] at [level], prefixed with [tag] when one is given.
  void log(String message, {ChirpLogLevel level = ChirpLogLevel.trace, String? tag}) {
    if (tag != null) {
      _logger.log('$tag: $message', level: level);
    } else {
      _logger.log(message, level: level);
    }
  }

  /// Log a provisioning step with success/failure status and optional details
  void logStep(ProvisioningStep step, {bool? success, String? details}) {
    const logLevel = ChirpLogLevel.debug;

    final status = success != null ? (success ? 'SUCCESS' : 'FAILED') : 'PENDING';

    // Find the step number (index + 1) or use 0 if not found
    final stepNumber = getStepNumber(step);
    final displayStepNumber = stepNumber > 0 ? stepNumber : 0;

    _logger.log('\n', level: logLevel);
    _logger.log('=======================================', level: logLevel);
    _logger.log('| STEP $displayStepNumber: ${step.name}', level: logLevel);
    _logger.log('| STATUS: $status', level: logLevel);
    if (details != null) {
      _logger.log('| DETAILS: $details', level: logLevel);
    }
    _logger.log('=======================================', level: logLevel);
    _logger.log('\n', level: logLevel);
  }

  /// Log the start of the provisioning process
  void logProvisioningStart(String deviceName) {
    _logger.log('\n=== STARTING BLE MESH PROVISIONING ===');
    _logger.log('Device: $deviceName');
    _logger.log('Standard BLE Mesh provisioning sequence:');

    // Print all steps with their numbers
    for (int i = 0; i < _steps.length; i++) {
      _logger.log('${i + 1}. ${_steps[i].name}');
    }

    _logger.log('=======================================');
  }

  /// Log provisioning success
  void logProvisioningSuccess() {
    _logger.log('\n');
    _logger.log('=======================================');
    _logger.log('| PROVISIONING COMPLETED SUCCESSFULLY');
    _logger.log('| Device is now a node in the mesh network');
    _logger.log('=======================================');
    _logger.log('\n');
  }

  /// Log provisioning failure
  void logProvisioningFailure(Object error) {
    const logLevel = ChirpLogLevel.error;

    _logger.log('\n', level: logLevel);
    _logger.log('=======================================', level: logLevel);
    _logger.log('| PROVISIONING FAILED', level: logLevel);
    _logger.log('| Error: $error', level: logLevel);
    _logger.log('=======================================', level: logLevel);
    _logger.log('\n', level: logLevel);
  }

  /// Log capabilities data
  void logCapabilities(List<int> data) {
    const logLevel = ChirpLogLevel.debug;

    if (data.length < 11) {
      _logger.log('Invalid capabilities data length: ${data.length}', level: logLevel);
      return;
    }

    final numberOfElements = data[0];
    final algorithms = data[1] << 8 | data[2];
    final publicKeyType = data[3];
    final staticOOBType = data[4];
    final outputOOBSize = data[5];
    final outputOOBActions = data[6] << 8 | data[7];
    final inputOOBSize = data[8];
    final inputOOBActions = data[9] << 8 | data[10];

    _logger.log('Capabilities:', level: logLevel);
    _logger.log('  Number of Elements: $numberOfElements', level: logLevel);
    _logger.log('  Algorithms: ${algorithms.toRadixString(16)}', level: logLevel);
    _logger.log('  Public Key Type: ${publicKeyType.toRadixString(16)}', level: logLevel);
    _logger.log('  Static OOB Type: ${staticOOBType.toRadixString(16)}', level: logLevel);
    _logger.log('  Output OOB Size: $outputOOBSize', level: logLevel);
    _logger.log('  Output OOB Actions: ${outputOOBActions.toRadixString(16)}', level: logLevel);
    _logger.log('  Input OOB Size: $inputOOBSize', level: logLevel);
    _logger.log('  Input OOB Actions: ${inputOOBActions.toRadixString(16)}', level: logLevel);
  }
}
