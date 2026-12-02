import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_flutter_blue_max.dart';

void main() {
  late MockMeshStorage mockStorage;
  late MeshNetworkContext networkContext;
  late TestBluetoothDevice fakeDevice;
  late Future<FakeBluetoothCharacteristic> fakeDataInCharacteristic;
  late Future<FakeBluetoothCharacteristic> fakeDataOutCharacteristic;

  final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
  final deviceKey = HexUtils.fromHex('00000000000000000000000000000000');
  final ivIndex = HexUtils.fromHex('12345678');

  setUp(() async {
    mockStorage = MockMeshStorage();
    networkContext = MeshNetworkContext(storage: mockStorage);
    addTearDown(networkContext.dispose);
    mockStorage.ivIndex = ivIndex;
    mockStorage.networkKey = netKey;

    // Create a test device with mesh proxy service
    fakeDevice = createMeshProxyTestDevice();
    mockStorage.deviceKeys = {
      [0x00, 0x02].toByteString(''): deviceKey,
    };

    // Get references to the characteristics for testing
    final services = await fakeDevice.discoverServices();
    final proxyService = services.firstWhere((s) => s.uuid.str.toLowerCase() == meshProxyServiceUuid.toLowerCase());
    fakeDataInCharacteristic = Future.value(
      proxyService.characteristics.firstWhere((c) => c.uuid.str.toLowerCase() == meshProxyDataInUuid.toLowerCase())
          as FakeBluetoothCharacteristic,
    );
    fakeDataOutCharacteristic = Future.value(
      proxyService.characteristics.firstWhere((c) => c.uuid.str.toLowerCase() == meshProxyDataOutUuid.toLowerCase())
          as FakeBluetoothCharacteristic,
    );
  });

  tearDown(() {
    mockStorage.deviceKeys.clear();
    mockStorage.appKeys = [];
    mockStorage.networkKey = [];
    mockStorage.ivIndex = [];
  });

  group('Gatt proxy connection manager', () {
    test('connect and disconnect should work', () async {
      // Create a proxy connection manager
      final proxyManager = ProxyConnectionManagerGatt(device: fakeDevice, networkContext: networkContext);

      // Track characteristic operations
      final writtenData = <List<int>>[];
      final dataInChar = await fakeDataInCharacteristic;
      dataInChar.overrideWrite = (List<int> data) async {
        writtenData.add(data);
      };

      // Connect to the device
      await proxyManager.connect();
      expect(proxyManager.isConnected, true);
      expect(fakeDevice.isConnected, true);

      // Verify that notifications were set up
      final dataOutChar = await fakeDataOutCharacteristic;
      expect(dataOutChar.isNotifying, true);

      // Verify that no data was written to the characteristic yet
      expect(writtenData, isEmpty);

      // Disconnect from the device
      await proxyManager.disconnect();
      expect(fakeDevice.isConnected, false);
      expect(dataOutChar.isNotifying, false);
    });

    test('disconnects the device when the notifications cannot be disabled', () async {
      final proxyManager = ProxyConnectionManagerGatt(device: fakeDevice, networkContext: networkContext);
      await proxyManager.connect();
      final dataOutChar = await fakeDataOutCharacteristic;
      dataOutChar.overrideSetNotifyValue = (notify) async => throw StateError('Notification write failed');

      await proxyManager.disconnect();

      expect(fakeDevice.isConnected, false);
      expect(proxyManager.isConnected, false);
      expect(proxyManager.meshTransport, isNull);
    });

    test('a ProxyGattBearer connects a callback proxy manager to the device', () async {
      final bearer = ProxyGattBearer(fakeDevice);
      final proxyManager = ProxyConnectionManagerCustom(
        callback: bearer.callback,
        networkContext: networkContext,
        mtu: SARHelper.defaultMtu,
      );
      final writtenData = <List<int>>[];
      final dataInChar = await fakeDataInCharacteristic;
      dataInChar.overrideWrite = (List<int> data) async {
        writtenData.add(data);
      };

      await proxyManager.connect();
      expect(fakeDevice.isConnected, true);
      expect((await fakeDataOutCharacteristic).isNotifying, true);

      await proxyManager.addAppKey(appKey: appKey, appKeyIndex: 0, dst: 0x0002);
      expect(writtenData, isNotEmpty);

      await proxyManager.disconnect();
      expect(fakeDevice.isConnected, false);
      expect(proxyManager.isConnected, false);
    });

    test('a timed-out write disconnects the device ahead of the operation queue', () async {
      final proxyManager = ProxyConnectionManagerCustom(
        callback: ProxyGattBearer(fakeDevice).callback,
        networkContext: networkContext,
        mtu: SARHelper.defaultMtu,
        writeTimeout: const Duration(milliseconds: 1),
      );
      await proxyManager.connect();
      final hangingWrite = Completer<void>();
      (await fakeDataInCharacteristic).overrideWrite = (_) => hangingWrite.future;
      final notifyChanges = <bool>[];
      (await fakeDataOutCharacteristic).overrideSetNotifyValue = (notify) async {
        notifyChanges.add(notify);
        return true;
      };

      await expectLater(
        proxyManager.addAppKey(appKey: appKey, appKeyIndex: 0, dst: 0x0002),
        throwsA(isA<TimeoutException>()),
      );

      expect(
        fakeDevice.disconnectQueueArguments.first,
        isFalse,
        reason: 'a queued disconnect waits behind the hanging write',
      );
      expect(notifyChanges, isEmpty, reason: 'disabling the notifications waits behind the hanging write as well');
      expect(fakeDevice.isConnected, false);
      expect(proxyManager.isConnected, false);
    });

    test('a device without the Mesh Proxy service fails to connect and is disconnected again', () async {
      final device = TestBluetoothDevice(services: []);
      final proxyManager = ProxyConnectionManagerGatt(device: device, networkContext: networkContext);

      await expectLater(proxyManager.connect(), throwsException);

      expect(proxyManager.isConnected, false);
      expect(device.isConnected, false);
    });

    test('addAppKey should send correct message', () async {
      // Create a proxy connection manager
      final proxyManager = ProxyConnectionManagerGatt(device: fakeDevice, networkContext: networkContext);

      // Track characteristic operations
      final writtenData = <List<int>>[];
      final dataInChar = await fakeDataInCharacteristic;
      dataInChar.overrideWrite = (List<int> data) async {
        writtenData.add(data);
      };

      // Connect to the device
      await proxyManager.connect();
      expect(proxyManager.isConnected, true);
      expect(fakeDevice.isConnected, true);

      // Clear any initial messages
      writtenData.clear();
      final seqBefore = await mockStorage.getNodeSequenceNumber(0x0001);
      expect(seqBefore, null);

      // Add app key
      await proxyManager.addAppKey(appKey: appKey, appKeyIndex: 0, dst: 0x0002);

      // Verify that data was written to the characteristic
      final seqAfter = await mockStorage.getNodeSequenceNumber(0x0001);
      expect(seqAfter, 1);
      expect(writtenData, isNotEmpty);

      // Verify connection is still active
      expect(fakeDevice.isConnected, true);

      // Disconnect
      await proxyManager.disconnect();
      expect(fakeDevice.isConnected, false);
    });
  });
}
