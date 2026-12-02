import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_manager.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager_custom.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_types.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failure before Provisioning Data reserves no addresses', () async {
    final reservations = <int>[];
    final (:manager, :sentTypes, :disconnected) = _setup(reserve: (count) async => reservations.add(count));

    await expectLater(manager.startProvisioning(), throwsException);

    expect(sentTypes, [PduType.invite, PduType.start]);
    expect(reservations, isEmpty, reason: 'The device never received an address');
    expect(disconnected.isCompleted, isTrue);
  });

  test('waits for durable reservation of all reported elements before sending Provisioning Data', () async {
    final writeStarted = Completer<void>();
    final releaseWrite = Completer<void>();
    SharedPreferences.setMockInitialValues({});
    final storage = MeshStorage();
    final sentTypes = <int>[];
    final manager = ProvisioningManagerCustom(
      deviceUuid: 'fixture',
      config: ProvisioningConfig(
        networkKey: List<int>.filled(16, 0),
        unicastAddress: [0, 2],
        ivIndex: [0, 0, 0, 0],
        mtu: 512,
        reserveAddresses: (count) async {
          writeStarted.complete();
          await releaseWrite.future;
          await storage.reserveUnicastAddresses(address: 2, elementCount: count);
        },
      ),
      callback: _device(elements: 3, sentTypes: sentTypes, failData: true),
    );
    final result = expectLater(manager.startProvisioning(), throwsException);
    await writeStarted.future;

    expect(sentTypes, isNot(contains(PduType.data)));
    releaseWrite.complete();
    await result;

    expect(sentTypes.last, PduType.data);
    expect(await storage.nextUnicastAddress(), 5, reason: 'A failure after Data must not release the reserved range');
  });

  test('a failed reservation does not send Provisioning Data', () async {
    final sentTypes = <int>[];
    final manager = ProvisioningManagerCustom(
      deviceUuid: 'fixture',
      config: ProvisioningConfig(
        networkKey: List<int>.filled(16, 0),
        unicastAddress: [0, 2],
        ivIndex: [0, 0, 0, 0],
        mtu: 512,
        reserveAddresses: (_) async => throw StateError('Simulated reservation failure'),
      ),
      callback: _device(elements: 3, sentTypes: sentTypes),
    );

    await expectLater(manager.startProvisioning(), throwsException);

    expect(sentTypes, contains(PduType.random));
    expect(sentTypes, isNot(contains(PduType.data)));
  });

  test('a bearer that cannot restore its link does not receive Provisioning Data', () async {
    final sentTypes = <int>[];
    var linkChecks = 0;
    final manager = ProvisioningManagerCustom(
      deviceUuid: 'fixture',
      config: ProvisioningConfig(
        networkKey: List<int>.filled(16, 0),
        unicastAddress: [0, 2],
        ivIndex: [0, 0, 0, 0],
        mtu: 512,
      ),
      callback: _device(
        elements: 1,
        sentTypes: sentTypes,
        ensureConnected: () async {
          linkChecks++;
          // The link drops for good once the randoms were exchanged.
          if (sentTypes.contains(PduType.random)) {
            throw StateError('Simulated link loss');
          }
        },
      ),
    );

    await expectLater(manager.startProvisioning(), throwsException);

    expect(linkChecks, greaterThan(0), reason: 'the manager asks the bearer before its provisioning steps');
    expect(sentTypes, contains(PduType.random));
    expect(sentTypes, isNot(contains(PduType.data)));
  });

  test('a bearer that cannot restore its link before the first step does not receive the invite', () async {
    final sentTypes = <int>[];
    final manager = ProvisioningManagerCustom(
      deviceUuid: 'fixture',
      config: ProvisioningConfig(
        networkKey: List<int>.filled(16, 0),
        unicastAddress: [0, 2],
        ivIndex: [0, 0, 0, 0],
        mtu: 512,
      ),
      callback: _device(
        elements: 1,
        sentTypes: sentTypes,
        ensureConnected: () async => throw StateError('Simulated link loss'),
      ),
    );

    await expectLater(manager.startProvisioning(), throwsException);

    expect(sentTypes, isEmpty);
  });

  test('an unavailable IV snapshot does not reserve addresses or send Provisioning Data', () async {
    final sentTypes = <int>[];
    final reservations = <int>[];
    final manager = ProvisioningManagerCustom(
      deviceUuid: 'fixture',
      config: ProvisioningConfig(
        networkKey: List<int>.filled(16, 0),
        unicastAddress: [0, 2],
        ivIndex: [0, 0, 0, 0],
        mtu: 512,
        getIvState: () async => throw StateError('Simulated IV lookup failure'),
        reserveAddresses: (count) async => reservations.add(count),
      ),
      callback: _device(elements: 3, sentTypes: sentTypes),
    );

    await expectLater(manager.startProvisioning(), throwsException);

    expect(sentTypes.last, PduType.random);
    expect(reservations, isEmpty);
  });

  test('provisioning config owns immutable copies of its byte lists', () {
    final key = [1];
    final address = [0, 2];
    final iv = [0, 0, 0, 7];
    final config = ProvisioningConfig(networkKey: key, unicastAddress: address, ivIndex: iv, mtu: 512);
    key[0] = 2;
    address[1] = 3;
    iv[3] = 8;

    expect(config.networkKey, [1]);
    expect(config.unicastAddress, [0, 2]);
    expect(config.ivIndex, [0, 0, 0, 7]);
    expect(() => config.unicastAddress[1] = 4, throwsUnsupportedError);
  });

  for (final scenario in [
    (name: 'normal', initialProgress: false, nextIv: 7, nextProgress: false, retry: false),
    (name: 'in progress', initialProgress: true, nextIv: 8, nextProgress: true, retry: false),
    (name: 'update starts during handshake', initialProgress: false, nextIv: 8, nextProgress: true, retry: false),
    (name: 'update completes during handshake', initialProgress: true, nextIv: 8, nextProgress: false, retry: false),
    (name: 'update starts before Data retry', initialProgress: false, nextIv: 8, nextProgress: true, retry: true),
  ]) {
    test('encrypted provisioning data uses coherent IV state: ${scenario.name}', () async {
      SharedPreferences.setMockInitialValues({});
      final network = MeshNetworkManager();
      addTearDown(network.networkContext.dispose);
      await network.initialize();
      final storage = network.getStorage();
      await storage.storeIvState(
        IvUpdateState(
          isInProgress: scenario.initialProgress,
          ivIndex: [0, 0, 0, if (scenario.initialProgress) 8 else 7],
          startTime: clock.now(),
          normalStartTime: clock.now(),
        ),
      );
      Future<void> changeState() async {
        await storage.storeIvState(
          IvUpdateState(
            isInProgress: scenario.nextProgress,
            ivIndex: [0, 0, 0, scenario.nextIv],
            startTime: clock.now(),
            normalStartTime: clock.now(),
          ),
        );
      }

      final peerKey = ECDHHelper.newInstance()..generateKeys();
      final crypto = ECDHHelper.newInstance();
      final deviceRandom = ECDHHelper.generateRandom(16);
      final encryptedWrites = <List<int>>[];
      late final ProvisioningManagerCallback callback;
      callback = ProvisioningManagerCallback(
        connect: () async {},
        disconnect: () async {},
        onSendData: (data) async {
          void reply(int type, List<int> payload) {
            callback.onReceiveData([ProxyPduType.provisioningPdu, type, ...payload]);
          }

          // Only the device I/O is simulated; the real manager and crypto perform the handshake.
          switch (data[1]) {
            case PduType.invite:
              reply(PduType.capabilities, [1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
            case PduType.publicKey:
              reply(PduType.publicKey, peerKey.provisionerPublicKey);
            case PduType.confirmation:
              crypto.deviceRandom = deviceRandom;
              reply(PduType.confirmation, crypto.calculateConfirmation(forProvisioner: false));
            case PduType.random:
              if (!scenario.retry) {
                await changeState();
              }
              reply(PduType.random, deviceRandom);
            case PduType.data:
              encryptedWrites.add(data.sublist(2));
              if (scenario.retry && encryptedWrites.length == 1) {
                await changeState();
                return null; // The device received Data, but its Complete response was lost.
              }
              reply(PduType.complete, []);
          }
          return null;
        },
      );
      final key = (await storage.getNetworkKey())!;
      await network.provisionDevice(
        deviceId: 'device',
        config: ProvisioningConfig(networkKey: key, unicastAddress: [0, 2], ivIndex: [0, 0, 0, 0], mtu: 512),
        callback: callback,
      );

      expect(encryptedWrites, hasLength(scenario.retry ? 2 : 1));
      final plaintext = crypto.decryptData(encryptedWrites.first);
      final expectedFlag = !scenario.retry && scenario.nextProgress ? 2 : 0;
      final expectedIv = scenario.retry ? 7 : scenario.nextIv;
      expect(plaintext, [
        ...key,
        0, 0, // NetKey index
        expectedFlag,
        0, 0, 0, expectedIv,
        0, 2, // Assigned unicast address
      ]);
      if (scenario.retry) {
        expect(encryptedWrites.last, encryptedWrites.first, reason: 'A session nonce must not encrypt changed data');
      }
      final node = network.getProvisionedNode('device')!;
      expect(node.unicastAddress, 2);
      expect(node.flags, [plaintext[18]]);
    });
  }
}

/// Simulates only the device side of a full provisioning exchange.
///
/// With [failData], writing the Provisioning Data fails as if the link dropped
/// after the device may have received it.
///
/// [ensureConnected] is the bearer's link check, a bearer without one always counts as connected.
ProvisioningManagerCallback _device({
  required int elements,
  required List<int> sentTypes,
  bool failData = false,
  Future<void> Function()? ensureConnected,
}) {
  final peerKey = ECDHHelper.newInstance()..generateKeys();
  final crypto = ECDHHelper.newInstance();
  final deviceRandom = ECDHHelper.generateRandom(16);
  late final ProvisioningManagerCallback callback;
  callback = ProvisioningManagerCallback(
    connect: () async {},
    disconnect: () async {},
    ensureConnected: ensureConnected,
    onSendData: (data) async {
      sentTypes.add(data[1]);
      void reply(int type, List<int> payload) {
        callback.onReceiveData([ProxyPduType.provisioningPdu, type, ...payload]);
      }

      switch (data[1]) {
        case PduType.invite:
          reply(PduType.capabilities, [elements, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
        case PduType.publicKey:
          reply(PduType.publicKey, peerKey.provisionerPublicKey);
        case PduType.confirmation:
          crypto.deviceRandom = deviceRandom;
          reply(PduType.confirmation, crypto.calculateConfirmation(forProvisioner: false));
        case PduType.random:
          reply(PduType.random, deviceRandom);
        case PduType.data:
          if (failData) {
            throw StateError('Simulated transport disconnect after Data');
          }
          reply(PduType.complete, []);
      }
      return null;
    },
  );
  return callback;
}

({ProvisioningManagerCustom manager, List<int> sentTypes, Completer<void> disconnected}) _setup({
  required Future<void> Function(int) reserve,
}) {
  final sentTypes = <int>[];
  final disconnected = Completer<void>();
  late final ProvisioningManagerCallback callback;
  callback = ProvisioningManagerCallback(
    connect: () async {},
    disconnect: () async => disconnected.complete(),
    onSendData: (data) async {
      sentTypes.add(data[1]);
      if (data[1] == PduType.invite) {
        // A hardware capabilities response, not a local provisioning implementation.
        callback.onReceiveData([ProxyPduType.provisioningPdu, PduType.capabilities, 3, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
        return null;
      }
      throw StateError('Simulated transport disconnect after Invite');
    },
  );
  final manager = ProvisioningManagerCustom(
    deviceUuid: 'fixture',
    config: ProvisioningConfig(
      networkKey: List<int>.filled(16, 0),
      unicastAddress: [0, 2],
      ivIndex: [0, 0, 0, 0],
      mtu: 512,
      reserveAddresses: reserve,
    ),
    callback: callback,
  );
  return (manager: manager, sentTypes: sentTypes, disconnected: disconnected);
}
