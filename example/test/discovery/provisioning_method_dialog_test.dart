import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/discovery/provisioning_method_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Element;

void main() {
  testWidgets('offers No OOB only for a device without OOB', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(context, _capabilities(), step: step);
    await tester.pumpAndSettle();

    await tester.tap(find.text('No OOB'));
    await tester.pumpAndSettle();
    expect(find.text('Static OOB'), findsNothing);
    expect(find.textContaining('Output OOB'), findsNothing);
    expect(find.textContaining('Input OOB'), findsNothing);
    expect(find.text('Device public key from OOB'), findsNothing);
    await tester.tap(find.text('No OOB').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    final method = await selection;
    expect(method.authentication, isA<NoOobAuthentication>());
    expect(method.devicePublicKey, isNull);
  });

  testWidgets('returns the static OOB value and rejects partial bytes', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(context, _capabilities(staticOob: 0x01), step: step);
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Static OOB');

    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Enter whole bytes as hex digits'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '00 11:22 33445566778899aabbccddeeff');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    final authentication = (await selection).authentication;
    expect(authentication, isA<StaticOobAuthentication>());
    expect((authentication as StaticOobAuthentication).staticOob, HexUtils.fromHex('00112233445566778899aabbccddeeff'));
  });

  testWidgets('asks for the output value while provisioning and checks its characters', (tester) async {
    final context = await _pumpHost(tester);
    // Output OOB up to 4 digits, blink or numeric.
    final step = _step();
    final selection = ProvisioningMethodDialog.select(
      context,
      _capabilities(outputSize: 4, outputActions: OutputOOBAction.blink.value | OutputOOBAction.outputNumeric.value),
      step: step,
    );
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Output OOB: the device shows a value');
    await tester.tap(find.text('Blinking'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Showing a number').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    final authentication = (await selection).authentication as OutputOobAuthentication;
    expect(authentication.action, OutputOOBAction.outputNumeric);
    expect(authentication.size, 4);

    step.value = ProvisioningStep.authenticate;
    final value = authentication.readValue(OutputOOBAction.outputNumeric, 4);
    await tester.pumpAndSettle();
    expect(find.text('Enter the number the device shows.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '12a');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Use digits only'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '0042');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(await value, '0042');
  });

  testWidgets('fails the output OOB entry when the user cancels it', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(
      context,
      _capabilities(outputSize: 1, outputActions: OutputOOBAction.blink.value),
      step: step,
    );
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Output OOB: the device shows a value');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    final authentication = (await selection).authentication as OutputOobAuthentication;

    step.value = ProvisioningStep.authenticate;
    final value = authentication.readValue(OutputOOBAction.blink, 1);
    await tester.pumpAndSettle();
    expect(find.text('Count how often the device blinks.'), findsOneWidget);
    final canceled = expectLater(value, throwsStateError);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await canceled;
  });

  testWidgets('shows the input value with what to do at the device', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(
      context,
      _capabilities(inputSize: 6, inputActions: InputOOBAction.inputAlphaNumeric.value),
      step: step,
    );
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Input OOB: enter a value at the device');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    final authentication = (await selection).authentication as InputOobAuthentication;
    expect(authentication.action, InputOOBAction.inputAlphaNumeric);
    expect(authentication.size, 6);
    step.value = ProvisioningStep.authenticate;
    authentication.showValue(InputOOBAction.inputAlphaNumeric, 'AB12CD');
    await tester.pumpAndSettle();

    expect(find.text('AB12CD'), findsOneWidget);
    expect(find.text('Enter AB12CD at the device.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('AB12CD'), findsNothing);
  });

  testWidgets('closes the input value once the device took it', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(
      context,
      _capabilities(inputSize: 4, inputActions: InputOOBAction.inputNumeric.value),
      step: step,
    );
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Input OOB: enter a value at the device');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    final authentication = (await selection).authentication as InputOobAuthentication;

    step.value = ProvisioningStep.authenticate;
    authentication.showValue(InputOOBAction.inputNumeric, '1234');
    await tester.pumpAndSettle();
    expect(find.text('Enter 1234 at the device.'), findsOneWidget);
    step.value = ProvisioningStep.sendConfirmation;
    await tester.pumpAndSettle();

    expect(find.text('Enter 1234 at the device.'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('stops asking for the output value when provisioning ends without it', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(
      context,
      _capabilities(outputSize: 1, outputActions: OutputOOBAction.blink.value),
      step: step,
    );
    await tester.pumpAndSettle();
    await _chooseMethod(tester, 'Output OOB: the device shows a value');
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    final authentication = (await selection).authentication as OutputOobAuthentication;

    step.value = ProvisioningStep.authenticate;
    final value = authentication.readValue(OutputOOBAction.blink, 1);
    await tester.pumpAndSettle();
    expect(find.text('Count how often the device blinks.'), findsOneWidget);
    final canceled = expectLater(value, throwsStateError);
    // The provisioning timed out.
    step.value = null;
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    await canceled;
  });

  testWidgets('takes a device public key of exactly 64 bytes', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(context, _capabilities(publicKeyType: 0x01), step: step);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Device public key from OOB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'ab' * 63);
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.text('Enter 64 bytes, not 63'), findsOneWidget);

    final publicKey = List.generate(64, (index) => index);
    await tester.enterText(find.byType(TextFormField), HexUtils.toHex(publicKey));
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();

    final method = await selection;
    expect(method.authentication, isA<NoOobAuthentication>());
    expect(method.devicePublicKey, publicKey);
  });

  testWidgets('leaves out No OOB when the device requires OOB authentication', (tester) async {
    final context = await _pumpHost(tester);
    final step = _step();
    final selection = ProvisioningMethodDialog.select(context, _capabilities(staticOob: 0x03), step: step);
    await tester.pumpAndSettle();

    expect(find.text('Static OOB'), findsOneWidget);
    expect(find.text('The device requires OOB authentication'), findsOneWidget);
    await tester.tap(find.text('Static OOB'));
    await tester.pumpAndSettle();
    expect(find.text('No OOB'), findsNothing);
    await tester.tap(find.text('Static OOB').last);
    await tester.pumpAndSettle();
    final canceled = expectLater(selection, throwsStateError);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await canceled;
  });
}

/// Capabilities of a one-element device with both algorithms and the given OOB fields.
ProvisioningCapabilities _capabilities({
  int publicKeyType = 0,
  int staticOob = 0,
  int outputSize = 0,
  int outputActions = 0,
  int inputSize = 0,
  int inputActions = 0,
}) {
  return ProvisioningCapabilities(
    Uint8List.fromList([
      1,
      0x00,
      0x03,
      publicKeyType,
      staticOob,
      outputSize,
      outputActions >> 8,
      outputActions & 0xff,
      inputSize,
      inputActions >> 8,
      inputActions & 0xff,
    ]),
  );
}

/// The provisioning step the dialogs follow, at the Start PDU like when the method is selected.
ValueNotifier<ProvisioningStep?> _step() {
  final step = ValueNotifier<ProvisioningStep?>(ProvisioningStep.sendStart);
  addTearDown(step.dispose);
  return step;
}

/// Pumps an app and returns a context the dialogs open on.
Future<BuildContext> _pumpHost(WidgetTester tester) async {
  BuildContext? hostContext;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            hostContext = context;
            return const SizedBox.expand();
          },
        ),
      ),
    ),
  );
  return hostContext!;
}

/// Selects [label] in the authentication dropdown.
Future<void> _chooseMethod(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButtonFormField<AuthenticationOOBMethod>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}
