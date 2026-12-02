import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:chirp/chirp.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// The Mesh Provisioning GATT service of a `flutter_blue_max` device as a bearer of the mesh stack.
///
/// The stack reaches the device through [callback] only. Connecting resolves the provisioning
/// characteristics and enables notifications on `Mesh Provisioning Data Out`, PDUs are written to
/// `Mesh Provisioning Data In`. A dropped link is restored before the next provisioning step.
/// One bearer serves one provisioning attempt, a new attempt needs a new bearer.
class ProvisioningGattBearer {
  /// Creates the bearer for [device], which has to be connected before the provisioning starts.
  ProvisioningGattBearer(this.device);

  /// The device whose Mesh Provisioning service carries the provisioning PDUs.
  final BluetoothDevice device;

  final ProvisioningLogger _logger = ProvisioningLogger();
  final bool _logServices = false;
  BluetoothCharacteristic? _provisioningDataInCharacteristic;
  BluetoothCharacteristic? _provisioningDataOutCharacteristic;
  StreamSubscription<List<int>>? _notificationSubscription;
  final int _maxNotificationSetupAttempts = 3;

  /// Hands the GATT link to `MeshNetworkManager.provisionDevice` or a `ProvisioningManagerCustom`.
  ///
  /// Its `disconnect` only stops the notifications. The GATT link stays open for whoever connected the [device].
  late final ProvisioningManagerCallback callback = ProvisioningManagerCallback(
    connect: _setupNotifications,
    disconnect: _cleanupNotifications,
    onSendData: _sendData,
    ensureConnected: _reconnectAndRediscoverServicesIfNeeded,
  );

  /// Ensure the device is connected and the provisioning characteristics are resolved.
  ///
  /// Discovers the services once and again after every reconnect. A reconnect also
  /// enables the notifications again and moves an active subscription to the new
  /// characteristic instances. Throws when the device is not connected after this operation.
  Future<void> _reconnectAndRediscoverServicesIfNeeded() async {
    final reconnected = await device.connectionState.first != BluetoothConnectionState.connected;
    if (reconnected) {
      _logger.log('Reconnecting and rediscovering services...');
      await device.connect(timeout: const Duration(seconds: 15));
      await Future.delayed(const Duration(seconds: 1));
      if (await device.connectionState.first != BluetoothConnectionState.connected) {
        throw Exception('Device is disconnected after reconnection');
      }
    }

    // A discovery while a response is on its way would lose it, so the characteristics are kept while connected.
    final hasCharacteristics = _provisioningDataInCharacteristic != null && _provisioningDataOutCharacteristic != null;
    if (!reconnected && hasCharacteristics) {
      return;
    }

    final services = await device.discoverServices();
    if (_logServices) {
      _logger.logServices(services, printCharacteristics: true);
    }

    final provisioningService = services.firstWhere(
      (service) => service.uuid.str == meshProvisioningServiceUuid,
      orElse: () => throw Exception('Mesh Provisioning Service not found after reconnection'),
    );
    _provisioningDataInCharacteristic = provisioningService.characteristics.firstWhere(
      (char) => char.uuid.str == meshProvisioningDataInUuid,
      orElse: () => throw Exception('Mesh Provisioning Data In characteristic not found after reconnection'),
    );
    _provisioningDataOutCharacteristic = provisioningService.characteristics.firstWhere(
      (char) => char.uuid.str == meshProvisioningDataOutUuid,
      orElse: () => throw Exception('Mesh Provisioning Data Out characteristic not found after reconnection'),
    );
    // A discovery yields new characteristic instances, and notifications are matched to the instance
    // they were subscribed on. The device also disables its notifications when the link drops.
    if (_notificationSubscription != null) {
      await _enableNotifications();
      await _listenToNotifications();
    }
  }

  /// Enable and subscribe to notifications on the `Mesh Provisioning Data Out` characteristic.
  Future<void> _setupNotifications() async {
    const stepTag = 'Notification Setup';

    try {
      _logger.log('Starting notification setup process', tag: stepTag);
      // Check if device is connected before setting up notifications
      await _reconnectAndRediscoverServicesIfNeeded();

      await _enableNotifications();

      // Wait for notifications to be enabled
      await Future.delayed(const Duration(milliseconds: 500));

      await _listenToNotifications();

      // Wait for subscription to be properly established
      await Future.delayed(const Duration(milliseconds: 500));
      _logger.log('Notification subscription established on ${_provisioningDataOutCharacteristic!.uuid}', tag: stepTag);
    } catch (e) {
      throw Exception('Failed to setup notifications: $e');
    }
  }

