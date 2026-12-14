import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/network_manager/unprovisioned_mesh_node.dart';
import 'package:ble_meshkit/src/provisioning/auth_value.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_authentication.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_logger.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_method.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_types.dart';
import 'package:ble_meshkit/src/provisioning/sar_helper.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';
import 'package:ble_meshkit/src/provisioning/unsupported_provisioning_method_exception.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:chirp/chirp.dart';
import 'package:flutter/foundation.dart';

/// Manages the BLE Mesh provisioning process
abstract class ProvisioningManager {
  /// Base constructor for provisioning managers.
  ///
  /// - [deviceUuid]: UUID of the unprovisioned device as advertised by the
  ///   device. Used to correlate logs and track the node during provisioning.
  /// - [config]: network configuration used when sending provisioning data
  ///   (network key, IV index, and unicast address). The MTU from this config
  ///   is applied to the internal SAR helper.
  /// - [retryConfig]: optional retry configuration that governs timeouts and
  ///   retry attempts across the provisioning steps.
  /// - [selectMethod]: chooses the authentication and the source of the device's
  ///   public key once the capabilities are known. Without it the device is
  ///   provisioned with No OOB authentication and sends its public key.
  ProvisioningManager({
    required String deviceUuid,
    required ProvisioningConfig config,
    ProvisioningRetryConfig? retryConfig,
    ProvisioningMethodSelector? selectMethod,
  }) : _config = config,
       _retryConfig = retryConfig ?? ProvisioningRetryConfig(),
       _selectMethod = selectMethod,
       _node = UnprovisionedMeshNode(deviceUuid: deviceUuid) {
    setMtu(config.mtu);
  }
  final ProvisioningRetryConfig _retryConfig;
  final ProvisioningMethodSelector? _selectMethod;
  final ProvisioningConfig _config;
  final ProvisioningLogger _logger = ProvisioningLogger();
  final ECDHHelper _ecdhHelper = ECDHHelper.instance();
  final SARHelper _sarHelper = SARHelper();
  final UnprovisionedMeshNode _node;
  IvUpdateState? _provisioningIvState;
  bool _addressesReserved = false;

  /// Method of the current run, selected when the Start PDU is built.
  ProvisioningMethod? _method;

  /// Algorithm of the current run, the strongest the device offers, selected when the Start PDU is built.
  AlgorithmType? _algorithm;

  /// The current step of the provisioning process
  /// When the step is null, the provisioning process is not in progress
  final ValueNotifier<ProvisioningStep?> currentStepNotifier = ValueNotifier<ProvisioningStep?>(null);

  /// Emits the device's reported provisioning capabilities once received.
  ///
  /// Listeners can use this to react to the capabilities PDU (e.g. number of
  /// elements, supported algorithms, OOB methods).
  final ValueNotifier<ProvisioningCapabilities?> capabilitiesNotifier = ValueNotifier<ProvisioningCapabilities?>(null);

  /// Convenience getter for the current provisioning step.
  ProvisioningStep? get currentStep => currentStepNotifier.value;

  /// Start the provisioning process
  Future<void> startProvisioning();

  /// Send data to the device
  Future<void> onSendData(List<int> data);

  /// Set the ATT MTU and update the internal SAR helper accordingly.
  ///
  /// The effective payload MTU used for segmentation is `mtu - 3` to account
  /// for the ATT header.
  void setMtu(int mtu) {
    // Subtract 3 bytes for ATT header
    final payloadMtu = mtu - 3;
    _sarHelper.mtu = payloadMtu;
    _logger.log('Setting SAR helper MTU to $payloadMtu (ATT_MTU: $mtu)', tag: 'SarHelper');
  }

  /// Mark the internal unprovisioned node as provisioned.
  void setNodeAsProvisioned() {
    _node.setAsProvisioned();
  }

  /// Get the unprovisioned node
  /// Get the current unprovisioned node model used during provisioning.
  UnprovisionedMeshNode getNode() => _node;

  /// Reconnect to the transport and re-discover required services/handles if needed.
  ///
  /// Platform-specific managers may override this to ensure the underlying
  /// transport (e.g. GATT characteristics) is ready before sending/receiving PDUs.
  /// Throws when the device is not connected after the operation, which fails the current provisioning step.
  Future<void> reconnectAndRediscoverServicesIfNeeded() => Future.value();

  /// Generates a device key and returns it along with the destination address
  ({List<int> dst, List<int> deviceKey}) getProvisionedDeviceKey() {
    final deviceKey = _ecdhHelper.generateDeviceKey();
    final dst = _config.unicastAddress;
    return (dst: dst, deviceKey: deviceKey);
  }

  late List<int> _deviceConfirmation; // Device's confirmation

  Completer<List<int>>? _capabilitiesCompleter;
  Completer<List<int>>? _publicKeyCompleter;
  Completer<void>? _inputCompleteCompleter;
  Completer<List<int>>? _confirmationCompleter;
  Completer<List<int>>? _randomCompleter;
  Completer<void>? _completeCompleter;

  /// Provisioning timer of the current run (section 5.4.4), `null` while no run is in progress.
  Timer? _provisioningTimer;

  /// Fails with a [ProvisioningException] once the provisioning timer of the current run expires.
  Completer<Never>? _provisioningTimerExpiry;

