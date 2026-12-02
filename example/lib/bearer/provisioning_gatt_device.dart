import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Binds one provisioning attempt to one PB-GATT connection of the real adapter.
///
/// One discovery result preserves the native notification handle throughout the attempt.
/// A device drops its provisioning session with the link, so a disconnect or changed services
/// end the attempt. A changed connection requires a new wrapper and manager.
class ProvisioningGattDevice extends BluetoothDevice {
  ProvisioningGattDevice({required BluetoothDevice device}) : _device = device, super(remoteId: device.remoteId);

  final BluetoothDevice _device;
  Future<List<BluetoothService>>? _services;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;
  StreamSubscription<void>? _servicesResetSubscription;
  bool _discoveryStarted = false;
  bool _connectedObserved = false;
  bool _closed = false;
  String? _invalidReason;

  @override
  String get platformName => _device.platformName;

  @override
  String get advName => _device.advName;

  @override
  bool get isConnected => _device.isConnected;

  @override
  Stream<BluetoothConnectionState> get connectionState => _device.connectionState;

  @override
  int get mtuNow => _device.mtuNow;

  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    _ensureActive();
    await _device.connect(timeout: timeout, mtu: mtu, autoConnect: autoConnect);
    _ensureActive();
    _watchLifecycle();
  }

  @override
  Future<void> disconnect({int timeout = 35, bool queue = true, int androidDelay = 2000}) async {
    _invalidate('PB-GATT disconnected; start a new provisioning attempt');
    await _device.disconnect(timeout: timeout, queue: queue, androidDelay: androidDelay);
  }

  /// Cancels lifecycle observation when the owning provisioning attempt finishes.
  Future<void> close() async {
    _closed = true;
    _services = null;
    try {
      await Future.wait<void>([
        if (_connectionSubscription != null) Future<void>.sync(() => _connectionSubscription!.cancel()),
        if (_servicesResetSubscription != null) Future<void>.sync(() => _servicesResetSubscription!.cancel()),
      ]);
    } finally {
      _connectionSubscription = null;
      _servicesResetSubscription = null;
    }
  }

  @override
  Future<List<BluetoothService>> discoverServices({bool subscribeToServicesChanged = true, int timeout = 15}) async {
    _ensureActive();
    _watchLifecycle();
    final cached = _services;
    if (cached != null) {
      final services = await cached;
      _ensureActive();
      return services;
    }
    _discoveryStarted = true;
    final discovery = _discoverServices(subscribeToServicesChanged: subscribeToServicesChanged, timeout: timeout);
    _services = discovery;
    try {
      final services = await discovery;
      _ensureActive();
      return services;
    } catch (error, stackTrace) {
      if (identical(_services, discovery)) {
        _services = null;
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<List<BluetoothService>> _discoverServices({
    required bool subscribeToServicesChanged,
    required int timeout,
  }) async {
    final services = await _device.discoverServices(
      subscribeToServicesChanged: subscribeToServicesChanged,
      timeout: timeout,
    );
    _ensureActive();
    for (final service in services) {
      if (service.uuid != Guid(meshProvisioningServiceUuid)) {
        continue;
      }
      for (var index = 0; index < service.characteristics.length; index++) {
        final characteristic = service.characteristics[index];
        if (characteristic.uuid != Guid(meshProvisioningDataInUuid)) {
          continue;
        }
        if (characteristic is _ProvisioningDataIn && identical(characteristic.owner, this)) {
          continue;
        }
        service.characteristics[index] = _ProvisioningDataIn(
          characteristic: characteristic,
          owner: this,
          validateConnection: _ensureActive,
        );
      }
    }
    return services;
  }

  void _watchLifecycle() {
    _connectedObserved = _connectedObserved || _device.isConnected;
    _connectionSubscription ??= _device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.connected) {
        _connectedObserved = true;
      } else if (_discoveryStarted && _connectedObserved) {
        _invalidate('PB-GATT disconnected during provisioning; start a new provisioning attempt');
      }
    });
    _servicesResetSubscription ??= _device.onServicesReset.listen((_) {
      if (_discoveryStarted) {
        _invalidate('PB-GATT services changed during provisioning; start a new provisioning attempt');
      }
    });
  }

  void _invalidate(String reason) {
    _invalidReason ??= reason;
    _services = null;
  }

  void _ensureActive() {
    if (_closed) {
      throw StateError('PB-GATT provisioning attempt is closed');
    }
    final invalidReason = _invalidReason;
    if (invalidReason != null) {
      throw StateError(invalidReason);
    }
    if (_discoveryStarted && _connectedObserved && !_device.isConnected) {
      _invalidate('PB-GATT disconnected during provisioning; start a new provisioning attempt');
      throw StateError(_invalidReason!);
    }
  }
}

class _ProvisioningDataIn extends BluetoothCharacteristic {
  _ProvisioningDataIn({
    required BluetoothCharacteristic characteristic,
    required this.owner,
    required void Function() validateConnection,
  }) : _characteristic = characteristic,
       _validateConnection = validateConnection,
       super(
         remoteId: characteristic.remoteId,
         serviceUuid: characteristic.serviceUuid,
         characteristicUuid: characteristic.characteristicUuid,
         primaryServiceUuid: characteristic.primaryServiceUuid,
         instanceId: characteristic.instanceId,
       );

  final BluetoothCharacteristic _characteristic;
  final Object owner;
  final void Function() _validateConnection;

  @override
  CharacteristicProperties get properties => _characteristic.properties;

  @override
  Future<void> write(
    List<int> value, {
    bool withoutResponse = false,
    bool allowLongWrite = false,
    int timeout = 15,
  }) async {
    _validateConnection();
    await _characteristic.write(
      value,
      withoutResponse: withoutResponse,
      allowLongWrite: allowLongWrite,
      timeout: timeout,
    );
  }
}
