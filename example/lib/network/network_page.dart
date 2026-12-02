import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/network/mesh_keys_panel.dart';
import 'package:ble_meshkit_example/shared/app_metric.dart';
import 'package:ble_meshkit_example/shared/app_page.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Observes the production IV/SEQ state and exposes explicitly local time tools.
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key, required this.controller});

  final MeshController controller;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  final _beaconForm = GlobalKey<FormState>();
  final _filterForm = GlobalKey<FormState>();
  final _beaconIv = TextEditingController(text: '0');
  final _filterAddresses = TextEditingController(text: '0xFFFF');
  bool _beaconFlag = true;
  bool _invalidAuthentication = false;
  bool _acceptList = true;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final snapshot = controller.snapshot;
    final filterStatus = controller.activeProxy?.filterStatus;
    final enabled = controller.initialized && !controller.busy;
    return AppPage(
      title: 'Watch the network evolve.',
      description: 'Observe IV Update, sequence allocation and replay protection in the actual mesh implementation.',
      action: OutlinedButton.icon(
        onPressed: enabled ? controller.refresh : null,
        icon: const Icon(Icons.refresh),
        label: const Text('Refresh state'),
      ),
      children: [
        MeshKeysPanel(controller: controller),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            AppMetric(label: 'IV Index', value: snapshot == null ? '—' : meshHex(snapshot.ivIndex, 8), highlight: true),
            AppMetric(label: 'Transmit IV', value: snapshot == null ? '—' : meshHex(snapshot.txIvIndex, 8)),
            AppMetric(label: 'Sequence', value: snapshot == null ? '—' : meshHex(snapshot.sequenceNumber, 6)),
            AppMetric(
              label: 'IV state',
              value: snapshot == null
                  ? '—'
                  : snapshot.ivState.isInProgress
                  ? 'Updating'
                  : 'Normal',
              caption: snapshot?.ivState.phaseTimingExempt == true ? 'Recovered phase timing exempt' : null,
            ),
          ],
        ),
        AppPanel(
          title: 'IV Update controls',
          subtitle:
              'The library enforces minimum state duration, transition guards and pending segmented transactions.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: enabled ? controller.requestIvUpdate : null,
                    icon: const Icon(Icons.autorenew),
                    label: const Text('Request IV Update'),
                  ),
                  OutlinedButton.icon(
                    onPressed: enabled && controller.hasProxy ? controller.sendBeacon : null,
                    icon: const Icon(Icons.cell_tower),
                    label: const Text('Send Secure Network Beacon'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                controller.hasProxy
                    ? 'Beacon transmission uses the active Mesh Proxy link. Check Traffic for the transmitted beacon '
                          'and subsequent network observations.'
                    : 'No proxy connected. Local state can still be inspected; over-the-air messages require a proxy.',
              ),
              if (snapshot != null) ...[
                const Divider(height: 32),
                Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    Text('Provisioner ${meshHex(snapshot.provisionerAddress)}'),
                    Text(
                      'Next unicast '
                      '${snapshot.nextUnicastAddress == null ? 'exhausted' : meshHex(snapshot.nextUnicastAddress!)}',
                    ),
                    Text('Generation ${snapshot.networkGeneration}'),
                    Text('Queued ${snapshot.queueSize}'),
                    Text('Active transactions ${snapshot.activeTransactionCount}'),
                    Text('SEQ threshold ${meshHex(snapshot.sequenceThreshold, 6)}'),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Snapshot ${snapshot.updatedAt.toLocal()}', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 16),
                for (final entry in <String, DateTime?>{
                  'Normal operation since': snapshot.ivState.normalStartTime,
                  'Update in progress since': snapshot.ivState.startTime,
                  'Last ordinary initiation': snapshot.ivState.lastInitiationTime,
                  'Last IV Index Recovery': snapshot.ivState.lastRecoveryTime,
                }.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('${entry.key}: ${entry.value?.toLocal().toString() ?? 'not recorded'}'),
                  ),
              ],
            ],
          ),
        ),
        AppPanel(
          title: 'Local time',
          subtitle: 'Advances this app’s injected mesh clock. Physical devices keep their own clocks and IV timing.',
          trailing: const Icon(Icons.science_outlined),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Offset +${controller.meshClock.offset.inHours} h · '
                'local time ${controller.meshClock.clock.now().toLocal()}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton(
                    onPressed: enabled ? () => controller.advanceLocalTime(const Duration(hours: 96)) : null,
                    child: const Text('Advance +96 h'),
                  ),
                  OutlinedButton(
                    onPressed: enabled ? () => controller.advanceLocalTime(const Duration(hours: 192)) : null,
                    child: const Text('Advance +192 h'),
                  ),
                  OutlinedButton(
                    onPressed: enabled && !controller.hasProxy ? controller.stageSequenceThreshold : null,
                    child: const Text('Stage SEQ threshold'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'SEQ staging is available offline and moves the real allocator forward. It never lowers SEQ or '
                'bypasses IV Update rules.',
              ),
            ],
          ),
        ),
        AppPanel(
          title: 'Synthetic beacon input · offline only',
          subtitle:
              'Feeds a locally generated beacon into the genuine receive path. This is a local experiment, not a '
              'received radio packet. The resulting IV state is stored in this network: an IV Index that real nodes '
              'have not reached cuts this app off from them.',
          child: Form(
            key: _beaconForm,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 320,
                  child: TextFormField(
                    controller: _beaconIv,
                    decoration: const InputDecoration(labelText: 'Beacon IV Index', hintText: '0x00000001'),
                    validator: (value) => meshNumberValidator(value, maximum: 0xFFFFFFFF),
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('IV Update flag'),
                  value: _beaconFlag,
                  onChanged: (value) => setState(() => _beaconFlag = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Invalid authentication'),
                  subtitle: const Text('Corrupt authentication to test rejection without changing network state.'),
                  value: _invalidAuthentication,
                  onChanged: (value) => setState(() => _invalidAuthentication = value),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: enabled && !controller.hasProxy
                      ? () {
                          if (_beaconForm.currentState!.validate()) {
                            controller.simulateBeacon(
                              ivIndex: parseMeshNumber(_beaconIv.text)!,
                              ivUpdateFlag: _beaconFlag,
                              invalidAuthentication: _invalidAuthentication,
                            );
                          }
                        }
                      : null,
                  icon: const Icon(Icons.science),
                  label: const Text('Inject local beacon'),
                ),
              ],
            ),
          ),
        ),
        AppPanel(
          title: 'Proxy filter',
          subtitle: 'Applies to the active proxy. Each request waits for Filter Status from that connection.',
          child: Form(
            key: _filterForm,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(controller.activeProxy?.label ?? 'No active proxy'),
                const SizedBox(height: 8),
                Text(
                  filterStatus == null
                      ? 'No filter status received on this connection.'
                      : 'Last received: ${filterStatus.acceptList ? 'Accept' : 'Reject'} list · '
                            '${filterStatus.listSize} entries · ${filterStatus.receivedAt.toLocal()}',
                ),
                const Text('Status reports type and count only, not the addresses in the filter.'),
                const SizedBox(height: 16),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Accept list')),
                    ButtonSegment(value: false, label: Text('Reject list')),
                  ],
                  selected: {_acceptList},
                  onSelectionChanged: (value) => setState(() => _acceptList = value.single),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _filterAddresses,
                  decoration: const InputDecoration(
                    labelText: 'Addresses',
                    hintText: '0x0001, 0xC000, 0xFFFF · empty list allowed',
                  ),
                  validator: _validateAddresses,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Replace clears the filter and applies the selected type. Accept lists automatically include the '
                  'provisioner. Add/remove keeps the current type; removing the provisioner from an accept list '
                  'or adding it to a reject list can hide node replies.',
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    OutlinedButton(
                      onPressed: enabled && controller.hasProxy
                          ? () {
                              if (_filterForm.currentState!.validate()) {
                                controller.setProxyFilter(acceptList: _acceptList, addresses: _parseAddresses());
                              }
                            }
                          : null,
                      child: const Text('Replace proxy filter'),
                    ),
                    for (final remove in [false, true])
                      OutlinedButton(
                        onPressed: enabled && controller.hasProxy
                            ? () {
                                if (_filterForm.currentState!.validate()) {
                                  controller.editProxyFilter(addresses: _parseAddresses(), remove: remove);
                                }
                              }
                            : null,
                        child: Text(remove ? 'Remove addresses' : 'Add addresses'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        AppPanel(
          title: 'Segmented receive SeqAuth floors',
          subtitle:
              'Persisted segmented-message receive floors from mesh storage. Unsegmented Network PDU replay floors '
              'are enforced internally and are not shown here.',
          child: snapshot == null || snapshot.replayFloors.isEmpty
              ? const Text('No segmented receive floor observed.')
              : Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final floor in snapshot.replayFloors.entries)
                      Chip(
                        label: Text(
                          '${meshHex(floor.key)} → '
                          '${floor.value == null ? 'not observed' : meshHex(floor.value!, 6)}',
                        ),
                      ),
                  ],
                ),
        ),
        AppPanel(
          title: 'Fresh local network',
          subtitle:
              'Deletes this example app’s mesh keys, devices, replay state and local clock offset. Physical nodes '
              'are '
              'not reset.',
          child: OutlinedButton.icon(
            onPressed: enabled ? _confirmReset : null,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset local network…'),
          ),
        ),
      ],
    );
  }

  List<int> _parseAddresses() {
    if (_filterAddresses.text.trim().isEmpty) {
      return [];
    }
    return _filterAddresses.text
        .split(RegExp(r'[,\s]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => parseMeshNumber(part)!)
        .toList();
  }

  String? _validateAddresses(String? input) {
    for (final part in (input ?? '').split(RegExp(r'[,\s]+')).where((part) => part.isNotEmpty)) {
      if (meshNumberValidator(part, minimum: 1) != null) {
        return 'Use addresses 1–65535, separated by commas or spaces';
      }
    }
    return null;
  }

  Future<void> _confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset this local mesh?'),
        content: const Text(
          'All local network keys and provisioned nodes will be removed. Nodes on the radio keep their current '
          'network and must be reset separately before provisioning again.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Reset local mesh')),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.controller.resetNetwork();
    }
  }

  @override
  void dispose() {
    _beaconIv.dispose();
    _filterAddresses.dispose();
    super.dispose();
  }
}