  /// Runs the provisioning steps from the Invite to the Provisioning Complete PDU.
  ///
  /// Resets the IV state and the address reservation of an earlier run first. Throws when a step fails.
  /// Subclasses call it from [startProvisioning] once the bearer is connected.
  Future<void> startProvisioningFlow() async {
    _provisioningIvState = null;
    _addressesReserved = false;
    _method = null;
    _algorithm = null;
    // Nobody may await the expiry, which must not surface as an uncaught error then.
    _provisioningTimerExpiry = Completer<Never>()..future.ignore();
    _provisioningTimer?.cancel();
    _logger.logProvisioningStart(getNode().deviceUuid);
    try {
      await _continueWithStep(ProvisioningStep.sendInvite);
    } finally {
      _provisioningTimer?.cancel();
      _provisioningTimer = null;
      // A PDU after the run, or before the next one, must not start the timer.
      _provisioningTimerExpiry = null;
    }
  }

  /// Whether the method of the current run waits for the user, which Output and Input OOB do.
  bool get _waitsForUser {
    return switch (_method?.authentication) {
      OutputOobAuthentication() || InputOobAuthentication() => true,
      _ => false,
    };
  }

  /// Starts the provisioning timer again from its initial value (section 5.4.4).
  ///
  /// The provisioner calls it for every provisioning PDU it sends or receives. When the timer expires, every pending
  /// wait fails with a [ProvisioningException] and the run ends; the bearer is disconnected by the caller's cleanup.
  /// The provisioner sends no Provisioning Failed PDU, which only a device sends (section 5.4.1.10).
  void _restartProvisioningTimer() {
    // An expired timer ends the run; a retry or a late PDU must not start it again.
    if (_provisioningTimerExpiry?.isCompleted ?? true) {
      return;
    }
    final timeout = _waitsForUser ? _retryConfig.oobProvisioningTimeout : _retryConfig.provisioningTimeout;
    _provisioningTimer?.cancel();
    _provisioningTimer = Timer(timeout, () {
      final message = 'The provisioning timer expired: no provisioning PDU for ${timeout.inMilliseconds} ms';
      _logger.log(message, level: ChirpLogLevel.error);
      final expiry = _provisioningTimerExpiry;
      if (expiry != null && !expiry.isCompleted) {
        expiry.completeError(ProvisioningException(message));
      }
      _abortProvisioning(message);
    });
  }

  /// Throws the [ProvisioningException] of the provisioning timer once it expired.
  ///
  /// Checked where no PDU is awaited, for example after a hook of the network owner or before a retry sends again.
  Future<void> _failIfProvisioningTimerExpired() async {
    final expiry = _provisioningTimerExpiry;
    if (expiry != null && expiry.isCompleted) {
      await expiry.future;
    }
  }

  /// Continues with the next step in the provisioning process
  Future<void> _continueWithStep(ProvisioningStep step) async {
    await _failIfProvisioningTimerExpired();
    currentStepNotifier.value = step;
    _logger.logStep(step);

    try {
      switch (step) {
        case ProvisioningStep.sendInvite:
          // Step 2: Send invite PDU and wait for capabilities response
          _logger.log('Step 2: Sending Provisioning Invite PDU...');
          final capabilities = await _sendInviteAndWaitForCapabilities();
          _logger.logCapabilities(capabilities);

          await _continueWithStep(ProvisioningStep.sendStart);

        case ProvisioningStep.sendStart:
          // Step 4: Send start PDU
          _logger.log('Step 4: Sending Provisioning Start PDU...');
          await _sendStart();

          await _continueWithStep(ProvisioningStep.sendPublicKey);

        case ProvisioningStep.sendPublicKey:
          // Step 5: Send Public Key PDU
          _logger.log('Step 5: Sending Provisioning Public Key PDU...');
          _ecdhHelper.generateKeys();
          final devicePublicKey = _method!.devicePublicKey;
          if (devicePublicKey != null) {
            await _sendOwnPublicKeyAndUseOobDevicePublicKey(devicePublicKey);
          } else {
            await _sendOwnPublicKeyAndWaitForDevicePublicKey();
          }

          await _continueWithStep(ProvisioningStep.authenticate);

        case ProvisioningStep.authenticate:
          // Step 7: Get the AuthValue, for Input OOB once the device sent its Input Complete PDU
          _logger.log('Step 7: Authenticating with ${_method!.authentication.method.name}...');
          await _authenticate();

          await _continueWithStep(ProvisioningStep.sendConfirmation);

        case ProvisioningStep.sendConfirmation:
          // Step 8: Send confirmation by sending the device public key x
          _logger.log('Step 8: Sending Provisioning Confirmation...');
          await _sendConfirmationAndWaitForDeviceConfirmation();

          await _continueWithStep(ProvisioningStep.sendRandom);

        case ProvisioningStep.sendRandom:
          // Step 10: Send random value
          _logger.log('Step 10: Sending Provisioning Random...');
          await _sendRandomAndWaitForDeviceRandom();

          await _continueWithStep(ProvisioningStep.sendProvisioningData);

        case ProvisioningStep.sendProvisioningData:
          // Step 12: Send provisioning data
          _logger.log('Step 12: Sending Provisioning Data...');
          await _sendProvisioningDataAndWaitForComplete();
          _logger.logProvisioningSuccess();

        default:
          throw Exception('Invalid step to continue with: $step');
      }
    } on ProvisioningException catch (e) {
      _logger.logStep(currentStepNotifier.value!, success: false, details: e.toString());
      rethrow;
    }
  }

