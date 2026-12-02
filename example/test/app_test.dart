import 'dart:typed_data';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/app.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/network/network_page.dart';
import 'package:ble_meshkit_example/nodes/node_config_panel.dart';
import 'package:ble_meshkit_example/nodes/node_diagnostics_panel.dart';
import 'package:ble_meshkit_example/nodes/node_sig_panel.dart';
import 'package:ble_meshkit_example/nodes/nodes_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Element;
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_mesh_scanner.dart';

void main() {
  for (final width in [320.0, 1280.0]) {
    testWidgets('renders a real empty mesh workspace at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final scanner = FakeMeshScanner();
      late MeshController controller;
      await tester.runAsync(() async {
        controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
        await controller.initialize();
      });
      expect(controller.initialized, isTrue);
      expect(controller.lastError, isNull);

      await tester.pumpWidget(BleMeshKitApp(controller: controller));
      await tester.pump();
      expect(find.text('BLE Mesh Kit'), findsWidgets);
      expect(find.byType(width >= 900 ? NavigationRail : NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.runAsync(controller.close);
      await tester.pumpWidget(const SizedBox.shrink());
      await scanner.close();
    });

    testWidgets('network diagnostics and node states fit width $width', (tester) async {
      tester.view.physicalSize = Size(width, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final scanner = FakeMeshScanner();
      late MeshController controller;
      await tester.runAsync(() async {
        controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
        await controller.initialize();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NetworkPage(controller: controller)),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NodesPage(controller: controller)),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        await controller.network.getStorage().storeProvisionedDevice(
          ProvisionedMeshNode(
            uuid: 'fixture-node',
            nodeName: 'Test lamp',
            unicastAddress: 2,
            deviceKey: Uint8List(16),
            elements: {2: Element(elementAddress: 2)},
          ),
        );
        await controller.network.initialize();
      });
      controller.selectNode(2);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: NodeDiagnosticsPanel(controller: controller)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Received node state'), findsOneWidget);
      expect(find.text('Not read yet'), findsNWidgets(6));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => NodesPage(controller: controller),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Broadcast · 0xFFFF'));
      await tester.pumpAndSettle();
      expect(controller.selectedNodeAddress, 0xFFFF);
      expect(controller.selectedNode, isNull);
      expect(find.byType(NodeConfigPanel), findsNothing);
      expect(find.byType(NodeDiagnosticsPanel), findsNothing);
      expect(find.text('Remove node'), findsNothing);
      final destination = find.descendant(
        of: find.byType(NodeSigPanel),
        matching: find.widgetWithText(TextFormField, 'Destination address'),
      );
      expect(tester.widget<TextFormField>(destination).controller!.text, '0xFFFF');
      expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Acknowledged message')).value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Test lamp · 0x0002'));
      await tester.pumpAndSettle();
      expect(controller.selectedNodeAddress, 2);
      expect(find.byType(NodeConfigPanel), findsOneWidget);
      expect(tester.widget<TextFormField>(destination).controller!.text, '0x0002');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.close);
      await scanner.close();
    });
  }
}
