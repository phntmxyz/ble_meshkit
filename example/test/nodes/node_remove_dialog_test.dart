import 'dart:async';
import 'dart:typed_data';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/nodes/node_remove_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_mesh_scanner.dart';

void main() {
  testWidgets('confirm dialog allows offline removal of its fixed target and cancellation preserves it', (
    tester,
  ) async {
    final scanner = FakeMeshScanner();
    late MeshController controller;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await controller.close();
        await scanner.close();
      });
    });
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
      await controller.initialize();
      final storage = controller.network.getStorage();
      for (final address in [2, 3]) {
        final key = Uint8List.fromList(List.filled(16, address));
        await storage.storeProvisionedDevice(
          ProvisionedMeshNode(uuid: 'node-$address', unicastAddress: address, deviceKey: key),
        );
        await storage.storeDeviceKey([0, address], key);
      }
      await controller.network.initialize();
      await controller.refresh();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => NodeRemoveDialog.show(context, controller: controller, primaryAddress: 2),
              child: const Text('Open removal'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open removal'));
    await tester.pumpAndSettle();
    expect(find.text('Remove node 0x0002?'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Reset and remove')).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.nodes, hasLength(2));

    await tester.tap(find.text('Open removal'));
    await tester.pumpAndSettle();
    controller.selectNode(3);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(find.textContaining('Local removal only'), findsOneWidget);
    await tester.runAsync(() async {
      final completed = Completer<void>();
      void onChange() {
        if (!controller.busy && !completed.isCompleted) {
          completed.complete();
        }
      }

      controller.addListener(onChange);
      try {
        await tester.tap(find.text('Remove locally'));
        await completed.future.timeout(const Duration(seconds: 5));
      } finally {
        controller.removeListener(onChange);
      }
    });
    await tester.pumpAndSettle();
    expect(controller.lastError, isNull);
    expect(find.byType(NodeRemoveDialog), findsNothing);
    expect(controller.nodes.single.unicastAddress, 3);
    expect(controller.selectedNodeAddress, 3);
    expect(await tester.runAsync(() => controller.network.getStorage().getDeviceKey([0, 2])), isNull);
  });
}
