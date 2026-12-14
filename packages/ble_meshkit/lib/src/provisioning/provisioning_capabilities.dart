import 'dart:typed_data';

import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';

/// Provisioning Capabilities PDU format:
/// | Byte(s) | Description                | Details |
/// |---------|----------------------------|---------|
/// | 0       | Number of Elements         | Number of elements supported by the device |
/// | 1-2     | Algorithms                 | Supported algorithms bitmask |
/// | 3       | Public Key Type            | Available public key types |
/// | 4       | Static OOB Type           | Available static OOB types |
/// | 5       | Output OOB Size           | Maximum size of Output OOB supported |
/// | 6-7     | Output OOB Action         | Available Output OOB actions bitmask |
/// | 8       | Input OOB Size            | Maximum size of Input OOB supported |
/// | 9-10    | Input OOB Action          | Available Input OOB actions bitmask |
class ProvisioningCapabilities {
  /// Parses the 11 parameter bytes of a Provisioning Capabilities PDU, without the PDU type byte.
  ///
  /// Throws an [ArgumentError] when the number of elements is zero. Throws a [RangeError] when [capabilities] has fewer
  /// than 11 bytes.
  ProvisioningCapabilities(Uint8List capabilities)
    : numberOfElements = capabilities[0],
      rawAlgorithm = ((capabilities[1] & 0xff) << 8) | (capabilities[2] & 0xff),
      supportedAlgorithmTypes = AlgorithmType.getAlgorithmTypeFromBitMask(
        ((capabilities[1] & 0xff) << 8) | (capabilities[2] & 0xff),
      ),
      rawPublicKeyType = capabilities[3],
      publicKeyInformationAvailable = capabilities[3] & publicKeyInformationAvailableConst != 0,
      rawStaticOOBType = capabilities[4],
      staticOOBInformationAvailable = capabilities[4] & staticOobInfoAvailableConst != 0,
      isOobAuthenticationRequired = capabilities[4] & oobAuthenticationRequiredConst != 0,
      outputOOBSize = capabilities[5],
      rawOutputOOBAction = ((capabilities[6] & 0xff) << 8) | (capabilities[7] & 0xff),
      supportedOutputOOBActions = capabilities[5] == 0
          ? []
          : OutputOOBAction.parseOutputActionsFromBitMask(((capabilities[6] & 0xff) << 8) | (capabilities[7] & 0xff)),
      inputOOBSize = capabilities[8],
      rawInputOOBAction = ((capabilities[9] & 0xff) << 8) | (capabilities[10] & 0xff),
      supportedInputOOBActions = capabilities[8] == 0
          ? []
          : InputOOBAction.parseInputActionsFromBitMask(((capabilities[9] & 0xff) << 8) | (capabilities[10] & 0xff)),
      availableOOBTypes = _generateAvailableOOBTypes(
        capabilities[4] & staticOobInfoAvailableConst != 0,
        capabilities[4] & oobAuthenticationRequiredConst != 0,
        capabilities[8] == 0
            ? []
            : InputOOBAction.parseInputActionsFromBitMask(((capabilities[9] & 0xff) << 8) | (capabilities[10] & 0xff)),
        capabilities[5] == 0
            ? []
            : OutputOOBAction.parseOutputActionsFromBitMask(((capabilities[6] & 0xff) << 8) | (capabilities[7] & 0xff)),
      ) {
    if (capabilities[0] == 0) {
      throw ArgumentError('Number of elements cannot be zero');
    }
  }

  /// Bit of the Public Key Type byte that tells the device offers its public key out of band.
  static const int publicKeyInformationAvailableConst = 0x01;

  /// Bit of the Static OOB Type byte that tells the device has static OOB information.
  static const int staticOobInfoAvailableConst = 0x01;

  /// Bit of the Static OOB Type byte that tells the device only accepts OOB authenticated provisioning (Mesh 1.1).
  static const int oobAuthenticationRequiredConst = 0x02;

  /// Number of elements of the device, at least 1. The device consumes this many consecutive unicast addresses.
  final int numberOfElements;

  /// Algorithms field as received, a 16-bit bitmask in which bit 0 is FIPS P-256 Elliptic Curve.
  final int rawAlgorithm;

  /// Algorithms of [rawAlgorithm] that this library knows.
  final List<AlgorithmType> supportedAlgorithmTypes;

  /// Public Key Type field as received, bit 0 tells that the device offers its public key out of band.
  final int rawPublicKeyType;

  /// Whether the [publicKeyInformationAvailableConst] bit of [rawPublicKeyType] is set.
  final bool publicKeyInformationAvailable;

  /// Static OOB Type field as received.
  ///
  /// Bit 0 tells that static OOB information is available, bit 1 that the device only accepts OOB authenticated
  /// provisioning.
  final int rawStaticOOBType;

