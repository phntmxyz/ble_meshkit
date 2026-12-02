import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Confirms local removal and optional physical reset of a fixed node.
class NodeRemoveDialog extends StatefulWidget {
  const NodeRemoveDialog({super.key, required this.controller, required this.primaryAddress});

  final MeshController controller;
  final int primaryAddress;

  /// Keeps the removal target fixed while the selection changes behind the dialog.
  static Future<void> show(
    BuildContext context, {
    required MeshController controller,
    required int primaryAddress,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => NodeRemoveDialog(controller: controller, primaryAddress: primaryAddress),
    );
  }

  @override
  State<NodeRemoveDialog> createState() => _NodeRemoveDialogState();
}

class _NodeRemoveDialogState extends State<NodeRemoveDialog> {
  bool _reset = true;
  bool _running = false;
  String? _error;

  Future<void> _remove() async {
    setState(() {
      _running = true;
      _error = null;
    });
    final removed = await widget.controller.removeNode(widget.primaryAddress, resetDevice: _reset);
    if (!mounted) {
      return;
    }
    if (removed) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _running = false;
      _error = widget.controller.lastError ?? 'Removal did not start. Please try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, child) => PopScope(
        canPop: !_running,
        child: AlertDialog(
          title: Text('Remove node ${meshHex(widget.primaryAddress)}?'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Removes this node and its Device Key from BLE Mesh Kit.'),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Reset the physical device first'),
                    subtitle: const Text(
                      'Send Config Node Reset so the device leaves the mesh and can be provisioned again.',
                    ),
                    value: _reset,
                    onChanged: _running ? null : (value) => setState(() => _reset = value ?? false),
                  ),
                  if (!_reset)
                    const Text(
                      'Local removal only: the device stays in its current mesh. '
                      'To provision it again, reset it on the device.',
                    ),
                  if (_reset && !widget.controller.hasProxy)
                    const Text('Connect a Mesh Proxy to reset the device, or uncheck the option to remove it locally.'),
                  if (_running) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    const Text(
                      'The local record was retained. A reset may have reached the device even if its reply was '
                      'lost. '
                      'Retry, or choose local removal if the device is already reset.',
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: _running ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
            FilledButton(
              onPressed: _running || widget.controller.busy || (_reset && !widget.controller.hasProxy) ? null : _remove,
              child: Text(_reset ? 'Reset and remove' : 'Remove locally'),
            ),
          ],
        ),
      ),
    );
  }
}
