import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Local names for ordinary group addresses, independent of remote subscriptions.
class MeshGroupsPanel extends StatefulWidget {
  const MeshGroupsPanel({super.key, required this.controller});

  final MeshController controller;

  @override
  State<MeshGroupsPanel> createState() => _MeshGroupsPanelState();
}

class _MeshGroupsPanelState extends State<MeshGroupsPanel> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return AppPanel(
      title: 'Saved groups',
      subtitle: 'Local names and addresses. Configure each receiving model’s subscription separately.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Form(
            key: _form,
            child: TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Group name'),
              validator: (value) => value == null || value.trim().isEmpty ? 'Enter a group name' : null,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: !controller.initialized || controller.busy
                ? null
                : () async {
                    if (_form.currentState!.validate() && await controller.createGroup(_name.text) && mounted) {
                      _name.clear();
                    }
                  },
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Create group'),
          ),
          const SizedBox(height: 12),
          const Text(
            'Select saved groups in SIG controls or the Config subscription address field. '
            'Creating a group sends no mesh messages.',
          ),
          for (final group in controller.groups)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.workspaces_outline),
              title: Text(group.name),
              subtitle: Text(meshHex(group.address)),
              trailing: IconButton(
                tooltip: 'Forget group locally',
                onPressed: controller.busy
                    ? null
                    : () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text('Forget ${group.name}?'),
                            content: Text(
                              'Only the local name and address record will be removed. '
                              'Subscriptions on devices remain active. Remove them with Config first if needed. '
                              'A future group may reuse ${meshHex(group.address)} and reach those devices.',
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Forget locally'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true && mounted) {
                          await controller.forgetGroup(group.address);
                        }
                      },
                icon: const Icon(Icons.delete_outline),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}
