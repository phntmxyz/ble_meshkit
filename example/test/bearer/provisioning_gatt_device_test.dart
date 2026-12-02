import 'dart:async';

import 'package:ble_meshkit_example/bearer/provisioning_gatt_device.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_blue_max_platform_interface/flutter_blue_max_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_provisioning_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGattEvents events;
  setUp(() => events = FakeGattEvents.install());

  group('ProvisioningGattDevice', () {
    test('keeps the actual native notification stream receiving after repeated service discovery', () async {
      final native = _nativeDevice(changeHandlesOnDiscovery: true, nativeNotifications: events.notifications);
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();
      final firstServices = await device.discoverServices();
      final dataOut = firstServices.first.characteristics.last;
      final received = <List<int>>[];
      final subscription = dataOut.onValueReceived.listen(received.add);
      addTearDown(subscription.cancel);

      final repeatedServices = await device.discoverServices();
      const capabilities = [0x03, 0x01, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0];
      native.emitDataOut(capabilities);

      expect(received, [capabilities]);
      expect(native.discoveryCalls, 1);
      expect(repeatedServices, same(firstServices));
      expect(repeatedServices.first.characteristics.last, same(dataOut));
    });

    test('shares one in-flight native discovery between concurrent callers', () async {
      final native = _nativeDevice(changeHandlesOnDiscovery: true);
      final gate = Completer<void>();
      native.beforeDiscovery = () async => await gate.future;
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();

      final first = device.discoverServices(subscribeToServicesChanged: false, timeout: 8);
      final second = device.discoverServices();
      expect(native.discoveryCalls, 1);
      gate.complete();
      final results = await Future.wait([first, second]);

      expect(results.first, same(results.last));
      expect(native.discoveryOptions, (subscribeToServicesChanged: false, timeout: 8));
      expect(native.discoveryCalls, 1);
    });

    test('retries a failed native discovery within the same connection', () async {
      final native = _nativeDevice(changeHandlesOnDiscovery: true);
      native.beforeDiscovery = () async {
        if (native.discoveryCalls == 1) {
          throw StateError('native discovery failed');
        }
      };
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();

      await expectLater(device.discoverServices(), throwsStateError);
      final services = await device.discoverServices();

      expect(native.discoveryCalls, 2);
      expect(services.first.characteristics.last, same(native.dataOut));
      expect(await device.discoverServices(), same(services));
      expect(native.discoveryCalls, 2);
    });

    test('requires a fresh attempt after disconnect and discovers fresh native handles there', () async {
      final native = _nativeDevice(changeHandlesOnDiscovery: true);
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();
      final firstDataIn = await _dataIn(device);
      final firstInstance = native.dataOut.instanceId;

      await native.disconnect();
      await expectLater(device.connect(), throwsStateError);
      await expectLater(device.discoverServices(), throwsStateError);
      await expectLater(firstDataIn.write([0x03, 0x00, 0x0A]), throwsStateError);
      expect(native.dataIn.writes, isEmpty);
      await device.close();

      final fresh = ProvisioningGattDevice(device: native);
      addTearDown(fresh.close);
      await fresh.connect();
      final services = await fresh.discoverServices();

      expect(native.discoveryCalls, 2);
      expect(services.first.characteristics.last.instanceId, isNot(firstInstance));
      expect(services.first.characteristics.last, same(native.dataOut));
    });

    test('rejects an in-flight discovery result after this device reports a services reset', () async {
      final native = _nativeDevice(changeHandlesOnDiscovery: true);
      final gate = Completer<void>();
      native.beforeDiscovery = () async => await gate.future;
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();
      final discovery = device.discoverServices();
      final failed = expectLater(discovery, throwsStateError);

      events.resets.add(BmBluetoothDevice(remoteId: native.remoteId, platformName: native.platformName));
      gate.complete();
      await failed;

      await expectLater(device.discoverServices(), throwsStateError);
      expect(native.discoveryCalls, 1);
    });

    test('rejects concurrent pending discovery results when the attempt closes', () async {
      final native = _nativeDevice();
      final gate = Completer<void>();
      native.beforeDiscovery = () async => await gate.future;
      final device = ProvisioningGattDevice(device: native);
      await device.connect();
      final first = expectLater(device.discoverServices(), throwsStateError);
      final concurrent = expectLater(device.discoverServices(), throwsStateError);

      await device.close();
      gate.complete();
      await Future.wait([first, concurrent]);

      expect(native.discoveryCalls, 1);
      expect(events.resets.hasListener, isFalse);
    });

    test('ignores another device services reset and cancels lifecycle subscriptions on close', () async {
      final native = _nativeDevice();
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      await device.connect();
      final services = await device.discoverServices();

      events.resets.add(BmBluetoothDevice(remoteId: const DeviceIdentifier('other-device'), platformName: null));
      expect(await device.discoverServices(), same(services));
      expect(events.resets.hasListener, isTrue);
      await device.close();

      expect(events.resets.hasListener, isFalse);
      await expectLater(device.connect(), throwsStateError);
      await expectLater(device.discoverServices(), throwsStateError);
    });

    test('delegates device identity, connection options, discovery and native characteristic handles', () async {
      final native = _nativeDevice();
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);

      await device.connect(timeout: const Duration(seconds: 12), mtu: 69);
      final services = await device.discoverServices(subscribeToServicesChanged: false, timeout: 8);
      final dataIn = services.first.characteristics.first;

      expect(device.remoteId, native.remoteId);
      expect(device.platformName, native.platformName);
      expect(device.advName, native.advName);
      expect(device.mtuNow, native.mtuNow);
      expect(device.isConnected, isTrue);
      expect(await device.connectionState.first, BluetoothConnectionState.connected);
      expect(native.connectOptions, (timeout: const Duration(seconds: 12), mtu: 69, autoConnect: false));
      expect(native.discoveryOptions, (subscribeToServicesChanged: false, timeout: 8));
      expect(dataIn.remoteId, native.dataIn.remoteId);
      expect(dataIn.serviceUuid, native.dataIn.serviceUuid);
      expect(dataIn.primaryServiceUuid, native.dataIn.primaryServiceUuid);
      expect(dataIn.characteristicUuid, native.dataIn.characteristicUuid);
      expect(dataIn.instanceId, native.dataIn.instanceId);
      expect(dataIn.properties, same(native.dataIn.properties));
      expect(services.first.characteristics.last, same(native.dataOut));
      expect(services.last.characteristics.single, same(native.unrelated));

      await device.disconnect(timeout: 6, queue: false, androidDelay: 0);

      expect(native.disconnectOptions, (timeout: 6, queue: false, androidDelay: 0));
      expect(device.isDisconnected, isTrue);
    });

    test('forwards written bytes and options unchanged', () async {
      final native = _nativeDevice();
      final device = ProvisioningGattDevice(device: native);
      addTearDown(device.close);
      final dataIn = await _dataIn(device);
      final bytes = [0x03, 0x00, 0x0A];

      await dataIn.write(bytes, withoutResponse: true, timeout: 7);

      expect(native.dataIn.writes.single.value, same(bytes));
      expect(native.dataIn.writes.single, (value: bytes, withoutResponse: true, allowLongWrite: false, timeout: 7));
    });
  });
}

Future<BluetoothCharacteristic> _dataIn(ProvisioningGattDevice device) async =>
    (await device.discoverServices()).first.characteristics.first;

FakeProvisioningDevice _nativeDevice({
  bool changeHandlesOnDiscovery = false,
  StreamController<BmCharacteristicData>? nativeNotifications,
}) {
  final device = FakeProvisioningDevice(
    changeHandlesOnDiscovery: changeHandlesOnDiscovery,
    nativeNotifications: nativeNotifications,
  );
  addTearDown(device.close);
  return device;
}
