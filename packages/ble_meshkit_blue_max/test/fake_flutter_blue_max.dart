import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake implementation of BluetoothDevice for testing purposes
// ignore: avoid_implementing_value_types
class FakeBluetoothDevice extends Fake implements BluetoothDevice {
  bool _isConnected = false;

  /// The `queue` argument of every [disconnect] call, in call order.
  final List<bool> disconnectQueueArguments = [];

  @override
  bool get isConnected => _isConnected;

  @override
  String get platformName => 'FakePlatformName';

  @override
  DeviceIdentifier get remoteId => const DeviceIdentifier('FakeRemoteId');

  @override
  Future<void> connect({Duration timeout = const Duration(seconds: 35), int? mtu = 512, bool autoConnect = false}) {
    _isConnected = true;
    return Future.value();
  }

  @override
  Future<void> disconnect({int timeout = 35, bool queue = true, int androidDelay = 2000}) {
    disconnectQueueArguments.add(queue);
    _isConnected = false;
    return Future.value();
  }
}

// Fake implementations for testing
class FakeBluetoothCharacteristic extends Fake implements BluetoothCharacteristic {
  FakeBluetoothCharacteristic({required this.uuid, required this.properties});

  @override
  final Guid uuid;

  @override
  final CharacteristicProperties properties;

  bool _isNotifying = false;
  @override
  bool get isNotifying => _isNotifying;

  final _valueController = StreamController<List<int>>.broadcast();
  @override
  Stream<List<int>> get onValueReceived => _valueController.stream;

  Future<void> Function(List<int> data)? overrideWrite;
  Future<List<int>> Function()? overrideRead;
  Future<bool> Function(bool notify)? overrideSetNotifyValue;

  /// Simulate receiving a value through notifications
  void simulateValueReceived(List<int> value) {
    if (_isNotifying) {
      _valueController.add(value);
    }
  }

  @override
  Future<void> write(
    List<int> value, {
    bool allowLongWrite = false,
    int timeout = 0,
    bool withoutResponse = false,
  }) async {
    if (overrideWrite != null) {
      await overrideWrite!(value);
    }
  }

  @override
  Future<List<int>> read({int timeout = 0}) async {
    if (overrideRead != null) {
      return await overrideRead!();
    }
    return [];
  }

  @override
  Future<bool> setNotifyValue(bool notify, {bool forceIndications = false, int timeout = 0}) async {
    if (overrideSetNotifyValue != null) {
      return await overrideSetNotifyValue!(notify);
    }
    _isNotifying = notify;
    return true;
  }
}

class FakeBluetoothService extends Fake implements BluetoothService {
  FakeBluetoothService({required this.uuid, required this.characteristics});

  @override
  final Guid uuid;

  @override
  final List<BluetoothCharacteristic> characteristics;
}

// Mock implementation of BluetoothCharacteristicProperties
class MockBluetoothCharacteristicProperties implements CharacteristicProperties {
  const MockBluetoothCharacteristicProperties({
    required this.write,
    required this.writeWithoutResponse,
    required this.notify,
    required this.indicate,
    required this.broadcast,
    required this.read,
    required this.authenticatedSignedWrites,
    required this.extendedProperties,
    required this.notifyEncryptionRequired,
    required this.indicateEncryptionRequired,
  });

  @override
  final bool write;

  @override
  final bool writeWithoutResponse;

  @override
  final bool notify;

  @override
  final bool indicate;

  @override
  final bool broadcast;

  @override
  final bool read;

  @override
  final bool authenticatedSignedWrites;

  @override
  final bool extendedProperties;

  @override
  final bool notifyEncryptionRequired;

  @override
  final bool indicateEncryptionRequired;
}

/// Fake device that exposes a fixed list of GATT services
class TestBluetoothDevice extends FakeBluetoothDevice {
  TestBluetoothDevice({required List<BluetoothService> services}) : _servicesList = services;

  final List<BluetoothService> _servicesList;

  @override
  Stream<List<BluetoothService>> get services => Stream.value(_servicesList);

  @override
  Future<List<BluetoothService>> discoverServices({bool subscribeToServicesChanged = false, int timeout = 0}) async {
    return _servicesList;
  }
}

/// Creates a test device with the mesh proxy service and characteristics
TestBluetoothDevice createMeshProxyTestDevice() {
  final proxyDataInCharacteristic = FakeBluetoothCharacteristic(
    uuid: Guid(meshProxyDataInUuid),
    properties: const MockBluetoothCharacteristicProperties(
      write: true,
      writeWithoutResponse: true,
      notify: false,
      indicate: false,
      broadcast: false,
      read: false,
      authenticatedSignedWrites: false,
      extendedProperties: false,
      notifyEncryptionRequired: false,
      indicateEncryptionRequired: false,
    ),
  );

  final proxyDataOutCharacteristic = FakeBluetoothCharacteristic(
    uuid: Guid(meshProxyDataOutUuid),
    properties: const MockBluetoothCharacteristicProperties(
      write: false,
      writeWithoutResponse: false,
      notify: true,
      indicate: false,
      broadcast: false,
      read: false,
      authenticatedSignedWrites: false,
      extendedProperties: false,
      notifyEncryptionRequired: false,
      indicateEncryptionRequired: false,
    ),
  );

  final proxyService = FakeBluetoothService(
    uuid: Guid(meshProxyServiceUuid),
    characteristics: [proxyDataInCharacteristic, proxyDataOutCharacteristic],
  );

  return TestBluetoothDevice(services: [proxyService]);
}