  /// Handle incoming Proxy PDUs for provisioning.
  ///
  /// This method reassembles SAR segments, validates the Proxy PDU type, and
  /// dispatches the contained provisioning PDU to the internal PDU handler.
  /// Call this with raw notification/indication payloads from the transport.
  void handleReceivedData(List<int> networkPdu) {
    const logTag = 'Data Received';
    _logger.log('Parsed networkPdu: ${networkPdu.toByteString()}', tag: logTag);

    // Check if this is a valid PDU
    if (networkPdu.isEmpty) {
      _logger.log('Empty data received, ignoring', tag: logTag);
      return;
    }

    // The first byte contains the SAR bits (top 2 bits) and the
    // proxy PDU type (bottom 6 bits)
    final firstByte = networkPdu[0];
    final sarType = SarValue.extractSarType(firstByte);
    final proxyPduType = firstByte & 0x3F; // Extract the PDU type (bottom 6 bits)

    // Check if this is a provisioning PDU
    if (proxyPduType != ProxyPduType.provisioningPdu) {
      _logger.log('Warning - Wrong PDU type received', tag: logTag);
      throw Exception('Invalid PDU type received: ${proxyPduType.toByteString()}');
    }

    _logger.log('SAR Type: ${SarValue.getName(sarType)} (0x${sarType.toByteString()})', tag: logTag);

    // Use a consistent PDU ID for reassembly (0 for provisioning)
    const pduId = 0;

    // Process the segment
    final reassembledPdu = _sarHelper.processPduSegment(pduId, networkPdu);

    // If we have a complete PDU, process it
    if (reassembledPdu != null) {
      if (reassembledPdu.isNotEmpty) {
        final pduType = reassembledPdu[0];
        final pduData = reassembledPdu.length > 1 ? reassembledPdu.sublist(1) : <int>[];

        _logger.log('PDU Type: 0x${pduType.toByteString()} (${PduType.getPduTypeName(pduType)})', tag: logTag);

        // Create a new data array with the format expected by _handleProvisioningPdu
        final adjustedData = [pduType, ...pduData];
        _handleReceivedProvisioningPdu(adjustedData);
      }
    } else {
      _logger.log('PDU reassembly in progress, waiting for more segments', tag: logTag);
    }
  }

