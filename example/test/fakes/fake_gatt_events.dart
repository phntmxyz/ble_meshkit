import 'dart:async';

import 'package:flutter_blue_max_platform_interface/flutter_blue_max_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

/// Native GATT event streams that tests feed by hand.
final class FakeGattEvents extends FlutterBlueMaxPlatform {
  final services = StreamController<BmDiscoverServicesResult>.broadcast(sync: true);
  final notifications = StreamController<BmCharacteristicData>.broadcast(sync: true);
  final written = StreamController<BmCharacteristicData>.broadcast(sync: true);
  final resets = StreamController<BmBluetoothDevice>.broadcast(sync: true);

  /// Makes a new instance the platform until the running test ends.
  static FakeGattEvents install() {
    FlutterBlueMaxPlatform? previous;
    try {
      previous = FlutterBlueMaxPlatform.instance;
    } on UnsupportedError {
      previous = null;
    }
    final events = FakeGattEvents();
    FlutterBlueMaxPlatform.instance = events;
    addTearDown(() async {
      FlutterBlueMaxPlatform.instance = previous ?? FakeGattEvents();
      await events.close();
    });
    return events;
  }

  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => services.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived => notifications.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => written.stream;

  @override
  Stream<BmBluetoothDevice> get onServicesReset => resets.stream;

  Future<void> close() async {
    await services.close();
    await notifications.close();
    await written.close();
    await resets.close();
  }
}
