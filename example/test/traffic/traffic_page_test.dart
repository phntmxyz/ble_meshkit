import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:ble_meshkit_example/traffic/traffic_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('renders recent traffic lazily and searches older retained entries', (tester) async {
    final store = MeshTrafficStore();
    addTearDown(store.dispose);
    for (var index = 0; index < 1000; index++) {
      store.add('RX', 'packet $index', isError: index == 0);
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TrafficPage(store: store)),
      ),
    );

    expect(find.text('packet 999'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, 'packet 0'), findsNothing);

    await tester.enterText(find.byType(TextField), 'packet 0');
    await tester.pump();

    expect(find.widgetWithText(SelectableText, 'packet 0'), findsOneWidget);
    expect(find.text('packet 999'), findsNothing);

    await tester.tap(find.text('Errors only'));
    await tester.pump();
    expect(find.widgetWithText(SelectableText, 'packet 0'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'packet 1');
    await tester.pump();
    expect(find.text('No matching events'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pauses the view while keeping new traffic in the production store', (tester) async {
    final store = MeshTrafficStore()..add('RX', 'before pause');
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TrafficPage(store: store)),
      ),
    );

    await tester.tap(find.text('Pause view'));
    await tester.pump();
    store.add('RX', 'during pause');
    await tester.pump();

    expect(store.entries.first.message, 'during pause');
    expect(find.text('before pause'), findsOneWidget);
    expect(find.text('during pause'), findsNothing);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.enterText(find.byType(TextField), ' before pause ');
    await tester.pump();
    expect(find.text('before pause'), findsOneWidget);
    await tester.tap(find.text('Copy visible log'));
    await tester.pump();
    expect(copied, contains('before pause'));
    expect(copied, isNot(contains('during pause')));
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();

    await tester.tap(find.text('Resume view'));
    await tester.pump();
    expect(find.text('during pause'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
