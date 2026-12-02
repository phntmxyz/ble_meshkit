import 'dart:async';

import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';

/// Proxy manager that communicates over a bearer supplied by the caller.
///
/// Uses a callback interface to open/close the channel and send raw bytes.
/// Builds a [MeshTransport] on top of the provided delegator and forwards
/// received payloads to it.
class ProxyConnectionManagerCustom extends ProxyConnectionManager {
  /// Creates a manager that talks to the bearer behind [callback].
  ///
  /// [mtu] is the largest PDU the bearer accepts and [writeTimeout] limits a single write to the bearer.
  /// [ackTimeout] and [minPduSendInterval] are optional pacing values.
  ProxyConnectionManagerCustom({
    required ProxyConnectionManagerCallback callback,
    required super.networkContext,
    required this.mtu,
    Duration? ackTimeout,
    Duration? minPduSendInterval,
    this.writeTimeout = const Duration(seconds: 5),
  }) : _callback = callback,
       _ackTimeout = ackTimeout,
       _minPduSendInterval = minPduSendInterval;

  final _logger = meshLogger.child(name: 'ProxyConnectionCustom');

  final ProxyConnectionManagerCallback _callback;
  final Duration? _ackTimeout;
  final Duration? _minPduSendInterval;

  /// Largest Proxy PDU the bearer carries in one write.
  final int mtu;

  /// Maximum wait for a proxy write before terminating its underlying link.
  final Duration writeTimeout;
  DataTransportDelegator? _transportDelegator;
  StreamSubscription? _channelSubscription;

  MeshTransport? _meshTransport;

  /// Exposes the active [MeshTransport] once connected, or `null` if not ready.
  @override
  MeshTransport? get meshTransport => _meshTransport;

  bool _isConnected = false;

  /// Number of teardowns so far, a pending [connect] uses it to notice a [disconnect] that overtook it.
  int _teardownCount = 0;

  /// Whether the proxy connection is currently established.
  @override
  bool get isConnected => _isConnected;

  /// Get the callback for sending raw proxy data
  ProxyConnectionManagerCallback? get callback => _callback;

  /// Connect to the device and set up the proxy over the supplied bearer.
  ///
  /// This:
  /// - calls [ProxyConnectionManagerCallback.connect] to open the channel,
  /// - creates the SAR delegator used by [MeshTransport],
  /// - constructs the [MeshTransport] instance, and
  /// - subscribes to [ProxyConnectionManagerCallback.receiveData] to feed incoming payloads.
  ///
  /// Throws if any step fails; in that case the connection will be cleaned up.
  /// A [disconnect] during the connection attempt is final: the attempt then fails
  /// with a [StateError] and closes the bearer again.
  @override
  Future<void> connect() async {
    if (_isConnected) return;
    final teardownCount = _teardownCount;
    try {
      _logger.info('Connecting to device for proxy communication...');
      await _callback.connect();
      if (_teardownCount != teardownCount) {
        throw StateError('The proxy connection was closed while it was being established');
      }

      // Create the SAR delegator and mesh transport
      _transportDelegator = SarTransportDelegator(
        sendData: (data) async {
          _logger.tx('Sending proxy data: ${data.toByteString()}');
          final write = _callback.onSendData(data);
          try {
            await write.timeout(writeTimeout);
          } on TimeoutException {
            _meshTransport?.cancelAllTransactions();
            try {
              await (_callback.abortPendingWrite ?? _callback.disconnect)();
            } catch (error, stackTrace) {
              _logger.error('Failed to abort proxy write: $error');
              _logger.error('Stack trace: $stackTrace');
              // A failed close cannot release the IV fence while bytes may still be written.
              try {
                await write;
              } finally {
                await _teardownAfterFailure();
              }
              rethrow;
            }
            await _teardownAfterFailure();
            rethrow;
          }
          // Small delay for flow control
          await Future.delayed(const Duration(milliseconds: 5));
        },
        onIncompleteTimerExpired: (src, segO) {
          _logger.tx('Incomplete timer expired for source ${src.toByteString()} and segment $segO');
        },
        mtu: mtu,
      );

      _meshTransport = MeshTransport(
        networkContext: networkContext,
        dataTransportDelegator: _transportDelegator!,
        ackTimeout: _ackTimeout,
        minPduSendInterval: _minPduSendInterval,
      );

      // Forward session payloads to MeshTransport and notify callback
      _channelSubscription = _callback.receiveData.listen((payload) async {
        try {
          _logger.rx('Received payload: ${payload.toByteString()}');
          final result = await _meshTransport!.receiveData(payload);

          if (result?.parsedMessage != null) {
            final src = HexUtils.int16fromBytes(result!.rawMessage.src ?? [0, 0]);
            dispatchStatusMessage(src, result.parsedMessage!);
          }
        } catch (e) {
          _logger.error('Error handling proxy data: $e');
        }
      });

      _isConnected = true;
      _logger.info('Proxy connection established successfully');
    } catch (e) {
      await _teardownAfterFailure();
      _logger.error('Error connecting to proxy: $e');
      rethrow;
    }
  }

  /// Disconnect from the device and tear down the proxy connection.
  ///
  /// Cancels the channel subscription, calls [ProxyConnectionManagerCallback.disconnect] to close
  /// the underlying proxy channel, and clears internal state and transport references.
  ///
  /// The state is cleared even when the bearer fails to close. Its error is thrown
  /// afterwards, because the underlying link may then still be open.
  @override
  Future<void> disconnect() async {
    _teardownCount++;
    _meshTransport?.cancelAllTransactions();
    try {
      // Stop receiving data first so no closing bytes reach MeshTransport during teardown
      await _channelSubscription?.cancel();
      _channelSubscription = null;
      await _callback.disconnect();
      _logger.info('Proxy connection closed successfully');
    } finally {
      _isConnected = false;
      _meshTransport = null;
      _transportDelegator = null;
    }
  }

  /// Tears the connection down after a failure that is already reported to the caller.
  ///
  /// An error of the bearer is only logged here, so that it does not replace the reported one.
  Future<void> _teardownAfterFailure() async {
    try {
      await disconnect();
    } catch (error, stackTrace) {
      _logger.error('Error disconnecting proxy', error: error, stackTrace: stackTrace);
    }
  }

  @override
  String toString() => 'ProxyConnectionManagerCustom';
}
