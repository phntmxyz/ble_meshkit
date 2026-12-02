import 'package:ble_meshkit_example/shared/app_empty_state.dart';
import 'package:ble_meshkit_example/shared/app_page.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_entry.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Searchable live protocol journal, independently subscribed to packet updates.
class TrafficPage extends StatefulWidget {
  const TrafficPage({super.key, required this.store});

  final MeshTrafficStore store;

  @override
  State<TrafficPage> createState() => _TrafficPageState();
}

class _TrafficPageState extends State<TrafficPage> {
  final _search = TextEditingController();
  String _query = '';
  bool _errorsOnly = false;
  bool _paused = false;
  List<MeshTrafficEntry>? _frozen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final all = _paused ? _frozen! : widget.store.entries;
        final query = _query.trim().toLowerCase();
        final entries = all
            .where(
              (entry) =>
                  (!_errorsOnly || entry.isError) &&
                  (query.isEmpty ||
                      '${entry.category} ${entry.message} ${entry.details ?? ''}'.toLowerCase().contains(query)),
            )
            .toList();
        return AppPage(
          title: 'Follow every packet.',
          description:
              'TX requests, received statuses, provisioning and transport events. A sent request is not a device '
              'acknowledgement.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  _paused = !_paused;
                  _frozen = _paused ? List.of(widget.store.entries) : null;
                }),
                icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                label: Text(_paused ? 'Resume view' : 'Pause view'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: widget.store.export(entries: entries)));
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('${entries.length} visible events copied to clipboard')));
                  }
                },
                icon: const Icon(Icons.copy_all),
                label: const Text('Copy visible log'),
              ),
              IconButton(
                tooltip: 'Clear local traffic log',
                onPressed: () {
                  widget.store.clear();
                  setState(() => _frozen = _paused ? [] : null);
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          children: [
            AppPanel(
              title: _paused ? 'Traffic · view paused' : 'Live traffic',
              subtitle: '${entries.length} matching events · latest first',
              child: Column(
                children: [
                  TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      labelText: 'Filter traffic',
                      hintText: 'Address, opcode, error, beacon…',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                _search.clear();
                                _query = '';
                              }),
                            ),
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      selected: _errorsOnly,
                      onSelected: (value) => setState(() => _errorsOnly = value),
                      label: const Text('Errors only'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (entries.isEmpty)
                    AppEmptyState(
                      icon: Icons.terminal,
                      title: 'No matching events',
                      message: query.isNotEmpty || _errorsOnly
                          ? 'Clear the search or turn off Errors only to see more events.'
                          : 'Connect, provision or send a message. Protocol activity appears here as it happens.',
                    ),
                  if (entries.isNotEmpty)
                    SizedBox(
                      height: (MediaQuery.sizeOf(context).height * 0.65).clamp(300, 800),
                      child: ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (context, index) =>
                            _TrafficRow(key: ValueKey(entries[index]), entry: entries[index]),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}

class _TrafficRow extends StatelessWidget {
  const _TrafficRow({super.key, required this.entry});

  final MeshTrafficEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = entry.isError ? theme.colorScheme.error : theme.colorScheme.primary;
    final time = entry.timestamp.toLocal().toIso8601String().split('T').last;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(time, style: theme.textTheme.labelSmall?.copyWith(fontFamily: 'monospace')),
              Text(entry.category.toUpperCase(), style: theme.textTheme.labelSmall?.copyWith(color: color)),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(entry.message, style: theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace')),
          if (entry.details != null)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Details'),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    entry.details!,
                    style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
