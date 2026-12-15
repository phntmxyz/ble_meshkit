import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/discovery/provisioning_method_dialog.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Selects automatic or manual primary addresses before PB-GATT provisioning.
class ProvisioningAddressDialog extends StatefulWidget {
  const ProvisioningAddressDialog({super.key, required this.controller, required this.device});

  final MeshController controller;
  final DiscoveredMeshDevice device;

  /// Selects the address and whether to set up models immediately after provisioning.
  ///
  /// Once the device reported its capabilities, a [ProvisioningMethodDialog] asks for the OOB authentication.
  /// The later dialogs and the result open on the navigator and messenger of [context], because the widget of
  /// [context] itself is replaced while the page shows the provisioning progress.
  static Future<void> show(
    BuildContext context, {
    required MeshController controller,
    required DiscoveredMeshDevice device,
  }) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final selection = await showDialog<({int? address, bool setupAutomatically})>(
      context: context,
      builder: (context) => ProvisioningAddressDialog(controller: controller, device: device),
    );
    if (selection != null) {
      final address = await controller.provision(
        device,
        unicastAddress: selection.address,
        setupAutomatically: selection.setupAutomatically,
        selectMethod: (caps) {
          return ProvisioningMethodDialog.select(navigator.context, caps, step: controller.network.provisioningStep);
        },
      );
      if (address != null && navigator.mounted) {
        if (controller.lastActionSucceeded) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                selection.setupAutomatically
                    ? 'Node ${meshHex(address)} provisioned and setup complete'
                    : 'Node ${meshHex(address)} provisioned; ready for manual setup',
              ),
            ),
          );
        }
      }
    }
  }

  @override
  State<ProvisioningAddressDialog> createState() => _ProvisioningAddressDialogState();
}

class _ProvisioningAddressDialogState extends State<ProvisioningAddressDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _address = TextEditingController(
    text: widget.controller.snapshot?.nextUnicastAddress == null
        ? ''
        : meshHex(widget.controller.snapshot!.nextUnicastAddress!),
  );
  bool _automatic = true;
  bool _setupAutomatically = true;
  String? _automaticError;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  String? _validateAddress(String? input) {
    final address = parseMeshNumber(input ?? '');
    if (address == null) {
      return 'Enter a decimal address or 0x hexadecimal address';
    }
    try {
      widget.controller.validateProvisioningAddress(address);
      return null;
    } on StateError catch (error) {
      return error.message;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'This address cannot be used';
    }
  }

  void _confirm() {
    if (!_automatic && !_formKey.currentState!.validate()) {
      return;
    }
    if (_automatic) {
      final nextAddress = widget.controller.snapshot?.nextUnicastAddress;
      final error = nextAddress == null
          ? 'No unused unicast addresses remain in this network'
          : _validateAddress(meshHex(nextAddress));
      if (error != null) {
        setState(() => _automaticError = error);
        return;
      }
    }
    Navigator.of(
      context,
    ).pop((address: _automatic ? null : parseMeshNumber(_address.text), setupAutomatically: _setupAutomatically));
  }

  @override
  Widget build(BuildContext context) {
    final nextAddress = widget.controller.snapshot?.nextUnicastAddress;
    return AlertDialog(
      title: Text('Provision ${widget.device.name}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Automatic')),
                    ButtonSegment(value: false, label: Text('Manual')),
                  ],
                  selected: {_automatic},
                  onSelectionChanged: (selection) => setState(() {
                    _automatic = selection.single;
                    _automaticError = null;
                  }),
                ),
                const SizedBox(height: 20),
                if (_automatic) ...[
                  Text(
                    nextAddress == null
                        ? 'No unused unicast addresses remain in this network'
                        : 'Next unused primary address: ${meshHex(nextAddress)}',
                  ),
                  if (_automaticError != null) ...[
                    const SizedBox(height: 8),
                    Text(_automaticError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                ] else
                  TextFormField(
                    controller: _address,
                    decoration: const InputDecoration(
                      labelText: 'Primary address',
                      helperText: 'Decimal or 0x hexadecimal',
                    ),
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: _validateAddress,
                    onFieldSubmitted: (_) => _confirm(),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Each element needs its own address. The full range is checked after the lamp reports its element '
                  'count.',
                ),
                const SizedBox(height: 12),
                const Text('Previously allocated or skipped addresses stay reserved in this network.'),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Set up models automatically'),
                  subtitle: const Text(
                    'Read Composition Data, add AppKey 0 and bind application models. '
                    'Uncheck to configure manually from Nodes.',
                  ),
                  value: _setupAutomatically,
                  onChanged: (value) => setState(() => _setupAutomatically = value ?? false),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: nextAddress == null ? null : _confirm, child: const Text('Provision')),
      ],
    );
  }
}
