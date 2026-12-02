import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_proxy_device.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<({MeshProxyLink link, FakeProxyDevice device, FakeProxyCharacteristic dataOut})> connectProxy() async {
    final device = FakeProxyDevice(FakeGattEvents.install());
    final dataOut = device.dataOut;
    final storage = MeshStorage();
    final context = MeshNetworkContext(storage: storage);
    final proxy = ProxyConnectionManagerGatt(device: device, networkContext: context);
    final link = MeshProxyLink(id: device.remoteId.str, name: 'Standard proxy', device: device, proxy: proxy);
    addTearDown(() async {
      device.remainConnected = false;
      dataOut.failDisableNotifications = false;
      await link.close();
      await proxy.disconnect();
      context.dispose();
      await device.close();
    });
    await proxy.connect();
    expect(link.isConnected, isTrue);
    expect(dataOut.values.hasListener, isTrue);
    return (link: link, device: device, dataOut: dataOut);
  }

  group('MeshProxyLink with the real GATT proxy manager', () {
    test('disconnects native GATT and cancels listeners when notification teardown throws', () async {
      final connection = await connectProxy();
      var connectionEvents = 0;
      var statusEvents = 0;
      connection.link.connectionSubscription = connection.device.connectionState.listen((_) => connectionEvents++);
      connection.link.statusSubscription = connection.link.proxy.statusMessages.listen((_) => statusEvents++);
      // A new listener first receives the current state.
      await Future<void>.delayed(Duration.zero);
      connectionEvents = 0;
      connection.dataOut.failDisableNotifications = true;

      await connection.link.close();

      expect(connection.dataOut.disableAttempts, 1);
      expect(connection.device.disconnectAttempts, 1);
      expect(connection.device.isConnected, isFalse);
      expect(connection.link.isConnected, isFalse);
      expect(connection.device.connections.hasListener, isFalse);
      expect(connection.dataOut.values.hasListener, isFalse);
      expect(connectionEvents, 0);
      connection.link.proxy.dispatchStatusMessage(
        2,
        ConfigBeaconStatusMessage(
          ReceivedMessage()
            ..opcode = ConfigMessageOpcodes.configBeaconStatus
            ..parameters = [1],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(statusEvents, 0);
    });

    test('reports a still-connected native device and permits a successful disconnect retry', () async {
      final connection = await connectProxy();
      connection.link.connectionSubscription = connection.device.connectionState.listen((_) {});
      connection.link.statusSubscription = connection.link.proxy.statusMessages.listen((_) {});
      connection.dataOut.failDisableNotifications = true;
      connection.device.remainConnected = true;

      await expectLater(
        connection.link.close(),
        throwsA(isA<StateError>().having((error) => error.message, 'message', contains('still connected'))),
      );

      expect(connection.device.disconnectAttempts, 1);
      expect(connection.device.isConnected, isTrue);
      expect(connection.link.proxy.isConnected, isFalse, reason: 'the library releases its transport either way');
      expect(connection.link.isConnected, isFalse);
      expect(connection.device.connections.hasListener, isFalse);
      expect(connection.dataOut.values.hasListener, isFalse);
      connection.device.remainConnected = false;

      await connection.link.close();

      expect(connection.device.disconnectAttempts, 2);
      expect(connection.device.isConnected, isFalse);
      expect(connection.link.isConnected, isFalse);
    });
  });
}