  /// Whether the [staticOobInfoAvailableConst] bit of [rawStaticOOBType] is set.
  final bool staticOOBInformationAvailable;

  /// Whether the device only accepts OOB authenticated provisioning, the [oobAuthenticationRequiredConst] bit of
  /// [rawStaticOOBType].
  ///
  /// Such a device rejects [AuthenticationOOBMethod.noOob].
  final bool isOobAuthenticationRequired;

  /// Maximum size of the Output OOB value the device can display, 0 when it does not support Output OOB.
  final int outputOOBSize;

  /// Output OOB Action field as received, a 16-bit bitmask of [OutputOOBAction.value] bits.
  final int rawOutputOOBAction;

  /// Output OOB actions of [rawOutputOOBAction], empty when [outputOOBSize] is 0.
  final List<OutputOOBAction> supportedOutputOOBActions;

  /// Maximum size of the Input OOB value the device accepts, 0 when it does not support Input OOB.
  final int inputOOBSize;

  /// Input OOB Action field as received, a 16-bit bitmask of [InputOOBAction.value] bits.
  final int rawInputOOBAction;

  /// Input OOB actions of [rawInputOOBAction], empty when [inputOOBSize] is 0.
  final List<InputOOBAction> supportedInputOOBActions;

  /// Authentication methods the device supports.
  ///
  /// Starts with [AuthenticationOOBMethod.noOob] unless [isOobAuthenticationRequired]. Static, output and input OOB
  /// follow when the device offers them.
  final List<AuthenticationOOBMethod> availableOOBTypes;

  /// Whether the device offers its public key out of band, which is bit 0 of [rawPublicKeyType].
  bool get isPublicKeyOobSupported => publicKeyInformationAvailable;

  static List<AuthenticationOOBMethod> _generateAvailableOOBTypes(
    bool isStaticOOBAvailable,
    bool isOobAuthenticationRequired,
    List<InputOOBAction> inputActions,
    List<OutputOOBAction> outputActions,
  ) {
    final types = <AuthenticationOOBMethod>[if (!isOobAuthenticationRequired) AuthenticationOOBMethod.noOob];

    if (isStaticOOBAvailable) {
      types.add(AuthenticationOOBMethod.staticOob);
    }

    if (outputActions.isNotEmpty) {
      types.add(AuthenticationOOBMethod.outputOob);
    }

    if (inputActions.isNotEmpty) {
      types.add(AuthenticationOOBMethod.inputOob);
    }

    return types;
  }

  @override
  String toString() {
    return 'ProvisioningCapabilities('
        '\nnumberOfElements: $numberOfElements,'
        '\n\tsupportedAlgorithmTypes: $supportedAlgorithmTypes\n\t'
        '\n\tpublicKeyInformationAvailable: $publicKeyInformationAvailable,\n\t'
        '\n\tstaticOOBInformationAvailable: $staticOOBInformationAvailable,\n\t'
        '\n\tisOobAuthenticationRequired: $isOobAuthenticationRequired,\n\t'
        '\n\toutputOOBSize: $outputOOBSize,\n\t'
        '\n\tsupportedOutputOOBActions: $supportedOutputOOBActions,\n\t'
        '\n\tinputOOBSize: $inputOOBSize,\n\t'
        '\n\tsupportedInputOOBActions: $supportedInputOOBActions,\n\t'
        '\n\tavailableOOBTypes: $availableOOBTypes)';
  }
}

/// Provisioning algorithm that a device lists in its Provisioning Capabilities (MshPRT v1.1, tables 5.21 and 5.29).
///
/// The values are ordered from the weakest to the strongest algorithm.
enum AlgorithmType {
  /// BTM_ECDH_P256_CMAC_AES128_AES_CCM, with 128-bit AuthValue, randoms and confirmations.
  btmEcdhP256CmacAes128AesCcm(
    name: 'BTM_ECDH_P256_CMAC_AES128_AES_CCM',
    bitMask: 0x0001,
    value: ECDHHelper.cmacAes128AlgorithmValue,
    authValueLength: 16,
  ),

  /// BTM_ECDH_P256_HMAC_SHA256_AES_CCM (Mesh 1.1), with 256-bit AuthValue, randoms and confirmations.
  ///
  /// Every Mesh 1.1 device offers it, and a provisioner must not use [btmEcdhP256CmacAes128AesCcm] when the device
  /// offers this one (section 5.4.2.3).
  btmEcdhP256HmacSha256AesCcm(
    name: 'BTM_ECDH_P256_HMAC_SHA256_AES_CCM',
    bitMask: 0x0002,
    value: ECDHHelper.hmacSha256AlgorithmValue,
    authValueLength: 32,
  );

