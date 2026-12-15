# Testing

This document describes how `ble_meshkit` is tested: the test layout, the shared test doubles and spec vectors, how to run tests, and the patterns for transport, clock and storage-failure tests.

## Related documents

- [Documentation index](../README.md) lists the package's documents.
- [Architecture overview](./overview.md) shows the layers that the tests are organized around.
- [Transport](./transport.md) describes the layers exercised by `test/transport/`.
- [Segmentation](./segmentation.md) describes the SAR behavior covered by the low-level segmentation tests.
- [Provisioning](./provisioning.md) describes the flow covered by `test/provisioning/`.
- [Security](./security.md) describes the cryptographic functions covered by the vector tests.
- [Proxy and bearers](./proxy_and_bearers.md) describes the managers and delegators used as test seams.
- [Storage](./storage.md) describes `MeshStorage`, `MockMeshStorage` and the persistence failure modes.
- [IV Update and sequence ownership](./iv_update.md) describes the behavior that most of the transport and beacon tests verify.
- [Feature checklist](../feature_checklist.md) lists the implementation status that new tests should follow.

## Contents

1. [Overview](#overview)
2. [Test directory map](#test-directory-map)
3. [Test doubles and shared data](#test-doubles-and-shared-data)
4. [Running tests](#running-tests)
5. [Conventions](#conventions)
6. [Writing a transport test](#writing-a-transport-test)
7. [Controlled clocks and timers](#controlled-clocks-and-timers)
8. [Failure injection for storage](#failure-injection-for-storage)
9. [Known limitations](#known-limitations)
10. [Important conventions](#important-conventions)

## Overview

The tests run against the real production code in `lib/` and replace only what sits outside the stack: persistence, the BLE link, the clock and timers.
Cryptography, PDU layout and procedures are verified against sample data from the Mesh Protocol 1.1 specification.
Behavioral tests of the transport, the IV Update procedure and the storage run against the real `MeshStorage` over an in-memory preferences store.

```mermaid
flowchart TB
  Tests["test/ (flutter_test)"] --> Prod["Production code in lib/src"]
  Tests --> Testing["ble_meshkit_testing: MockMeshStorage, FakePreferencesStore"]
  Tests --> Vectors["test/mocks/test_messages.dart (spec sample data)"]
  Tests --> Time["clock + fake_async"]
  Testing --> Prod
  Prod --> Prefs["SharedPreferences (mock values or fake platform store)"]
```

| File | Purpose |
|---|---|
| `../../test/` | All tests and test helpers of the package |
| `../../../ble_meshkit_blue_max/test/` | Tests of the GATT bearers, with a fake `flutter_blue_max` device |
| `../../test/mocks/test_messages.dart` | Specification sample data as typed constants |
| `../../../ble_meshkit_testing/lib/src/mock_mesh_storage.dart` | `MockMeshStorage` |
| `../../../ble_meshkit_testing/lib/src/fake_preferences_store.dart` | `FakePreferencesStore` |
| `../../pubspec.yaml` | Declares `flutter_test`, `fake_async`, `async`, `shared_preferences_platform_interface` and `ble_meshkit_testing` as dev dependencies |

## Test directory map

| File or directory | What it covers |
|---|---|
| `test/ecdh_test.dart` | ECDH shared secret, provisioning session key and nonce, provisioning data encryption and decryption, confirmation value and its error cases, and the same values for `BTM_ECDH_P256_HMAC_SHA256_AES_CCM` against the sample data of MshPRT v1.1 section 8.17.2 |
| `test/low_level_crypto_functions_test.dart` | The security functions `s1`, `s2`, `k1` to `k5` and HMAC-SHA-256 against specification vectors |
| `test/sar_test.dart` | `SARHelper` segmentation and reassembly against the PB-GATT SAR sample data, invalid segments and buffer clearing |
| `test/proxy_config_message_test.dart` | Encoding of Add and Remove Address, their path through an authenticated proxy-nonce transport, and Filter Status parsing |
| `test/proxy_connection_manager_custom_test.dart` | `ProxyConnectionManagerCustom` teardown: a bearer that fails to close, a `disconnect` during a pending `connect`, and a failed `connect` whose cleanup fails as well |
| `test/mocks/test_messages.dart` | Helper: specification sample data (not a test) |
| `test/messages/config_message_test.dart` | Config Message building, key index packing and Config Status parsing |
| `test/messages/config_key_index_list_test.dart` | Model App List parsing with an odd number of AppKey indexes |
| `test/messages/control_message_test.dart` | Control Message and Proxy Config Message building against the specification sample |
| `test/messages/directed_forwarding_message_test.dart` | Directed Forwarding Control Get and Set build and Control Status parse |
| `test/models/sig_model_parser_test.dart` | Directed Forwarding and Bridge Configuration Model IDs and the Device Key use |
| `test/models/sig_messages_test.dart` | Scene Recall and Scene Recall Unacknowledged opcodes |
| `test/utils/hex_utils_test.dart` | `HexUtils.fromHex` for even and odd numbers of digits |
| `test/utils/secret_logging_test.dart` | `describeSecret`: key bytes in a debug build, a placeholder with the length otherwise |
| `test/utils/mesh_utils_test.dart` | `MeshUtils` helpers such as combined key index and SeqAuth calculation |
| `test/network_manager/mesh_network_manager_test.dart` | `MeshNetworkManager` reporting the error of a bearer that could not be brought up for provisioning |
| `test/provisioning/provisioning_manager_test.dart` | Address reservation before the Provisioning Data is sent, failed reservations, a bearer that cannot restore its link, IV state in the Provisioning Data, and every OOB method end to end: Start PDU fields, a device that confirms with its own AuthValue, the Input Complete wait, the OOB public key, the rejection of invalid device public keys and a reflected confirmation, the rejection of methods the device does not support, and each OOB method with `BTM_ECDH_P256_HMAC_SHA256_AES_CCM` and its 32-byte values |
| `test/provisioning/provisioning_authentication_test.dart` | Start PDU fields of each `ProvisioningAuthentication`, static OOB lengths and their AuthValue, OOB public key length, checks of an Output OOB entry |
| `test/provisioning/provisioning_capabilities_test.dart` | OOB fields of the Capabilities PDU, the bit fields of public key type and static OOB type, devices that require OOB authentication, the algorithms field and `AlgorithmType.strongestOf` |
| `test/provisioning/auth_value_test.dart` | AuthValue encoding of the numeric, binary and alphanumeric data types in 16 and 32 bytes against the examples of MshPRT v1.1 section 5.4.2.4.1, ranges of generated Input OOB values |
| `test/storage/mesh_storage_test.dart` | Legacy migration, strict record validation, address reservation and exclusion, replay claims, network generation and `clear()` against the real `MeshStorage` |
| `test/beacon/secure_network_beacon_test.dart` | Secure Network Beacon creation, authentication and parsing against specification vectors |
| `test/beacon/iv_update_manager_test.dart` | The IV Update procedure: phases, timing rules, PDU admission and maintenance |
| `test/beacon/iv_index_recovery_test.dart` | The IV Index Recovery procedure |
| `test/beacon/iv_update_storage_test.dart` | Persistence of IV state and sequences, including injected write failures |
| `test/transport/mesh_transport_test.dart` | `MeshTransport` send and receive: segmented messages, ACK handling, retransmission, queueing, per-destination transactions and replay protection |
| `test/transport/gatt_transport_test.dart` | Segmented sends through `SarTransportDelegator` against the sample data |
| `test/transport/full_control_message_test.dart` | Complete specification messages (control and access) through all layers |
| `test/transport/mesh_beacon_integration_test.dart` | Beacon send, authentication, rejection and IV Update start through `MeshTransport` |
| `test/transport/mesh_receive_logging_test.dart` | Log output of the receive path at different log levels |
| `test/transport/iv_update_transport_test.dart` | Transport behavior under IV transitions: shared sequence allocation, PDU pacing, retained epochs, disconnect and write timeout through `ProxyConnectionManagerCustom` |
| `test/transport/iv_update_replay_test.dart` | Replay protection across IV epochs, reconnects and reprovisioning |
| `test/transport/iv_update_ack_ownership_test.dart` | Routing of segment ACKs between proxies sharing one `MeshNetworkContext` |
| `test/transport/sequence_number_exhaustion_test.dart` | `SequenceNumberExhaustedException` and automatic IV Update initiation near `0xFFFFFF` |
| `test/transport/sequence_number_stress_test.dart` | Ordering and uniqueness of sequence numbers under concurrent allocation |
| `test/transport/low_level_functions/` | Layer-by-layer wrap and unwrap of access and control messages, segmentation, SAR ACK suppression for non-unicast destinations, IV epochs of segmented messages and SAR discard behavior |

## Test doubles and shared data

### MockMeshStorage

`MockMeshStorage` from the `ble_meshkit_testing` package is an in-memory `MeshStorage`.
Tests assign `networkKey`, `appKeys`, `deviceKeys`, `ivIndex` and related fields directly, or call `setKeys()` for example keys.
It acknowledges replay claims without applying policy, so it suits tests of layers above storage.
Its details and deviations from the real storage are in [Storage](./storage.md).
Use the real `MeshStorage` for anything about replay, migration, address allocation or persistence failures.

### fake_flutter_blue_max

The GATT bearers are tested in the `ble_meshkit_blue_max` package:

| File | What it covers |
|---|---|
| `../../../ble_meshkit_blue_max/test/proxy_connection_manager_gatt_test.dart` | `ProxyConnectionManagerGatt` and `ProxyGattBearer`: connect, notification setup, disconnect, a missing proxy service and a Config Message send over the fake GATT device |
| `../../../ble_meshkit_blue_max/test/provisioning_manager_gatt_test.dart` | `ProvisioningManagerGatt` keeping its characteristics while connected, and enabling notifications again on the new characteristics after a reconnect |

`../../../ble_meshkit_blue_max/test/fake_flutter_blue_max.dart` builds a `flutter_blue_max` device without a Bluetooth stack.

| Class or function | Description |
|---|---|
| `FakeBluetoothDevice` | Tracks `isConnected` through `connect` and `disconnect` |
| `TestBluetoothDevice` | A fake device with a fixed list of services returned by `discoverServices` |
| `FakeBluetoothService` | A service with a UUID and characteristics |
| `FakeBluetoothCharacteristic` | Records notification state, exposes `overrideWrite` and `overrideRead` hooks and `simulateValueReceived(bytes)` to inject incoming notifications |
| `MockBluetoothCharacteristicProperties` | Property flags such as `writeWithoutResponse` and `notify` |
| `createMeshProxyTestDevice()` | A device with the Mesh Proxy service and its Data In and Data Out characteristics |

The fake is only needed for the GATT bearers.
The callback-based managers need no fake because the bearer is a set of closures.

### test_messages.dart

`test/mocks/test_messages.dart` holds the specification's message sample data as constants.
`TestKeys` has the sample network key, app key and device key.
`TestMessage01` to `TestMessage10` are the friendship, segmentation and acknowledgement messages of Mesh Protocol 1.1, section 8.3 (page 668 of the PDF), each with the values of every layer from access or control PDU down to the obfuscated network PDU.
`TestMessageSetFilterType` is the proxy configuration sample.
`testCompanyId` is a company identifier for vendor messages in tests.
Tests compare the output of the production wrap functions with these values and feed the encoded PDUs to the unwrap functions.

## Running tests

The repository uses `puro` as the Flutter version manager.
Run tests from the package directory:

```bash
cd ble_meshkit/packages/ble_meshkit
puro flutter test
puro flutter test test/proxy_config_message_test.dart
puro flutter test --plain-name "Add Address"
```

The first command runs the whole package and takes a while, so run a single file while developing.
A single small file such as `test/proxy_config_message_test.dart` finishes in about a second.
`ble_meshkit_testing` has no tests of its own.

## Conventions

- Tests import and test the real code from `lib/`, through `package:ble_meshkit/src/...` imports where a class is not exported.
- Tests never copy or re-implement production logic, and a fix goes into the production code first.
- A test double replaces I/O only: persistence, the BLE link, the clock, timers.
  The doubles in this package do not reimplement protocol behavior.
- Expected values come from the specification sample data wherever the specification provides it.
- Every test that touches `MeshStorage` first calls `SharedPreferences.setMockInitialValues({})`, and a test that uses `SharedPreferences` needs `TestWidgetsFlutterBinding.ensureInitialized()`.
- A test that creates a `MeshNetworkContext` or a `MeshTransport` disposes them in `addTearDown`, because both own timers and registrations.
- Test names state the behavior and, where a rule comes from the specification, its section.

## Writing a transport test

Transport tests wire the real layers together and replace only the bearer.
The pattern used throughout `test/transport/`:

1. Create storage and seed it with the keys of the scenario.
2. Create a `MeshNetworkContext` over the storage and dispose it in `addTearDown`.
3. Create a `DataTransportDelegator` whose `sendData` collects the written bytes.
4. Create a `MeshTransport` over the context and the delegator, and cancel it in `addTearDown`.
5. Send or receive, then compare the bytes with the specification sample data.

`NoOpTransportDelegator` passes PDUs through with only the Proxy PDU header, `SarTransportDelegator` additionally segments to the bearer MTU, see [Proxy and bearers](./proxy_and_bearers.md).

```dart
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/test_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockMeshStorage storage;
  late MeshNetworkContext networkContext;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    storage = MockMeshStorage()
      ..networkKey = TestKeys.netKey
      ..appKeys = [TestKeys.appKey]
      ..ivIndex = TestMessage06.ivIndex;
    networkContext = MeshNetworkContext(storage: storage);
    addTearDown(networkContext.dispose);
  });

  test('sends the specification segments', () async {
    final sent = <List<int>>[];
    final transport = MeshTransport(
      networkContext: networkContext,
      dataTransportDelegator: NoOpTransportDelegator(
        sendData: (pdu) async => sent.add(pdu),
        onIncompleteTimerExpired: (src, segO) {},
      ),
    );
    addTearDown(transport.cancelAllTransactions);

    await storage.storeDeviceKey(TestMessage06.dst, TestMessage06.devKey);
    await storage.storeNodeSequenceNumber(
      HexUtils.int16fromBytes(TestMessage06.src),
      HexUtils.int24fromBytes(TestMessage06.seq) - 1,
    );

    final message = ConfigMessage.appKeyAdd(
      netKeyIndex: TestMessage06.netKeyIndex,
      appKeyIndex: TestMessage06.appKeyIndex,
      appKey: TestMessage06.appKey,
    )
      ..ttl = HexUtils.int8fromBytes(TestMessage06.ttl)
      ..src = TestMessage06.src
      ..dst = TestMessage06.dst;

    await transport.sendMessage(message);

    expect(sent.first, TestMessage06.fullPdu0);
  });
}
```

The example is condensed from `../../test/transport/gatt_transport_test.dart` and `../../test/transport/mesh_transport_test.dart`, whose full versions also check every layer's intermediate bytes.
It has not been run in this form.
The device key resolves the Config Message's destination, so it is stored under the destination address.

To test receiving, call `transport.receiveData(bytes)` with a Proxy PDU that starts with the message type byte, for example `TestMessage06.fullPdu0`, and assert on the returned `rawMessage` and `parsedMessage`.
To test a bearer manager, build it with a fake bearer instead of a transport: `ProxyConnectionManagerCustom` with a `ProxyConnectionManagerCallback` whose closures are test controlled, as in `../../test/transport/iv_update_transport_test.dart`.
A bearer of the `ble_meshkit_blue_max` package is tested with `ProxyConnectionManagerGatt` and `createMeshProxyTestDevice()`.

## Controlled clocks and timers

Production code reads the time through the `clock` package (`clock.now()`), and uses ordinary Dart timers for ACK, retransmission and SAR discard.
Tests control both without waiting.

| Tool | Use |
|---|---|
| `withClock(Clock.fixed(now), body)` | Freezes the time that `clock.now()` returns |
| `withClock(Clock(() => instant), body)` | Time that the test advances by assigning a new `instant` |
| `fakeAsync((async) { ... })` | Runs the body in a fake timer zone, `async.elapse(duration)` fires due timers and microtasks |

Combine them when a test needs both timestamps and timers, as `../../test/transport/iv_update_transport_test.dart` does for the PDU pacing test:

```dart
test('PDU starts are paced', () {
  withClock(
    Clock.fixed(DateTime.utc(2026, 10, 8)),
    () => fakeAsync((async) {
      // create the transport, start sends
      async.elapse(const Duration(milliseconds: 60));
      // assert on the writes started so far
    }),
  );
});
```

`MeshTransport` accepts `ackTimeout` and `minPduSendInterval`, and `ProxyConnectionManagerCustom` accepts `writeTimeout`, so tests shorten the intervals instead of waiting for the production defaults.
`ackTimeout: const Duration(hours: 1)` with `minPduSendInterval: Duration.zero` is a common setup to keep retransmission and pacing out of a test, see `../../test/transport/iv_update_ack_ownership_test.dart`.
`fakeAsync` does not advance real asynchronous I/O, so a test that awaits real `SharedPreferences` work uses the real clock and awaits normally.

## Failure injection for storage

Storage failures are injected below `MeshStorage`, in the `shared_preferences` platform store, so the production persistence code runs unchanged.
`FakePreferencesStore` from the `ble_meshkit_testing` package extends `InMemorySharedPreferencesStore` and intercepts `setValue` and `remove`. The security record is the key `flutter.mesh_iv_state`:

| Switch | Effect |
|---|---|
| `rejectSecurityWrite` | `setValue` returns `false`, the unacknowledged write |
| `throwSecurityWrite` | `setValue` throws a `StateError` |
| `writeGate` | A `Completer` that holds the write until the test completes it |
| `securityWrites` | Counts the writes to the record |
| `rejectExclusionWrite` | Rejects writes to `flutter.mesh_unicast_exclusions` |
| `rejectRemoval`, `throwRemoval` | Fail the removal of one key |
| `rejectRemovals` | Rejects every removal |
| `failWrites`, `throwsWrite` | Fail every write, by returning `false` or by throwing |
| `blockNext()` | Holds the next write of any key between `writeStarted` and `releaseWrite` |

Installing it follows this sequence:

```dart
SharedPreferences.setMockInitialValues({});
platform = FakePreferencesStore({'flutter.iv_index': jsonEncode([0, 0, 0, 7])});
SharedPreferencesStorePlatform.instance = platform;
SharedPreferences.resetStatic();
storage = MeshStorage();
```

The data map seeds legacy keys for migration tests, and a test then flips a switch, asserts that the operation failed, that the preferences are unchanged, and that a retry succeeds once the switch is off.
The class is a preferences I/O fake, and all migration and sequence behavior under test comes from the real `MeshStorage`.

## Known limitations

- `ProxyConnectionManagerCustom` is tested only for write timeout and failed abort, not for its receive path, and no test covers a second `connect()` on the same `ProxyConnectionManagerCallback`, see [Proxy and bearers](./proxy_and_bearers.md).
- `SARHelper.segmentPdu` has no test for message lengths that are an exact multiple of the segment payload size, which currently throws a `RangeError`.
- `MeshNetworkManager` cannot take an injected storage, so tests of the manager run against `SharedPreferences` mock values, as `../../test/storage/mesh_storage_test.dart` does for startup and restart.

## Important conventions

- Do not copy production code into a test: import it, and fix the production code first when it is wrong.
- Replace I/O only, and keep replay, migration and persistence tests on the real `MeshStorage`.
- Use the specification sample data for expected bytes whenever it exists, and add new vectors to `test/mocks/test_messages.dart`.
- Dispose every `MeshNetworkContext`, `MeshTransport` and proxy manager in `addTearDown`.
- Control time with `clock` and `fakeAsync`, and shorten the transport intervals instead of sleeping.
- Inject storage failures through the preferences platform store, not by subclassing `MeshStorage`.
- Run a single test file while developing, and the whole package before finishing a change.
