import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Selects the OOB authentication and the source of the device public key once the device reported its capabilities.
///
/// Offers only the methods the capabilities list.
/// The selected method asks the user for an output OOB value and shows an input OOB value while provisioning runs.
class ProvisioningMethodDialog extends StatefulWidget {
  const ProvisioningMethodDialog({super.key, required this.capabilities});

  final ProvisioningCapabilities capabilities;

  /// Asks the user for the provisioning method of a device with [capabilities].
  ///
  /// The later output and input OOB dialogs open on [context] and close themselves once [step] leaves
  /// [ProvisioningStep.authenticate], so an input OOB value is not left on screen after the device took it.
  /// Throws a [StateError] when the user cancels, which stops the provisioning.
  static Future<ProvisioningMethod> select(
    BuildContext context,
    ProvisioningCapabilities capabilities, {
    required ValueListenable<ProvisioningStep?> step,
  }) async {
    if (!context.mounted) {
      throw StateError('Provisioning canceled: the page closed');
    }
    final selection = await showDialog<_Selection>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ProvisioningMethodDialog(capabilities: capabilities),
    );
    if (selection == null) {
      throw StateError('Provisioning canceled before the method was selected');
    }
    return ProvisioningMethod(
      authentication: switch (selection.method) {
        AuthenticationOOBMethod.noOob => const NoOobAuthentication(),
        AuthenticationOOBMethod.staticOob => StaticOobAuthentication(selection.staticOob!),
        AuthenticationOOBMethod.outputOob => OutputOobAuthentication(
          action: selection.outputAction!,
          size: selection.size,
          readValue: (action, size) => _readOutputValue(context, step, action, size),
        ),
        AuthenticationOOBMethod.inputOob => InputOobAuthentication(
          action: selection.inputAction!,
          size: selection.size,
          showValue: (action, value) => _showInputValue(context, step, action, value),
        ),
      },
      devicePublicKey: selection.devicePublicKey,
    );
  }

  @override
  State<ProvisioningMethodDialog> createState() => _ProvisioningMethodDialogState();
}

class _ProvisioningMethodDialogState extends State<ProvisioningMethodDialog> {
  final _formKey = GlobalKey<FormState>();
  final _staticOob = TextEditingController();
  final _publicKey = TextEditingController();
  late AuthenticationOOBMethod _method = widget.capabilities.availableOOBTypes.first;
  late OutputOOBAction? _outputAction = widget.capabilities.supportedOutputOOBActions.firstOrNull;
  late InputOOBAction? _inputAction = widget.capabilities.supportedInputOOBActions.firstOrNull;
  late int _outputSize = widget.capabilities.outputOOBSize;
  late int _inputSize = widget.capabilities.inputOOBSize;
  bool _publicKeyOob = false;