  /// Creates an algorithm with its readable [name], its [bitMask] in the capabilities, its [value] in the Start PDU and
  /// the [authValueLength] of its AuthValue.
  const AlgorithmType({required this.name, required this.bitMask, required this.value, required this.authValueLength});

  /// Former name of [btmEcdhP256CmacAes128AesCcm].
  @Deprecated('Use btmEcdhP256CmacAes128AesCcm')
  static const AlgorithmType fipsP256EllipticCurve = btmEcdhP256CmacAes128AesCcm;

  /// Returns the strongest of the [offered] algorithms, which a provisioner should select (section 5.4.2.3).
  ///
  /// `null` when [offered] is empty.
  static AlgorithmType? strongestOf(Iterable<AlgorithmType> offered) {
    AlgorithmType? strongest;
    for (final algorithm in offered) {
      if (strongest == null || algorithm.index > strongest.index) {
        strongest = algorithm;
      }
    }
    return strongest;
  }

  /// Readable name of the algorithm.
  final String name;

  /// Bit of the algorithm in the Algorithms field of the capabilities.
  final int bitMask;

  /// Value that selects the algorithm in the Algorithms field of the Provisioning Start PDU.
  final int value;

  /// Length in bytes of the AuthValue, which is also the length of the randoms and the confirmations.
  final int authValueLength;

  /// Returns the algorithms whose [bitMask] is set in [algorithmTypeValue].
  static List<AlgorithmType> getAlgorithmTypeFromBitMask(int algorithmTypeValue) {
    final supportedAlgorithms = <AlgorithmType>[];
    for (final algorithmType in AlgorithmType.values) {
      if ((algorithmTypeValue & algorithmType.bitMask) == algorithmType.bitMask) {
        supportedAlgorithms.add(algorithmType);
      }
    }
    return supportedAlgorithms;
  }

  /// Returns the [value] to put in the Start PDU for the last algorithm in [supportedAlgorithmByNode] that this library
  /// supports.
  ///
  /// Throws an [ArgumentError] when there is none.
  static int getSupportedAlgorithmValue(List<AlgorithmType> supportedAlgorithmByNode) {
    final provisionerSupportedAlgorithms = AlgorithmType.values.toList();
    final reversedAlgorithms = supportedAlgorithmByNode.reversed;

    for (final algorithmType in reversedAlgorithms) {
      if (provisionerSupportedAlgorithms.contains(algorithmType)) {
        return algorithmType.value;
      }
    }
    throw ArgumentError('Unsupported algorithm!');
  }
}

/// Authentication method of the Provisioning Start PDU.
enum AuthenticationOOBMethod {
  /// No OOB authentication.
  noOob(0),

  /// Authentication with a static OOB value known to both sides.
  staticOob(1),

  /// Authentication with a value the device outputs and the user enters at the provisioner.
  outputOob(2),

  /// Authentication with a value the provisioner shows and the user enters at the device.
  inputOob(3);

  /// Creates a method with the [value] that is sent in the Start PDU.
  const AuthenticationOOBMethod(this.value);

  /// Value of the method in the Authentication Method field of the Start PDU.
  final int value;

  /// Returns the method for the Start PDU [value], or `null` when [value] is not 0 to 3.
  static AuthenticationOOBMethod? fromValue(int value) {
    switch (value) {
      case 0:
        return AuthenticationOOBMethod.noOob;
      case 1:
        return AuthenticationOOBMethod.staticOob;
      case 2:
        return AuthenticationOOBMethod.outputOob;
      case 3:
        return AuthenticationOOBMethod.inputOob;
      default:
        return null;
    }
  }

  /// Readable name of the method.
  String get name {
    switch (this) {
      case AuthenticationOOBMethod.noOob:
        return 'No OOB';
      case AuthenticationOOBMethod.staticOob:
        return 'Static OOB';
      case AuthenticationOOBMethod.outputOob:
        return 'Output OOB';
      case AuthenticationOOBMethod.inputOob:
        return 'Input OOB';
    }
  }
}

/// Action a user performs at the device to enter an Input OOB value.
enum InputOOBAction {
  /// The device does not support Input OOB.
  noInput(0x0000),

  /// Push a button.
  push(0x0001),

  /// Twist a knob.
  twist(0x0002),

  /// Enter a number.
  inputNumeric(0x0004),

  /// Enter alphanumeric characters.
  inputAlphaNumeric(0x0008);

  /// Creates an action with its [value], the bit it has in the Input OOB Action bitmask.
  const InputOOBAction(this.value);

  /// Bit of the action in the Input OOB Action bitmask.
  final int value;

