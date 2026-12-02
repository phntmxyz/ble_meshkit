import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// One standard Proxy GATT connection, sharing the controller's mesh storage.
class MeshProxyLink {
  MeshProxyLink({required this.id, required this.name, required this.device, required this.proxy});

  final String id;
  final String name;
  final BluetoothDevice device;
  final ProxyConnectionManager proxy;
  StreamSubscription<({int src, StatusMessage message})>? statusSubscription;
  StreamSubscription<BluetoothConnectionState>? connectionSubscription;
  Future<void>? _closing;
  bool _closingStarted = false;

  /// Whether this connection confirmed both initial accept-list requests.
  bool filterConfirmed = false;

  /// Last filter status on this connection; the protocol does not return membership.
  ({bool acceptList, int listSize, DateTime receivedAt})? filterStatus;

  String get label => '$name [$id]';
  bool get isReady => filterConfirmed && isConnected;

  bool get isConnected => !_closingStarted && device.isConnected && proxy.isConnected;

  /// Closes every example-owned listener even if the platform already dropped.
  Future<void> close() async {
    _closingStarted = true;
    try {
      await (_closing ??= _close());
    } catch (_) {
      _closing = null;
      rethrow;
    }
  }

  Future<void> _close() async {
    Object? firstError;
    StackTrace? firstStack;
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStack ??= stackTrace;
      }
    }

    await attempt(() async => await connectionSubscription?.cancel());
    await attempt(() async => await statusSubscription?.cancel());
    proxy.meshTransport?.cancelAllTransactions();
    // The library clears its connection state and throws when the native link fails to close.
    await attempt(proxy.disconnect);
    if (device.isConnected) {
      throw StateError('The native GATT link is still connected; retry disconnect');
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack!);
    }
  }
}
