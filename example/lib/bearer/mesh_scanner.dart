import 'package:flutter_blue_max/flutter_blue_max.dart';

/// The Bluetooth adapter calls that mesh discovery needs.
///
/// `FlutterBlueMax` offers them as static calls only. Discovery calls them through an instance,
/// so that a test can hand it scan results and adapter states of its own.
class MeshScanner {
  Stream<BluetoothAdapterState> get adapterState {
    return FlutterBlueMax.adapterState;
  }

  Stream<bool> get isScanning {
    return FlutterBlueMax.isScanning;
  }

  Stream<List<ScanResult>> get onScanResults {
    return FlutterBlueMax.onScanResults;
  }

  Future<bool> get isSupported {
    return FlutterBlueMax.isSupported;
  }

  Future<void> startScan({
    required List<Guid> withServices,
    required Duration timeout,
    required bool continuousUpdates,
  }) {
    return FlutterBlueMax.startScan(withServices: withServices, timeout: timeout, continuousUpdates: continuousUpdates);
  }

  Future<void> stopScan() {
    return FlutterBlueMax.stopScan();
  }
}