  /// Returns the action with the bitmask bit [value], or [noInput] when [value] is none of them.
  static InputOOBAction fromValue(int value) {
    switch (value) {
      case 0x0000:
        return InputOOBAction.noInput;
      case 0x0001:
        return InputOOBAction.push;
      case 0x0002:
        return InputOOBAction.twist;
      case 0x0004:
        return InputOOBAction.inputNumeric;
      case 0x0008:
        return InputOOBAction.inputAlphaNumeric;
      default:
        return InputOOBAction.noInput;
    }
  }

  /// Readable description of the action.
  String get description {
    switch (this) {
      case InputOOBAction.noInput:
        return 'Not supported';
      case InputOOBAction.push:
        return 'Push';
      case InputOOBAction.twist:
        return 'Twist';
      case InputOOBAction.inputNumeric:
        return 'Input Number';
      case InputOOBAction.inputAlphaNumeric:
        return 'Input Alpha Numeric';
    }
  }

  /// Returns the actions whose bit is set in the Input OOB Action bitmask [inputAction].
  static List<InputOOBAction> parseInputActionsFromBitMask(int inputAction) {
    final inputActions = [
      InputOOBAction.push,
      InputOOBAction.twist,
      InputOOBAction.inputNumeric,
      InputOOBAction.inputAlphaNumeric,
    ];
    final supportedActions = <InputOOBAction>[];

    for (final action in inputActions) {
      if ((inputAction & action.value) == action.value) {
        supportedActions.add(action);
      }
    }
    return supportedActions;
  }

  /// Value of the action in the Input OOB Action field of the Start PDU, which is the index of its bitmask bit.
  ///
  /// Returns -1 for [noInput], which has no such value.
  int get actionValue {
    switch (this) {
      case InputOOBAction.push:
        return 0;
      case InputOOBAction.twist:
        return 1;
      case InputOOBAction.inputNumeric:
        return 2;
      case InputOOBAction.inputAlphaNumeric:
        return 3;
      case InputOOBAction.noInput:
        return -1;
    }
  }
}

/// Action the device performs to output an Output OOB value to the user.
enum OutputOOBAction {
  /// The device does not support Output OOB.
  noOutput(0x0000),

  /// Blink a light.
  blink(0x0001),

  /// Beep.
  beep(0x0002),

  /// Vibrate.
  vibrate(0x0004),

  /// Output a number.
  outputNumeric(0x0008),

  /// Output alphanumeric characters.
  outputAlphaNumeric(0x0010);

  /// Creates an action with its [value], the bit it has in the Output OOB Action bitmask.
  const OutputOOBAction(this.value);

  /// Bit of the action in the Output OOB Action bitmask.
  final int value;

  /// Returns the action with the bitmask bit [method], or [noOutput] when [method] is none of them.
  static OutputOOBAction fromValue(int method) {
    switch (method) {
      case 0x0000:
        return noOutput;
      case 0x0001:
        return blink;
      case 0x0002:
        return beep;
      case 0x0004:
        return vibrate;
      case 0x0008:
        return outputNumeric;
      case 0x0010:
        return outputAlphaNumeric;
      default:
        return noOutput;
    }
  }

  /// Readable description of the action.
  String get description {
    switch (this) {
      case OutputOOBAction.noOutput:
        return 'Not supported';
      case OutputOOBAction.blink:
        return 'Blink';
      case OutputOOBAction.beep:
        return 'Beep';
      case OutputOOBAction.vibrate:
        return 'Vibrate';
      case OutputOOBAction.outputNumeric:
        return 'Output Numeric';
      case OutputOOBAction.outputAlphaNumeric:
        return 'Output Alpha Numeric';
    }
  }

  /// Returns the actions whose bit is set in the Output OOB Action bitmask [outputAction].
  static List<OutputOOBAction> parseOutputActionsFromBitMask(int outputAction) {
    final outputActions = [
      OutputOOBAction.blink,
      OutputOOBAction.beep,
      OutputOOBAction.vibrate,
      OutputOOBAction.outputNumeric,
      OutputOOBAction.outputAlphaNumeric,
    ];
    final supportedActions = <OutputOOBAction>[];

    for (final action in outputActions) {
      if ((outputAction & action.value) == action.value) {
        supportedActions.add(action);
      }
    }
    return supportedActions;
  }

  /// Value of the action in the Output OOB Action field of the Start PDU, which is the index of its bitmask bit.
  ///
  /// Returns 0 for [noOutput] as well, which has no such value.
  int get actionValue {
    switch (this) {
      case OutputOOBAction.blink:
        return 0;
      case OutputOOBAction.beep:
        return 1;
      case OutputOOBAction.vibrate:
        return 2;
      case OutputOOBAction.outputNumeric:
        return 3;
      case OutputOOBAction.outputAlphaNumeric:
        return 4;
      case OutputOOBAction.noOutput:
        return 0;
    }
  }
}