  /// Enables notifications on the current `Mesh Provisioning Data Out` characteristic.
  Future<void> _enableNotifications() async {
    const stepTag = 'Notification Setup';
    bool notificationsEnabled = _provisioningDataOutCharacteristic?.isNotifying ?? false;
    if (notificationsEnabled) {
      _logger.log('Notifications already enabled, skipping setup', tag: stepTag);
      return;
    }
    for (int attempt = 1; attempt <= _maxNotificationSetupAttempts; attempt++) {
      try {
        _logger.log('Enabling notifications attempt $attempt', tag: stepTag);
        notificationsEnabled = await _provisioningDataOutCharacteristic!.setNotifyValue(true);
        _logger.log('Notifications enabled successfully on attempt $attempt', tag: stepTag);
        break;
      } catch (e) {
        _logger.log(
          'Failed to enable notifications on attempt $attempt: $e',
          level: ChirpLogLevel.warning,
          tag: stepTag,
        );
      }
    }
    if (!notificationsEnabled) {
      throw Exception('Failed to enable notifications after $_maxNotificationSetupAttempts attempts');
    }
  }

  /// Subscribes to the current `Mesh Provisioning Data Out` characteristic, replacing any previous subscription.
  Future<void> _listenToNotifications() async {
    const logTag = 'Notification Setup';
    if (_notificationSubscription != null) {
      _logger.log('Cancelling existing notification subscription', tag: logTag);
      await _notificationSubscription?.cancel();
      _notificationSubscription = null;
    }

    _logger.log('Creating new notification subscription', tag: logTag);
    _notificationSubscription = _provisioningDataOutCharacteristic!.onValueReceived.listen(
      callback.onReceiveData,
      onError: _handleNotificationError,
      onDone: () => _handleNotificationDone(logTag),
      cancelOnError: false,
    );
  }

  void _handleNotificationError(Object error) {
    _logger.log('Notification error: Error in notification subscription: $error', level: ChirpLogLevel.error);
  }

  void _handleNotificationDone(String logTag) {
    _logger.log('Notification subscription done/closed', tag: logTag);
  }

  /// Clean up notifications when provisioning is complete
  Future<void> _cleanupNotifications() async {
    const logTag = 'Notification cleanup';
    try {
      _logger.log('Starting cleanup process', tag: logTag);

      // Cancel the notification subscription
      if (_notificationSubscription != null) {
        _logger.log('Cancelling notification subscription', tag: logTag);
        await _notificationSubscription?.cancel();
        _notificationSubscription = null;
        _logger.log('Notification subscription cancelled', tag: logTag);
      }

      _logger.log('Cleanup completed', tag: logTag);
    } catch (e) {
      // Just log the error but don't throw, as we're cleaning up
      _logger.log('Error during cleanup: $e', level: ChirpLogLevel.warning, tag: logTag);
    }
  }

  /// Writes a provisioning PDU segment to the device via Data In.
  Future<List<int>?> _sendData(List<int> data) async {
    if (_provisioningDataInCharacteristic == null ||
        (!_provisioningDataInCharacteristic!.properties.write &&
            !_provisioningDataInCharacteristic!.properties.writeWithoutResponse)) {
      throw Exception('Provisioning Data In characteristic not found or not writable');
    }

    final withoutResponse = _provisioningDataInCharacteristic!.properties.writeWithoutResponse;
    await _provisioningDataInCharacteristic!.write(data, withoutResponse: withoutResponse);
    return null;
  }
}

extension _GattLogging on ProvisioningLogger {
  void logServices(List<BluetoothService> services, {bool printCharacteristics = false}) {
    const padding = '  ';
    log('=======================================');
    log('Services:');
    for (final service in services) {
      log('$padding=======================================');
      log('${padding}Service: ${service.uuid}');
      log('$padding=======================================');
      if (printCharacteristics) {
        for (final characteristic in service.characteristics) {
          logCharacteristicProperties(characteristic);
        }
      }
    }
  }

  void logCharacteristicProperties(BluetoothCharacteristic characteristic) {
    const padding = '    ';
    log('$padding=======================================');
    log('${padding}Characteristic properties: ${characteristic.uuid}');
    log('$padding|------------------|');
    log('$padding| Property | Value |');
    log('$padding|----------|-------|');
    log('$padding| Read | ${characteristic.properties.read} |');
    log('$padding| Write | ${characteristic.properties.write} |');
    log('$padding| Write Without Response | ${characteristic.properties.writeWithoutResponse} |');
    log('$padding| Notify | ${characteristic.properties.notify} |');
    log('$padding| Notify Encryption Required | ${characteristic.properties.notifyEncryptionRequired} |');
    log('$padding| Indicate | ${characteristic.properties.indicate} |');
    log('$padding| Indicate Encryption Required | ${characteristic.properties.indicateEncryptionRequired} |');
    log('$padding| Extended Properties | ${characteristic.properties.extendedProperties} |');
    log('$padding| Broadcast | ${characteristic.properties.broadcast} |');
    log('$padding| Authenticated Signed Writes | ${characteristic.properties.authenticatedSignedWrites} |');
    log('$padding=======================================');
  }
}
