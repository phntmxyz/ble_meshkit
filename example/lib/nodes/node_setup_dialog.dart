import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/nodes/mesh_node_setup_result.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Runs or retries application model setup from the node page.
class NodeSetupDialog extends StatefulWidget {
  const NodeSetupDialog({super.key, required this.controller, required this.primaryAddress});

  final MeshController controller;
  final int primaryAddress;

  /// Keeps the target address fixed throughout the setup attempt.
  static Future<void> show(
    BuildContext context, {
    required MeshController controller,
    required int primaryAddress,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => NodeSetupDialog(controller: controller, primaryAddress: primaryAddress),
    );
  }

  @override
  State<NodeSetupDialog> createState() => _NodeSetupDialogState();
}

class _NodeSetupDialogState extends State<NodeSetupDialog> {
  bool _setup = true;
  bool _running = false;
  bool _attempted = false;
  MeshNodeSetupResult? _result;
  String? _error;

  Future<void> _start() async {
    setState(() {
      _running = true;
      _attempted = true;
      _result = null;
      _error = null;
    });
    final result = await widget.controller.setupNode(widget.primaryAddress);
    if (!mounted) {
      return;
    }
    setState(() {
      _running = false;
      _result = result;
      _error = result == null ? widget.controller.lastError ?? 'Setup did not start. Please try again.' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, child) {
        final controller = widget.controller;
        final result = _result;
        final completed = result != null && result.failures.isEmpty;
        return PopScope(
          canPop: !_running,
          child: AlertDialog(
            title: Text('Set up node ${meshHex(widget.primaryAddress)}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'The node is provisioned. Prepare its models for control now or return here from Nodes.',
                    ),
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Set up all application models'),
                      subtitle: const Text(
                        'Read Composition Data, add AppKey 0 and bind it on every element, '
                        'including vendor models. Device Key models are skipped.',
                      ),
                      value: _setup,
                      onChanged: _running || _attempted ? null : (value) => setState(() => _setup = value ?? false),
                    ),
                    if (!controller.hasProxy) ...[
                      const SizedBox(height: 12),
                      const Text('Connect a Mesh Proxy, then open Set up models on the Nodes page to continue.'),
                    ],
                    if (_running) ...[
                      const SizedBox(height: 16),
                      const LinearProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(controller.activeAction ?? 'Setting up models…'),
                    ],
                    if (result != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        completed ? 'Setup complete' : 'Setup finished with rejected bindings',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text('${result.bound} models bound · ${result.skipped} Device Key models skipped'),
                      for (final failure in result.failures) Text(failure),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      const Text('The local node record is retained. Retry setup while the lamp remains provisioned.'),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: _running ? null : () => Navigator.of(context).pop(),
                child: Text(_attempted ? 'Close' : 'Later'),
              ),
              if (!completed)
                FilledButton(
                  onPressed: !_setup || _running || controller.busy || !controller.hasProxy ? null : _start,
                  child: Text(_attempted ? 'Retry setup' : 'Start setup'),
                ),
            ],
          ),
        );
      },
    );
  }
}
