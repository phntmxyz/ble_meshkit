import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_blue_max_platform_interface/flutter_blue_max_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_provisioning_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BLE Mesh Kit with actual PB-GATT provisioning', () {
    test('an attempt that fails before the Provisioning Data reserves no address', () async {
      final events = _setUp();
      final controller = await _controller();
      final device = _device(elements: 3, changeHandlesOnDiscovery: true, nativeNotifications: events.notifications);
      device.dataIn.beforeWrite = (bytes) async {
        if (device.dataIn.writes.length == 1) {
          return;
        }
        expect(bytes, [0x03, 0x02, 0, 0, 0, 0, 0]);
        throw StateError('native Start write failed');
      };

      expect(await controller.provision(_advertisement(device)), isNull);

      expect(device.discoveryCalls, 1);
      expect(controller.lastError, contains('native Start write failed'));
      expect(controller.lastActionSucceeded, isFalse);
      expect(device.dataIn.writes.length, 2);
      expect(controller.snapshot!.nextUnicastAddress, 2);
      expect(controller.provisioningAddress, isNull);
      expect(controller.nodes, isEmpty);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), isNull);
      expect(device.isConnected, isFalse);
      expect(device.connectCalls, 1);
      expect(controller.proxies, isEmpty);
      expect(events.notifications.hasListener, isFalse);
      final networkId = controller.networkIdentity!.networkIdHex;
      await controller.close();

      final restored = await _controller();
      expect(restored.networkIdentity!.networkIdHex, networkId);
      expect(restored.snapshot!.nextUnicastAddress, 2);
      expect(() => restored.validateProvisioningAddress(1), throwsStateError);
      expect(() => restored.validateProvisioningAddress(2), returnsNormally);
    });

    test(
      'audits only successful native Data In writes for this device and removes the observer after failure',
      () async {
        final events = _setUp();
        final controller = await _controller();
        final device = _device(elements: 1);
        var reachedNativeStart = false;

        BmCharacteristicData writtenEvent({
          DeviceIdentifier? remoteId,
          Guid? service,
          Guid? characteristic,
          bool success = true,
        }) {
          return BmCharacteristicData(
            remoteId: remoteId ?? device.remoteId,
            serviceUuid: service ?? Guid(meshProvisioningServiceUuid),
            characteristicUuid: characteristic ?? Guid(meshProvisioningDataInUuid),
            primaryServiceUuid: null,
            instanceId: device.dataIn.instanceId,
            // Deliberately malformed Data PDU: the production observer must report
            // it without interrupting provisioning or needing a fabricated session.
            value: [0x03, 0x07, 0x01],
            success: success,
            errorCode: success ? 0 : 1,
            errorString: success ? '' : 'native write rejected',
          );
        }

        Iterable<String> auditMessages() => controller.traffic.entries
            .where((entry) => entry.message.startsWith('PB-GATT data audit'))
            .map((entry) => entry.message);

        device.dataIn.beforeWrite = (bytes) async {
          if (device.dataIn.writes.length > 1) {
            expect(bytes, [0x03, 0x02, 0, 0, 0, 0, 0]);
            reachedNativeStart = true;
            throw StateError('native Start write failed');
          }
          expect(events.written.hasListener, isTrue);
          for (final ignoredEvent in [
            writtenEvent(remoteId: const DeviceIdentifier('another-native-device')),
            writtenEvent(service: Guid('180f')),
            writtenEvent(characteristic: Guid(meshProvisioningDataOutUuid)),
            writtenEvent(success: false),
          ]) {
            events.written.add(ignoredEvent);
            expect(auditMessages(), isEmpty);
          }

          events.written.add(writtenEvent());
          expect(auditMessages().single, endsWith('FAILED; invalid Provisioning Data length'));
        };

        await controller.provision(_advertisement(device));

        expect(reachedNativeStart, isTrue);
        expect(controller.lastError, contains('native Start write failed'));
        expect(device.dataIn.writes.length, 2);
        expect(device.isConnected, isFalse);
        expect(controller.provisioningAddress, isNull);
        expect(controller.nodes, isEmpty);
        expect(events.written.hasListener, isFalse);
        expect(auditMessages(), hasLength(1));

        events.written.add(writtenEvent());
        expect(auditMessages(), hasLength(1));
      },
    );

    test('starts with the method the selector chose for the reported capabilities', () async {
      _setUp();
      final controller = await _controller();
      // Static OOB information available.
      final device = _device(elements: 1, capabilities: [0, 1, 0, 0x01, 0, 0, 0, 0, 0, 0]);
      ProvisioningCapabilities? offered;
      device.dataIn.beforeWrite = (bytes) async {
        if (device.dataIn.writes.length > 1) {
          // Start: FIPS P-256, no OOB public key, static OOB, no action, no size.
          expect(bytes, [0x03, 0x02, 0x00, 0x00, 0x01, 0x00, 0x00]);
          throw StateError('stop after the Start PDU');
        }
      };

      await controller.provision(
        _advertisement(device),
        selectMethod: (caps) {
          offered = caps;
          return ProvisioningMethod(authentication: StaticOobAuthentication(List.filled(16, 0x5a)));
        },
      );

      expect(offered!.staticOOBInformationAvailable, isTrue);
      expect(controller.lastError, contains('stop after the Start PDU'));
      expect(
        controller.traffic.entries.map((entry) => entry.message),
        contains('Method for Standard provisioning fixture: static OOB of 16 bytes'),
      );
      expect(controller.nodes, isEmpty);
    });

    test('stops before the Start PDU when the selected method is not offered by the device', () async {
      _setUp();
      final controller = await _controller();
      final device = _device(elements: 1);

      await controller.provision(
        _advertisement(device),
        selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication([1, 2, 3])),
      );

      expect(controller.lastError, contains('no static OOB information'));
      expect(device.dataIn.writes, hasLength(1));
      expect(controller.snapshot!.nextUnicastAddress, 2);
      expect(controller.nodes, isEmpty);
    });

    test('rejects an already registered device before connecting even when another address is requested', () async {
      _setUp();
      final controller = await _controller();
      final device = _device(elements: 1);
      await controller.network.getStorage().storeProvisionedDevice(
        ProvisionedMeshNode(uuid: device.remoteId.str, unicastAddress: 2, elements: {2: Element(elementAddress: 2)}),
      );
      await controller.network.initialize();
      await controller.refresh();

      await controller.provision(_advertisement(device), unicastAddress: 3);

      expect(controller.lastError, contains('already registered in this local mesh'));
      expect(device.connectCalls, 0);
      expect(device.dataIn.writes, isEmpty);
      expect(controller.snapshot!.nextUnicastAddress, 3);
      expect(controller.nodes.single.uuid, device.remoteId.str);
    });
  });
}

