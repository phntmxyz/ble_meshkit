import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/nodes/mesh_composition.dart';
import 'package:ble_meshkit_example/nodes/mesh_node_setup_result.dart';
import 'package:ble_meshkit_example/shared/mesh_inputs.dart';

/// Configures every advertised application model using production message builders.
class MeshNodeSetup {
  const MeshNodeSetup({required this.exchange, required this.storeComposition, required this.onProgress});

  /// Sends to one fixed primary address and awaits a matching status from it.
  final Future<StatusMessage> Function(ConfigMessage message, int opcode, bool Function(StatusMessage) matches)
  exchange;

  /// Validates and persists the node's element range before changing its keys.
  final Future<void> Function(ConfigCompositionDataStatusMessage status) storeComposition;

  /// Reports each operation before sending it to the node.
  final void Function(String message) onProgress;

  // Mesh Protocol 1.1 foundation models secured exclusively with Device Keys.
  // Health (0x0002/3) and Opcodes Aggregator (0x0010/11) support AppKeys.
  static const _deviceKeyModels = {
    0x0000, 0x0001, // Configuration
    0x0004, 0x0005, // Remote Provisioning
    0x0006, 0x0007, // Directed Forwarding Configuration
    0x0008, 0x0009, // Bridge Configuration
    0x000A, 0x000B, // Mesh Private Beacon
    0x000C, 0x000D, // On-Demand Private Proxy
    0x000E, 0x000F, // SAR Configuration
    0x0012, 0x0013, // Large Composition Data
    0x0014, 0x0015, // Solicitation PDU RPL Configuration
  };

  /// Reads Page 0, adds AppKey zero once, then binds SIG and vendor models.
  ///
  /// A rejected binding does not prevent other models from being configured.
  /// Transport failures abort the attempt; retrying the same key is idempotent.
  Future<MeshNodeSetupResult> run({required int primaryAddress, required List<int> appKey}) async {
    onProgress('Read Composition Data');
    final response =
        await exchange(
              ConfigMessage.compositionDataGet(),
              ConfigMessageOpcodes.configCompositionDataStatus,
              (status) => status is ConfigCompositionDataStatusMessage && status.page == 0,
            )
            as ConfigCompositionDataStatusMessage;
    final composition = MeshComposition.fromStatus(response, primaryAddress: primaryAddress);
    await storeComposition(response);

    onProgress('Add AppKey 0');
    final keyStatus = await exchange(
      ConfigMessage.appKeyAdd(netKeyIndex: 0, appKeyIndex: 0, appKey: appKey),
      ConfigMessageOpcodes.configAppkeyStatus,
      (status) => status is ConfigAppKeyStatusMessage && status.netKeyIndex == 0 && status.appKeyIndex == 0,
    );
    _requireSuccess(keyStatus, 'Add AppKey 0');

    var bound = 0;
    var skipped = 0;
    final failures = <String>[];
    for (final element in composition.elements) {
      final models = <({int modelId, int? companyId})>[
        for (final model in element.sigModels) (modelId: model, companyId: null),
        for (final model in element.vendorModels) (modelId: model.modelId, companyId: model.companyId),
      ];
      for (final model in models) {
        final name =
            '${meshHex(element.address)} · '
            '${model.companyId == null ? 'SIG' : 'Vendor ${meshHex(model.companyId!)}:'} ${meshHex(model.modelId)}';
        if (model.companyId == null && _deviceKeyModels.contains(model.modelId)) {
          skipped++;
          onProgress('Skip $name · Device Key model');
          continue;
        }
        onProgress('Bind AppKey 0 · $name');
        final status = await exchange(
          ConfigMessage.modelAppBind(
            elementAddress: element.address,
            appKeyIndex: 0,
            modelId: model.modelId,
            companyId: model.companyId,
          ),
          ConfigMessageOpcodes.configModelAppStatus,
          (status) =>
              status is ConfigModelAppStatusMessage &&
              status.elementAddress == element.address &&
              status.appKeyIndex == 0 &&
              status.modelId == model.modelId &&
              status.companyId == model.companyId &&
              status.isSigModel == (model.companyId == null),
        );
        final code = status.receivedMessage.parameters?.firstOrNull;
        if (code == 0) {
          bound++;
          onProgress('Bound $name');
        } else {
          final failure = '$name · status ${code == null ? 'missing' : meshHex(code, 2)}';
          failures.add(failure);
          onProgress('Binding rejected: $failure');
        }
      }
    }
    return MeshNodeSetupResult(bound: bound, skipped: skipped, failures: failures);
  }

  void _requireSuccess(StatusMessage status, String action) {
    final code = status.receivedMessage.parameters?.firstOrNull;
    if (code != 0) {
      throw StateError('$action: node status ${code == null ? 'missing' : meshHex(code, 2)}');
    }
  }
}
