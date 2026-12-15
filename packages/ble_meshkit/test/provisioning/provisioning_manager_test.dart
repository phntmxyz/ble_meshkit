import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_manager.dart';
import 'package:ble_meshkit/src/provisioning/auth_value.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_authentication.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager_custom.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_method.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_types.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';
import 'package:ble_meshkit/src/provisioning/unsupported_provisioning_method_exception.dart';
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

  group('OOB authentication', () {
    test('without a selector the device is provisioned with No OOB', () async {
      final sentTypes = <int>[];
      final startPdus = <List<int>>[];
      final manager = _manager(_device(elements: 1, sentTypes: sentTypes, startPdus: startPdus));

      await manager.startProvisioning();

      expect(startPdus, [
        [0, 0, 0, 0, 0],
      ]);
      expect(sentTypes.last, PduType.data);
      expect(manager.getNode().authenticationValue, List<int>.filled(16, 0));
    });

    test('static OOB confirms with the static value', () async {
      final staticOob = List<int>.generate(16, (i) => i + 1);
      final sentTypes = <int>[];
      final startPdus = <List<int>>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          startPdus: startPdus,
          capabilities: _capabilities(staticOobType: 0x01),
          deviceAuthValue: (_) => staticOob,
        ),
        selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(staticOob)),
      );

      await manager.startProvisioning();

      expect(startPdus, [
        [0, 0, 1, 0, 0],
      ]);
      expect(sentTypes.last, PduType.data);
      expect(manager.getNode().authenticationValue, staticOob);
    });

    test('a static OOB value that differs from the device one fails before Provisioning Data', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(staticOobType: 0x01),
          deviceAuthValue: (_) => List<int>.filled(16, 0xaa),
        ),
        selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(List<int>.filled(16, 0xbb))),
      );

      await expectLater(manager.startProvisioning(), throwsException);

      expect(sentTypes, contains(PduType.random));
      expect(sentTypes, isNot(contains(PduType.data)));
    });

    test('output OOB confirms with the number of blinks the user entered', () async {
      final sentTypes = <int>[];
      final startPdus = <List<int>>[];
      final requests = <(OutputOOBAction, int)>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          startPdus: startPdus,
          capabilities: _capabilities(outputSize: 2, outputActions: 0x0001 | 0x0008), // Blink, Output Numeric
          deviceAuthValue: (_) => [...List<int>.filled(15, 0), 7],
        ),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.blink,
              size: 1,
              readValue: (action, size) async {
                requests.add((action, size));
                expect(sentTypes, contains(PduType.publicKey), reason: 'the device outputs after the key exchange');
                expect(sentTypes, isNot(contains(PduType.confirmation)));
                return '7';
              },
            ),
          );
        },
      );

      await manager.startProvisioning();

      expect(startPdus, [
        [0, 0, 2, 0, 1], // Output OOB, action Blink, size 1
      ]);
      expect(requests, [(OutputOOBAction.blink, 1)]);
      expect(sentTypes.last, PduType.data);
    });

    test('output OOB confirms with the alphanumeric value the user entered', () async {
      final sentTypes = <int>[];
      final startPdus = <List<int>>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          startPdus: startPdus,
          capabilities: _capabilities(outputSize: 8, outputActions: 0x0010), // Output Alphanumeric
          deviceAuthValue: (_) => [0x41, 0x42, 0x31, 0x32, ...List<int>.filled(12, 0)], // 'AB12'
        ),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.outputAlphaNumeric,
              size: 4,
              readValue: (_, _) async => 'AB12',
            ),
          );
        },
      );

      await manager.startProvisioning();

      expect(startPdus, [
        [0, 0, 2, 4, 4], // Output OOB, action Output Alphanumeric, size 4
      ]);
      expect(sentTypes.last, PduType.data);
    });

    test('an output OOB entry that is not a number fails before the confirmation', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(outputSize: 4, outputActions: 0x0008), // Output Numeric
        ),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.outputNumeric,
              size: 4,
              readValue: (_, _) async => '12a',
            ),
          );
        },
      );

      await expectLater(manager.startProvisioning(), throwsA(isA<ProvisioningException>()));

      expect(sentTypes, isNot(contains(PduType.confirmation)));
    });

    for (final scenario in [
      (action: InputOOBAction.inputNumeric, actionValue: 2, pattern: RegExp(r'^[1-9][0-9]{0,3}$')),
      (action: InputOOBAction.push, actionValue: 0, pattern: RegExp(r'^[1-9][0-9]{0,3}$')),
      (action: InputOOBAction.inputAlphaNumeric, actionValue: 3, pattern: RegExp(r'^[0-9A-Z]{4}$')),
    ]) {
      test(
        'input OOB shows a value and confirms after the Input Complete PDU: ${scenario.action.description}',
        () async {
          final sentTypes = <int>[];
          final startPdus = <List<int>>[];
          String? shown;
          late final ProvisioningManagerCallback device;
          device = _device(
            elements: 1,
            sentTypes: sentTypes,
            startPdus: startPdus,
            capabilities: _capabilities(inputSize: 4, inputActions: 0x0001 | 0x0004 | 0x0008),
            deviceAuthValue: (alg) {
              // The device encodes what the user entered at it.
              if (scenario.action == InputOOBAction.inputAlphaNumeric) {
                return AuthValue.alphanumeric(shown!, length: alg.authValueLength);
              }
              return AuthValue.numeric(BigInt.parse(shown!), length: alg.authValueLength);
            },
          );
          final manager = _manager(
            device,
            selectMethod: (_) {
              return ProvisioningMethod(
                authentication: InputOobAuthentication(
                  action: scenario.action,
                  size: 4,
                  showValue: (action, value) {
                    expect(action, scenario.action);
                    shown = value;
                    // The user enters the value at the device, which then reports Input Complete.
                    scheduleMicrotask(() {
                      expect(
                        sentTypes,
                        isNot(contains(PduType.confirmation)),
                        reason: 'confirmation waits for the input',
                      );
                      device.onReceiveData([ProxyPduType.provisioningPdu, PduType.inputComplete]);
                    });
                  },
                ),
              );
            },
          );

          await manager.startProvisioning();

          expect(startPdus, [
            [0, 0, 3, scenario.actionValue, 4],
          ]);
          expect(shown, matches(scenario.pattern));
          expect(sentTypes, isNot(contains(PduType.inputComplete)), reason: 'only the device sends Input Complete');
          expect(sentTypes.last, PduType.data);
        },
      );
    }

    test('input OOB fails when the device sends no Input Complete PDU before the provisioning timer expires', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(inputSize: 4, inputActions: 0x0004), // Input Numeric
        ),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: InputOobAuthentication(action: InputOOBAction.inputNumeric, size: 4, showValue: (_, _) {}),
          );
        },
        retryConfig: ProvisioningRetryConfig()..oobProvisioningTimeout = const Duration(milliseconds: 50),
      );

      await expectLater(manager.startProvisioning(), throwsA(_timerExpired));

      expect(sentTypes, isNot(contains(PduType.confirmation)));
    });

    test('public key OOB takes the device key from outside the mesh', () async {
      final deviceKeys = ECDHHelper.newInstance()..generateKeys();
      final sentTypes = <int>[];
      final startPdus = <List<int>>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          startPdus: startPdus,
          capabilities: _capabilities(publicKeyType: 0x01),
          publicKeyOob: true,
          deviceKeys: deviceKeys,
        ),
        selectMethod: (_) => ProvisioningMethod(devicePublicKey: deviceKeys.provisionerPublicKey),
      );

      await manager.startProvisioning();

      expect(startPdus, [
        [0, 1, 0, 0, 0],
      ]);
      expect(
        sentTypes.where((type) => type == PduType.publicKey),
        hasLength(1),
        reason: 'the provisioner sends its key',
      );
      expect(manager.getNode().provisioneePublicKeyXY, deviceKeys.provisionerPublicKey);
      expect(sentTypes.last, PduType.data);
    });

    test('a short static OOB value is padded with zeros like binary data', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(staticOobType: 0x01),
          // MshPRT v1.1, section 5.4.2.4.1, data type Binary: [0x12, 0x34, 0x56] becomes this AuthValue.
          deviceAuthValue: (_) => [0x12, 0x34, 0x56, ...List<int>.filled(13, 0)],
        ),
        selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication([0x12, 0x34, 0x56])),
      );

      await manager.startProvisioning();

      expect(sentTypes.last, PduType.data);
    });

    for (final scenario in [
      (name: 'a point off the curve', key: List<int>.filled(64, 1)),
      (
        // x = p is congruent to 0, but outside the range 0 to p - 1 that MshPRT v1.1, section 5.4.3.1 allows.
        name: 'a coordinate not below the prime modulus',
        key: _hex('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff${'00' * 32}'),
      ),
    ]) {
      test('a device public key that is ${scenario.name} fails before the confirmation', () async {
        final sentTypes = <int>[];
        final manager = _manager(_device(elements: 1, sentTypes: sentTypes, sentPublicKey: scenario.key));

        await expectLater(manager.startProvisioning(), throwsA(isA<ProvisioningException>()));

        expect(sentTypes, isNot(contains(PduType.confirmation)));
      });
    }

    test('an OOB public key off the curve fails before the confirmation', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(publicKeyType: 0x01),
          publicKeyOob: true,
        ),
        selectMethod: (_) => ProvisioningMethod(devicePublicKey: List<int>.filled(64, 1)),
      );

      await expectLater(manager.startProvisioning(), throwsA(isA<ProvisioningException>()));

      expect(sentTypes, isNot(contains(PduType.confirmation)));
    });

    test('a device that reflects the provisioner confirmation fails before the random', () async {
      final sentTypes = <int>[];
      final manager = _manager(_device(elements: 1, sentTypes: sentTypes, reflectConfirmation: true));

      await expectLater(manager.startProvisioning(), throwsA(isA<ProvisioningException>()));

      expect(sentTypes, contains(PduType.confirmation));
      expect(sentTypes, isNot(contains(PduType.random)));
    });

    group('with BTM_ECDH_P256_HMAC_SHA256_AES_CCM', () {
      test('a device that offers both algorithms is provisioned with the stronger one', () async {
        final sentTypes = <int>[];
        final startPdus = <List<int>>[];
        final payloads = <int, List<int>>{};
        final manager = _manager(
          _device(
            elements: 1,
            sentTypes: sentTypes,
            startPdus: startPdus,
            payloads: payloads,
            capabilities: _capabilities(algorithms: 0x0003),
          ),
        );

        await manager.startProvisioning();

        expect(startPdus, [
          [1, 0, 0, 0, 0], // BTM_ECDH_P256_HMAC_SHA256_AES_CCM, No OOB
        ]);
        expect(payloads[PduType.confirmation], hasLength(32));
        expect(payloads[PduType.random], hasLength(32));
        expect(manager.getNode().authenticationValue, List<int>.filled(32, 0));
        expect(sentTypes.last, PduType.data);
      });

      test('static OOB confirms with the full 32-byte static value', () async {
        final staticOob = List<int>.generate(32, (i) => 0xa0 + i);
        final sentTypes = <int>[];
        final startPdus = <List<int>>[];
        final manager = _manager(
          _device(
            elements: 1,
            sentTypes: sentTypes,
            startPdus: startPdus,
            capabilities: _capabilities(algorithms: 0x0003, staticOobType: 0x01),
            deviceAuthValue: (_) => staticOob,
          ),
          selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(staticOob)),
        );

        await manager.startProvisioning();

        expect(startPdus, [
          [1, 0, 1, 0, 0],
        ]);
        expect(manager.getNode().authenticationValue, staticOob);
        expect(sentTypes.last, PduType.data);
      });

      test('a static OOB value that differs in its last 16 bytes fails before Provisioning Data', () async {
        final staticOob = List<int>.filled(32, 0x11);
        final sentTypes = <int>[];
        final manager = _manager(
          _device(
            elements: 1,
            sentTypes: sentTypes,
            capabilities: _capabilities(algorithms: 0x0003, staticOobType: 0x01),
            // The CMAC algorithm would only use the first 16 bytes, which match.
            deviceAuthValue: (_) => [...staticOob.take(16), ...List<int>.filled(16, 0x22)],
          ),
          selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(staticOob)),
        );

        await expectLater(manager.startProvisioning(), throwsException);

        expect(sentTypes, isNot(contains(PduType.data)));
      });

      test('output OOB confirms with the 32-byte AuthValue of the entered number', () async {
        final sentTypes = <int>[];
        final manager = _manager(
          _device(
            elements: 1,
            sentTypes: sentTypes,
            capabilities: _capabilities(algorithms: 0x0003, outputSize: 6, outputActions: 0x0008), // Output Numeric
            deviceAuthValue: (_) => [...List<int>.filled(30, 0), 0x4c, 0xc7], // 019655
          ),
          selectMethod: (_) {
            return ProvisioningMethod(
              authentication: OutputOobAuthentication(
                action: OutputOOBAction.outputNumeric,
                size: 6,
                readValue: (_, _) async => '019655',
              ),
            );
          },
        );

        await manager.startProvisioning();

        expect(sentTypes.last, PduType.data);
      });

      test('input OOB confirms with the 32-byte AuthValue of the shown value', () async {
        final sentTypes = <int>[];
        String? shown;
        late final ProvisioningManagerCallback device;
        device = _device(
          elements: 1,
          sentTypes: sentTypes,
          capabilities: _capabilities(algorithms: 0x0003, inputSize: 8, inputActions: 0x0008), // Input Alphanumeric
          deviceAuthValue: (alg) => AuthValue.alphanumeric(shown!, length: alg.authValueLength),
        );
        final manager = _manager(
          device,
          selectMethod: (_) {
            return ProvisioningMethod(
              authentication: InputOobAuthentication(
                action: InputOOBAction.inputAlphaNumeric,
                size: 8,
                showValue: (_, value) {
                  shown = value;
                  scheduleMicrotask(() => device.onReceiveData([ProxyPduType.provisioningPdu, PduType.inputComplete]));
                },
              ),
            );
          },
        );

        await manager.startProvisioning();

        expect(shown, matches(RegExp(r'^[0-9A-Z]{8}$')));
        expect(sentTypes.last, PduType.data);
      });

      test('a device that only accepts OOB authentication and clears the CMAC bit is provisioned', () async {
        // MshPRT v1.1, section 5.4.1.2: such a device offers BTM_ECDH_P256_HMAC_SHA256_AES_CCM only.
        final staticOob = List<int>.generate(32, (i) => i);
        final sentTypes = <int>[];
        final startPdus = <List<int>>[];
        final manager = _manager(
          _device(
            elements: 1,
            sentTypes: sentTypes,
            startPdus: startPdus,
            capabilities: _capabilities(algorithms: 0x0002, staticOobType: 0x03),
            deviceAuthValue: (_) => staticOob,
          ),
          selectMethod: (caps) {
            expect(caps.availableOOBTypes, [AuthenticationOOBMethod.staticOob]);
            return ProvisioningMethod(authentication: StaticOobAuthentication(staticOob));
          },
        );

        await manager.startProvisioning();

        expect(startPdus, [
          [1, 0, 1, 0, 0],
        ]);
        expect(sentTypes.last, PduType.data);
      });
    });

    for (final scenario in [
      (
        name: 'static OOB without static OOB information',
        capabilities: _capabilities(),
        method: () => ProvisioningMethod(authentication: StaticOobAuthentication(List<int>.filled(16, 1))),
      ),
      (
        name: 'an output action the device does not offer',
        capabilities: _capabilities(outputSize: 4, outputActions: 0x0001), // Blink
        method: () {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.beep,
              size: 1,
              readValue: (_, _) async => '1',
            ),
          );
        },
      ),
      (
        name: 'an output size above the device maximum',
        capabilities: _capabilities(outputSize: 2, outputActions: 0x0008), // Output Numeric
        method: () {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.outputNumeric,
              size: 3,
              readValue: (_, _) async => '1',
            ),
          );
        },
      ),
      (
        name: 'an input size of zero',
        capabilities: _capabilities(inputSize: 4, inputActions: 0x0001), // Push
        method: () {
          return ProvisioningMethod(
            authentication: InputOobAuthentication(action: InputOOBAction.push, size: 0, showValue: (_, _) {}),
          );
        },
      ),
      (
        name: 'an input action the device does not offer',
        capabilities: _capabilities(inputSize: 4, inputActions: 0x0001), // Push
        method: () {
          return ProvisioningMethod(
            authentication: InputOobAuthentication(action: InputOOBAction.twist, size: 1, showValue: (_, _) {}),
          );
        },
      ),
      (
        name: 'an input size from the reserved range above 8',
        capabilities: _capabilities(inputSize: 9, inputActions: 0x0008), // Input Alphanumeric
        method: () {
          return ProvisioningMethod(
            authentication: InputOobAuthentication(
              action: InputOOBAction.inputAlphaNumeric,
              size: 9,
              showValue: (_, _) {},
            ),
          );
        },
      ),
      (
        name: 'public key OOB the device does not offer',
        capabilities: _capabilities(),
        method: () => ProvisioningMethod(devicePublicKey: List<int>.filled(64, 1)),
      ),
      (
        name: 'No OOB for a device that only accepts OOB authentication',
        capabilities: _capabilities(staticOobType: 0x03),
        method: ProvisioningMethod.new,
      ),
      (
        name: 'a device that only offers reserved algorithms',
        capabilities: _capabilities(algorithms: 0x0004, staticOobType: 0x01),
        method: () => ProvisioningMethod(authentication: StaticOobAuthentication(List<int>.filled(16, 1))),
      ),
    ]) {
      test('${scenario.name} is rejected before the Start PDU', () async {
        final sentTypes = <int>[];
        final manager = _manager(
          _device(elements: 1, sentTypes: sentTypes, capabilities: scenario.capabilities),
          selectMethod: (_) => scenario.method(),
        );

        await expectLater(manager.startProvisioning(), throwsA(isA<UnsupportedProvisioningMethodException>()));

        expect(sentTypes, [PduType.invite]);
      });
    }

    test('the selector receives the parsed capabilities of the device', () async {
      ProvisioningCapabilities? received;
      final manager = _manager(
        _device(
          elements: 1,
          sentTypes: [],
          capabilities: _capabilities(staticOobType: 0x01, outputSize: 3, outputActions: 0x0008),
        ),
        selectMethod: (capabilities) {
          received = capabilities;
          return ProvisioningMethod();
        },
      );

      await manager.startProvisioning();

      expect(received!.availableOOBTypes, [
        AuthenticationOOBMethod.noOob,
        AuthenticationOOBMethod.staticOob,
        AuthenticationOOBMethod.outputOob,
      ]);
      expect(received!.supportedOutputOOBActions, [OutputOOBAction.outputNumeric]);
    });
  });

  group('provisioning timer', () {
    test('fails the run when the device stops answering, before the step timeout', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(elements: 1, sentTypes: sentTypes, unanswered: {PduType.invite}),
        retryConfig: ProvisioningRetryConfig()..provisioningTimeout = const Duration(milliseconds: 100),
      );

      final stopwatch = Stopwatch()..start();
      await expectLater(manager.startProvisioning(), throwsA(_timerExpired));

      // The step itself would wait 5 s for the Capabilities PDU.
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(sentTypes, [PduType.invite]);
    });

    test('starts again with every provisioning PDU', () async {
      // Every exchange, and the 500 ms the provisioner waits after the Invite, stays below the timer, the whole run
      // takes longer than it.
      final manager = _manager(
        _device(elements: 1, sentTypes: [], replyDelay: const Duration(milliseconds: 200)),
        retryConfig: ProvisioningRetryConfig()..provisioningTimeout = const Duration(milliseconds: 800),
      );

      final stopwatch = Stopwatch()..start();
      await manager.startProvisioning();

      expect(stopwatch.elapsed, greaterThan(const Duration(milliseconds: 800)));
    });

    test('gives the user the OOB timer to read an output OOB value', () async {
      final manager = _manager(
        _device(elements: 1, sentTypes: [], capabilities: _capabilities(outputSize: 1, outputActions: 0x0001)),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.blink,
              size: 1,
              readValue: (_, _) async {
                // Longer than the provisioning timer without OOB.
                await Future<void>.delayed(const Duration(milliseconds: 1200));
                return '3';
              },
            ),
          );
        },
        retryConfig: ProvisioningRetryConfig()
          ..provisioningTimeout = const Duration(milliseconds: 800)
          ..oobProvisioningTimeout = const Duration(seconds: 5),
      );

      await manager.startProvisioning();
    });

    test('fails output OOB when the user enters no value before the OOB timer expires', () async {
      final sentTypes = <int>[];
      final manager = _manager(
        _device(elements: 1, sentTypes: sentTypes, capabilities: _capabilities(outputSize: 1, outputActions: 0x0001)),
        selectMethod: (_) {
          return ProvisioningMethod(
            authentication: OutputOobAuthentication(
              action: OutputOOBAction.blink,
              size: 1,
              readValue: (_, _) => Completer<String>().future,
            ),
          );
        },
        retryConfig: ProvisioningRetryConfig()..oobProvisioningTimeout = const Duration(milliseconds: 100),
      );

      await expectLater(manager.startProvisioning(), throwsA(_timerExpired));

      expect(sentTypes, isNot(contains(PduType.confirmation)));
    });
  });
}

