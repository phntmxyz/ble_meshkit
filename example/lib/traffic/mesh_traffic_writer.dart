import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:chirp/chirp.dart';

/// Adapts the library's logger to the Traffic view.
class MeshTrafficWriter extends ChirpWriter {
  MeshTrafficWriter(this.store);

  final MeshTrafficStore store;

  @override
  void write(LogRecord record) {
    final message = record.message.toString();
    final category = message.startsWith('[<-]') ? 'RX' : (message.startsWith('[->]') ? 'TX' : 'MESH');
    store.add(category, message, isError: record.level.severity >= ChirpLogLevel.error.severity);
  }
}
