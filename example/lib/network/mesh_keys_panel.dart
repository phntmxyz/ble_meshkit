import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/network/mesh_key_details.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Displays public network identifiers and explicitly revealed persisted keys.
class MeshKeysPanel extends StatefulWidget {
  const MeshKeysPanel({super.key, required this.controller});

  /// The real mesh and storage owner used by this example app.
  final MeshController controller;

  @override
  State<MeshKeysPanel> createState() => _MeshKeysPanelState();
}

class _MeshKeysPanelState extends State<MeshKeysPanel> {
  MeshKeyDetails? _details;
  String? _networkId;
  int? _networkGeneration;
  String? _error;
  bool _loading = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _rememberNetwork();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant MeshKeysPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _clearKeys();
      _rememberNetwork();
      widget.controller.addListener(_onControllerChanged);
    }
  }

  void _rememberNetwork() {
    _networkId = widget.controller.networkIdentity?.networkIdHex;
    _networkGeneration = widget.controller.network.getStorage().networkGeneration;
  }

  void _onControllerChanged() {
    if (!mounted) {
      return;
    }
    setState(() {
      final controller = widget.controller;
      if (!controller.initialized ||
          controller.networkIdentity?.networkIdHex != _networkId ||
          controller.network.getStorage().networkGeneration != _networkGeneration) {
        _clearKeys();
        _rememberNetwork();
      }
    });
  }

  void _clearKeys() {
    _request++;
    _details = null;
    _error = null;
    _loading = false;
  }

  Future<void> _showKeys() async {
    final controller = widget.controller;
    if (!controller.initialized || controller.busy || _loading) {
      return;
    }
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = await MeshKeyDetails.load(controller.network.getStorage());
      if (!mounted || request != _request || controller != widget.controller) {
        return;
      }
      if (details.networkIdHex != controller.networkIdentity?.networkIdHex) {
        throw StateError('The local mesh changed while reading keys.');
      }
      setState(() {
        _details = details;
        _loading = false;
      });
      // ignore: unused_catch_stack
    } catch (error, stackTrace) {
      // Key-related exceptions remain outside Traffic and application log writers.
      // Only a generic UI failure is shown, without exception text or key material.
      if (mounted && request == _request && controller == widget.controller) {
        setState(() {
          _details = null;
          _loading = false;
          _error = 'Could not read stored mesh keys. Hide and try again.';
        });
      }
    }
  }

  Future<void> _copyKey(String hex) async {
    final request = _request;
    try {
      await Clipboard.setData(ClipboardData(text: hex));
      // ignore: unused_catch_stack
    } catch (error, stackTrace) {
      // Clipboard failures must not forward key material into diagnostic logs.
      if (mounted && request == _request) {
        setState(() => _error = 'Could not copy the key. Select its text to copy it manually.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final identity = controller.networkIdentity;
    final enabled = controller.initialized && !controller.busy;
    final details = _details;
    return AppPanel(
      title: 'Network identity and keys',
      subtitle: 'Current local mesh identifiers and keys read from its persistent storage.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              SelectableText('Network ID: ${identity?.networkIdHex ?? '—'}'),
              SelectableText('NID: ${identity == null ? '—' : meshHex(identity.nid, 2)}'),
              SelectableText('Directed NID: ${identity == null ? '—' : meshHex(identity.directedNid, 2)}'),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton.icon(
                onPressed: enabled && !_loading ? _showKeys : null,
                icon: const Icon(Icons.key_outlined),
                label: Text(details == null ? 'Show keys' : 'Reload keys'),
              ),
              if (_loading || details != null || _error != null)
                TextButton.icon(
                  onPressed: () => setState(_clearKeys),
                  icon: const Icon(Icons.visibility_off_outlined),
                  label: const Text('Hide keys'),
                ),
            ],
          ),
          if (_loading) ...[const SizedBox(height: 12), const LinearProgressIndicator()],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          if (details != null) ...[
            const Divider(height: 32),
            _keyRow('Network Key', details.networkKeyHex, enabled: enabled),
            const SizedBox(height: 16),
            Text('AppKeys', style: Theme.of(context).textTheme.titleSmall),
            if (details.appKeys.isEmpty) const Text('No AppKeys stored.'),
            for (final entry in details.appKeys.entries)
              _keyRow('AppKey ${meshHex(entry.key, 3)}', entry.value, enabled: enabled),
            const SizedBox(height: 16),
            Text('DeviceKeys', style: Theme.of(context).textTheme.titleSmall),
            if (details.deviceKeys.isEmpty) const Text('No DeviceKeys stored for known nodes.'),
            for (final entry in details.deviceKeys.entries)
              _keyRow('DeviceKey ${meshHex(entry.key)}', entry.value, enabled: enabled),
          ],
        ],
      ),
    );
  }

  Widget _keyRow(String label, String hex, {required bool enabled}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 4),
                SelectableText(hex, style: const TextStyle(fontFamily: 'monospace')),
              ],
            ),
          ),
          IconButton(
            onPressed: enabled ? () => _copyKey(hex) : null,
            tooltip: 'Copy $label',
            icon: const Icon(Icons.copy_outlined),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _clearKeys();
    super.dispose();
  }
}
