import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_mesh_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DiscoveredMeshDevice', () {
    test('recognizes standard services without manufacturer data', () {
      final device = DiscoveredMeshDevice(_result('proxy', services: ['1828'], name: 'Standard proxy'));

      expect(device.supportsProxy, isTrue);
      expect(device.supportsProvisioning, isFalse);
      expect(device.name, 'Standard proxy');
      expect(device.id, 'proxy');
      expect(device.rssi, -50);
    });

    test('also recognizes full UUIDs and service-data advertisements', () {
      final provisioning = DiscoveredMeshDevice(
        _result('provisioning', services: ['00001827-0000-1000-8000-00805f9b34fb']),
      );
      final proxy = DiscoveredMeshDevice(
        _result(
          'proxy',
          serviceData: {
            Guid('1828'): [0, 1],
          },
        ),
      );

      expect(provisioning.supportsProvisioning, isTrue);
      expect(provisioning.name, 'provisioning');
      expect(proxy.supportsProxy, isTrue);
    });
  });

  group('GattMeshBearer', () {
    late FakeMeshScanner scanner;
    late GattMeshBearer bearer;

    setUp(() {
      scanner = FakeMeshScanner();
      bearer = GattMeshBearer(scanner: scanner);
    });

    tearDown(() async {
      await bearer.close();
      bearer.dispose();
      await scanner.close();
    });

    test('starts a timed scan for the two standard mesh services', () async {
      await bearer.startScan();

      expect(scanner.lastScan!.withServices, [Guid('1827'), Guid('1828')]);
      expect(scanner.lastScan!.timeout, GattMeshBearer.scanTimeout);
      expect(scanner.lastScan!.continuousUpdates, isTrue);
      expect(bearer.scanning, isTrue);
      await bearer.stopScan();
      expect(bearer.scanning, isFalse);
    });

    test('filters unrelated devices and updates discoveries by identity', () async {
      await bearer.initialize();
      scanner.results.add([
        _result('unrelated', services: ['180F']),
        _result('proxy', services: ['1828'], rssi: -80),
        _result('new', services: ['1827'], rssi: -30),
      ]);
      expect(bearer.discoveries.map((device) => device.id), ['new', 'proxy']);

      scanner.results.add([
        _result('proxy', services: ['1828'], rssi: -20),
      ]);
      expect(bearer.discoveries.map((device) => device.id), ['proxy', 'new']);
      expect(bearer.discoveries.first.rssi, -20);
    });

    test('initializes once and publishes adapter and asynchronous scan failures', () async {
      await bearer.initialize();
      await bearer.initialize();
      scanner.adapter.add(BluetoothAdapterState.on);
      expect(bearer.adapterState, BluetoothAdapterState.on);

      scanner.results.addError(StateError('permission denied'), StackTrace.current);
      expect(bearer.error, contains('permission denied'));
      scanner.scanning.addError(StateError('scan state unavailable'), StackTrace.current);
      expect(bearer.error, contains('scan state unavailable'));
      scanner.adapter.addError(StateError('adapter unavailable'), StackTrace.current);
      expect(bearer.error, contains('adapter unavailable'));
    });

    test('reports unsupported adapters without starting a scan', () async {
      scanner.supportResult = Future.value(false);
      await bearer.startScan();

      expect(bearer.error, contains('not supported'));
      expect(scanner.startScanCalls, 0);
    });

    test('catches a start failure and permits a subsequent scan attempt', () async {
      scanner.overrideStartScan = () async => throw StateError('Bluetooth is off');
      await bearer.startScan();
      expect(bearer.error, contains('Bluetooth is off'));
      expect(bearer.scanning, isFalse);

      scanner.overrideStartScan = null;
      await bearer.startScan();
      expect(bearer.error, isNull);
      expect(bearer.scanning, isTrue);
    });

    test('close cancels all subscriptions and prevents later scan requests', () async {
      await bearer.startScan();
      expect(scanner.results.hasListener, isTrue);
      expect(scanner.adapter.hasListener, isTrue);
      expect(scanner.scanning.hasListener, isTrue);
      await bearer.close();

      expect(scanner.results.hasListener, isFalse);
      expect(scanner.adapter.hasListener, isFalse);
      expect(scanner.scanning.hasListener, isFalse);
      expect(bearer.scanning, isFalse);
      await bearer.startScan();
      expect(scanner.startScanCalls, 1);
    });
  });
}

ScanResult _result(
  String id, {
  List<String> services = const [],
  Map<Guid, List<int>> serviceData = const {},
  String name = '',
  int rssi = -50,
}) {
  return ScanResult(
    device: BluetoothDevice.fromId(id),
    advertisementData: AdvertisementData(
      advName: name,
      txPowerLevel: null,
      appearance: null,
      connectable: true,
      manufacturerData: const {},
      serviceData: serviceData,
      serviceUuids: services.map(Guid.new).toList(),
    ),
    rssi: rssi,
    timeStamp: DateTime.utc(2026, 10, 9),
  );
}
