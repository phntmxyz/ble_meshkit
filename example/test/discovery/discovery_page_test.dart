import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/discovery/discovery_page.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Element;
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_provisioning_device.dart';

void main() {
  testWidgets('an unknown PB-GATT advertisement offers provisioning without assuming a proxy exists', (tester) async {
    final (:controller, device: _) = await _setup(tester, registered: false);

    expect(find.widgetWithText(Chip, 'PB-GATT'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Mesh Proxy'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Provision')).onPressed, isNotNull);
    expect(find.widgetWithText(OutlinedButton, 'Connect proxy'), findsNothing);
    expect(find.textContaining('Saved in this local mesh'), findsNothing);
    expect(controller.nodes, isEmpty);
  });

  testWidgets('a known PB-GATT advertisement can attempt real proxy discovery without another provisioning', (
    tester,
  ) async {
    final (:controller, :device) = await _setup(tester, registered: true);
    device.beforeDiscovery = () async => throw StateError('native proxy discovery reached');

    expect(find.widgetWithText(Chip, 'PB-GATT'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Mesh Proxy'), findsNothing);
    expect(find.text('Saved in this local mesh. Connect proxy to check the current GATT services.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Provision')).onPressed, isNull);
    final connect = find.widgetWithText(OutlinedButton, 'Connect proxy');
    expect(tester.widget<OutlinedButton>(connect).onPressed, isNotNull);
    expect(controller.hasProxy, isFalse);

    final completed = (await tester.runAsync(() async => Completer<void>()))!;
    void observeCompletion() {
      if (!controller.busy && !completed.isCompleted) {
        completed.complete();
      }
    }

    controller.addListener(observeCompletion);
    addTearDown(() => controller.removeListener(observeCompletion));
    await tester.runAsync(() async {
      tester.widget<OutlinedButton>(connect).onPressed!();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(find.text('Operation in progress'), findsOneWidget);
    expect(find.text('Connect Proxy GATT: GenieLight'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.runAsync(() async => await completed.future.timeout(const Duration(seconds: 5)));
    await tester.pump();
    await tester.pump();

    expect(device.connectCalls, 1);
    expect(device.discoveryCalls, 1);
    expect(controller.lastError, contains('native proxy discovery reached'));
    expect(controller.nodes.single.uuid, device.remoteId.str);
    expect(device.dataIn.writes, isEmpty);
    expect(controller.hasProxy, isFalse);
    expect(find.text('Connected'), findsNothing);
    expect(find.text('Operation in progress'), findsNothing);
  });

  testWidgets('an actual Proxy advertisement offers a connection without inventing local registration', (tester) async {
    final (:controller, device: _) = await _setup(tester, registered: false, services: ['1828']);

    expect(find.widgetWithText(Chip, 'PB-GATT'), findsNothing);
    expect(find.widgetWithText(Chip, 'Mesh Proxy'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Provision'), findsNothing);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Connect proxy')).onPressed, isNotNull);
    expect(find.textContaining('Saved in this local mesh'), findsNothing);
    expect(controller.nodes, isEmpty);
  });
}

Future<({MeshController controller, FakeProvisioningDevice device})> _setup(
  WidgetTester tester, {
  required bool registered,
  List<String> services = const ['1827'],
}) async {
  SharedPreferences.setMockInitialValues({});
  FakeGattEvents.install();
  final scanner = FakeMeshScanner();
  final device = FakeProvisioningDevice(id: 'registered-lamp');
  final controller = (await tester.runAsync(() async {
    final network = MeshNetworkManager();
    await network.initialize();
    if (registered) {
      await network.getStorage().storeProvisionedDevice(
        ProvisionedMeshNode(uuid: device.remoteId.str, unicastAddress: 2, elements: {2: Element(elementAddress: 2)}),
      );
    }
    final controller = MeshController(
      network: network,
      bearer: GattMeshBearer(scanner: scanner),
    );
    await controller.initialize();
    return controller;
  }))!;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await controller.close();
      await scanner.close();
      await device.close();
    });
  });
  scanner.results.add([
    ScanResult(
      device: device,
      advertisementData: AdvertisementData(
        advName: 'GenieLight',
        txPowerLevel: null,
        appearance: null,
        connectable: true,
        manufacturerData: const {},
        serviceData: const {},
        serviceUuids: services.map(Guid.new).toList(),
      ),
      rssi: -50,
      timeStamp: DateTime.utc(2026, 10, 9),
    ),
  ]);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => DiscoveryPage(controller: controller),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(controller.initialized, isTrue);
  expect(controller.lastError, isNull);
  return (controller: controller, device: device);
}
