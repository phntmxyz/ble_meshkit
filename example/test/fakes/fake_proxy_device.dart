import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_blue_max_platform_interface/flutter_blue_max_platform_interface.dart';

import 'fake_gatt_events.dart';
import 'fake_gatt_service.dart';

/// Proxy device with native I/O only: connection state, discovered handles, notification writes.
class FakeProxyDevice extends BluetoothDevice {
  FakeProxyDevice(this.nativeEvents, {String id = 'standard-proxy'}) : super.fromId(id) {
    dataIn = FakeProxyCharacteristic(this, meshProxyDataInUuid, instanceId: 10);
    dataOut = FakeProxyCharacteristic(this, meshProxyDataOutUuid, instanceId: 11);
  }

  final FakeGattEvents nativeEvents;
  final connections = StreamController<BluetoothConnectionState>.broadcast(sync: true);
  late final FakeProxyCharacteristic dataIn;
  late final FakeProxyCharacteristic dataOut;
  bool _connected = false;
  bool remainConnected = false;
  bool exposesProxyService = true;
  int connectAttempts = 0;
  final connectedBeforeConnect = <bool>[];
  int disconnectAttempts = 0;
  int discoveryCalls = 0;
  final connectEntered = Completer<void>();
  Future<void>? connectGate;
  void Function()? duringDiscovery;

  @override
  bool get isConnected => _connected;

  @override
  Stream<BluetoothConnectionState> get connectionState async* {
    yield _connected ? BluetoothConnectionState.connected : BluetoothConnectionState.disconnected;
    yield* connections.stream;
  }

  @override
  Future<void> connect({
    Duration timeout = const Duration(seconds: 35),
    int? mtu = 512,
    bool autoConnect = false,
  }) async {
    connectAttempts++;
    connectedBeforeConnect.add(_connected);
    _connected = true;
    connections.add(BluetoothConnectionState.connected);
    if (!connectEntered.isCompleted) {
      connectEntered.complete();
    }
    await connectGate;
  }

  @override
  Future<List<BluetoothService>> discoverServices({bool subscribeToServicesChanged = true, int timeout = 15}) async {
    discoveryCalls++;
    emitServices();
    duringDiscovery?.call();
    return [
      if (exposesProxyService) FakeGattService(Guid(meshProxyServiceUuid), [dataIn, dataOut]),
    ];
  }

  void emitServices({DeviceIdentifier? remoteId, int outputInstance = 11}) {
    final id = remoteId ?? this.remoteId;
    BmBluetoothCharacteristic characteristic(String uuid, int instanceId) => BmBluetoothCharacteristic(
      remoteId: id,
      serviceUuid: Guid(meshProxyServiceUuid),
      characteristicUuid: Guid(uuid),
      primaryServiceUuid: null,
      instanceId: instanceId,
      descriptors: [],
      properties: BmCharacteristicProperties(
        broadcast: false,
        read: false,
        writeWithoutResponse: uuid == meshProxyDataInUuid,
        write: false,
        notify: uuid == meshProxyDataOutUuid,
        indicate: false,
        authenticatedSignedWrites: false,
        extendedProperties: false,
        notifyEncryptionRequired: false,
        indicateEncryptionRequired: false,
      ),
    );
    nativeEvents.services.add(
      BmDiscoverServicesResult(
        remoteId: id,
        services: [
          if (exposesProxyService)
            BmBluetoothService(
              remoteId: id,
              serviceUuid: Guid(meshProxyServiceUuid),
              primaryServiceUuid: null,
              characteristics: [
                characteristic(meshProxyDataInUuid, 10),
                characteristic(meshProxyDataOutUuid, outputInstance),
              ],
            ),
          BmBluetoothService(remoteId: id, serviceUuid: Guid('180f'), primaryServiceUuid: null, characteristics: []),
        ],
        success: true,
        errorCode: 0,
        errorString: '',
      ),
    );
  }

  @override
  Future<void> disconnect({int timeout = 35, bool queue = true, int androidDelay = 2000}) async {
    disconnectAttempts++;
    if (!remainConnected) {
      _connected = false;
      connections.add(BluetoothConnectionState.disconnected);
    }
  }

  Future<void> close() async {
    await connections.close();
    await dataIn.values.close();
    await dataOut.values.close();
  }
}

class FakeProxyCharacteristic extends BluetoothCharacteristic {
  FakeProxyCharacteristic(FakeProxyDevice device, String uuid, {required int instanceId})
    : super(
        remoteId: device.remoteId,
        serviceUuid: Guid(meshProxyServiceUuid),
        characteristicUuid: Guid(uuid),
        instanceId: instanceId,
      );

  final values = StreamController<List<int>>.broadcast(sync: true);
  final writes = <List<int>>[];
  bool failNotifications = false;
  bool failDisableNotifications = false;
  Object? writeError;
  Future<void> Function(List<int>)? onWrite;
  int enableAttempts = 0;
  int disableAttempts = 0;

  @override
  CharacteristicProperties get properties => CharacteristicProperties(
    writeWithoutResponse: uuid == Guid(meshProxyDataInUuid),
    notify: uuid == Guid(meshProxyDataOutUuid),
  );

  @override
  Stream<List<int>> get onValueReceived => values.stream;

  @override
  Future<bool> setNotifyValue(bool notify, {int timeout = 15, bool forceIndications = false}) async {
    if (notify) {
      enableAttempts++;
    } else {
      disableAttempts++;
    }
    if (failNotifications || (!notify && failDisableNotifications)) {
      throw PlatformException(code: 'setNotifyValue', message: 'characteristic not found in service');
    }
    return true;
  }

  @override
  Future<void> write(
    List<int> value, {
    bool withoutResponse = false,
    bool allowLongWrite = false,
    int timeout = 15,
  }) async {
    writes.add(List.of(value));
    final error = writeError;
    if (error != null) {
      throw error;
    }
    await onWrite?.call(value);
  }
}
