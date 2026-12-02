import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_blue_max_platform_interface/flutter_blue_max_platform_interface.dart';

import 'fake_gatt_service.dart';

/// Native GATT I/O boundary; capabilities and provisioning run in the real mesh library.
class FakeProvisioningDevice extends BluetoothDevice {
  FakeProvisioningDevice({
    String id = 'native-provisioning-test',
    this.changeHandlesOnDiscovery = false,
    this.nativeNotifications,
  }) : super(remoteId: DeviceIdentifier(id)) {
    dataIn = _NativeDataIn(remoteId, state: _writeState);
    dataOut = _NativeDataOut(remoteId, values: _values, useNativeEvents: nativeNotifications != null);
    unrelated = _NativeDataIn(remoteId, serviceUuid: Guid('180F'));
  }

  late _NativeDataIn dataIn;
  late _NativeDataOut dataOut;
  late final _NativeDataIn unrelated;
  final bool changeHandlesOnDiscovery;
  final StreamController<BmCharacteristicData>? nativeNotifications;
  final _writeState = _NativeWriteState();
  final _values = StreamController<List<int>>.broadcast(sync: true);
  final _connections = StreamController<BluetoothConnectionState>.broadcast(sync: true);
  bool _connected = false;
  int connectCalls = 0;
  int disconnectCalls = 0;
  int discoveryCalls = 0;
  Future<void> Function()? beforeDiscovery;
  ({Duration timeout, int? mtu, bool autoConnect})? connectOptions;
  ({int timeout, bool queue, int androidDelay})? disconnectOptions;
  ({bool subscribeToServicesChanged, int timeout})? discoveryOptions;

  @override
  String get platformName => 'Native fixture';

  @override
  String get advName => 'Provisioning advertisement';

  @override
  bool get isConnected => _connected;

  @override
  int get mtuNow => 23;

  @override
  Stream<BluetoothConnectionState> get connectionState => Stream.multi((controller) {
    final subscription = _connections.stream.listen(controller.add, onDone: controller.close);
    controller.add(_connected ? BluetoothConnectionState.connected : BluetoothConnectionState.disconnected);
    controller.onCancel = subscription.cancel;
  });

  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    connectCalls++;
    connectOptions = (timeout: timeout, mtu: mtu, autoConnect: autoConnect);
    _connected = true;
    _connections.add(BluetoothConnectionState.connected);
  }

  @override
  Future<void> disconnect({int timeout = 35, bool queue = true, int androidDelay = 2000}) async {
    disconnectCalls++;
    disconnectOptions = (timeout: timeout, queue: queue, androidDelay: androidDelay);
    _connected = false;
    _connections.add(BluetoothConnectionState.disconnected);
  }

  @override
  Future<List<BluetoothService>> discoverServices({bool subscribeToServicesChanged = true, int timeout = 15}) async {
    discoveryCalls++;
    discoveryOptions = (subscribeToServicesChanged: subscribeToServicesChanged, timeout: timeout);
    await beforeDiscovery?.call();
    if (changeHandlesOnDiscovery) {
      dataIn = _NativeDataIn(remoteId, state: _writeState, instanceId: 17 + 2 * (discoveryCalls - 1));
      dataOut = _NativeDataOut(
        remoteId,
        values: _values,
        useNativeEvents: nativeNotifications != null,
        instanceId: 18 + 2 * (discoveryCalls - 1),
      );
    }
    return [
      FakeGattService(Guid(meshProvisioningServiceUuid), [dataIn, dataOut]),
      FakeGattService(Guid('180F'), [unrelated]),
    ];
  }

  /// Emits peripheral bytes using the current native characteristic identity.
  void emitDataOut(List<int> value) {
    final notifications = nativeNotifications;
    if (notifications == null) {
      dataOut.values.add(value);
      return;
    }
    notifications.add(
      BmCharacteristicData(
        remoteId: remoteId,
        serviceUuid: dataOut.serviceUuid,
        characteristicUuid: dataOut.characteristicUuid,
        primaryServiceUuid: dataOut.primaryServiceUuid,
        instanceId: dataOut.instanceId,
        value: value,
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
  }

  Future<void> close() async {
    await _connections.close();
    await _values.close();
  }
}

class _NativeDataIn extends BluetoothCharacteristic {
  _NativeDataIn(DeviceIdentifier remoteId, {Guid? serviceUuid, _NativeWriteState? state, int instanceId = 17})
    : _state = state ?? _NativeWriteState(),
      super(
        remoteId: remoteId,
        serviceUuid: serviceUuid ?? Guid(meshProvisioningServiceUuid),
        characteristicUuid: Guid(meshProvisioningDataInUuid),
        instanceId: instanceId,
      );

  final _NativeWriteState _state;

  List<({List<int> value, bool withoutResponse, bool allowLongWrite, int timeout})> get writes => _state.writes;
  void Function()? get afterWrite => _state.afterWrite;
  set afterWrite(void Function()? callback) => _state.afterWrite = callback;
  Future<void> Function(List<int>)? get beforeWrite => _state.beforeWrite;
  set beforeWrite(Future<void> Function(List<int>)? callback) => _state.beforeWrite = callback;

  @override
  final properties = CharacteristicProperties(writeWithoutResponse: true);

  @override
  Future<void> write(
    List<int> value, {
    bool withoutResponse = false,
    bool allowLongWrite = false,
    int timeout = 15,
  }) async {
    writes.add((value: value, withoutResponse: withoutResponse, allowLongWrite: allowLongWrite, timeout: timeout));
    await beforeWrite?.call(value);
    afterWrite?.call();
  }
}

class _NativeDataOut extends BluetoothCharacteristic {
  _NativeDataOut(DeviceIdentifier remoteId, {required this.values, required this.useNativeEvents, int instanceId = 18})
    : super(
        remoteId: remoteId,
        serviceUuid: Guid(meshProvisioningServiceUuid),
        characteristicUuid: Guid(meshProvisioningDataOutUuid),
        instanceId: instanceId,
      );

  final StreamController<List<int>> values;
  final bool useNativeEvents;

  @override
  bool get isNotifying => false;

  @override
  Stream<List<int>> get onValueReceived => useNativeEvents ? super.onValueReceived : values.stream;

  @override
  Future<bool> setNotifyValue(bool notify, {int timeout = 15, bool forceIndications = false}) async => true;
}

class _NativeWriteState {
  final writes = <({List<int> value, bool withoutResponse, bool allowLongWrite, int timeout})>[];
  void Function()? afterWrite;
  Future<void> Function(List<int>)? beforeWrite;
}
