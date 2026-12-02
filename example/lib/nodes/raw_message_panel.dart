import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/nodes/mesh_addressing.dart';
import 'package:ble_meshkit_example/shared/app_panel.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';
import 'package:material_ui/material_ui.dart';

/// Advanced access and configuration console for features without a dedicated form.
class RawMessagePanel extends StatefulWidget {
  const RawMessagePanel({super.key, required this.controller});

  final MeshController controller;

  @override
  State<RawMessagePanel> createState() => _RawMessagePanelState();
}

enum _MessageKind { sig, config, vendor }

class _RawMessagePanelState extends State<RawMessagePanel> {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _opcode = TextEditingController(text: '0x8201');
  final _parameters = TextEditingController();
  final _company = TextEditingController(text: '0');
  final _vendorOpcode = TextEditingController(text: '0');
  _MessageKind _kind = _MessageKind.sig;
  bool get _config => _kind == _MessageKind.config;
  bool get _vendor => _kind == _MessageKind.vendor;

  @override
  void initState() {
    super.initState();
    final selected = widget.controller.selectedNodeAddress;
    _destination.text = selected == null ? '' : meshHex(selected);
  }

  @override
  Widget build(BuildContext context) {
    return AppPanel(
      title: 'Raw message console',
      subtitle:
          'For existing library features without a dedicated control: SIG/vendor access with AppKey 0 or Config with '
          'the destination Device Key. Vendor payloads remain opaque.',
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Advanced opcode and parameter input'),
        subtitle: const Text('No status pairing for raw messages. Inspect the received traffic yourself.'),
        childrenPadding: const EdgeInsets.only(top: 16),
        children: [
          Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<_MessageKind>(
                    segments: const [
                      ButtonSegment(value: _MessageKind.sig, label: Text('SIG / AppKey')),
                      ButtonSegment(value: _MessageKind.config, label: Text('Config / Device Key')),
                      ButtonSegment(value: _MessageKind.vendor, label: Text('Vendor / AppKey')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (value) => setState(() => _kind = value.single),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _destination,
                  decoration: InputDecoration(labelText: _config ? 'Node unicast address' : 'Destination address'),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (value) => _config
                      ? meshNumberValidator(value, minimum: 1, maximum: 0x7FFF)
                      : MeshAddressing.destinationError(parseMeshNumber(value ?? '')),
                ),
                const SizedBox(height: 16),
                if (_vendor) ...[
                  TextFormField(
                    controller: _company,
                    decoration: const InputDecoration(
                      labelText: 'Company ID',
                      helperText: '0–65535, decimal or 0x hex',
                    ),
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: meshNumberValidator,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _vendorOpcode,
                    decoration: const InputDecoration(
                      labelText: 'Vendor opcode',
                      helperText: '0–63, decimal or 0x hex',
                    ),
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: (input) => meshNumberValidator(input, maximum: 63),
                  ),
                ] else
                  TextFormField(
                    controller: _opcode,
                    decoration: const InputDecoration(
                      labelText: 'Standard opcode',
                      helperText: '1 byte 0x00–0x7E or 2 bytes 0x8000–0xBFFF.',
                    ),
                    validator: (input) {
                      final opcode = parseMeshNumber(input ?? '');
                      if (opcode == null ||
                          !((opcode >= 0 && opcode <= 0x7E) || (opcode >= 0x8000 && opcode <= 0xBFFF))) {
                        return 'Use a valid 1-byte or 2-byte SIG opcode';
                      }
                      return null;
                    },
                  ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _parameters,
                  decoration: const InputDecoration(
                    labelText: 'Parameter bytes (hex)',
                    hintText: '01 00 02 FF · leave empty for a Get without parameters',
                  ),
                  minLines: 2,
                  maxLines: 6,
                  validator: (input) {
                    for (final byte in _parts(input ?? '')) {
                      if (!RegExp('^(?:0[xX])?[0-9a-fA-F]{1,2}\u0024').hasMatch(byte)) {
                        return 'Separate hex bytes with spaces or commas, e.g. 01 00 FF';
                      }
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: !widget.controller.hasProxy || widget.controller.busy ? null : _send,
                  icon: const Icon(Icons.code),
                  label: Text(
                    _config
                        ? 'Send raw Config'
                        : _vendor
                        ? 'Send raw vendor'
                        : 'Send raw SIG',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmNodeReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset the physical node?'),
        content: const Text(
          'This opcode is the standard Config Node Reset. The node will leave its current mesh if the request is '
          'received.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send Node Reset')),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  List<String> _parts(String input) => input.split(RegExp(r'[,\s]+')).where((part) => part.isNotEmpty).toList();

  Future<void> _send() async {
    if (!_form.currentState!.validate()) {
      return;
    }
    final parameters = _parts(
      _parameters.text,
    ).map((byte) => int.parse(byte.replaceFirst(RegExp('^0[xX]'), ''), radix: 16)).toList();
    if (_config) {
      if (parseMeshNumber(_opcode.text) == ConfigMessageOpcodes.configNodeReset && !await _confirmNodeReset()) {
        return;
      }
      await widget.controller.sendRawConfig(
        dst: parseMeshNumber(_destination.text)!,
        opcode: parseMeshNumber(_opcode.text)!,
        parameters: parameters,
      );
    } else if (_vendor) {
      await widget.controller.sendRawVendor(
        dst: parseMeshNumber(_destination.text)!,
        companyId: parseMeshNumber(_company.text)!,
        vendorOpcode: parseMeshNumber(_vendorOpcode.text)!,
        parameters: parameters,
      );
    } else {
      await widget.controller.sendRawSig(
        dst: parseMeshNumber(_destination.text)!,
        opcode: parseMeshNumber(_opcode.text)!,
        parameters: parameters,
      );
    }
  }

  @override
  void dispose() {
    for (final controller in [_destination, _opcode, _parameters, _company, _vendorOpcode]) {
      controller.dispose();
    }
    super.dispose();
  }
}
