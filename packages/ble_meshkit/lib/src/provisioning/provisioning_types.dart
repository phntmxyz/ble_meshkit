// Enums and types for BLE Mesh provisioning
import 'package:dartx/dartx.dart';

// Constants for BLE Mesh provisioning
/// 16-bit UUID of the Mesh Provisioning Service that a device offers for PB-GATT.
const String meshProvisioningServiceUuid = '1827';

/// 16-bit UUID of the Mesh Provisioning Data In characteristic, the provisioner writes provisioning PDUs to it.
const String meshProvisioningDataInUuid = '2adb';

/// 16-bit UUID of the Mesh Provisioning Data Out characteristic, the device notifies provisioning PDUs on it.
const String meshProvisioningDataOutUuid = '2adc';

/// PDU Types
/// A PDU is a Protocol Data Unit, which a data structure in the following format:
/// | ProxyPduType (1 byte) | Type (1 byte) | Data (variable length) |
/// | pduTypeProvisioningPdu | invite | attention time |
/// | 0x03 | 0x00 | 0x05 |

/// PDU types sent from the provisioner to the device
/// First two bits are padding and must be 0b00 for provisioning PDUs
class PduType {
  /// Provisioning Invite, starts provisioning and carries the attention duration.
  static const int invite = 0x00;

  /// Provisioning Capabilities, the device describes its elements, algorithms and OOB support.
  static const int capabilities = 0x01;

  /// Provisioning Start, the provisioner selects the algorithm and authentication method.
  static const int start = 0x02;

  /// Provisioning Public Key, carries the public key of the sender for the ECDH key exchange.
  static const int publicKey = 0x03;

  /// Provisioning Input Complete, the device reports that the user finished the input OOB action.
  static const int inputComplete = 0x04;

  /// Provisioning Confirmation, carries the confirmation value of the sender.
  static const int confirmation = 0x05;

  /// Provisioning Random, carries the random value of the sender.
  static const int random = 0x06;

  /// Provisioning Data, carries the encrypted network key, key index, flags, IV Index and unicast address.
  static const int data = 0x07;

  /// Provisioning Complete, the device reports that provisioning succeeded.
  static const int complete = 0x08;

  /// Provisioning Failed, carries a [PduErrorCode].
  static const int failed = 0x09;

  /// Returns [value] when it is a known PDU type and `null` otherwise.
  static int? fromByte(int value) {
    return [
      invite,
      capabilities,
      start,
      publicKey,
      inputComplete,
      confirmation,
      random,
      data,
      complete,
      failed,
    ].firstOrNullWhere((type) => type == value);
  }

  /// Returns a readable name of the PDU type [type], or `Unknown` when it is not a known PDU type.
  static String getPduTypeName(int type) {
    switch (type) {
      case PduType.invite:
        return 'Invite';
      case PduType.capabilities:
        return 'Capabilities';
      case PduType.start:
        return 'Start';
      case PduType.publicKey:
        return 'Public Key';
      case PduType.inputComplete:
        return 'Input Complete';
      case PduType.confirmation:
        return 'Confirmation';
      case PduType.random:
        return 'Random';
      case PduType.data:
        return 'Data';
      case PduType.complete:
        return 'Complete';
      case PduType.failed:
        return 'Failed';
      default:
        return 'Unknown';
    }
  }
}

/// Error codes a device reports in a Provisioning Failed PDU.
class PduErrorCode {
  /// Reserved value, not a valid error.
  static const int prohibited = 0x00;

  /// The device received a PDU with an unknown type.
  static const int invalidPdu = 0x01;

  /// The device received a PDU whose format or length does not match its type.
  static const int invalidFormat = 0x02;

  /// The device received a PDU that is not expected in the current step of the provisioning.
  static const int unexpectedPdu = 0x03;

  /// The device computed a confirmation value that differs from the one it received.
  static const int confirmationFailed = 0x04;

  /// The device cannot continue provisioning because it lacks resources.
  static const int outOfResources = 0x05;

  /// The device could not decrypt the Provisioning Data.
  static const int decryptionFailed = 0x06;

  /// An error occurred that no other code describes.
  static const int unexpectedError = 0x07;

  /// The device cannot assign consecutive unicast addresses to its elements.
  static const int cannotAssignAddresses = 0x08;

  /// The Provisioning Data contains values that the device cannot accept.
  static const int invalidData = 0x09;

  /// Returns [value] when it is a known error code and `null` otherwise.
  int? fromByte(int value) {
    return [
      prohibited,
      invalidPdu,
      invalidFormat,
      unexpectedPdu,
      confirmationFailed,
      outOfResources,
      decryptionFailed,
      unexpectedError,
      cannotAssignAddresses,
      invalidData,
    ].firstOrNullWhere((type) => type == value);
  }

  /// Returns a readable name of the error code [code], or `Unknown` when it is not a known error code.
  static String getErrorCodeName(int code) {
    switch (code) {
      case PduErrorCode.prohibited:
        return 'Prohibited';
      case PduErrorCode.invalidPdu:
        return 'Invalid PDU';
      case PduErrorCode.invalidFormat:
        return 'Invalid Format';
      case PduErrorCode.unexpectedPdu:
        return 'Unexpected PDU';
      case PduErrorCode.confirmationFailed:
        return 'Confirmation Failed';
      case PduErrorCode.outOfResources:
        return 'Out of Resources';
      case PduErrorCode.decryptionFailed:
        return 'Decryption Failed';
      case PduErrorCode.unexpectedError:
        return 'Unexpected Error';
      case PduErrorCode.cannotAssignAddresses:
        return 'Cannot Assign Addresses';
      case PduErrorCode.invalidData:
        return 'Invalid Data';
      default:
        return 'Unknown';
    }
  }
}
