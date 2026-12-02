import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/core/mesh_sar_transmitter_settings.dart';
import 'package:ble_meshkit_example/nodes/mesh_model_labels.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:ble_meshkit_example/shared/mesh_value_input.dart';
import 'package:material_ui/material_ui.dart';

/// Exposes the available standard configuration builders with validated inputs.
class NodeConfigPanel extends StatefulWidget {
  const NodeConfigPanel({super.key, required this.controller});

  final MeshController controller;

  @override
  State<NodeConfigPanel> createState() => _NodeConfigPanelState();
}

class _NodeConfigPanelState extends State<NodeConfigPanel> {
  final _form = GlobalKey<FormState>();
  final _element = TextEditingController();
  final _model = TextEditingController(text: '0x1000');
  final _company = TextEditingController(text: '0');
  bool _vendor = false;
  final _group = TextEditingController(text: '0xC000');
  final _netKeyIndex = TextEditingController(text: '0');
  final _appKeyIndex = TextEditingController(text: '0');
  final _retransmitCount = TextEditingController(text: '0');
  final _retransmitSteps = TextEditingController(text: '0');
  final _labelUuid = TextEditingController();
  final _heartbeatSource = TextEditingController();
  final _countLog = TextEditingController(text: '255');
  final _periodLog = TextEditingController(text: '4');
  final _lpnAddress = TextEditingController();
  bool _credentialFlag = false;
  int _heartbeatFeatures = 0;
  final _value = TextEditingController(text: '0');
  final _secondary = TextEditingController(text: '0');
  static const _sarDefaults = MeshSarTransmitterSettings();
  final _sarFields = <({String label, TextEditingController controller})>[
    (label: 'Segment interval step', controller: TextEditingController(text: '${_sarDefaults.segmentIntervalStep}')),
    (
      label: 'Unicast retransmissions count',
      controller: TextEditingController(text: '${_sarDefaults.unicastRetransmissionsCount}'),
    ),
    (
      label: 'Unicast retransmissions without progress',
      controller: TextEditingController(text: '${_sarDefaults.unicastRetransmissionsWithoutProgressCount}'),
    ),
    (
      label: 'Unicast retransmissions interval step',
      controller: TextEditingController(text: '${_sarDefaults.unicastRetransmissionsIntervalStep}'),
    ),
    (
      label: 'Unicast retransmissions interval increment',
      controller: TextEditingController(text: '${_sarDefaults.unicastRetransmissionsIntervalIncrement}'),
    ),
    (
      label: 'Multicast retransmissions count',
      controller: TextEditingController(text: '${_sarDefaults.multicastRetransmissionsCount}'),
    ),
    (
      label: 'Multicast retransmissions interval step',
      controller: TextEditingController(text: '${_sarDefaults.multicastRetransmissionsIntervalStep}'),
    ),
  ];
  MeshConfigAction _action = MeshConfigAction.composition;

