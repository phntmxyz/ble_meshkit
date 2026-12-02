import 'package:ble_meshkit_example/shared/mesh_value_input.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('binary states use a switch and update the command value', (tester) async {
    final controller = TextEditingController(text: '1');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeshValueInput(controller: controller, label: 'OnOff', minimum: 0, maximum: 1),
        ),
      ),
    );
    expect(find.byType(TextFormField), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(controller.text, '0');
    expect(find.text('Off · 0'), findsOneWidget);
    controller.text = '1';
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
  });

  testWidgets('slider and precise input stay synchronized without masking invalid input', (tester) async {
    final controller = TextEditingController(text: '-100');
    final form = GlobalKey<FormState>();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: form,
            child: MeshValueInput(controller: controller, label: 'Level', minimum: -32768, maximum: 32767),
          ),
        ),
      ),
    );
    expect(tester.widget<Slider>(find.byType(Slider)).value, -100);
    await tester.enterText(find.byType(TextFormField), '0x7FFF');
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 32767);
    await tester.drag(find.byType(Slider), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(int.parse(controller.text), lessThan(32767));
    expect(tester.widget<Slider>(find.byType(Slider)).value, int.parse(controller.text).toDouble());
    await tester.enterText(find.byType(TextFormField), '99999');
    await tester.pumpAndSettle();
    expect(controller.text, '99999');
    expect(form.currentState!.validate(), isFalse);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 32767);
  });

  testWidgets('identifiers can keep exact numeric input without a slider', (tester) async {
    final controller = TextEditingController(text: '1');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MeshValueInput(controller: controller, label: 'Scene', minimum: 1, maximum: 65535, showSlider: false),
        ),
      ),
    );
    expect(find.byType(Slider), findsNothing);
    await tester.enterText(find.byType(TextFormField), '0x1234');
    expect(controller.text, '0x1234');
  });
}