  @override
  void dispose() {
    _staticOob.dispose();
    _publicKey.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    Navigator.of(context).pop<_Selection>((
      method: _method,
      staticOob: _method == AuthenticationOOBMethod.staticOob ? _parseHexBytes(_staticOob.text) : null,
      outputAction: _outputAction,
      inputAction: _inputAction,
      size: _method == AuthenticationOOBMethod.inputOob ? _inputSize : _outputSize,
      devicePublicKey: _publicKeyOob ? _parseHexBytes(_publicKey.text) : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final capabilities = widget.capabilities;
    final requirement = capabilities.isOobAuthenticationRequired ? 'The device requires OOB authentication' : null;
    return AlertDialog(
      title: const Text('Provisioning method'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_capabilitiesSummary(capabilities)),
                const SizedBox(height: 16),
                DropdownButtonFormField<AuthenticationOOBMethod>(
                  initialValue: _method,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Authentication', helperText: requirement),
                  items: [
                    for (final method in capabilities.availableOOBTypes)
                      DropdownMenuItem(value: method, child: Text(_methodLabel(method))),
                  ],
                  onChanged: (method) {
                    if (method != null) {
                      setState(() => _method = method);
                    }
                  },
                ),
                const SizedBox(height: 12),
                ..._methodFields(capabilities),
                if (capabilities.isPublicKeyOobSupported) ...[
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Device public key from OOB'),
                    subtitle: const Text('The device sends no public key, enter the one it publishes outside the mesh'),
                    value: _publicKeyOob,
                    onChanged: (value) => setState(() => _publicKeyOob = value),
                  ),
                  if (_publicKeyOob)
                    TextFormField(
                      controller: _publicKey,
                      decoration: const InputDecoration(
                        labelText: 'Device public key',
                        helperText: '64 bytes as hex, X then Y',
                      ),
                      minLines: 1,
                      maxLines: 3,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                      validator: (input) => _hexBytesValidator(input, minimum: 64, maximum: 64),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _confirm, child: const Text('Start')),
      ],
    );
  }

  List<Widget> _methodFields(ProvisioningCapabilities capabilities) {
    switch (_method) {
      case AuthenticationOOBMethod.noOob:
        return const [Text('The device is not authenticated, any device in range could take its place.')];
      case AuthenticationOOBMethod.staticOob:
        return [
          TextFormField(
            controller: _staticOob,
            decoration: const InputDecoration(
              labelText: 'Static OOB value',
              helperText: '1 to 32 bytes as hex, for example from a label on the device',
            ),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (input) =>
                _hexBytesValidator(input, minimum: 1, maximum: StaticOobAuthentication.maxStaticOobLength),
          ),
        ];
      case AuthenticationOOBMethod.outputOob:
        return [
          DropdownButtonFormField<OutputOOBAction>(
            initialValue: _outputAction,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'The device outputs the value by'),
            items: [
              for (final action in capabilities.supportedOutputOOBActions)
                DropdownMenuItem(value: action, child: Text(_outputActionLabel(action))),
            ],
            onChanged: (action) => setState(() => _outputAction = action),
          ),
          const SizedBox(height: 12),
          _SizeField(
            label: _outputAction == OutputOOBAction.outputAlphaNumeric ? 'Characters' : 'Digits',
            maximum: capabilities.outputOOBSize,
            value: _outputSize,
            onChanged: (size) => setState(() => _outputSize = size),
          ),
        ];
      case AuthenticationOOBMethod.inputOob:
        return [
          DropdownButtonFormField<InputOOBAction>(
            initialValue: _inputAction,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'The user enters the value by'),
            items: [
              for (final action in capabilities.supportedInputOOBActions)
                DropdownMenuItem(value: action, child: Text(_inputActionLabel(action))),
            ],
            onChanged: (action) => setState(() => _inputAction = action),
          ),
          const SizedBox(height: 12),
          _SizeField(
            label: _inputAction == InputOOBAction.inputAlphaNumeric ? 'Characters' : 'Digits',
            maximum: capabilities.inputOOBSize,
            value: _inputSize,
            onChanged: (size) => setState(() => _inputSize = size),
          ),
        ];
    }
  }
}

/// What the user selected in a [ProvisioningMethodDialog].
typedef _Selection = ({
  AuthenticationOOBMethod method,
  List<int>? staticOob,
  OutputOOBAction? outputAction,
  InputOOBAction? inputAction,
  int size,
  List<int>? devicePublicKey,
});

/// Picks the number of digits or characters of an output or input OOB value, 1 to [maximum].
class _SizeField extends StatelessWidget {
  const _SizeField({required this.label, required this.maximum, required this.value, required this.onChanged});

  final String label;
  final int maximum;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, helperText: 'The device supports up to $maximum'),
      items: [for (var size = 1; size <= maximum; size++) DropdownMenuItem(value: size, child: Text('$size'))],
      onChanged: (size) {
        if (size != null) {
          onChanged(size);
        }
      },
    );
  }
}

