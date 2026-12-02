import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/nodes/mesh_addressing.dart';
import 'package:ble_meshkit_example/nodes/mesh_groups_panel.dart';
import 'package:ble_meshkit_example/nodes/mesh_model_labels.dart';
import 'package:ble_meshkit_example/nodes/node_config_panel.dart';
import 'package:ble_meshkit_example/nodes/node_diagnostics_panel.dart';
import 'package:ble_meshkit_example/nodes/node_remove_dialog.dart';
import 'package:ble_meshkit_example/nodes/node_setup_dialog.dart';
import 'package:ble_meshkit_example/nodes/node_sig_panel.dart';
import 'package:ble_meshkit_example/nodes/proxy_route_panel.dart';
import 'package:ble_meshkit_example/nodes/raw_message_panel.dart';
import 'package:ble_meshkit_example/shared/app_empty_state.dart';
import 'package:ble_meshkit_example/shared/app_page.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Standard configuration and SIG model controls for the persisted mesh nodes.
class NodesPage extends StatelessWidget {
  const NodesPage({super.key, required this.controller});

  final MeshController controller;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedNode;
    final address = controller.selectedNodeAddress;
    final broadcast = address == MeshAddressing.allNodesAddress;
    final composition = controller.compositions[address];
    return AppPage(
      title: 'Explore standard models.',
      description:
          'Read Composition Data, bind AppKeys and configure SIG models. Received statuses are kept separate from '
          'sent requests.',
      children: [
        AppPanel(
          title: 'Provisioned nodes',
          subtitle: '${controller.nodes.length} nodes in the local mesh',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (controller.nodes.isEmpty) ...[
                const AppEmptyState(
                  icon: Icons.hub_outlined,
                  title: 'Your mesh starts here',
                  message:
                      'Provision a device in Discover, then connect a Mesh Proxy to configure its standard models.',
                ),
                const SizedBox(height: 16),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  ChoiceChip(
                    selected: broadcast,
                    onSelected: (_) => controller.selectNode(MeshAddressing.allNodesAddress),
                    avatar: const Icon(Icons.cell_tower, size: 18),
                    label: Text('Broadcast · ${meshHex(MeshAddressing.allNodesAddress)}'),
                  ),
                  for (final node in controller.nodes)
                    ChoiceChip(
                      selected: node.unicastAddress == address,
                      onSelected: (_) => controller.selectNode(node.unicastAddress),
                      avatar: const Icon(Icons.hub_outlined, size: 18),
                      label: Text('${node.nodeName ?? 'Mesh node'} · ${meshHex(node.unicastAddress ?? 0)}'),
                    ),
                ],
              ),
            ],
          ),
        ),
        ProxyRoutePanel(controller: controller),
        if (broadcast)
          const AppPanel(
            title: 'Broadcast to all nodes',
            subtitle: 'AppKey 0 · All Nodes',
            child: Text(
              'Sends to the primary elements of all nodes in this mesh. '
              'Receiving models must support the command and be bound to AppKey 0. '
              'Use Automatic or Pinned proxy routing. Setup and configuration require an individual node.',
            ),
          ),
        if (selected != null || broadcast) NodeSigPanel(key: ValueKey('sig-$address'), controller: controller),
        if (selected != null && address != null) ...[
          AppPanel(
            title: selected.nodeName ?? 'Mesh node ${meshHex(address)}',
            subtitle: 'Primary address ${meshHex(address)} · ${selected.elements?.length ?? 0} provisioned elements',
            trailing: IconButton(
              tooltip: 'Read Composition Data Page 0',
              onPressed: controller.busy || !controller.hasProxy
                  ? null
                  : () => controller.sendConfig(MeshConfigAction.composition),
              icon: const Icon(Icons.refresh),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.nodeStatuses[address] ??
                      'No received status yet. Read Composition Data to discover models.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: controller.busy
                      ? null
                      : () => NodeSetupDialog.show(context, controller: controller, primaryAddress: address),
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Set up models'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: controller.busy
                      ? null
                      : () => NodeRemoveDialog.show(context, controller: controller, primaryAddress: address),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove node'),
                ),
                if (composition != null) ...[
                  const Divider(height: 32),
                  Text(
                    'CID ${meshHex(composition.companyId)} · PID ${meshHex(composition.productId)} · '
                    'VID ${meshHex(composition.versionId)} · CRPL ${composition.crpl}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final element in composition.elements)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('Element ${meshHex(element.address)}'),
                      subtitle: Text('Location ${meshHex(element.location)} · ${element.sigModels.length} SIG models'),
                      childrenPadding: const EdgeInsets.only(bottom: 12),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final model in element.sigModels) Chip(label: Text(sigModelLabel(model))),
                              for (final model in element.vendorModels)
                                Chip(
                                  label: Text(vendorModelLabel(companyId: model.companyId, modelId: model.modelId)),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
          NodeDiagnosticsPanel(controller: controller),
          NodeConfigPanel(key: ValueKey('config-$address'), controller: controller),
        ],
        MeshGroupsPanel(controller: controller),
        RawMessagePanel(key: ValueKey('raw-$address'), controller: controller),
      ],
    );
  }
}