  /// Sends the invite PDU and waits for the capabilities response
  /// Retries on timeout
  Future<List<int>> _sendInviteAndWaitForCapabilities() async {
    currentStepNotifier.value = ProvisioningStep.receiveCapabilities;
    final logTag = currentStepNotifier.value!.name;
    Exception? error;

    for (int attempt = 1; attempt <= _retryConfig.maxCapabilitiesAttempts; attempt++) {
      // Send invite PDU outside of the try catch block because it has it's own error handling.
      await _sendInvite();

      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          currentStepNotifier.value = ProvisioningStep.receiveCapabilities;
          _logger.log('Waiting for capabilities response... (attempt $attempt)', tag: logTag);

          // Wait for capabilities
          final capabilities = await _capabilitiesCompleter!.future.timeout(const Duration(seconds: 5));

          // Store capabilities PDU for confirmation calculation
          _ecdhHelper.capabilitiesPdu = capabilities;

          // Create and store ProvisioningCapabilities object
          _node.provisioningCapabilities = ProvisioningCapabilities(Uint8List.fromList(capabilities));
          _node.provisioningCapabilitiesPdu = Uint8List.fromList(capabilities);
          _node.numberOfElements = _node.provisioningCapabilities!.numberOfElements;
          capabilitiesNotifier.value = _node.provisioningCapabilities;

          // If we get here, we've received capabilities successfully
          _logger.logStep(currentStepNotifier.value!, success: true, details: 'Length: ${capabilities.length} bytes');
          return capabilities;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxCapabilitiesAttempts) {
            _logger.log('Timeout waiting for capabilities, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxCapabilitiesAttempts} attempts');
          }
        }
      } catch (e) {
        if (e is ProvisioningException) {
          rethrow;
        }
        error = Exception('Failed to receive capabilities: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
    throw error ?? Exception('$logTag: Unknown exception');
  }

  /// Send invite PDU
  Future<void> _sendInvite() async {
    currentStepNotifier.value = ProvisioningStep.sendInvite;
    final logTag = currentStepNotifier.value!.name;

    // Attention Timer for invite PDU in seconds (max 0xFF = 255)
    const attentionTimer = 10;
    _logger.log('Sending Invite PDU with Attention Timer: $attentionTimer', tag: logTag);

    try {
      await reconnectAndRediscoverServicesIfNeeded();

      // Create a new completer for the capabilities PDU
      _capabilitiesCompleter = Completer<List<int>>();

      // Store invite PDU for confirmation calculation (without the type byte)
      _ecdhHelper.invitePdu = [attentionTimer];

      await _sendProvisioningPdu(PduType.invite, [attentionTimer]);
      await Future.delayed(const Duration(milliseconds: 500));
      _logger.logStep(currentStepNotifier.value!, success: true, details: 'Attention Timer: $attentionTimer');
    } catch (e) {
      final error = Exception('Failed to send invite PDU: $e');
      _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
      throw error;
    }
  }

  /// Selects the provisioning method for the received capabilities.
  ///
  /// Throws an [UnsupportedProvisioningMethodException] when the device does not support the selected method.
  Future<ProvisioningMethod> _selectProvisioningMethod() async {
    final capabilities = _node.provisioningCapabilities!;
    final method = await _selectMethod?.call(capabilities) ?? ProvisioningMethod();
    method.checkSupportedBy(capabilities);
    return method;
  }

  /// Send start PDU
  Future<void> _sendStart() async {
    currentStepNotifier.value = ProvisioningStep.sendStart;
    final logTag = currentStepNotifier.value!.name;

    final method = _method = await _selectProvisioningMethod();
    final authentication = method.authentication;

    // checkSupportedBy rejected a device without a supported algorithm. A provisioner selects the strongest offered
    // algorithm and must not use BTM_ECDH_P256_CMAC_AES128_AES_CCM when the device offers another (section 5.4.2.3).
    final algorithm = AlgorithmType.strongestOf(_node.provisioningCapabilities!.supportedAlgorithmTypes)!;
    _algorithm = algorithm;
    final publicKey = method.usesPublicKeyOob ? 0x01 : 0x00;
    final authMethod = authentication.method.value;
    final authAction = authentication.actionValue;
    final authSize = authentication.size;

    // Format the start PDU data
    final startData = [algorithm.value, publicKey, authMethod, authAction, authSize];

    // Store auth method and action in node
    _node.authMethodUsed = authMethod;
    _node.authActionUsed = authAction;
    _node.provisioningStartPdu = Uint8List.fromList(startData);

    _logger.log('sending start PDU with:', tag: logTag);
    _logger.log('  Algorithm: 0x${algorithm.value.toByteString()} (${algorithm.name})', tag: logTag);
    _logger.log(
      '  Public Key: 0x${publicKey.toByteString()} (${method.usesPublicKeyOob ? 'OOB' : 'No OOB'})',
      tag: logTag,
    );
    _logger.log('  Auth Method: 0x${authMethod.toByteString()} (${authentication.method.name})', tag: logTag);
    _logger.log('  Auth Action: 0x${authAction.toByteString()}', tag: logTag);
    _logger.log('  Auth Size: 0x${authSize.toByteString()}', tag: logTag);

    // Store start PDU for confirmation calculation
    _ecdhHelper.startPdu = startData;

    try {
      await reconnectAndRediscoverServicesIfNeeded();

      await _sendProvisioningPdu(PduType.start, startData);
      _logger.logStep(
        currentStepNotifier.value!,
        success: true,
        details:
            'Algorithm: ${algorithm.name}, Public Key: ${method.usesPublicKeyOob ? 'OOB' : 'No OOB'}, '
            'Auth: ${authentication.method.name}',
      );
    } catch (e) {
      final error = Exception('Failed to send start PDU: $e');
      _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
      throw error;
    }
  }

  /// Sends own public key and waits for device public key
  /// Retries on timeout
  Future<void> _sendOwnPublicKeyAndWaitForDevicePublicKey() async {
    currentStepNotifier.value = ProvisioningStep.receivePublicKey;
    final logTag = currentStepNotifier.value!.name;

    for (int attempt = 1; attempt <= _retryConfig.maxPublicKeyAttempts; attempt++) {
      // Send own public key outside of the try catch block because it has it's own error handling.
      await _sendPublicKey();

      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          currentStepNotifier.value = ProvisioningStep.receivePublicKey;

          _logger.log('Waiting for device public key... (attempt $attempt)', tag: logTag);

          // Wait for public key
          final publicKey = await _publicKeyCompleter!.future.timeout(const Duration(seconds: 5));

          // Store device public key for confirmation calculation
          _logger.log('Received public key: ${publicKey.toByteString()}', tag: logTag);
          _checkDevicePublicKey(publicKey);
          _ecdhHelper.devicePublicKey = publicKey;

          // Store public keys in node
          _node.provisionerPublicKeyXY = Uint8List.fromList(_ecdhHelper.provisionerPublicKey);
          _node.provisioneePublicKeyXY = Uint8List.fromList(publicKey);
          _node.sharedECDHSecret = Uint8List.fromList(_ecdhHelper.sharedSecret());

          _logger.logStep(currentStepNotifier.value!, success: true, details: 'Public Key PDU received');
          return;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxPublicKeyAttempts) {
            _logger.log('Timeout waiting for public key, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxPublicKeyAttempts} attempts');
          }
        }
      } catch (e) {
        if (e is ProvisioningException) {
          rethrow;
        }
        final error = Exception('Failed to receive public key: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Send public key PDU
  Future<void> _sendPublicKey() async {
    currentStepNotifier.value = ProvisioningStep.sendPublicKey;
    final logTag = currentStepNotifier.value!.name;

    for (int attempt = 1; attempt <= _retryConfig.maxPublicKeyAttempts; attempt++) {
      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          final publicKey = _ecdhHelper.provisionerPublicKey;

          // Store a new random value for use in confirmation
          _ecdhHelper.provisionerRandom = ECDHHelper.generateRandom(_algorithm!.authValueLength);

          // Create a new completer for the public key PDU
          _publicKeyCompleter = Completer<List<int>>();

          // Send public key PDU
          await _sendProvisioningPdu(PduType.publicKey, publicKey);
          _logger.logStep(currentStepNotifier.value!, success: true, details: 'Public Key PDU sent');
          return;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxPublicKeyAttempts) {
            _logger.log('Timeout sending public key, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxPublicKeyAttempts} attempts');
          }
        }
      } catch (e) {
        final error = Exception('Failed to send public key PDU: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Sends the provisioner's public key and uses [devicePublicKey], which the device does not send.
  Future<void> _sendOwnPublicKeyAndUseOobDevicePublicKey(List<int> devicePublicKey) async {
    await _sendPublicKey();

    currentStepNotifier.value = ProvisioningStep.receivePublicKey;
    _checkDevicePublicKey(devicePublicKey);
    _ecdhHelper.devicePublicKey = devicePublicKey;

    _node.provisionerPublicKeyXY = Uint8List.fromList(_ecdhHelper.provisionerPublicKey);
    _node.provisioneePublicKeyXY = Uint8List.fromList(devicePublicKey);
    _node.sharedECDHSecret = Uint8List.fromList(_ecdhHelper.sharedSecret());

    _logger.logStep(currentStepNotifier.value!, success: true, details: 'Device public key taken out of band');
  }

  /// Throws a [ProvisioningException] when [devicePublicKey] is not a valid P-256 public key or equals the
  /// provisioner's public key (MshPRT v1.1, section 5.4.2.3).
  void _checkDevicePublicKey(List<int> devicePublicKey) {
    if (!ECDHHelper.isValidPublicKey(devicePublicKey)) {
      throw ProvisioningException('The public key of the device is not a valid P-256 public key');
    }
    if (_constantTimeListEquals(devicePublicKey, _ecdhHelper.provisionerPublicKey)) {
      throw ProvisioningException('The public key of the device equals the provisioner public key');
    }
  }

  /// Gets the AuthValue of the selected authentication and hands it to the ECDH helper.
  ///
  /// Output OOB asks the user for the value the device outputs. Input OOB shows a generated value and waits for the
  /// device's Provisioning Input Complete PDU, which the device sends once the user entered it.
  Future<void> _authenticate() async {
    currentStepNotifier.value = ProvisioningStep.authenticate;
    final logTag = currentStepNotifier.value!.name;
    final authentication = _method!.authentication;
    final algorithm = _algorithm!;

    await reconnectAndRediscoverServicesIfNeeded();

    final List<int> authValue;
    switch (authentication) {
      case NoOobAuthentication():
        authValue = AuthValue.none(length: algorithm.authValueLength);
      case StaticOobAuthentication():
        authValue = authentication.authValueFor(algorithm);
      case OutputOobAuthentication():
        _logger.log('Waiting for the user to enter the output OOB value', tag: logTag);
        // The user takes as long as the provisioning timer allows.
        final value = await Future.any([
          authentication.readValue(authentication.action, authentication.size),
          _provisioningTimerExpiry!.future,
        ]);
        try {
          authValue = authentication.authValueOf(value, algorithm);
        } on FormatException catch (error, stackTrace) {
          Error.throwWithStackTrace(ProvisioningException('Invalid output OOB value: ${error.message}'), stackTrace);
        }
      case InputOobAuthentication():
        final value = authentication.generateValue();
        authValue = authentication.authValueOf(value, algorithm);
        final inputComplete = _inputCompleteCompleter = Completer<void>();
        authentication.showValue(authentication.action, value);
        // The user takes as long as the provisioning timer allows, its expiry fails this wait.
        _logger.log('Waiting for Input Complete PDU', tag: logTag);
        await inputComplete.future;
    }

    _ecdhHelper.authValue = authValue;
    _logger.logStep(currentStepNotifier.value!, success: true, details: authentication.method.name);
  }

  /// Sends confirmation PDU and waits for device confirmation
  /// Retries on timeout
  Future<List<int>> _sendConfirmationAndWaitForDeviceConfirmation() async {
    currentStepNotifier.value = ProvisioningStep.receiveDeviceConfirmation;
    final logTag = currentStepNotifier.value!.name;
    Exception? error;

    for (int attempt = 1; attempt <= _retryConfig.maxConfirmationAttempts; attempt++) {
      // Send confirmation PDU outside of the try catch block because it has it's own error handling.
      await _sendConfirmation();

      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          currentStepNotifier.value = ProvisioningStep.receiveDeviceConfirmation;
          _logger.log('Waiting for device confirmation... (attempt $attempt)', tag: logTag);

          // Wait for confirmation
          final confirmation = await _confirmationCompleter!.future.timeout(const Duration(seconds: 10));

          final expectedLength = _algorithm!.authValueLength;
          if (confirmation.length != expectedLength) {
            throw Exception('Invalid confirmation length: ${confirmation.length} bytes (expected $expectedLength)');
          }
          // A device that reflects the provisioner's confirmation would pass the check without knowing the AuthValue
          // (MshPRT v1.1, section 5.4.2.4.2).
          final provisionerConfirmation = _ecdhHelper.calculateConfirmation(forProvisioner: true);
          if (_constantTimeListEquals(confirmation, provisionerConfirmation)) {
            throw ProvisioningException('The device confirmation equals the provisioner confirmation');
          }

          // Store the device confirmation for later validation
          // We can't validate it now because we don't have the device's random value yet
          _deviceConfirmation = confirmation;

          _logger.log('Received device confirmation: ${confirmation.toByteString()}', tag: logTag);
          _logger.logStep(currentStepNotifier.value!, success: true, details: 'Length: ${confirmation.length} bytes');
          return confirmation;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxConfirmationAttempts) {
            _logger.log(
              'Timeout waiting for device confirmation, retrying...',
              level: ChirpLogLevel.warning,
              tag: logTag,
            );
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxConfirmationAttempts} attempts');
          }
        }
      } catch (e) {
        if (e is ProvisioningException) {
          rethrow;
        }
        error = Exception('Failed to receive device confirmation: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
    throw error ?? Exception('$logTag: Unknown exception');
  }

  /// Send confirmation PDU
  Future<void> _sendConfirmation() async {
    currentStepNotifier.value = ProvisioningStep.sendConfirmation;
    final logTag = currentStepNotifier.value!.name;

    for (int attempt = 1; attempt <= _retryConfig.maxConfirmationAttempts; attempt++) {
      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          _logger.log('Calculating confirmation...', tag: logTag);
          // Calculate confirmation using the proper BLE Mesh method
          // This uses our random value and the calculated AuthValue
          final confirmation = _ecdhHelper.calculateConfirmation(forProvisioner: true);

          // Store random and confirmation values in node
          _node.provisionerRandom = Uint8List.fromList(_ecdhHelper.provisionerRandom!);
          _node.authenticationValue = Uint8List.fromList(_ecdhHelper.authValue);

          _logger.log('Value: ${confirmation.toByteString()}', tag: logTag);
          _logger.log('Sending confirmation PDU', tag: logTag);

          // Create a new completer for the confirmation PDU
          _confirmationCompleter = Completer<List<int>>();

          await _sendProvisioningPdu(PduType.confirmation, confirmation);
          _logger.logStep(
            currentStepNotifier.value!,
            success: true,
            details: '${_algorithm!.name} with AuthValue (${_method!.authentication.method.name})',
          );
          return;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxConfirmationAttempts) {
            _logger.log('Timeout sending confirmation, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxConfirmationAttempts} attempts');
          }
        }
      } catch (e) {
        final error = Exception('Failed to send confirmation PDU: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Sends random value and waits for device random
  Future<void> _sendRandomAndWaitForDeviceRandom() async {
    currentStepNotifier.value = ProvisioningStep.sendRandom;
    final logTag = currentStepNotifier.value!.name;

    for (int attempt = 1; attempt <= _retryConfig.maxRandomAttempts; attempt++) {
      // Send random value outside of the try catch block because it has it's own error handling.
      await _sendRandom();

      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          currentStepNotifier.value = ProvisioningStep.receiveDeviceRandom;
          _logger.log('Waiting for device random... (attempt $attempt)', tag: logTag);

          // Wait for device random
          final deviceRandom = await _randomCompleter!.future.timeout(const Duration(seconds: 5));

          final expectedLength = _algorithm!.authValueLength;
          if (deviceRandom.length != expectedLength) {
            throw Exception('Invalid device random length: ${deviceRandom.length} bytes (expected $expectedLength)');
          }

          // Store device random for confirmation calculation
          _logger.log('Received device random: ${deviceRandom.toByteString()}', tag: logTag);
          _ecdhHelper.deviceRandom = deviceRandom;

          // Store random values in node
          _node.provisioneeRandom = Uint8List.fromList(deviceRandom);
          _node.provisioneeConfirmation = Uint8List.fromList(_deviceConfirmation);

          // Now that we have the device's random value, we can validate the device's confirmation
          final calculatedConfirmation = _ecdhHelper.calculateConfirmation(forProvisioner: false);

          // Log both values for debugging
          _logger.log('Calculated device confirmation: ${calculatedConfirmation.toByteString()}', tag: logTag);
          _logger.log('Received device confirmation: ${_deviceConfirmation.toByteString()}', tag: logTag);

          // Use a constant-time comparison to avoid timing attacks
          final isValid = _constantTimeListEquals(calculatedConfirmation, _deviceConfirmation);
          if (!isValid) {
            throw Exception('Invalid device confirmation - values do not match');
          }
          _logger.logStep(currentStepNotifier.value!, details: 'Length: ${deviceRandom.length} bytes');

          // Now that we have both random values and validated the confirmation, we can generate the device key
          final deviceKey = _ecdhHelper.generateDeviceKey();
          _node.deviceKey = Uint8List.fromList(deviceKey);

          _logger.logStep(
            currentStepNotifier.value!,
            success: true,
            details: 'Device Random PDU received and validated',
          );
          return;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxRandomAttempts) {
            _logger.log('Timeout waiting for device random, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxRandomAttempts} attempts');
          }
        }
      } catch (e) {
        if (e is ProvisioningException) {
          rethrow;
        }
        final error = Exception('Failed to receive device random: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Send random value PDU
  Future<void> _sendRandom() async {
    currentStepNotifier.value = ProvisioningStep.sendRandom;
    final logTag = currentStepNotifier.value!.name;

    for (int attempt = 1; attempt <= _retryConfig.maxRandomAttempts; attempt++) {
      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          final provisionerRandom = _ecdhHelper.provisionerRandom;
          if (provisionerRandom == null) {
            throw Exception('Provisioner random not generated');
          }
          _logger.log('PDU Value: ${provisionerRandom.toByteString()}', tag: logTag);

          // Create a new completer for the random PDU
          _randomCompleter = Completer<List<int>>();

          await _sendProvisioningPdu(PduType.random, provisionerRandom);
          _logger.logStep(currentStepNotifier.value!, success: true);
          return;
        } on TimeoutException catch (_) {
          // retry only on timeout
          if (attempt < _retryConfig.maxRandomAttempts) {
            _logger.log('Timeout sending random, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxRandomAttempts} attempts');
          }
        }
      } catch (e) {
        final error = Exception('Failed to send random PDU: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Constant-time comparison of two lists to avoid timing attacks
  bool _constantTimeListEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }

    int result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a[i] ^ b[i]; // XOR will be 0 only if bytes are identical
    }
    return result == 0;
  }

  /// Sends provisioning data and waits for complete message
  /// Retries on timeout
  Future<void> _sendProvisioningDataAndWaitForComplete() async {
    currentStepNotifier.value = ProvisioningStep.receiveComplete;
    final logTag = currentStepNotifier.value!.name;
    Exception? error;

    for (int attempt = 1; attempt <= _retryConfig.maxProvisioningDataAttempts; attempt++) {
      // Send provisioning data outside of the try catch block because it has it's own error handling.
      await _sendProvisioningData();

      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          currentStepNotifier.value = ProvisioningStep.receiveComplete;
          _logger.log('Waiting for complete message... (attempt $attempt)', tag: logTag);

          // Wait for complete message
          await _completeCompleter!.future.timeout(const Duration(seconds: 5));

          _logger.logStep(currentStepNotifier.value!, success: true);
          return;
        } on TimeoutException catch (_) {
          if (attempt < _retryConfig.maxProvisioningDataAttempts) {
            // retry only on timeout
            _logger.log('Timeout waiting for complete message, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxProvisioningDataAttempts} attempts');
          }
        }
      } catch (e) {
        if (e is ProvisioningException) {
          rethrow;
        }
        error = Exception('Failed to receive complete message: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
    throw error ?? Exception('$logTag: Unknown exception');
  }

  /// Send provisioning data
  Future<void> _sendProvisioningData() async {
    currentStepNotifier.value = ProvisioningStep.sendProvisioningData;
    final logTag = currentStepNotifier.value!.name;

    // Retries must keep the same plaintext under this provisioning session nonce.
    final ivState = _provisioningIvState ??=
        await _config.getIvState?.call() ?? IvUpdateState(isInProgress: false, ivIndex: _config.ivIndex);
    final ivIndex = ivState.ivIndex;
    if (ivIndex == null) {
      throw StateError('Cannot provision without a network IV Index');
    }

    final keyIndex = [0x00, 0x00];
    final flags = [if (ivState.isInProgress) 0x02 else 0x00];

    // Format the provisioning data
    final data = [..._config.networkKey, ...keyIndex, ...flags, ...ivIndex, ..._config.unicastAddress];

    // Store network configuration in node
    _node.networkKey = Uint8List.fromList(_config.networkKey);
    _node.keyIndex = (keyIndex[0] << 8) | keyIndex[1];
    _node.flags = flags;
    _node.ivIndex = ivIndex;
    _node.unicastAddress = (_config.unicastAddress[0] << 8) | _config.unicastAddress[1];
    _node.timeStampInMillis = DateTime.now().millisecondsSinceEpoch;

    _logger.log('Data:', tag: logTag);
    _logger.log('  Network Key: ${describeSecret(_config.networkKey)}', tag: logTag);
    _logger.log('  Key Index: 0x${keyIndex.toByteString()}', tag: logTag);
    _logger.log('  Flags: ${flags.toByteString()}', tag: logTag);
    _logger.log('  IV Index: ${ivIndex.toByteString()}', tag: logTag);
    _logger.log('  Unicast Address: ${_config.unicastAddress.toByteString()}', tag: logTag);

    // Encrypt the data
    final encryptedData = _ecdhHelper.encryptData(data);

    for (int attempt = 1; attempt <= _retryConfig.maxProvisioningDataAttempts; attempt++) {
      var reserving = false;
      try {
        try {
          await reconnectAndRediscoverServicesIfNeeded();

          if (!_addressesReserved) {
            reserving = true;
            await _config.reserveAddresses?.call(_node.provisioningCapabilities!.numberOfElements);
            reserving = false;
            _addressesReserved = true;
          }
          _logger.logStep(currentStepNotifier.value!, details: 'Sending Provisioning Data PDU');

          // Create a new completer for the provisioning data PDU
          _completeCompleter = Completer();

          await _sendProvisioningPdu(PduType.data, encryptedData);
          _logger.logStep(
            currentStepNotifier.value!,
            success: true,
            details: 'Network Key: ${_config.networkKey.length} bytes',
          );
          return;
        } on TimeoutException catch (_) {
          if (reserving) {
            rethrow;
          }
          if (attempt < _retryConfig.maxProvisioningDataAttempts) {
            _logger.log('Timeout sending provisioning data, retrying...', level: ChirpLogLevel.warning, tag: logTag);
            await Future.delayed(const Duration(milliseconds: 500));
          } else {
            throw TimeoutException('after ${_retryConfig.maxProvisioningDataAttempts} attempts');
          }
        }
      } catch (e) {
        final error = Exception('Failed to send provisioning data PDU: $e');
        _logger.logStep(currentStepNotifier.value!, success: false, details: error.toString());
        throw error;
      }
    }
  }

  /// Send a provisioning PDU to the device
  Future<void> _sendProvisioningPdu(int type, List<int> data) async {
    const logTag = 'Send Provisioning PDU';
    await _failIfProvisioningTimerExpired();
    _restartProvisioningTimer();

    // Create the PDU payload with the type and data
    final pduPayload = [type, ...data];

    // Segment the PDU with proxy PDU type 0x03 (ProxyPduType.provisioningPdu)
    final segments = _sarHelper.segmentPdu(ProxyPduType.provisioningPdu, pduPayload);

    _logger.log('Sending Provisioning PDU:', tag: logTag);
    _logger.log('  Type: 0x${type.toByteString()} (${PduType.getPduTypeName(type)})', tag: logTag);
    _logger.log('  Data: ${data.toByteString()}', tag: logTag);
    _logger.log('  Segments: ${segments.length}', tag: logTag);

    for (int segmentIndex = 0; segmentIndex < segments.length; segmentIndex++) {
      final segment = segments[segmentIndex];
      _logger.log('  Sending segment ${segmentIndex + 1}/${segments.length}: ${segment.toByteString()}', tag: logTag);

      try {
        await onSendData(segment).timeout(const Duration(seconds: 5));
      } on TimeoutException catch (_) {
        rethrow;
      } catch (e) {
        throw Exception('Failed to send segment ${segmentIndex + 1}: $e');
      }
    }

    _logger.log('Successfully sent all segments of the Provisioning PDU', tag: logTag);
  }

  /// Handle incoming provisioning PDUs from the device
  void _handleReceivedProvisioningPdu(List<int> data) {
    const logTag = 'PDU handler';
    if (data.isEmpty) {
      _logger.log('Received empty PDU', tag: logTag);
      return;
    }

    _logger.log('Processing PDU data (${data.length} bytes): ${data.toByteString()}', tag: logTag);
    _restartProvisioningTimer();

    try {
      // The first byte is the PDU type
      final pduType = data[0];
      final pduData = data.length > 1 ? data.sublist(1) : <int>[];

      final pduTypeName = PduType.getPduTypeName(pduType);
      _logger.log('Processing PDU type: 0x${pduType.toByteString()} ($pduTypeName)', tag: logTag);

      // Handle PDU based on PDU type
      switch (pduType) {
        case PduType.capabilities:
          _logger.log('Received Capabilities PDU: ${pduData.toByteString()}', tag: logTag);
          _capabilitiesCompleter?.complete(List<int>.from(pduData));
        case PduType.publicKey:
          _logger.log('Received Public Key PDU: ${pduData.toByteString()}', tag: logTag);
          _publicKeyCompleter?.complete(List<int>.from(pduData));
        case PduType.inputComplete:
          _logger.log('Received Input Complete PDU: ${pduData.toByteString()}', tag: logTag);
          final inputComplete = _inputCompleteCompleter;
          if (inputComplete != null && !inputComplete.isCompleted) {
            inputComplete.complete();
          }
        case PduType.confirmation:
          _logger.log('Received Confirmation PDU: ${pduData.toByteString()}', tag: logTag);
          _deviceConfirmation = List<int>.from(pduData);
          _confirmationCompleter?.complete(List<int>.from(pduData));
        case PduType.random:
          _logger.log('Received Random PDU: ${pduData.toByteString()}', tag: logTag);
          _randomCompleter?.complete(List<int>.from(pduData));
        case PduType.complete:
          _logger.log('Received Complete PDU', tag: logTag);
          _completeCompleter?.complete();
        case PduType.failed:
          String errorMessage = 'Provisioning failed';
          if (pduData.isNotEmpty) {
            final errorCode = pduData[0];
            final errorCodeName = PduErrorCode.getErrorCodeName(errorCode);
            errorMessage = 'Provisioning failed with error code: 0x${errorCode.toByteString()} ($errorCodeName)';
          }

          _logger.log(errorMessage, level: ChirpLogLevel.error, tag: logTag);
          _abortProvisioning(errorMessage);
        default:
          _logger.log('Received unknown PDU type: 0x${pduType.toByteString()}', tag: logTag);
      }
    } catch (e) {
      _logger.log('Error handling PDU: $e', level: ChirpLogLevel.error, tag: logTag);
    }
  }

  void _abortProvisioning(String errorMessage) {
    // Ensure all pending completers are errored to unblock any awaiting steps
    final exception = ProvisioningException(errorMessage);

    for (final completer in [
      _capabilitiesCompleter,
      _publicKeyCompleter,
      _inputCompleteCompleter,
      _confirmationCompleter,
      _randomCompleter,
      _completeCompleter,
    ]) {
      if (completer == null || completer.isCompleted) {
        continue;
      }
      // A step may not await its PDU yet, for example during the pause after the Invite; the error must not surface
      // as uncaught then. A step that awaits the future later still receives it.
      completer.future.ignore();
      completer.completeError(exception);
    }
  }
}

/// Thrown when a provisioning step fails.
class ProvisioningException implements Exception {
  /// Creates the exception with the failure description [message].
  ProvisioningException(this.message);

  /// Description of the failure.
  final String message;

  @override
  String toString() => 'ProvisioningError: $message';
}
