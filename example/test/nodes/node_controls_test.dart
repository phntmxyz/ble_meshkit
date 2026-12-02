import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_route.dart';
import 'package:ble_meshkit_example/nodes/node_config_panel.dart';
import 'package:ble_meshkit_example/nodes/node_setup_dialog.dart';
import 'package:ble_meshkit_example/nodes/node_sig_panel.dart';
import 'package:ble_meshkit_example/nodes/proxy_route_panel.dart';
import 'package:ble_meshkit_example/nodes/raw_message_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_mesh_scanner.dart';

void main() {
  testWidgets('typed group destinations default to unacknowledged but keep the override available', (tester) async {
    final controller = _controller(tester);
    controller.selectNode(2);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeSigPanel(controller: controller)),
        ),
      ),
    );
    final destination = find.widgetWithText(TextFormField, 'Destination address');
    final ack = find.widgetWithText(SwitchListTile, 'Acknowledged message');
    expect(tester.widget<SwitchListTile>(ack).value, isTrue);
    await tester.enterText(destination, '0xC000');
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(ack).value, isFalse);
    await tester.ensureVisible(ack);
    await tester.tap(ack);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(ack).value, isTrue);
    await tester.enterText(destination, '0x8000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Virtual destinations need a Label UUID'), findsOneWidget);
    expect(controller.traffic.entries, isEmpty);
  });

  testWidgets('saved group selection fills the SIG destination without sending', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller(tester);
    await controller.network.createGroup('Test lamps');
    final group = controller.groups.single;
    final beforeSelection = controller.traffic.entries.length;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeSigPanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.textContaining('Test lamps ·'));
    await tester.pumpAndSettle();
    final destination = tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Destination address'));
    expect(int.parse(destination.controller!.text.substring(2), radix: 16), group.address);
    expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Acknowledged message')).value, isFalse);
    expect(controller.traffic.entries.length, beforeSelection, reason: 'Choosing a group must not transmit');
  });

  testWidgets('raw vendor mode validates the separate opcode and company fields', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: RawMessagePanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.text('Advanced opcode and parameter input'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vendor / AppKey'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Standard opcode'), findsNothing);
    await tester.enterText(find.widgetWithText(TextFormField, 'Vendor opcode'), '64');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–63 (decimal or 0x hex)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Company ID'), '65536');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–65535 (decimal or 0x hex)'), findsOneWidget);
    expect(controller.traffic.entries, isEmpty);
  });

  testWidgets('route controls retain an unavailable pinned proxy and allow returning to automatic', (tester) async {
    final controller = _controller(tester);
    controller.setProxyRoute(MeshProxyRoute.pinned, proxyId: 'disconnected-lamp');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => ProxyRoutePanel(controller: controller),
          ),
        ),
      ),
    );
    expect(find.text('disconnected-lamp · disconnected'), findsOneWidget);
    await tester.tap(find.text('Direct only'));
    await tester.pumpAndSettle();
    expect(controller.proxyRoute, MeshProxyRoute.direct);
    expect(controller.pinnedProxyId, 'disconnected-lamp');
    await tester.tap(find.text('Pinned proxy'));
    await tester.pumpAndSettle();
    expect(find.text('disconnected-lamp · disconnected'), findsOneWidget);
    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();
    expect(controller.proxyRoute, MeshProxyRoute.automatic);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SIG controls select binary, continuous and identifier inputs from the command', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeSigPanel(controller: controller)),
        ),
      ),
    );
    expect(find.widgetWithText(SwitchListTile, 'OnOff'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.text('Generic OnOff'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light CTL').last);
    await tester.pumpAndSettle();
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(3));
    expect(sliders[0].value, 32768);
    expect(sliders[1].min, 800);
    expect(sliders[1].value, 4000);
    expect(sliders[2].min, -32768);

    await tester.tap(find.text('Light CTL'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scene Recall').last);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Scene number'), findsOneWidget);
  });

  testWidgets('vendor configuration exposes the company field only for supported operations', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.text('Composition data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bind AppKey').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(SwitchListTile, 'Vendor model'));
    await tester.tap(find.widgetWithText(SwitchListTile, 'Vendor model'));
    await tester.pumpAndSettle();
    final company = find.widgetWithText(TextFormField, 'Company ID');
    expect(company, findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Vendor Model ID'), findsOneWidget);
    await tester.enterText(company, '65536');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–65535 (decimal or 0x hex)'), findsOneWidget);
    await tester.ensureVisible(find.text('Bind AppKey'));
    await tester.tap(find.text('Bind AppKey'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unbind AppKey').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SwitchListTile, 'Vendor model'), findsOneWidget);
    expect(company, findsOneWidget);
    await tester.ensureVisible(find.text('Unbind AppKey'));
    await tester.tap(find.text('Unbind AppKey'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Composition data'), -200, scrollable: find.byType(Scrollable).last);
    await Scrollable.ensureVisible(tester.element(find.text('Composition data').last), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Composition data').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SwitchListTile, 'Vendor model'), findsNothing);
    expect(company, findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Send Config request')).onPressed, isNull);
  });

  testWidgets('configuration uses a switch for state but retains numeric TTL validation', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.text('Composition data'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Set secure beacon state'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set secure beacon state').last);
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);

    await tester.tap(find.text('Set secure beacon state'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Set default TTL'), -150, scrollable: find.byType(Scrollable).last);
    await Scrollable.ensureVisible(tester.element(find.text('Set default TTL')), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set default TTL').last);
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(Slider), findsNothing);
    await tester.enterText(find.byType(TextFormField), '1');
    await tester.pumpAndSettle();
    expect(find.text('TTL 1 is prohibited. Use 0 or 2–127.'), findsOneWidget);
  });

  testWidgets('SAR editor exposes every transmitter value and validates its range', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.text('Composition data'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Set SAR transmitter'), 250, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Set SAR transmitter').last);
    await tester.pumpAndSettle();
    expect(tester.widgetList<Slider>(find.byType(Slider)).map((slider) => slider.value), [5, 7, 2, 7, 1, 2, 0]);
    final count = find.widgetWithText(TextFormField, 'Unicast retransmissions count');
    await tester.ensureVisible(count);
    await tester.enterText(count, '16');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–15 (decimal or 0x hex)'), findsOneWidget);
    expect(controller.traffic.entries, isEmpty, reason: 'Editing must not send a configuration message');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Node Identity offers a subnet index and an explicit advertising switch', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await tester.tap(find.text('Composition data'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Set Node Identity'), 250, scrollable: find.byType(Scrollable).last);
    await Scrollable.ensureVisible(tester.element(find.text('Set Node Identity').last), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set Node Identity').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SwitchListTile, 'Node Identity advertising'), findsOneWidget);
    final index = find.widgetWithText(TextFormField, 'NetKey index');
    await tester.enterText(index, '4096');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–4095 (decimal or 0x hex)'), findsOneWidget);
    await tester.enterText(index, '0x123');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–4095 (decimal or 0x hex)'), findsNothing);
    expect(controller.traffic.entries, isEmpty);
  });

  testWidgets('heartbeat publication exposes validated values and explains local reception', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await _selectConfig(tester, 'Set heartbeat publication');
    expect(find.textContaining('No model subscription is needed'), findsOneWidget);
    expect(find.text('8 seconds'), findsOneWidget);
    final count = find.widgetWithText(TextFormField, 'Heartbeat count log');
    await tester.ensureVisible(count);
    await tester.enterText(count, '18');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–17 (decimal or 0x hex)'), findsOneWidget);
    await tester.enterText(count, '255');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0–17 (decimal or 0x hex)'), findsNothing);
    final destination = find.widgetWithText(TextFormField, 'Destination address');
    await tester.ensureVisible(destination);
    await tester.enterText(destination, '0x8000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Virtual publication requires a Label UUID'), findsOneWidget);
    expect(controller.traffic.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('virtual publication exposes vendor, UUID, credentials and retransmit inputs', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: NodeConfigPanel(controller: controller)),
        ),
      ),
    );
    await _selectConfig(tester, 'Set virtual publication');
    final vendor = find.widgetWithText(SwitchListTile, 'Vendor model');
    await tester.ensureVisible(vendor);
    await tester.tap(vendor);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Company ID'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'AppKey index'), findsOneWidget);
    final uuid = find.widgetWithText(TextFormField, 'Publication Label UUID');
    await tester.ensureVisible(uuid);
    await tester.enterText(uuid, 'abcd');
    await tester.pumpAndSettle();
    expect(find.text('Enter a 16-byte Label UUID'), findsOneWidget);
    await tester.enterText(uuid, '00112233-4455-6677-8899-aabbccddeeff');
    await tester.pumpAndSettle();
    expect(find.text('Enter a 16-byte Label UUID'), findsNothing);
    expect(find.widgetWithText(SwitchListTile, 'Friendship credentials'), findsOneWidget);
    final ttl = find.widgetWithText(TextFormField, 'Publish TTL (0–127 or 255 for default)');
    await tester.ensureVisible(ttl);
    await tester.enterText(ttl, '128');
    await tester.pumpAndSettle();
    expect(find.text('Use 0–127 or 255 for the node’s Default TTL.'), findsOneWidget);
    await tester.enterText(ttl, '255');
    await tester.pumpAndSettle();
    expect(find.text('Use 0–127 or 255 for the node’s Default TTL.'), findsNothing);
    final steps = find.widgetWithText(TextFormField, 'Retransmit interval steps');
    await tester.ensureVisible(steps);
    await tester.enterText(steps, '3');
    await tester.pumpAndSettle();
    expect(find.text('200 ms between retransmissions'), findsOneWidget);
    expect(controller.traffic.entries, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setup can be deferred without a proxy and explains how to resume', (tester) async {
    final controller = _controller(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => NodeSetupDialog.show(context, controller: controller, primaryAddress: 2),
              child: const Text('Open setup'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open setup'));
    await tester.pumpAndSettle();
    expect(find.text('Set up node 0x0002'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Start setup')).onPressed, isNull);
    expect(find.textContaining('Connect a Mesh Proxy'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeSetupDialog), findsNothing);
    expect(controller.busy, isFalse);
    expect(controller.traffic.entries, isEmpty);
  });
}

MeshController _controller(WidgetTester tester) {
  final scanner = FakeMeshScanner();
  final controller = MeshController(bearer: GattMeshBearer(scanner: scanner));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.close();
    await scanner.close();
  });
  return controller;
}

Future<void> _selectConfig(WidgetTester tester, String label) async {
  await tester.tap(find.text('Composition data'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text(label), 200, scrollable: find.byType(Scrollable).last);
  await Scrollable.ensureVisible(tester.element(find.text(label).last), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}