/// The error a run fails with when its provisioning timer expires.
final _timerExpired = isA<ProvisioningException>().having(
  (error) => error.message,
  'message',
  contains('provisioning timer expired'),
);

/// Simulates only the device side of a full provisioning exchange.
///
/// With [failData], writing the Provisioning Data fails as if the link dropped
/// after the device may have received it.
///
/// [ensureConnected] is the bearer's link check, a bearer without one always counts as connected.
///
/// [capabilities] replaces the default capabilities, which offer No OOB only.
/// [deviceAuthValue] is the AuthValue the device confirms with for the selected algorithm, without it the device uses
/// the provisioner's.
/// With [publicKeyOob] the device does not send its public key, the provisioner has it from outside the mesh.
/// [sentPublicKey] replaces the public key the device sends, such as a point off the curve.
/// With [reflectConfirmation] the device answers with the provisioner's own confirmation.
/// [startPdus] collects the parameters of the received Start PDUs, [payloads] the parameters of every received PDU by
/// its type.
/// The device does not answer the PDU types in [unanswered], and it takes [replyDelay] to process every received PDU.
ProvisioningManagerCallback _device({
  required int elements,
  required List<int> sentTypes,
  bool failData = false,
  Future<void> Function()? ensureConnected,
  List<int>? capabilities,
  List<int> Function(AlgorithmType algorithm)? deviceAuthValue,
  bool publicKeyOob = false,
  List<List<int>>? startPdus,
  ECDHHelper? deviceKeys,
  List<int>? sentPublicKey,
  bool reflectConfirmation = false,
  Map<int, List<int>>? payloads,
  Set<int> unanswered = const {},
  Duration? replyDelay,
}) {
  final peerKey = deviceKeys ?? (ECDHHelper.newInstance()..generateKeys());
  final crypto = ECDHHelper.newInstance();
  var algorithm = AlgorithmType.btmEcdhP256CmacAes128AesCcm;
  var deviceRandom = <int>[];
  late final ProvisioningManagerCallback callback;
  callback = ProvisioningManagerCallback(
    connect: () async {},
    disconnect: () async {},
    ensureConnected: ensureConnected,
    onSendData: (data) async {
      sentTypes.add(data[1]);
      payloads?[data[1]] = data.sublist(2);
      if (replyDelay != null) {
        await Future<void>.delayed(replyDelay);
      }
      if (unanswered.contains(data[1])) {
        return null;
      }
      void reply(int type, List<int> payload) {
        callback.onReceiveData([ProxyPduType.provisioningPdu, type, ...payload]);
      }

      switch (data[1]) {
        case PduType.invite:
          reply(PduType.capabilities, capabilities ?? [elements, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
        case PduType.start:
          startPdus?.add(data.sublist(2));
          // The device generates its random with the length of the algorithm the provisioner selected.
          algorithm = AlgorithmType.values.firstWhere((offered) => offered.value == data[2]);
          deviceRandom = ECDHHelper.generateRandom(algorithm.authValueLength);
        case PduType.publicKey:
          if (!publicKeyOob) {
            reply(PduType.publicKey, sentPublicKey ?? peerKey.provisionerPublicKey);
          }
        case PduType.confirmation:
          if (reflectConfirmation) {
            reply(PduType.confirmation, data.sublist(2));
            return null;
          }
          crypto.deviceRandom = deviceRandom;
          final authValue = deviceAuthValue?.call(algorithm);
          reply(
            PduType.confirmation,
            authValue == null ? crypto.calculateConfirmation(forProvisioner: false) : _confirmWith(crypto, authValue),
          );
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

/// The device's confirmation with its own [authValue].
///
/// The fake device shares the ECDH helper with the manager under test, so the helper's AuthValue is swapped for this
/// calculation only and the manager still checks the confirmation against its own AuthValue.
List<int> _confirmWith(ECDHHelper crypto, List<int> authValue) {
  final provisionerAuthValue = crypto.authValue;
  crypto.authValue = authValue;
  try {
    return crypto.calculateConfirmation(forProvisioner: false);
  } finally {
    crypto.authValue = provisionerAuthValue;
  }
}

/// Capabilities PDU parameters of a device with one element, by default with the BTM_ECDH_P256_CMAC_AES128_AES_CCM
/// algorithm only.
List<int> _capabilities({
  int algorithms = 0x0001,
  int publicKeyType = 0,
  int staticOobType = 0,
  int outputSize = 0,
  int outputActions = 0,
  int inputSize = 0,
  int inputActions = 0,
}) {
  return [
    1, // Number of elements
    algorithms >> 8, algorithms & 0xff,
    publicKeyType,
    staticOobType,
    outputSize,
    outputActions >> 8, outputActions & 0xff,
    inputSize,
    inputActions >> 8, inputActions & 0xff,
  ];
}

ProvisioningManagerCustom _manager(
  ProvisioningManagerCallback callback, {
  ProvisioningMethodSelector? selectMethod,
  ProvisioningRetryConfig? retryConfig,
}) {
  return ProvisioningManagerCustom(
    deviceUuid: 'fixture',
    config: ProvisioningConfig(
      networkKey: List<int>.filled(16, 0),
      unicastAddress: [0, 2],
      ivIndex: [0, 0, 0, 0],
      mtu: 512,
    ),
    retryConfig: retryConfig,
    selectMethod: selectMethod,
    callback: callback,
  );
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

List<int> _hex(String hex) {
  return [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
}
