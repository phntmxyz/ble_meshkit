import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/network/mesh_keys_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_mesh_scanner.dart';

void main() {
  testWidgets('shows identity and reveals, copies and hides actual persisted keys', (tester) async {
    final controller = await _setup(tester);
    final identity = controller.networkIdentity!;
    const networkKey = '7dd7364cd842ad18c17c2b820c84c3d6';
    const appKey = 'cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';
    const deviceKey = 'efefefefefefefefefefefefefefefef';
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map<Object?, Object?>)['text']! as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    expect(find.text('Network ID: ${identity.networkIdHex}'), findsOneWidget);
    expect(find.text('NID: ${meshHex(identity.nid, 2)}'), findsOneWidget);
    expect(find.text('Directed NID: ${meshHex(identity.directedNid, 2)}'), findsOneWidget);
    expect(find.text(networkKey), findsNothing);

    await tester.tap(find.text('Show keys'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(SelectableText, networkKey), findsOneWidget);
    expect(find.widgetWithText(SelectableText, appKey), findsOneWidget);
    expect(find.widgetWithText(SelectableText, deviceKey), findsOneWidget);
    expect(find.text('AppKey 0xFFF'), findsOneWidget);
    expect(find.text('DeviceKey 0x0002'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy Network Key'));
    await tester.pump();
    expect(copied, networkKey);

    await tester.tap(find.text('Hide keys'));
    await tester.pumpAndSettle();
    expect(find.text(networkKey), findsNothing);
    expect(find.text(appKey), findsNothing);
    expect(find.text(deviceKey), findsNothing);
    final traffic = controller.traffic.entries.map((entry) => '${entry.message} ${entry.details}').join('\n');
    expect(traffic, isNot(contains(networkKey)));
    expect(traffic, isNot(contains(appKey)));
    expect(traffic, isNot(contains(deviceKey)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('clears revealed keys when the real controller replaces its local network', (tester) async {
    final controller = await _setup(tester);
    final originalIdentity = controller.networkIdentity!.networkIdHex;
    const originalKey = '7dd7364cd842ad18c17c2b820c84c3d6';
    await tester.tap(find.text('Show keys'));
    await tester.pumpAndSettle();
    expect(find.text(originalKey), findsOneWidget);

    await tester.runAsync(controller.resetNetwork);
    await tester.pumpAndSettle();

    expect(controller.networkIdentity!.networkIdHex, isNot(originalIdentity));
    expect(find.text('Network ID: ${controller.networkIdentity!.networkIdHex}'), findsOneWidget);
    expect(find.text(originalKey), findsNothing);
    expect(find.text('Show keys'), findsOneWidget);
    expect(find.text('Hide keys'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hiding and removing the panel handles a pending clipboard failure without late state updates', (
    tester,
  ) async {
    await _setup(tester);
    await tester.tap(find.text('Show keys'));
    await tester.pumpAndSettle();
    final copied = Completer<void>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        await copied.future;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.byTooltip('Copy Network Key'));
    final hide = find.text('Hide keys');
    expect(hide, findsOneWidget);
    await tester.tap(hide);
    await tester.pumpWidget(const SizedBox.shrink());
    copied.completeError(StateError('Clipboard unavailable'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}

Future<MeshController> _setup(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final scanner = FakeMeshScanner();
  final controller = (await tester.runAsync(() async {
    final controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
    final storage = controller.network.getStorage();
    await storage.storeNetworkKey(HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6'));
    await storage.storeAppKey(0xfff, List.filled(16, 0xcd));
    await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'node-two', unicastAddress: 2));
    await storage.storeDeviceKey([0, 2], List.filled(16, 0xef));
    await controller.initialize();
    return controller;
  }))!;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(controller.close);
    await scanner.close();
  });
  expect(controller.initialized, isTrue);
  expect(controller.lastError, isNull);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: MeshKeysPanel(controller: controller)),
      ),
    ),
  );
  await tester.pump();
  return controller;
}
