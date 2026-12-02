import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// The Mesh Proxy GATT service of a `flutter_blue_max` device as a bearer of the mesh stack.
///
/// The stack reaches the device through [callback] only. Connecting discovers the Mesh Proxy
/// service and enables notifications on Data Out, Proxy PDUs are written to Data In without response.
/// One bearer serves one connection, a new connection needs a new bearer.
class ProxyGattBearer {
  /// Creates the bearer for [device], it connects and disconnects the device itself.
  ProxyGattBearer(this.device);

  /// The device whose Mesh Proxy service carries the Proxy PDUs.
  final BluetoothDevice device;

  final _logger = meshLogger.child(name: 'ProxyGattBearer');
  BluetoothCharacteristic? _proxyDataInCharacteristic;
  BluetoothCharacteristic? _proxyDataOutCharacteristic;
  StreamSubscription<List<int>>? _notificationSubscription;

  /// Hands the GATT link to `MeshNetworkManager.connectToProxy` or a `ProxyConnectionManagerCustom`.
  late final ProxyConnectionManagerCallback callback = ProxyConnectionManagerCallback(
    connect: _connect,
    disconnect: _disconnect,
    onSendData: _sendData,
    abortPendingWrite: _abortPendingWrite,
  );

  /// Connects to the [device] and resolves the Mesh Proxy Data In/Out characteristics.
  ///
  /// Throws when the service, a characteristic or one of their required properties is missing.
  Future<void> _connect() async {
    await device.connect(timeout: const Duration(seconds: 15));

    // Wait for connection to stabilize
    await Future.delayed(const Duration(seconds: 1));

    final services = await device.discoverServices();
    final proxyService = services.firstWhere(
      (service) => service.uuid.str.toLowerCase() == meshProxyServiceUuid.toLowerCase(),
      orElse: () => throw Exception('Mesh Proxy Service not found'),
    );
    _proxyDataInCharacteristic = proxyService.characteristics.firstWhere(
      (char) => char.uuid.str.toLowerCase() == meshProxyDataInUuid.toLowerCase(),
      orElse: () => throw Exception('Mesh Proxy Data In characteristic not found'),
    );
    _proxyDataOutCharacteristic = proxyService.characteristics.firstWhere(
      (char) => char.uuid.str.toLowerCase() == meshProxyDataOutUuid.toLowerCase(),
      orElse: () => throw Exception('Mesh Proxy Data Out characteristic not found'),
    );

    if (_proxyDataInCharacteristic?.properties.writeWithoutResponse != true) {
      throw Exception('Mesh Proxy Data In characteristic does not support write without response');
    }
    if (_proxyDataOutCharacteristic?.properties.notify != true) {
      throw Exception('Mesh Proxy Data Out characteristic does not support notifications');
    }

    await _setupNotifications();
    _notificationSubscription = _proxyDataOutCharacteristic!.onValueReceived.listen(
      callback.onReceiveData,
      onError: (Object error, StackTrace stackTrace) {
        _logger.error('Error in proxy notification', error: error, stackTrace: stackTrace);
      },
      onDone: () => _logger.info('Proxy notification subscription closed'),
    );
  }

  /// Set up notifications for the proxy data out characteristic
  Future<void> _setupNotifications() async {
    try {
      _logger.debug('Setting up proxy notifications...');
      await _proxyDataOutCharacteristic!.setNotifyValue(true);

      // Wait a moment for the notification setup to complete
      await Future.delayed(const Duration(milliseconds: 100));

      _logger.debug('Proxy notifications set up successfully');
    } catch (error, stackTrace) {
      _logger.error('Error setting up proxy notifications', error: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<List<int>?> _sendData(List<int> data) async {
    await _proxyDataInCharacteristic!.write(data, withoutResponse: true);
    // Small delay to prevent BLE stack overflow and GATT packet corruption
    await Future.delayed(const Duration(milliseconds: 10));
    return null;
  }

  /// Disconnects the [device] at once after a write timed out.
  ///
  /// Skips the operation queue of `flutter_blue_max`, in which disabling the notifications
  /// and a regular disconnect would wait behind the hanging write.
  Future<void> _abortPendingWrite() async {
    await device.disconnect(queue: false);
  }

  /// Disables the notifications and disconnects the [device].
  ///
  /// The device is disconnected even when the notifications cannot be disabled.
  Future<void> _disconnect() async {
    try {
      await _notificationSubscription?.cancel();
      _notificationSubscription = null;
      if (device.isConnected && _proxyDataOutCharacteristic != null) {
        await _proxyDataOutCharacteristic!.setNotifyValue(false);
      }
    } catch (error, stackTrace) {
      _logger.warning('Could not disable the proxy notifications', error: error, stackTrace: stackTrace);
    }
    await device.disconnect();
  }
}