  @override
  void initState() {
    super.initState();
    final selected = widget.controller.selectedNodeAddress;
    _element.text = selected == null ? '' : meshHex(selected);
    _value.text = '${_action.initialValue}';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final composition = controller.compositions[controller.selectedNodeAddress];
    final selectedElement = parseMeshNumber(_element.text);
    final elements = composition?.elements ?? [];
    final vendor = _vendor && _action.supportsVendorModel;
    final vendorModels = elements
        .where((element) => element.address == selectedElement)
        .expand((element) => element.vendorModels);
    final selectedModels = elements
        .where((element) => element.address == selectedElement)
        .expand((element) => element.sigModels)
        .toList();
    return AppPanel(
      title: 'Configuration client',
      subtitle:
          'Standard Config messages use the selected node’s Device Key. Changes are sent only when you press Send.',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<MeshConfigAction>(
              initialValue: _action,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Config operation'),
              items: [
                for (final action in MeshConfigAction.values)
                  DropdownMenuItem(value: action, child: Text(action.label)),
              ],
              onChanged: (action) {
                if (action != null) {
                  setState(() {
                    _action = action;
                    _value.text = '${action.initialValue}';
                    _secondary.text = '0';
                  });
                }
              },
            ),
            const SizedBox(height: 16),
            if (_action.needsNetKeyIndex) ...[
              TextFormField(
                controller: _netKeyIndex,
                decoration: const InputDecoration(labelText: 'NetKey index', helperText: '0–4095 · decimal or 0x hex'),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (value) => meshNumberValidator(value, maximum: 0xFFF),
              ),
              const SizedBox(height: 16),
              if (_action == MeshConfigAction.keyRefreshPhaseGet)
                const Text(
                  'Reads the remote subnet’s Key Refresh phase without changing keys or advancing a phase. '
                  'This is a diagnostic query, not a complete key rotation workflow.',
                )
              else if (_action == MeshConfigAction.nodeIdentityGet || _action == MeshConfigAction.nodeIdentitySet)
                const Text(
                  'Node Identity controls temporary proxy advertising for this subnet. '
                  'It does not blink the lamp or change its stored identity. '
                  'Read the state to distinguish stopped, running and unsupported.',
                ),
              const SizedBox(height: 16),
            ],
            if (_action == MeshConfigAction.heartbeatPublicationSet ||
                _action == MeshConfigAction.heartbeatSubscriptionSet) ...[
              Text(
                _action == MeshConfigAction.heartbeatPublicationSet
                    ? 'Configures heartbeats sent by the selected lamp. For reception on this device, choose '
                          '“Use this device” below. No model subscription is needed. In Traffic, search for '
                          '“Received heartbeat message”. For group reception, add that group to the proxy accept '
                          'list.'
                    : 'Configures heartbeat counting on the selected remote node, not on this device. '
                          'Choose the sending node as Source, then read heartbeat subscription for count and hops. '
                          'The destination must be this remote node’s primary address or a group.',
              ),
              const SizedBox(height: 16),
              if (_action == MeshConfigAction.heartbeatSubscriptionSet)
                _numberField(
                  _heartbeatSource,
                  'Heartbeat source',
                  maximum: 0x7FFF,
                  helper: 'Sending node’s unicast address. 0 disables processing.',
                ),
              if (_action == MeshConfigAction.heartbeatPublicationSet) ...[
                _numberField(
                  _countLog,
                  'Heartbeat count log',
                  maximum: 255,
                  helper: '0 disables periodic sending; 1–17 = 2^(n−1) messages; 255 = indefinitely.',
                  validator: (text) {
                    final number = parseMeshNumber(text ?? '');
                    return number == 255 ? null : meshNumberValidator(text, maximum: 17);
                  },
                ),
                const Text('Send an extra heartbeat when these features change:'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final feature in [(1, 'Relay'), (2, 'Proxy'), (4, 'Friend'), (8, 'Low Power')])
                      FilterChip(
                        label: Text(feature.$2),
                        selected: _heartbeatFeatures & feature.$1 != 0,
                        onSelected: (selected) => setState(() {
                          _heartbeatFeatures = selected
                              ? _heartbeatFeatures | feature.$1
                              : _heartbeatFeatures & ~feature.$1;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              _numberField(
                _periodLog,
                'Heartbeat period log',
                maximum: 17,
                helper: _action == MeshConfigAction.heartbeatPublicationSet
                    ? '0 disables periodic sending; 1–17 selects an interval of 1–65536 seconds.'
                    : '0 stops counting; 1–17 selects a monitoring duration of 1–65536 seconds.',
              ),
              _readout(
                _periodLog,
                (number) => number == 0
                    ? 'Periodic sending / monitoring disabled'
                    : number != null && number >= 1 && number <= 17
                    ? '${1 << (number - 1)} seconds'
                    : 'Enter a period log from 0 to 17',
              ),
              const SizedBox(height: 16),
            ],
            if (_action == MeshConfigAction.lpnPollTimeoutGet)
              _numberField(
                _lpnAddress,
                'LPN address',
                minimum: 1,
                maximum: 0x7FFF,
                helper: 'Query the selected Friend node for this Low Power Node’s PollTimeout.',
              ),
            if (_action.needsAppKeyIndex)
              _numberField(
                _appKeyIndex,
                'AppKey index',
                maximum: 0xFFF,
                helper: 'The key must already exist on the remote node. Setup uses index 0.',
              ),
            if (_action.needsElement) ...[
              if (elements.isNotEmpty) ...[
                DropdownButtonFormField<int>(
                  key: ValueKey('elements-${controller.selectedNodeAddress}-$selectedElement'),
                  initialValue: elements.any((element) => element.address == selectedElement) ? selectedElement : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Element from Composition Data'),
                  items: [
                    for (final element in elements)
                      DropdownMenuItem(value: element.address, child: Text(meshHex(element.address))),
                  ],
                  onChanged: (address) {
                    if (address != null) {
                      setState(() {
                        _element.text = meshHex(address);
                        final models = elements.firstWhere((element) => element.address == address).sigModels;
                        if (!vendor && models.isNotEmpty) {
                          _model.text = meshHex(models.first);
                        }
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _element,
                decoration: const InputDecoration(
                  labelText: 'Element address',
                  helperText: 'Decimal or 0x hex. Numeric fallback is available before Composition Data.',
                ),
                validator: (value) => meshNumberValidator(value, minimum: 1, maximum: 0x7FFF),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
            ],
            if (_action.needsModel) ...[
              if (_action.supportsVendorModel) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Vendor model'),
                  subtitle: const Text('Standard Config operation with Company ID and Model ID.'),
                  value: vendor,
                  onChanged: (value) => setState(() => _vendor = value),
                ),
                const SizedBox(height: 12),
              ],
              if (vendor) ...[
                TextFormField(
                  controller: _company,
                  decoration: const InputDecoration(labelText: 'Company ID', helperText: 'Decimal or 0x hex'),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: meshNumberValidator,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final model in vendorModels)
                      ActionChip(
                        label: Text(vendorModelLabel(companyId: model.companyId, modelId: model.modelId)),
                        onPressed: () => setState(() {
                          _company.text = meshHex(model.companyId);
                          _model.text = meshHex(model.modelId);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (!vendor && selectedModels.isNotEmpty) ...[
                DropdownButtonFormField<int>(
                  key: ValueKey('models-$selectedElement-${_model.text}'),
                  initialValue: selectedModels.contains(parseMeshNumber(_model.text))
                      ? parseMeshNumber(_model.text)
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'SIG model from Composition Data'),
                  items: [
                    for (final model in selectedModels)
                      DropdownMenuItem(
                        value: model,
                        child: Text(sigModelLabel(model), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (model) {
                    if (model != null) {
                      setState(() => _model.text = meshHex(model));
                    }
                  },
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _model,
                decoration: InputDecoration(
                  labelText: vendor ? 'Vendor Model ID' : 'SIG Model ID',
                  helperText: 'Decimal or 0x hex. Select a model from Composition Data when available.',
                ),
                validator: meshNumberValidator,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
            ],
            if (_action == MeshConfigAction.publicationVirtualSet) ...[
              TextFormField(
                controller: _labelUuid,
                decoration: const InputDecoration(
                  labelText: 'Publication Label UUID',
                  helperText: '128-bit UUID: canonical UUID or 16 hex bytes. Byte order is preserved.',
                ),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (text) => parseMeshLabelUuid(text ?? '') == null ? 'Enter a 16-byte Label UUID' : null,
              ),
              const Text(
                'Configures the remote model only. Receiving virtual publications on this device requires '
                'local Label UUID support, which is not yet exposed in the example app.',
              ),
              const SizedBox(height: 16),
            ],
            if (_action.needsGroup) ...[
              if (controller.groups.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final group in controller.groups)
                      ActionChip(
                        label: Text('${group.name} · ${meshHex(group.address)}'),
                        onPressed: () => setState(() => _group.text = meshHex(group.address)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _group,
                decoration: InputDecoration(
                  labelText: _isPublicationDestination ? 'Destination address' : 'Group address',
                  helperText: _isPublicationDestination
                      ? '0 disables; unicast or group address (decimal / 0x hex).'
                      : '0xC000–0xFEFF',
                ),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: _validateDestination,
              ),
              const SizedBox(height: 16),
            ],
            if (_isPublicationDestination) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_action != MeshConfigAction.heartbeatSubscriptionSet && controller.snapshot != null)
                    ActionChip(
                      label: Text('Use this device · ${meshHex(controller.snapshot!.provisionerAddress)}'),
                      onPressed: () => setState(() => _group.text = meshHex(controller.snapshot!.provisionerAddress)),
                    ),
                  if (_action == MeshConfigAction.heartbeatSubscriptionSet && controller.selectedNodeAddress != null)
                    ActionChip(
                      label: const Text('Use selected node'),
                      onPressed: () => setState(() => _group.text = meshHex(controller.selectedNodeAddress!)),
                    ),
                  ActionChip(
                    label: const Text('Disable destination'),
                    onPressed: () => setState(() => _group.text = '0'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (_action.setsPublication) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Friendship credentials'),
                subtitle: const Text('Use Friendship credentials for publication when available.'),
                value: _credentialFlag,
                onChanged: (value) => setState(() => _credentialFlag = value),
              ),
              const SizedBox(height: 16),
            ],
            if (_action.valueLabel != null) ...[
              MeshValueInput(
                controller: _value,
                label: _action.valueLabel!,
                minimum: 0,
                maximum: _valueMaximum,
                showSlider: _action != MeshConfigAction.defaultTtlSet && !_action.setsPublication,
                validator: _validateValue,
              ),
              const SizedBox(height: 16),
            ],
            if (_action.secondaryValueLabel != null) ...[
              MeshValueInput(
                controller: _secondary,
                label: _action.secondaryValueLabel!,
                minimum: 0,
                maximum: _action.setsPublication ? 255 : 31,
                showSlider: !_action.setsPublication,
              ),
              const SizedBox(height: 16),
            ],
            if (_action.setsPublication) ...[
              _readout(_secondary, (number) {
                if (number == null || number < 0 || number > 255) {
                  return 'Enter an encoded publication period from 0 to 255';
                }
                final milliseconds = (number & 63) * [100, 1000, 10000, 600000][number >> 6];
                return milliseconds == 0
                    ? 'Periodic publication disabled'
                    : 'Publication every ${milliseconds / 1000} seconds';
              }),
              const SizedBox(height: 16),
            ],
            if (_action.needsRetransmit) ...[
              _numberField(
                _retransmitCount,
                'Retransmit count',
                maximum: 7,
                helper: 'Additional transmissions per message. 0 sends once.',
              ),
              _numberField(_retransmitSteps, 'Retransmit interval steps', maximum: 31),
              _readout(
                _retransmitSteps,
                (number) => number != null && number >= 0 && number <= 31
                    ? '${(number + 1) * (_action.setsPublication ? 50 : 10)} ms between retransmissions'
                    : 'Enter interval steps from 0 to 31',
              ),
              const SizedBox(height: 16),
            ],
            if (_action == MeshConfigAction.sarTransmitterSet) ...[
              const Text(
                'Mesh 1.1 SAR Transmitter state. Values are encoded steps/counts (0–15). '
                'Unsupported nodes may not reply. Settings are sent only when you press Send.',
              ),
              const SizedBox(height: 16),
              for (final field in _sarFields) ...[
                MeshValueInput(controller: field.controller, label: field.label, minimum: 0, maximum: 15),
                const SizedBox(height: 16),
              ],
            ],
            FilledButton.tonalIcon(
              onPressed: !controller.hasProxy || controller.busy ? null : _send,
              icon: const Icon(Icons.send_outlined),
              label: const Text('Send Config request'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Sending is recorded as TX. Wait for a received status in the node header or Traffic before treating an '
              'operation as applied.',
            ),
          ],
        ),
      ),
    );
  }

  int get _valueMaximum => switch (_action) {
    MeshConfigAction.defaultTtlSet || MeshConfigAction.heartbeatPublicationSet => 127,
    MeshConfigAction.publicationSet || MeshConfigAction.publicationVirtualSet => 255,
    MeshConfigAction.networkTransmitSet => 7,
    _ => 1,
  };

  String? _validateValue(String? input) {
    final result = meshNumberValidator(input, maximum: _valueMaximum);
    if (result != null) {
      return result;
    }
    if (_action == MeshConfigAction.defaultTtlSet && parseMeshNumber(input ?? '') == 1) {
      return 'TTL 1 is prohibited. Use 0 or 2–127.';
    }
    final number = parseMeshNumber(input ?? '')!;
    if (_action.setsPublication && number > 127 && number != 255) {
      return 'Use 0–127 or 255 for the node’s Default TTL.';
    }
    return null;
  }

  bool get _isPublicationDestination =>
      _action == MeshConfigAction.publicationSet ||
      _action == MeshConfigAction.heartbeatPublicationSet ||
      _action == MeshConfigAction.heartbeatSubscriptionSet;

  String? _validateDestination(String? text) {
    if (!_isPublicationDestination) {
      return meshNumberValidator(text, minimum: 0xC000, maximum: 0xFEFF);
    }
    final error = meshPublicationAddressValidator(text);
    if (error != null) {
      return error;
    }
    final address = parseMeshNumber(text!)!;
    if (_action == MeshConfigAction.heartbeatSubscriptionSet &&
        address > 0 &&
        address < 0x8000 &&
        address != widget.controller.selectedNodeAddress) {
      return 'Use the selected node’s primary address, a group, or 0.';
    }
    return null;
  }

  Widget _numberField(
    TextEditingController controller,
    String label, {
    int minimum = 0,
    int maximum = 65535,
    String? helper,
    FormFieldValidator<String>? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper ?? '$minimum–$maximum · decimal or 0x hex',
          helperMaxLines: 4,
        ),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: validator ?? (text) => meshNumberValidator(text, minimum: minimum, maximum: maximum),
      ),
    );
  }

  Widget _readout(TextEditingController controller, String Function(int?) description) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => Text(description(parseMeshNumber(value.text))),
    );
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) {
      return;
    }
    if (_action == MeshConfigAction.nodeReset) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Reset the physical node?'),
          content: const Text(
            'This sends the standard Config Node Reset to the selected node. It will leave its current mesh if the '
            'request is received.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send Node Reset')),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }
    await widget.controller.sendConfig(
      _action,
      elementAddress: _action.needsElement ? parseMeshNumber(_element.text) : null,
      modelId: _action.needsModel ? parseMeshNumber(_model.text) : null,
      companyId: _vendor && _action.supportsVendorModel ? parseMeshNumber(_company.text) : null,
      groupAddress: parseMeshNumber(_group.text) ?? 0,
      netKeyIndex: _action.needsNetKeyIndex ? parseMeshNumber(_netKeyIndex.text)! : 0,
      appKeyIndex: _action.needsAppKeyIndex ? parseMeshNumber(_appKeyIndex.text)! : 0,
      credentialFlag: _credentialFlag,
      retransmitCount: _action.needsRetransmit ? parseMeshNumber(_retransmitCount.text)! : 0,
      retransmitIntervalSteps: _action.needsRetransmit ? parseMeshNumber(_retransmitSteps.text)! : 0,
      labelUuid: _action == MeshConfigAction.publicationVirtualSet ? parseMeshLabelUuid(_labelUuid.text) : null,
      heartbeatSource: _action == MeshConfigAction.heartbeatSubscriptionSet
          ? parseMeshNumber(_heartbeatSource.text)!
          : 0,
      countLog: _action == MeshConfigAction.heartbeatPublicationSet ? parseMeshNumber(_countLog.text)! : 0,
      periodLog:
          _action == MeshConfigAction.heartbeatPublicationSet || _action == MeshConfigAction.heartbeatSubscriptionSet
          ? parseMeshNumber(_periodLog.text)!
          : 0,
      heartbeatFeatures: _heartbeatFeatures,
      lpnAddress: _action == MeshConfigAction.lpnPollTimeoutGet ? parseMeshNumber(_lpnAddress.text)! : 0,
      value: _action.valueLabel == null ? 0 : parseMeshNumber(_value.text)!,
      secondaryValue: _action.secondaryValueLabel == null ? 0 : parseMeshNumber(_secondary.text)!,
      sarSettings: _action == MeshConfigAction.sarTransmitterSet
          ? MeshSarTransmitterSettings(
              segmentIntervalStep: parseMeshNumber(_sarFields[0].controller.text)!,
              unicastRetransmissionsCount: parseMeshNumber(_sarFields[1].controller.text)!,
              unicastRetransmissionsWithoutProgressCount: parseMeshNumber(_sarFields[2].controller.text)!,
              unicastRetransmissionsIntervalStep: parseMeshNumber(_sarFields[3].controller.text)!,
              unicastRetransmissionsIntervalIncrement: parseMeshNumber(_sarFields[4].controller.text)!,
              multicastRetransmissionsCount: parseMeshNumber(_sarFields[5].controller.text)!,
              multicastRetransmissionsIntervalStep: parseMeshNumber(_sarFields[6].controller.text)!,
            )
          : const MeshSarTransmitterSettings(),
    );
  }

  @override
  void dispose() {
    for (final controller in [
      _element,
      _model,
      _company,
      _group,
      _value,
      _secondary,
      _netKeyIndex,
      _appKeyIndex,
      _retransmitCount,
      _retransmitSteps,
      _labelUuid,
      _heartbeatSource,
      _countLog,
      _periodLog,
      _lpnAddress,
      ..._sarFields.map((field) => field.controller),
    ]) {
      controller.dispose();
    }
    super.dispose();
  }
}
