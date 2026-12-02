import 'dart:async';

import 'package:ble_meshkit_example/bearer/mesh_scanner.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// In-memory BLE discovery boundary; mesh storage and protocol stay real.
class FakeMeshScanner extends MeshScanner {
  final adapter = StreamController<BluetoothAdapterState>.broadcast(sync: true);
  final scanning = StreamController<bool>.broadcast(sync: true);
  final results = StreamController<List<ScanResult>>.broadcast(sync: true);
  final supportRequested = Completer<void>();
  Future<bool>? supportResult;
  int startScanCalls = 0;
  int stopScanCalls = 0;
  bool _scanning = false;

  /// Arguments of the most recent [startScan], `null` while no scan was started.
  ({List<Guid> withServices, Duration timeout, bool continuousUpdates})? lastScan;

  bool get hasListeners => adapter.hasListener || scanning.hasListener || results.hasListener;

  @override
  Stream<BluetoothAdapterState> get adapterState => adapter.stream;

  @override
  Stream<bool> get isScanning => scanning.stream;

  @override
  Stream<List<ScanResult>> get onScanResults => results.stream;

  @override
  Future<bool> get isSupported async {
    if (!supportRequested.isCompleted) {
      adapter.add(BluetoothAdapterState.on);
      scanning.add(_scanning);
      supportRequested.complete();
    }
    return await (supportResult ?? Future.value(true));
  }

  /// Replaces the start of a scan, for example to let it fail.
  Future<void> Function()? overrideStartScan;

  @override
  Future<void> startScan({
    required List<Guid> withServices,
    required Duration timeout,
    required bool continuousUpdates,
  }) async {
    startScanCalls++;
    if (overrideStartScan != null) {
      return await overrideStartScan!();
    }
    lastScan = (withServices: withServices, timeout: timeout, continuousUpdates: continuousUpdates);
    _scanning = true;
    scanning.add(true);
  }

  @override
  Future<void> stopScan() async {
    stopScanCalls++;
    _scanning = false;
    scanning.add(false);
  }

  /// Completes the test platform's streams after the controller has closed.
  Future<void> close() async {
    await adapter.close();
    await scanning.close();
    await results.close();
  }
}