/// Asks the user for the value the device outputs, the provisioning waits for it.
Future<String> _readOutputValue(
  BuildContext context,
  ValueListenable<ProvisioningStep?> step,
  OutputOOBAction action,
  int size,
) async {
  if (!context.mounted) {
    throw StateError('Provisioning canceled: the page closed');
  }
  final value = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return _AuthenticationDialogScope(
        step: step,
        child: _OutputValueDialog(action: action, size: size),
      );
    },
  );
  if (value == null) {
    throw StateError('Provisioning canceled before the output OOB value was entered');
  }
  return value;
}

/// Shows the user the value to enter at the device; the device tells the provisioning when it has it.
void _showInputValue(
  BuildContext context,
  ValueListenable<ProvisioningStep?> step,
  InputOOBAction action,
  String value,
) {
  if (!context.mounted) {
    return;
  }
  showDialog<void>(
    context: context,
    builder: (context) {
      return _AuthenticationDialogScope(
        step: step,
        child: AlertDialog(
          title: const Text('Enter the value at the device'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(value, style: Theme.of(context).textTheme.displaySmall?.merge(_valueStyle)),
              const SizedBox(height: 12),
              Text(_inputInstruction(action, value)),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
        ),
      );
    },
  );
}

/// Closes the dialog around [child] once [step] leaves [ProvisioningStep.authenticate].
///
/// The provisioning has then taken the value, failed or timed out, so the dialog has nothing left to do.
class _AuthenticationDialogScope extends StatefulWidget {
  const _AuthenticationDialogScope({required this.step, required this.child});

  final ValueListenable<ProvisioningStep?> step;
  final Widget child;

  @override
  State<_AuthenticationDialogScope> createState() => _AuthenticationDialogScopeState();
}

class _AuthenticationDialogScopeState extends State<_AuthenticationDialogScope> {
  @override
  void initState() {
    super.initState();
    widget.step.addListener(_closeAfterAuthentication);
  }

  @override
  void dispose() {
    widget.step.removeListener(_closeAfterAuthentication);
    super.dispose();
  }

  void _closeAfterAuthentication() {
    if (widget.step.value == ProvisioningStep.authenticate) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) {
      return;
    }
    widget.step.removeListener(_closeAfterAuthentication);
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _OutputValueDialog extends StatefulWidget {
  const _OutputValueDialog({required this.action, required this.size});

  final OutputOOBAction action;
  final int size;

  @override
  State<_OutputValueDialog> createState() => _OutputValueDialogState();
}

class _OutputValueDialogState extends State<_OutputValueDialog> {
  final _formKey = GlobalKey<FormState>();
  final _value = TextEditingController();

  bool get _alphanumeric => widget.action == OutputOOBAction.outputAlphaNumeric;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  String? _validate(String? input) {
    final value = (input ?? '').trim().toUpperCase();
    if (value.isEmpty || value.length > widget.size) {
      return 'Enter 1 to ${widget.size} ${_alphanumeric ? 'characters' : 'digits'}';
    }
    final allowed = _alphanumeric ? RegExp(r'^[0-9A-Z]+$') : RegExp(r'^[0-9]+$');
    if (!allowed.hasMatch(value)) {
      return _alphanumeric ? 'Use digits and letters A to Z' : 'Use digits only';
    }
    return null;
  }

  void _confirm() {
    if (_formKey.currentState!.validate()) {
      Navigator.of(context).pop(_value.text.trim().toUpperCase());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Enter the value of the device'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_outputInstruction(widget.action)),
            const SizedBox(height: 12),
            TextFormField(
              controller: _value,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Output OOB value', helperText: 'Up to ${widget.size} characters'),
              keyboardType: _alphanumeric ? TextInputType.text : TextInputType.number,
              textCapitalization: TextCapitalization.characters,
              style: _valueStyle,
              validator: _validate,
              onFieldSubmitted: (_) => _confirm(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _confirm, child: const Text('Continue')),
      ],
    );
  }
}

String _capabilitiesSummary(ProvisioningCapabilities capabilities) {
  final algorithms = capabilities.supportedAlgorithmTypes.map((type) => type.name).join(', ');
  return '${capabilities.numberOfElements} elements, algorithms: $algorithms. '
      'The strongest algorithm is used.';
}

String _methodLabel(AuthenticationOOBMethod method) {
  return switch (method) {
    AuthenticationOOBMethod.noOob => 'No OOB',
    AuthenticationOOBMethod.staticOob => 'Static OOB',
    AuthenticationOOBMethod.outputOob => 'Output OOB: the device shows a value',
    AuthenticationOOBMethod.inputOob => 'Input OOB: enter a value at the device',
  };
}

String _outputActionLabel(OutputOOBAction action) {
  return switch (action) {
    OutputOOBAction.noOutput => 'No output',
    OutputOOBAction.blink => 'Blinking',
    OutputOOBAction.beep => 'Beeping',
    OutputOOBAction.vibrate => 'Vibrating',
    OutputOOBAction.outputNumeric => 'Showing a number',
    OutputOOBAction.outputAlphaNumeric => 'Showing digits and letters',
  };
}

String _inputActionLabel(InputOOBAction action) {
  return switch (action) {
    InputOOBAction.noInput => 'No input',
    InputOOBAction.push => 'Pushing a button',
    InputOOBAction.twist => 'Twisting a knob',
    InputOOBAction.inputNumeric => 'Entering a number',
    InputOOBAction.inputAlphaNumeric => 'Entering digits and letters',
  };
}

String _outputInstruction(OutputOOBAction action) {
  return switch (action) {
    OutputOOBAction.blink => 'Count how often the device blinks.',
    OutputOOBAction.beep => 'Count how often the device beeps.',
    OutputOOBAction.vibrate => 'Count how often the device vibrates.',
    OutputOOBAction.outputNumeric => 'Enter the number the device shows.',
    OutputOOBAction.outputAlphaNumeric => 'Enter the digits and letters the device shows.',
    OutputOOBAction.noOutput => 'Enter the value of the device.',
  };
}

String _inputInstruction(InputOOBAction action, String value) {
  return switch (action) {
    InputOOBAction.push => 'Push the button of the device $value times.',
    InputOOBAction.twist => 'Twist the knob of the device $value times.',
    InputOOBAction.inputNumeric => 'Enter $value at the device.',
    InputOOBAction.inputAlphaNumeric => 'Enter $value at the device.',
    InputOOBAction.noInput => 'Enter $value at the device.',
  };
}

/// Monospace style of OOB values, which tells the letter O from the digit 0 of an alphanumeric value.
///
/// Menlo comes first because Apple platforms resolve the generic `monospace` family to the proportional system font;
/// Android and Linux use `monospace`, Windows Courier New.
const _valueStyle = TextStyle(fontFamily: 'Menlo', fontFamilyFallback: ['monospace', 'Courier New']);

final _hexSeparators = RegExp(r'[\s:]');
final _hexDigits = RegExp(r'^[0-9a-fA-F]*$');

/// Checks hex input of [minimum] to [maximum] bytes; spaces and colons between the bytes are allowed.
String? _hexBytesValidator(String? input, {required int minimum, required int maximum}) {
  final hex = (input ?? '').replaceAll(_hexSeparators, '');
  if (!_hexDigits.hasMatch(hex) || hex.length.isOdd) {
    return 'Enter whole bytes as hex digits';
  }
  final length = hex.length ~/ 2;
  if (length < minimum || length > maximum) {
    return minimum == maximum ? 'Enter $minimum bytes, not $length' : 'Enter $minimum to $maximum bytes, not $length';
  }
  return null;
}

List<int> _parseHexBytes(String input) => HexUtils.fromHex(input.replaceAll(_hexSeparators, ''));
