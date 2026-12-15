import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/discovery/discovery_page.dart';
import 'package:ble_meshkit_example/discovery/provisioning_address_dialog.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Element;
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_provisioning_device.dart';

void main() {
  testWidgets('defaults to the next unused address after all existing elements', (tester) async {
    final (:controller, scanner: _) = await _setup(tester, nodes: [_node('existing', 2, elements: 3)]);
    final selection = await _openDialog(tester, controller);

    expect(find.text('Next unused primary address: 0x0005'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Provision'));
    await tester.pumpAndSettle();

    final result = await selection.future;
    expect(result, isNotNull);
    expect(result!.address, isNull);
    expect(result.setupAutomatically, isTrue);
    expect(controller.snapshot!.nextUnicastAddress, 5);
  });

  for (final input in ['7', '0x0007']) {
    testWidgets('validates manual addresses and accepts $input', (tester) async {
      final (:controller, scanner: _) = await _setup(tester, nodes: [_node('existing', 2, elements: 3)]);
      final selection = await _openDialog(tester, controller);
      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '0x0003');
      await tester.tap(find.widgetWithText(FilledButton, 'Provision'));
      await tester.pumpAndSettle();

      expect(tester.state<FormFieldState<String>>(find.byType(TextFormField)).hasError, isTrue);
      expect(selection.isCompleted, isFalse);

      await tester.tap(find.text('Set up models automatically'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), input);
      await tester.tap(find.widgetWithText(FilledButton, 'Provision'));
      await tester.pumpAndSettle();

      final result = await selection.future;
      expect(result?.address, 7);
      expect(result?.setupAutomatically, isFalse);
      expect(controller.snapshot!.nextUnicastAddress, 5);
    });
  }

  testWidgets('canceling address selection keeps the mesh allocation unchanged', (tester) async {
    final (:controller, scanner: _) = await _setup(tester);
    final selection = await _openDialog(tester, controller);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await selection.future, isNull);
    expect(controller.snapshot!.nextUnicastAddress, 2);
    expect(controller.nodes, isEmpty);
  });

  testWidgets('shows exhaustion and prevents provisioning when no address remains', (tester) async {
    final (:controller, scanner: _) = await _setup(tester, nodes: [_node('last-address', 0x7FFF)]);
    await _openDialog(tester, controller);

    expect(find.text('No unused unicast addresses remain in this network'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Provision')).onPressed, isNull);
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '0x0002');
    await tester.pump();
    expect(tester.state<FormFieldState<String>>(find.byType(TextFormField)).hasError, isTrue);
  });

  testWidgets('asks for the OOB method once the device reported its capabilities, also after its row was rebuilt', (
    tester,
  ) async {
    FakeGattEvents.install();
    final (:controller, :scanner) = await _setup(tester);
    final device = FakeProvisioningDevice(id: 'oob-lamp');
    addTearDown(() => tester.runAsync(device.close));
    List<int>? start;
    device.dataIn.afterWrite = () {
      if (device.dataIn.writes.length == 1) {
        // One element, FIPS P-256, static OOB information available.
        device.emitDataOut([0x03, 0x01, 1, 0, 1, 0, 0x01, 0, 0, 0, 0, 0, 0]);
      }
    };
    device.dataIn.beforeWrite = (bytes) async {
      if (device.dataIn.writes.length == 2) {
        start = bytes;
        throw StateError('stop after the Start PDU');
      }
    };
    scanner.results.add([_result(device: device)]);
    await tester.pumpWidget(
      MaterialApp(
        // Rebuilds on every controller change like the app, which replaces the device row while provisioning.
        home: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Scaffold(body: DiscoveryPage(controller: controller)),
        ),
      ),
    );
    await tester.pump();

    // Started outside the test clock, so the teardown can await the controller on real time.
    await tester.runAsync(() async {
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Provision')).onPressed!();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Provision').last);
    await _pumpUntil(tester, () => find.text('Provisioning method').evaluate().isNotEmpty);
    await tester.tap(find.byType(DropdownButtonFormField<AuthenticationOOBMethod>));
    // The progress bar of the busy page never settles.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Static OOB').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextFormField), '00112233445566778899aabbccddeeff');
    await tester.tap(find.text('Start'));
    await _pumpUntil(tester, () => !controller.busy);

    // Start: FIPS P-256, no OOB public key, static OOB, no action, no size.
    expect(start, [0x03, 0x02, 0x00, 0x00, 0x01, 0x00, 0x00]);
    expect(controller.lastError, contains('stop after the Start PDU'));
    expect(controller.nodes, isEmpty);
  });

  testWidgets('a registered lamp offers proxy connection while keeping provisioning disabled', (tester) async {
    final (:controller, :scanner) = await _setup(tester, nodes: [_node('test-lamp', 2)]);
    scanner.results.add([_result()]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiscoveryPage(controller: controller)),
      ),
    );
    await tester.pump();

    expect(find.text('Saved in this local mesh. Connect proxy to check the current GATT services.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Provision')).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Connect proxy')).onPressed, isNotNull);
    expect(find.text('Forget local node'), findsNothing);
  });
}

/// Pumps frames and lets real and test time pass until [done], for at most 5 seconds of each.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var step = 0; step < 50 && !done(); step++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<({MeshController controller, FakeMeshScanner scanner})> _setup(
  WidgetTester tester, {
  List<ProvisionedMeshNode> nodes = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final scanner = FakeMeshScanner();
  final controller = (await tester.runAsync(() async {
    final network = MeshNetworkManager();
    await network.initialize();
    for (final node in nodes) {
      await network.getStorage().storeProvisionedDevice(node);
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
    });
  });
  expect(controller.initialized, isTrue);
  expect(controller.lastError, isNull);
  return (controller: controller, scanner: scanner);
}

Future<Completer<({int? address, bool setupAutomatically})?>> _openDialog(
  WidgetTester tester,
  MeshController controller,
) async {
  final selection = Completer<({int? address, bool setupAutomatically})?>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selection.complete(
                await showDialog<({int? address, bool setupAutomatically})>(
                  context: context,
                  builder: (context) =>
                      ProvisioningAddressDialog(controller: controller, device: DiscoveredMeshDevice(_result())),
                ),
              );
            },
            child: const Text('Choose address'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Choose address'));
  await tester.pumpAndSettle();
  return selection;
}

ProvisionedMeshNode _node(String uuid, int address, {int elements = 1}) => ProvisionedMeshNode(
  uuid: uuid,
  unicastAddress: address,
  elements: {
    for (var offset = 0; offset < elements; offset++) address + offset: Element(elementAddress: address + offset),
  },
);

ScanResult _result({BluetoothDevice? device}) => ScanResult(
  device: device ?? BluetoothDevice.fromId('test-lamp'),
  advertisementData: AdvertisementData(
    advName: 'Test lamp',
    txPowerLevel: null,
    appearance: null,
    connectable: true,
    manufacturerData: const {},
    serviceData: const {},
    serviceUuids: [Guid('1827')],
  ),
  rssi: -50,
  timeStamp: DateTime.utc(2026, 10, 9),
);
