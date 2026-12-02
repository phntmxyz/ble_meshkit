import 'package:chirp/chirp.dart';

/// Root logger of the mesh stack.
///
/// Silent until an application adopts it, for example with `Chirp.root.adopt(meshLogger)`.
final meshLogger = ChirpLogger(name: 'ble_meshkit');

/// Marks log entries about bytes exchanged with a peer with their direction.
extension DirectionLogging on ChirpLogger {
  /// Logs [message] about data sent to the peer.
  void tx(Object? message, {ChirpLogLevel level = ChirpLogLevel.debug, Map<String, Object?>? data}) {
    log('[->] $message', level: level, data: {...?data, 'direction': 'tx'}, skipFrames: 1);
  }

  /// Logs [message] about data received from the peer.
  void rx(Object? message, {ChirpLogLevel level = ChirpLogLevel.debug, Map<String, Object?>? data}) {
    log('[<-] $message', level: level, data: {...?data, 'direction': 'rx'}, skipFrames: 1);
  }
}
