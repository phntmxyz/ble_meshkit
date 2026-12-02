import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Session observations are deliberately separate from persisted composition.
class NodeDiagnosticsPanel extends StatelessWidget {
  const NodeDiagnosticsPanel({super.key, required this.controller});
  final MeshController controller;

  @override
  Widget build(BuildContext context) {
    final node = controller.selectedNode!;
    final observations = controller.observations
        .where((status) => status.source == node.unicastAddress || (node.elements?.containsKey(status.source) ?? false))
        .toList();
    final commands = controller.commands
        .where(
          (command) =>
              command.destination == node.unicastAddress || (node.elements?.containsKey(command.destination) ?? false),
        )
        .toList();
    return AppPanel(
      title: 'Received node state',
      subtitle:
          'Observed in this session, not continuously polled. Timestamps use real local time. Saved composition is '
          'shown above.',
      trailing: IconButton(
        tooltip: 'Read TTL, beacon, relay, proxy, Friend and network transmit',
        onPressed: controller.busy || !controller.hasProxy ? null : controller.readNodeState,
        icon: const Icon(Icons.refresh),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final action in MeshConfigAction.nodeStateReads) ...[
            Builder(
              builder: (context) {
                final status = observations
                    .where(
                      (status) => status.source == node.unicastAddress && status.opcode == action.expectedStatusOpcode,
                    )
                    .firstOrNull;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(action.label),
                  subtitle: Text(
                    status == null
                        ? 'Not read yet'
                        : '${status.description}\n${status.timestamp.toLocal()} · RX via ${status.proxyLabel}',
                  ),
                );
              },
            ),
          ],
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Received statuses (${observations.length})'),
            subtitle: const Text('Newest first · includes unsolicited reports and configuration replies'),
            children: [
              _history(observations.length, (index) {
                final status = observations[index];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${meshHex(status.source)} · ${status.description}'),
                  subtitle: SelectableText(
                    '${status.timestamp.toLocal()} · RX via ${status.proxyLabel}\n'
                    'Opcode ${meshHex(status.opcode)} · ${status.parameters}',
                  ),
                );
              }),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Command history (${commands.length})'),
            subtitle: const Text('Matching statuses, send-only operations and failures · newest first'),
            children: [
              _history(commands.length, (index) {
                final command = commands[index];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    command.failed
                        ? Icons.error_outline
                        : command.elapsed == null
                        ? Icons.hourglass_empty
                        : Icons.receipt_long,
                    color: command.failed ? Theme.of(context).colorScheme.error : null,
                  ),
                  title: Text('${command.label} · ${command.outcome}'),
                  subtitle: Text(
                    '${command.timestamp.toLocal()} · '
                    '${command.elapsed == null ? 'pending' : '${command.elapsed!.inMilliseconds} ms'}\n'
                    'TX via ${command.proxyLabel}${_expectedStatus(command.expectedOpcode)}',
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _history(int count, Widget Function(int) itemBuilder) {
    if (count == 0) {
      return const ListTile(title: Text('No entries yet'));
    }
    return SizedBox(
      height: 360,
      child: ListView.builder(primary: false, itemCount: count, itemBuilder: (context, index) => itemBuilder(index)),
    );
  }
}

String _expectedStatus(int? opcode) => opcode == null ? '' : '\nExpected status ${meshHex(opcode)}';
