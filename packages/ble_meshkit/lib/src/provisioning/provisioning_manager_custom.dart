import 'dart:async';

import 'package:ble_meshkit/src/provisioning/provisioning_logger.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';

/// Provisioning manager that communicates over a bearer supplied by the caller.
///
/// Uses a callback interface to connect, send/receive raw bytes, and
/// disconnect. Incoming data should be forwarded to [handleReceivedData].
class ProvisioningManagerCustom extends ProvisioningManager {
  /// Create a provisioning manager for a caller-supplied bearer.
  ///
  /// - [deviceUuid]: UUID of the unprovisioned device.
  /// - [config]: network configuration used when sending provisioning data
  ///   (network key, IV index, unicast address).
  /// - [retryConfig]: optional retry configuration for timeouts.
  /// - [selectMethod]: chooses the authentication once the capabilities are
  ///   known, No OOB without it.
  /// - [callback]: transport interface of the bearer.
  ProvisioningManagerCustom({
    required super.deviceUuid,
    required super.config,
    super.retryConfig,
    super.selectMethod,
    required this.callback,
  });

  /// Transport callback used to connect, send bytes, and receive data.
  ///
  /// The [callback] must:
  /// - implement `connect` to open the underlying channel,
  /// - implement `onSendData` to transmit a provisioning PDU segment,
  /// - expose `receiveData` stream to deliver incoming bytes,
  /// - implement `disconnect` to close the channel, and
  /// - optionally implement `ensureConnected` to restore a dropped link.
  final ProvisioningManagerCallback callback;
  final ProvisioningLogger _logger = ProvisioningLogger();
  StreamSubscription? _channelSubscription;

  /// Start the provisioning over the supplied bearer.
  ///
  /// Subscribes to incoming data, connects via the [callback], runs the
  /// provisioning flow, and then disconnects. Throws an exception if the flow
  /// fails at any step.
  @override
  Future<void> startProvisioning() async {
    Exception? error;
    try {
      if (_channelSubscription == null) {
        _channelSubscription = callback.receiveData.listen((bytes) {
          handleReceivedData(bytes);
        });
        await callback.connect();
      }

      await startProvisioningFlow();

      // Set the node as provisioned
      setNodeAsProvisioned();
    } catch (e) {
      _logger.logProvisioningFailure(e);
      if (e is Exception) {
        error = e;
      } else {
        error = Exception('Provisioning failed with error: $e');
      }
    } finally {
      await _channelSubscription?.cancel();
      _channelSubscription = null;
      await callback.disconnect();
    }

    if (error != null) {
      throw error;
    }
  }

  /// Lets the bearer restore its link, see [ProvisioningManagerCallback.ensureConnected].
  @override
  Future<void> reconnectAndRediscoverServicesIfNeeded() async {
    await callback.ensureConnected?.call();
  }

  /// Send a provisioning PDU segment over the bearer using the provided [data].
  ///
  /// The [data] must be a complete segment as produced by the SAR helper in
  /// [ProvisioningManager].
  @override
  Future<void> onSendData(List<int> data) async {
    await callback.onSendData(data);
  }
}
