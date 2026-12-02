import 'dart:async';

import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager_custom.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('disconnect clears the connection and throws when the bearer fails to close', () async {
    final proxy = _proxyOver(
      ProxyConnectionManagerCallback(
        connect: () async {},
        disconnect: () async => throw StateError('Simulated close failure'),
        onSendData: (_) async => null,
      ),
    );
    await proxy.connect();
    expect(proxy.isConnected, isTrue);

    await expectLater(proxy.disconnect(), throwsStateError);

    expect(proxy.isConnected, isFalse);
    expect(proxy.meshTransport, isNull);
  });

  test('a connect overtaken by a disconnect fails and closes the bearer again', () async {
    final linkOpened = Completer<void>();
    var closeCount = 0;
    final proxy = _proxyOver(
      ProxyConnectionManagerCallback(
        connect: () => linkOpened.future,
        disconnect: () async => closeCount++,
        onSendData: (_) async => null,
      ),
    );
    final connecting = proxy.connect();
    final expectation = expectLater(connecting, throwsStateError);

    await proxy.disconnect();
    linkOpened.complete();
    await expectation;

    expect(proxy.isConnected, isFalse);
    expect(proxy.meshTransport, isNull);
    expect(closeCount, 2, reason: 'the link that opened after the disconnect has to be closed as well');
  });

  test('a failed connect reports its own error when the bearer also fails to close', () async {
    final proxy = _proxyOver(
      ProxyConnectionManagerCallback(
        connect: () async => throw const FormatException('Simulated connect failure'),
        disconnect: () async => throw StateError('Simulated close failure'),
        onSendData: (_) async => null,
      ),
    );

    await expectLater(proxy.connect(), throwsFormatException);

    expect(proxy.isConnected, isFalse);
    expect(proxy.meshTransport, isNull);
  });
}

/// A proxy manager that reaches its bearer through [callback], with a network context of its own.
ProxyConnectionManagerCustom _proxyOver(ProxyConnectionManagerCallback callback) {
  SharedPreferences.setMockInitialValues({});
  final networkContext = MeshNetworkContext(storage: MeshStorage());
  addTearDown(networkContext.dispose);
  return ProxyConnectionManagerCustom(networkContext: networkContext, mtu: 512, callback: callback);
}
