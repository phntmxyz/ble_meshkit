import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/nodes/mesh_addressing.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:ble_meshkit_example/shared/mesh_value_input.dart';
import 'package:material_ui/material_ui.dart';

/// Sends the mesh library's standard model commands with an editable destination.
class NodeSigPanel extends StatefulWidget {
  const NodeSigPanel({super.key, required this.controller});

  final MeshController controller;

  @override
  State<NodeSigPanel> createState() => _NodeSigPanelState();
}

class _NodeSigPanelState extends State<NodeSigPanel> {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _value = TextEditingController(text: '1');
  final _secondary = TextEditingController(text: '0');
  final _tertiary = TextEditingController(text: '0');
  MeshSigAction _action = MeshSigAction.onOff;
  bool _acknowledged = true;

  @override
  void initState() {
    super.initState();
    final selected = widget.controller.selectedNodeAddress;
    _destination.text = selected == null ? '' : meshHex(selected);
    _acknowledged = widget.controller.selectedNodeAddress != MeshAddressing.allNodesAddress;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final elements = controller.compositions[controller.selectedNodeAddress]?.elements ?? [];
    final fields = _fields;
    final destination = parseMeshNumber(_destination.text);
    final unicast = destination != null && destination >= 1 && destination <= 0x7FFF;
    final received = controller.observations
        .where((status) => status.source == destination && status.opcode == _action.expectedStatusOpcode)
        .firstOrNull;
    return AppPanel(
      title: 'SIG model controls',
      subtitle: destination == MeshAddressing.allNodesAddress
          ? 'AppKey 0 · All Nodes broadcast. Inspect individual node reports in Traffic.'
          : 'AppKey 0 · Bind the AppKey to the target model first. Group destinations require model subscriptions.',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<MeshSigAction>(
              initialValue: _action,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'SIG model command'),
              items: [
                for (final action in MeshSigAction.values) DropdownMenuItem(value: action, child: Text(action.label)),
              ],
              onChanged: (action) {
                if (action != null) {
                  setState(() {
                    _action = action;
                    _value.text = switch (action) {
                      MeshSigAction.onOff || MeshSigAction.sceneRecall => '1',
                      // Signed Level 0 corresponds to unsigned Lightness 32768.
                      MeshSigAction.level => '0',
                      MeshSigAction.lightness || MeshSigAction.ctl || MeshSigAction.hsl => '32768',
                      MeshSigAction.ctlTemperature => '4000',
                    };
                    _secondary.text = action == MeshSigAction.ctl ? '4000' : '0';
                    _tertiary.text = '0';
                  });
                }
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _destination,
              onChanged: (value) => setState(() {
                final address = parseMeshNumber(value);
                if (address != null && address > 0x7FFF) {
                  _acknowledged = false;
                }
              }),
              decoration: const InputDecoration(
                labelText: 'Destination address',
                helperText: 'Unicast element or group address, decimal or 0x hex.',
              ),
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: (value) => MeshAddressing.destinationError(parseMeshNumber(value ?? '')),
            ),
            if (elements.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final element in elements)
                    ActionChip(
                      label: Text('Element ${meshHex(element.address)}'),
                      onPressed: () => setState(() => _destination.text = meshHex(element.address)),
                    ),
                ],
              ),
            ],
            if (controller.groups.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final group in controller.groups)
                    ActionChip(
                      label: Text('${group.name} · ${meshHex(group.address)}'),
                      onPressed: () => setState(() {
                        _destination.text = meshHex(group.address);
                        _acknowledged = false;
                      }),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text(
              !unicast
                  ? 'Select a unicast destination to read an individual model state.'
                  : received == null
                  ? 'No received value for this model and destination yet.'
                  : 'Last received: ${received.description}\n'
                        '${received.timestamp.toLocal()} · RX via ${received.proxyLabel}',
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed:
                  controller.busy ||
                      !controller.hasProxy ||
                      _action.getOpcode == null ||
                      destination == null ||
                      destination < 1 ||
                      destination > 0x7FFF
                  ? null
                  : () => controller.getSig(_action, destination: destination),
              icon: const Icon(Icons.download_outlined),
              label: const Text('Get current state'),
            ),
            const SizedBox(height: 16),
            for (var index = 0; index < fields.length; index++) ...[
              MeshValueInput(
                controller: [_value, _secondary, _tertiary][index],
                label: fields[index].label,
                minimum: fields[index].minimum,
                maximum: fields[index].maximum,
                showSlider: _action != MeshSigAction.sceneRecall,
              ),
              const SizedBox(height: 16),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Acknowledged message'),
              subtitle: Text(
                unicast
                    ? 'Requests a model status response. A successful local send alone does not prove the node '
                          'applied it.'
                    : 'Default off for groups and broadcast. If enabled, replies may arrive from multiple nodes; the '
                          'app does not wait for them. Use unicast for a matched response.',
              ),
              value: _acknowledged,
              onChanged: (value) => setState(() => _acknowledged = value),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: !controller.hasProxy || controller.busy
                  ? null
                  : () {
                      if (_form.currentState!.validate()) {
                        controller.sendSig(
                          _action,
                          destination: parseMeshNumber(_destination.text)!,
                          value: parseMeshNumber(_value.text)!,
                          secondaryValue: parseMeshNumber(_secondary.text)!,
                          tertiaryValue: parseMeshNumber(_tertiary.text)!,
                          acknowledged: _acknowledged,
                        );
                      }
                    },
              icon: const Icon(Icons.send_outlined),
              label: Text('Send ${_action.label}'),
            ),
            if (!controller.hasProxy) ...[
              const SizedBox(height: 8),
              const Text('Connect a proxy in Discover to send commands.'),
            ],
          ],
        ),
      ),
    );
  }

  List<({String label, int minimum, int maximum})> get _fields => switch (_action) {
    MeshSigAction.onOff => [(label: 'OnOff', minimum: 0, maximum: 1)],
    MeshSigAction.level => [(label: 'Level', minimum: -32768, maximum: 32767)],
    MeshSigAction.lightness => [(label: 'Lightness', minimum: 0, maximum: 65535)],
    MeshSigAction.ctl => [
      (label: 'Lightness', minimum: 0, maximum: 65535),
      (label: 'Temperature (K)', minimum: 800, maximum: 20000),
      (label: 'Delta UV', minimum: -32768, maximum: 32767),
    ],
    MeshSigAction.ctlTemperature => [
      (label: 'Temperature (K)', minimum: 800, maximum: 20000),
      (label: 'Delta UV', minimum: -32768, maximum: 32767),
    ],
    MeshSigAction.hsl => [
      (label: 'Lightness', minimum: 0, maximum: 65535),
      (label: 'Hue', minimum: 0, maximum: 65535),
      (label: 'Saturation', minimum: 0, maximum: 65535),
    ],
    MeshSigAction.sceneRecall => [(label: 'Scene number', minimum: 1, maximum: 65535)],
  };

  @override
  void dispose() {
    for (final controller in [_destination, _value, _secondary, _tertiary]) {
      controller.dispose();
    }
    super.dispose();
  }
}
