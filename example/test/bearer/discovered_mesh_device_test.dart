import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reads standard Network ID service data for a full proxy UUID', () {
    final device = _device([
      0x00,
      0x3e,
      0xca,
      0xff,
      0x67,
      0x2f,
      0x67,
      0x33,
      0x70,
    ], serviceUuid: '00001828-0000-1000-8000-00805f9b34fb');

    expect(device.supportsProxy, isTrue);
    expect(device.advertisedNetworkIdHex, '3ecaff672f673370');
  });

  test('does not interpret missing, malformed or other identity types as Network ID', () {
    for (final bytes in [
      null,
      <int>[],
      [0x00],
      [0x00, ...List<int>.filled(7, 0)],
      [0x00, ...List<int>.filled(9, 0)],
      [0x01, ...List<int>.filled(8, 0)],
      [0x01, ...List<int>.filled(16, 0)],
      [0x02, ...List<int>.filled(8, 0)],
      [0x03, ...List<int>.filled(16, 0)],
      [0xff, ...List<int>.filled(8, 0)],
      [0x00, ...List<int>.filled(7, 0), 256],
      [0x00, ...List<int>.filled(7, 0), -1],
    ]) {
      final device = _device(bytes);
      expect(device.advertisedNetworkIdHex, isNull, reason: 'Service data: $bytes');
      expect(device.proxyServiceData, bytes);
    }
  });

  test('copies raw proxy data for diagnostics without exposing a mutable advertisement', () {
    final bytes = [0x00, 0x3e, 0xca, 0xff, 0x67, 0x2f, 0x67, 0x33, 0x70];
    final device = _device(bytes);
    final diagnostic = device.proxyServiceData!;

    expect(() => diagnostic[0] = 0xff, throwsUnsupportedError);
    bytes[0] = 0x01;

    expect(diagnostic.first, 0x00);
    expect(device.proxyServiceData!.first, 0x01);
    expect(device.advertisedNetworkIdHex, isNull);
  });

  test('keeps unrelated service data out of proxy diagnostics', () {
    final device = _device([0x00, ...List<int>.filled(8, 0)], serviceUuid: '1827');

    expect(device.supportsProvisioning, isTrue);
    expect(device.supportsProxy, isFalse);
    expect(device.proxyServiceData, isNull);
    expect(device.advertisedNetworkIdHex, isNull);
  });
}

DiscoveredMeshDevice _device(List<int>? serviceData, {String serviceUuid = '1828'}) {
  return DiscoveredMeshDevice(
    ScanResult(
      device: BluetoothDevice.fromId('proxy'),
      advertisementData: AdvertisementData(
        advName: 'Standard proxy',
        txPowerLevel: null,
        appearance: null,
        connectable: true,
        manufacturerData: const {},
        serviceData: {if (serviceData != null) Guid(serviceUuid): serviceData},
        serviceUuids: const [],
      ),
      rssi: -50,
      timeStamp: DateTime.utc(2026, 10, 9),
    ),
  );
}
