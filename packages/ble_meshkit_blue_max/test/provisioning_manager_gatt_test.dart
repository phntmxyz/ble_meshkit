import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_flutter_blue_max.dart';

void main() {
  group('ProvisioningManagerGatt', () {
    test('keeps the discovered characteristics while the device stays connected', () async {
      final device = _ProvisioningDevice();
      final manager = _createManager(device);
      device.onWrite = (value) async {
        if (value.last == _invitePayload) {
          Timer(const Duration(milliseconds: 20), () => device.dataOut.simulateValueReceived(_capabilitiesPdu));
          return;
        }
        // Nothing after the capabilities is relevant for this test.
        throw StateError('Stop after the capabilities');
      };

      await expectLater(manager.startProvisioning(), throwsException);

      expect(manager.capabilitiesNotifier.value, isNotNull);
      expect(device.discoveryCount, 1, reason: 'a discovery during the flow could lose the response on its way');
    });

    test('enables notifications again and follows the new characteristics after a reconnect', () async {
      final device = _ProvisioningDevice();
      final manager = _createManager(device);
      // The link drops right after the notifications were enabled for the first time.
      device.onNotificationsEnabled = () {
        if (device.discoveryCount == 1) {
          device.linkState = BluetoothConnectionState.disconnected;
        }
      };
      device.onWrite = (value) async {
        if (value.last == _invitePayload) {
          Timer(const Duration(milliseconds: 20), () => device.dataOut.simulateValueReceived(_capabilitiesPdu));
          return;
        }
        throw StateError('Stop after the capabilities');
      };

      await expectLater(manager.startProvisioning(), throwsException);

      expect(device.connectCount, 1);
      expect(device.discoveryCount, 2);
      expect(device.dataOut.isNotifying, isTrue, reason: 'the device disabled its notifications with the link');
      expect(manager.capabilitiesNotifier.value, isNotNull);
    });

    test('asks the method selector once the capabilities arrived', () async {
      final device = _ProvisioningDevice();
      ProvisioningCapabilities? offered;
      final manager = _createManager(
        device,
        selectMethod: (caps) {
          offered = caps;
          throw StateError('Stop after the selection');
        },
      );
      device.onWrite = (value) async {
        if (value.last == _invitePayload) {
          Timer(const Duration(milliseconds: 20), () => device.dataOut.simulateValueReceived(_capabilitiesPdu));
        }
      };

      await expectLater(manager.startProvisioning(), throwsException);

      expect(offered?.numberOfElements, 1);
    });

    test('fails without sending when the device is still disconnected after the reconnect', () async {
      final device = _ProvisioningDevice()
        ..linkState = BluetoothConnectionState.disconnected
        ..connectRestoresLink = false;
      final manager = _createManager(device);
      final writes = <List<int>>[];
      device.onWrite = (value) async => writes.add(value);

      await expectLater(manager.startProvisioning(), throwsException);

      expect(device.connectCount, 1);
      expect(device.discoveryCount, 0);
      expect(writes, isEmpty);
    });
  });
}

ProvisioningManagerGatt _createManager(_ProvisioningDevice device, {ProvisioningMethodSelector? selectMethod}) {
  return ProvisioningManagerGatt(
    device,
    selectMethod: selectMethod,
    config: ProvisioningConfig(
      networkKey: List.filled(16, 0x11),
      unicastAddress: const [0x00, 0x02],
      ivIndex: const [0, 0, 0, 0],
      mtu: 23,
    ),
  );
}

/// Attention timer of the invite sent by the provisioning manager.
const _invitePayload = 0x0a;

/// Proxy PDU (provisioning, complete) holding a Provisioning Capabilities PDU for one element.
const _capabilitiesPdu = [0x03, 0x01, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];

/// Device that creates new characteristic instances on every discovery, like the platform does.
///
/// Notifications are disabled on new instances and only delivered to the latest [dataOut], because a subscription
/// is matched to the instance it was made on.
class _ProvisioningDevice extends FakeBluetoothDevice {
  Future<void> Function(List<int> value)? onWrite;
  void Function()? onNotificationsEnabled;
  BluetoothConnectionState linkState = BluetoothConnectionState.connected;

  /// Whether [connect] brings the link back, `false` simulates a link that drops again right away.
  bool connectRestoresLink = true;
  int connectCount = 0;
  int discoveryCount = 0;
  late FakeBluetoothCharacteristic dataOut;

  @override
  Stream<BluetoothConnectionState> get connectionState => Stream.value(linkState);

  @override
  Future<void> connect({Duration timeout = const Duration(seconds: 35), int? mtu = 512, bool autoConnect = false}) {
    connectCount++;
    if (connectRestoresLink) {
      linkState = BluetoothConnectionState.connected;
    }
    return super.connect(timeout: timeout, mtu: mtu, autoConnect: autoConnect);
  }

  @override
  Future<List<BluetoothService>> discoverServices({bool subscribeToServicesChanged = false, int timeout = 0}) async {
    discoveryCount++;
    final dataIn = FakeBluetoothCharacteristic(uuid: Guid(meshProvisioningDataInUuid), properties: _writeProperties)
      ..overrideWrite = (value) async => await onWrite?.call(value);
    dataOut = _DataOut(onNotificationsEnabled: () => onNotificationsEnabled?.call());
    return [
      FakeBluetoothService(uuid: Guid(meshProvisioningServiceUuid), characteristics: [dataIn, dataOut]),
    ];
  }
}

class _DataOut extends FakeBluetoothCharacteristic {
  _DataOut({required this.onNotificationsEnabled})
    : super(uuid: Guid(meshProvisioningDataOutUuid), properties: _notifyProperties);

  final void Function() onNotificationsEnabled;

  @override
  Future<bool> setNotifyValue(bool notify, {bool forceIndications = false, int timeout = 0}) async {
    final enabled = await super.setNotifyValue(notify, forceIndications: forceIndications, timeout: timeout);
    if (notify) {
      onNotificationsEnabled();
    }
    return enabled;
  }
}

const _writeProperties = MockBluetoothCharacteristicProperties(
  write: true,
  writeWithoutResponse: true,
  notify: false,
  indicate: false,
  broadcast: false,
  read: false,
  authenticatedSignedWrites: false,
  extendedProperties: false,
  notifyEncryptionRequired: false,
  indicateEncryptionRequired: false,
);

const _notifyProperties = MockBluetoothCharacteristicProperties(
  write: false,
  writeWithoutResponse: false,
  notify: true,
  indicate: false,
  broadcast: false,
  read: false,
  authenticatedSignedWrites: false,
  extendedProperties: false,
  notifyEncryptionRequired: false,
  indicateEncryptionRequired: false,
);
