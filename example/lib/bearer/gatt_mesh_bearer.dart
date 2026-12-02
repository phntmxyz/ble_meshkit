import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/mesh_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Discovers standard mesh services without owning a mesh network or connection.
class GattMeshBearer extends ChangeNotifier {
  /// Uses [scanner] as the platform boundary in discovery tests.
  GattMeshBearer({MeshScanner? scanner}) : _scanner = scanner ?? MeshScanner();

  /// Duration of one user-initiated discovery scan.
  static const scanTimeout = Duration(seconds: 15);

  final MeshScanner _scanner;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _discoveries = <String, DiscoveredMeshDevice>{};
  Future<void>? _initialization;
  Future<void>? _closing;
  bool _closed = false;
  bool _ready = false;
  bool _startingScan = false;
  bool _scanning = false;
  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  String? _error;

  /// Latest advertisements, ordered by signal strength and deduplicated by ID.
  List<DiscoveredMeshDevice> get discoveries {
    final devices = _discoveries.values.toList()
      ..sort((a, b) {
        final strength = b.rssi.compareTo(a.rssi);
        return strength == 0 ? a.id.compareTo(b.id) : strength;
      });
    return List.unmodifiable(devices);
  }

  bool get scanning => _scanning || _startingScan;
  BluetoothAdapterState get adapterState => _adapterState;
  String? get error => _error;

  /// Attaches platform streams once, including asynchronous scan errors.
  Future<void> initialize() async {
    if (_closed) {
      return;
    }
    await (_initialization ??= _initialize());
  }

  Future<void> _initialize() async {
    try {
      _subscriptions.add(
        _scanner.adapterState.listen((state) {
          if (_closed) {
            return;
          }
          _adapterState = state;
          notifyListeners();
        }, onError: _onStreamError),
      );
      _subscriptions.add(
        _scanner.isScanning.listen((value) {
          if (_closed) {
            return;
          }
          _scanning = value;
          notifyListeners();
        }, onError: _onStreamError),
      );
      _subscriptions.add(_scanner.onScanResults.listen(_receiveResults, onError: _onStreamError));
      final supported = await _scanner.isSupported;
      if (!supported && !_closed) {
        _error = 'Bluetooth is not supported on this device.';
        notifyListeners();
      }
      _ready = supported;
    } catch (error, stackTrace) {
      _recordError('Could not initialize Bluetooth', error, stackTrace);
    }
  }

  /// Scans both standard mesh services for [scanTimeout].
  Future<void> startScan() async {
    await initialize();
    if (_closed || !_ready || scanning) {
      return;
    }
    _startingScan = true;
    _error = null;
    _discoveries.clear();
    notifyListeners();
    try {
      await _scanner.startScan(
        withServices: [Guid(meshProvisioningServiceUuid), Guid(meshProxyServiceUuid)],
        timeout: scanTimeout,
        continuousUpdates: true,
      );
    } catch (error, stackTrace) {
      _recordError('Could not scan for mesh devices', error, stackTrace);
    } finally {
      _startingScan = false;
      if (!_closed) {
        notifyListeners();
      }
    }
  }

  /// Stops discovery without disconnecting any active mesh bearer.
  Future<void> stopScan() async {
    if (_closed) {
      return;
    }
    try {
      await _scanner.stopScan();
    } catch (error, stackTrace) {
      _recordError('Could not stop scanning', error, stackTrace);
    }
  }

  void _receiveResults(List<ScanResult> results) {
    if (_closed) {
      return;
    }
    for (final result in results) {
      final device = DiscoveredMeshDevice(result);
      if (device.supportsProvisioning || device.supportsProxy) {
        _discoveries[device.id] = device;
      }
    }
    notifyListeners();
  }

  void _onStreamError(Object error, StackTrace stackTrace) {
    _recordError('Bluetooth stream failed', error, stackTrace);
  }

  void _recordError(String operation, Object error, StackTrace stackTrace) {
    if (_closed) {
      return;
    }
    _error = '$operation: $error';
    debugPrintStack(label: _error, stackTrace: stackTrace);
    notifyListeners();
  }

  /// Cancels discovery streams and stops an active scan before disposal.
  Future<void> close() async {
    await (_closing ??= _close());
  }

  Future<void> _close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    for (final subscription in _subscriptions) {
      try {
        await subscription.cancel();
      } catch (error, stackTrace) {
        debugPrintStack(label: 'Could not cancel Bluetooth stream: $error', stackTrace: stackTrace);
      }
    }
    _subscriptions.clear();
    try {
      await _scanner.stopScan();
    } catch (error, stackTrace) {
      debugPrintStack(label: 'Could not stop Bluetooth scan: $error', stackTrace: stackTrace);
    }
    _scanning = false;
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
