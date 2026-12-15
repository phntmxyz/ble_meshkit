import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';

/// Number of attempts the `ProvisioningManager` makes per provisioning step before it fails with a timeout.
///
/// Every limit counts the first try as well, so a value of 1 means no retry. A step is only repeated after a timeout.
class ProvisioningRetryConfig {
  /// Attempts to receive the Provisioning Capabilities PDU after the Invite.
  int maxCapabilitiesAttempts = 3;

  /// Initial value of the provisioning timer (MshPRT v1.1, section 5.4.4).
  ///
  /// The timer restarts whenever a provisioning PDU is sent or received; provisioning fails when it expires.
  /// The specification asks for at least 60 s, the default.
  Duration provisioningTimeout = const Duration(seconds: 60);

  /// Initial value of the provisioning timer once Output or Input OOB authentication is selected.
  ///
  /// It also bounds how long the user may take to read the value from the device or to enter it there.
  /// The specification asks for at least 120 s, the default.
  Duration oobProvisioningTimeout = const Duration(seconds: 120);

  /// Attempts to receive the device's Provisioning Public Key and to send the provisioner's.
  int maxPublicKeyAttempts = 3;

  /// Attempts to receive the device's Provisioning Confirmation and to send the provisioner's.
  int maxConfirmationAttempts = 3;

  /// Attempts to receive the device's Provisioning Random and to send the provisioner's.
  int maxRandomAttempts = 3;

  /// Attempts to send the Provisioning Data and to receive the Provisioning Complete that answers it.
  int maxProvisioningDataAttempts = 3;
}

/// Network parameters and hooks a `ProvisioningManager` needs to provision a device into a network.
class ProvisioningConfig {
  /// Creates a configuration from the network values sent in the Provisioning Data PDU.
  ///
  /// The lists are copied into unmodifiable lists. [reserveAddresses] and [getIvState] are optional hooks of the
  /// network owner.
  ProvisioningConfig({
    required List<int> networkKey,
    required List<int> unicastAddress,
    required List<int> ivIndex,
    required this.mtu,
    this.reserveAddresses,
    this.getIvState,
  }) : networkKey = List.unmodifiable(networkKey),
       unicastAddress = List.unmodifiable(unicastAddress),
       ivIndex = List.unmodifiable(ivIndex);

  /// The 16-byte network key (NetKey) that is handed to the device in the Provisioning Data PDU.
  final List<int> networkKey;

  /// The 2-byte unicast address (big endian) assigned to the primary element of the device.
  final List<int> unicastAddress;

  /// The 4-byte IV Index (big endian) of the network, used when [getIvState] is not set.
  final List<int> ivIndex;

  /// The negotiated ATT MTU of the bearer in bytes.
  ///
  /// The provisioning SAR helper segments PDUs to fit `mtu - 3` bytes, which leaves room for the ATT header.
  final int mtu;

  /// Persists the full unicast range before the Provisioning Data assigns it to the device.
  /// The network owner must supply this when provisioning into a stored network.
  final Future<void> Function(int elementCount)? reserveAddresses;

  /// Reads the current IV Index and update flag together before sending provisioning data.
  /// Without a network owner, [ivIndex] is used in Normal Operation.
  final Future<IvUpdateState> Function()? getIvState;
}

/// The bearer interface an application implements to run provisioning over a transport such as GATT.
///
/// The bearer delivers received bytes through [onReceiveData]. The `ProvisioningManager` listens on [receiveData].
class ProvisioningManagerCallback {
  /// Creates the callback from the bearer functions [connect], [disconnect], [onSendData] and the optional
  /// [ensureConnected].
  ProvisioningManagerCallback({
    required this.connect,
    required this.disconnect,
    required this.onSendData,
    this.ensureConnected,
  });

  /// Opens the channel to the device and makes the bearer ready to receive, for example by enabling notifications.
  ///
  /// Called once before the provisioning flow starts.
  final Future<void> Function() connect;

  /// Closes the channel once provisioning has finished or failed.
  ///
  /// Called in both cases.
  final Future<void> Function() disconnect;

  /// Writes one provisioning PDU segment, already prefixed with its proxy header, to the device.
  ///
  /// The bearer must not exceed the size derived from [ProvisioningConfig.mtu]. The returned bytes are ignored by
  /// `ProvisioningManagerCustom`, answers arrive through [onReceiveData] instead.
  final Future<List<int>?> Function(List<int> data) onSendData;

  /// Restores a dropped link before the next provisioning step and throws when the bearer stays disconnected.
  ///
  /// A bearer that reconnects has to bring its receive path back as well, for example by
  /// enabling notifications again. Without it the bearer counts as connected.
  final Future<void> Function()? ensureConnected;

  final StreamController<List<int>> _receiveDataController = StreamController<List<int>>();

  /// Broadcast stream of the bytes the bearer received from the device, as fed to [onReceiveData].
  Stream<List<int>> get receiveData => _receiveDataController.stream.asBroadcastStream();

  /// Passes [data] received from the device, for example a GATT notification, into [receiveData].
  void onReceiveData(List<int> data) {
    _receiveDataController.add(data);
  }
}
