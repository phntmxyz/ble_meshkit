import 'package:ble_meshkit/src/beacon/iv_update_manager.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';

/// Owns the shared coordinator and proxy registrations for one network lifetime.
///
/// Proxies retain this context until disconnected. The network manager disposes
/// it before resetting storage and creates a new context for the new network.
class MeshNetworkContext {
  /// Creates a network lifetime for the current generation of [storage].
  MeshNetworkContext({required this.storage})
    : ivUpdateManager = IvUpdateManager(storage: storage),
      _networkGeneration = storage.networkGeneration;

  /// Storage shared by every transport in this network.
  final MeshStorage storage;

  /// Coordinates IV transitions and sequence allocation across proxy transports.
  final IvUpdateManager ivUpdateManager;

  final int _networkGeneration;
  final _transports = <Object, ({void Function(ReceivedMessage) onAcknowledgement, void Function() onClose})>{};
  bool _disposed = false;

  /// Whether this network lifetime has been released.
  bool get isDisposed => _disposed;

  /// Registers a proxy transport and returns its unregister callback.
  void Function() registerTransport({
    required void Function(ReceivedMessage) onAcknowledgement,
    required void Function() onClose,
  }) {
    if (_networkGeneration != storage.networkGeneration) {
      dispose();
    }
    if (_disposed) {
      throw StateError('Mesh network context has been disposed');
    }
    final registration = Object();
    _transports[registration] = (onAcknowledgement: onAcknowledgement, onClose: onClose);
    return () => _transports.remove(registration);
  }

  /// Delivers an accepted ACK to every transport that may own its transaction.
  void dispatchAcknowledgement(ReceivedMessage message) {
    if (_networkGeneration != storage.networkGeneration) {
      dispose();
    }
    if (_disposed) {
      return;
    }
    for (final transport in _transports.values.toList()) {
      transport.onAcknowledgement(message);
    }
  }

  /// Closes registered transports and releases the shared IV coordinator.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final transport in _transports.values.toList()) {
      transport.onClose();
    }
    _transports.clear();
    ivUpdateManager.dispose();
  }
}