FakeGattEvents _setUp() {
  SharedPreferences.setMockInitialValues({});
  return FakeGattEvents.install();
}

Future<MeshController> _controller() async {
  final scanner = FakeMeshScanner();
  final controller = MeshController(
    bearer: GattMeshBearer(scanner: scanner),
    meshClock: MeshClock(realNow: () => DateTime.utc(2026, 10, 9, 12)),
  );
  addTearDown(() async {
    await controller.close();
    await scanner.close();
  });
  await controller.initialize();
  expect(controller.lastError, isNull);
  return controller;
}

/// A device that answers the Invite with [elements] and, after the element count, the remaining 10 capability bytes
/// [capabilities]: by default FIPS P-256 only and no OOB.
FakeProvisioningDevice _device({
  required int elements,
  List<int> capabilities = const [0, 1, 0, 0, 0, 0, 0, 0, 0, 0],
  bool changeHandlesOnDiscovery = false,
  StreamController<BmCharacteristicData>? nativeNotifications,
}) {
  final device = FakeProvisioningDevice(
    changeHandlesOnDiscovery: changeHandlesOnDiscovery,
    nativeNotifications: nativeNotifications,
  );
  addTearDown(device.close);
  device.dataIn.afterWrite = () {
    if (device.dataIn.writes.length == 1) {
      // Literal peripheral response; the production manager parses capabilities.
      device.emitDataOut([0x03, 0x01, elements, ...capabilities]);
    }
  };
  return device;
}

DiscoveredMeshDevice _advertisement(FakeProvisioningDevice device) => DiscoveredMeshDevice(
  ScanResult(
    device: device,
    advertisementData: AdvertisementData(
      advName: 'Standard provisioning fixture',
      txPowerLevel: null,
      appearance: null,
      connectable: true,
      manufacturerData: const {},
      serviceData: const {},
      serviceUuids: [Guid(meshProvisioningServiceUuid)],
    ),
    rssi: -40,
    timeStamp: DateTime.utc(2026, 10, 9, 12),
  ),
);
