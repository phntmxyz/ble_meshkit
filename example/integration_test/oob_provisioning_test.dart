import 'dart:async';
import 'dart:math';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/fbm_console.dart';

/// USB console of the FBM test dongle to provision, for example `/dev/cu.usbmodemXXXX`.
///
/// `tools/fbm.py list` of the flutter_blue_max_test_dongle repository lists the consoles.
const _consolePath = String.fromEnvironment('FBM_CONSOLE');

/// Provisions a real FBM test dongle over PB-GATT with every OOB method its mesh node offers.
///
/// Run it on a Mac with the dongle plugged in, through `run_macos.sh` (see the example README for why not
/// `flutter test -d macos`):
///
/// ```bash
/// integration_test/run_macos.sh integration_test/oob_provisioning_test.dart --dart-define=FBM_CONSOLE=/dev/cu.usbmodem…
/// ```
///
/// The test sets the OOB methods of the node with `fbm oob`, reads the output values from its `fbm-event` lines and
/// enters the input values with `fbm oob enter`.
/// After every test the dongle is factory reset, which unprovisions the node, and at the end it returns to the mode
/// it had before.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final skip = _consolePath.isEmpty ? 'Pass --dart-define=FBM_CONSOLE=<console of an FBM test dongle>' : null;

  // The mode the dongle had before the first test. Switching it back after every test would cost two reboots per
  // test, so it is restored once after the last one.
  _DongleMode? originalMode;

  tearDownAll(() async {
    if (originalMode == null || originalMode == _DongleMode.mesh) {
      return;
    }
    final console = await FbmConsole.open(_consolePath);
    final rebooted = await console.reboot('fbm mode ${originalMode!.name}');
    await rebooted.close();
  });

  group('OOB provisioning of an FBM test dongle', skip: skip, () {
    _dongleTest('selects HMAC-SHA256 and provisions with No OOB', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      ProvisioningCapabilities? offered;

      await dongle.provision(
        selectMethod: (caps) {
          offered = caps;
          return ProvisioningMethod();
        },
      );

      expect(offered!.supportedAlgorithmTypes, contains(AlgorithmType.btmEcdhP256HmacSha256AesCcm));
      expect(AlgorithmType.strongestOf(offered!.supportedAlgorithmTypes), AlgorithmType.btmEcdhP256HmacSha256AesCcm);
    });

    _dongleTest('provisions with a 32-byte static OOB value', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      final value = _randomBytes(32);
      await dongle.configure('fbm oob static ${_hex(value)}');

      await dongle.provision(selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(value)));
    });

    _dongleTest('provisions with a 16-byte static OOB value padded to the HMAC-SHA256 AuthValue', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      final value = _randomBytes(16);
      await dongle.configure('fbm oob static ${_hex(value)}');

      await dongle.provision(selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(value)));
    });

    _dongleTest('fails with a wrong static OOB value and leaves the node unprovisioned', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      final value = _randomBytes(32);
      await dongle.configure('fbm oob static ${_hex(value)}');
      final wrong = [...value]..[31] ^= 0x01;

      await expectLater(
        dongle.provision(selectMethod: (_) => ProvisioningMethod(authentication: StaticOobAuthentication(wrong))),
        throwsException,
      );

      expect(await dongle.status(), contains('provisioned=0'));
    });

    for (final scenario in _outputScenarios) {
      _dongleTest('provisions with output OOB ${scenario.action.name} of size ${scenario.size}', () async {
        final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
        addTearDown(dongle.release);
        await dongle.configure('fbm oob output ${scenario.dongleAction} ${scenario.size}');
        String? shown;

        await dongle.provision(
          selectMethod: (_) {
            return ProvisioningMethod(
              authentication: OutputOobAuthentication(
                action: scenario.action,
                size: scenario.size,
                readValue: (_, _) async {
                  final output = await dongle.console.event('oob-output');
                  return shown = output.values['number'] ?? output.values['string']!;
                },
              ),
            );
          },
        );

        expect(shown, isNotNull);
      });
    }

    for (final scenario in _inputScenarios) {
      _dongleTest('provisions with input OOB ${scenario.action.name} of size ${scenario.size}', () async {
        final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
        addTearDown(dongle.release);
        await dongle.configure('fbm oob input ${scenario.dongleAction} ${scenario.size}');
        final entered = Completer<void>();

        await dongle.provision(
          selectMethod: (_) {
            return ProvisioningMethod(
              authentication: InputOobAuthentication(
                action: scenario.action,
                size: scenario.size,
                showValue: (_, value) {
                  // The user enters the value at the device once it asks for it.
                  final entering = dongle.console.event('oob-input').then((_) {
                    return dongle.console.command('fbm oob enter $value', reply: 'oob ');
                  });
                  entered.complete(entering.then((_) {}));
                },
              ),
            );
          },
        );

        await entered.future;
        await dongle.console.event('oob-input-done');
      });
    }

    _dongleTest('provisions with the public key of the device from outside the mesh', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      final publicKey = await dongle.enablePublicKeyOob();

      await dongle.provision(selectMethod: (_) => ProvisioningMethod(devicePublicKey: publicKey));
    });

    _dongleTest('provisions with an OOB public key and a static OOB value', () async {
      final dongle = await _Dongle.prepare(onMode: (mode) => originalMode ??= mode);
      addTearDown(dongle.release);
      final value = _randomBytes(32);
      await dongle.configure('fbm oob static ${_hex(value)}');
      final publicKey = await dongle.enablePublicKeyOob();

      await dongle.provision(
        selectMethod: (_) {
          return ProvisioningMethod(authentication: StaticOobAuthentication(value), devicePublicKey: publicKey);
        },
      );
    });
  });
}

/// A test with the dongle: it reboots the dongle up to three times, scans and provisions, which takes longer than the
/// default timeout of 30 s.
void _dongleTest(String description, Future<void> Function() body) {
  test(description, body, timeout: const Timeout(Duration(minutes: 2)));
}

/// An output OOB action, as the provisioner selects it and as `fbm oob output` names it.
typedef _OutputScenario = ({OutputOOBAction action, String dongleAction, int size});

const List<_OutputScenario> _outputScenarios = [
  (action: OutputOOBAction.blink, dongleAction: 'blink', size: 1),
  (action: OutputOOBAction.outputNumeric, dongleAction: 'numeric', size: 4),
  (action: OutputOOBAction.outputNumeric, dongleAction: 'numeric', size: 8),
  (action: OutputOOBAction.outputAlphaNumeric, dongleAction: 'alphanumeric', size: 6),
];

/// An input OOB action, as the provisioner selects it and as `fbm oob input` names it.
typedef _InputScenario = ({InputOOBAction action, String dongleAction, int size});

const List<_InputScenario> _inputScenarios = [
  (action: InputOOBAction.push, dongleAction: 'push', size: 1),
  (action: InputOOBAction.twist, dongleAction: 'twist', size: 2),
  (action: InputOOBAction.inputNumeric, dongleAction: 'numeric', size: 4),
  (action: InputOOBAction.inputAlphaNumeric, dongleAction: 'alphanumeric', size: 6),
];

/// The modes of an FBM test dongle, by the name its console uses.
enum _DongleMode {
  echo,
  mesh;

  static _DongleMode parse(String name) => values.byName(name);
}

/// The dongle of one test: its console and the name its mesh node advertises.
class _Dongle {
  _Dongle(this.console, this.name);

  /// Opens the console, switches the dongle to mesh mode and reboots it with its node unprovisioned and the OOB
  /// settings of a fresh boot.
  ///
  /// [onMode] receives the mode the dongle was in.
  static Future<_Dongle> prepare({required void Function(_DongleMode mode) onMode}) async {
    var console = await FbmConsole.open(_consolePath, onLine: (line) => debugPrint('fbm> $line'));
    var status = await _statusOf(console);
    final mode = _DongleMode.parse(_valueOf(status, 'mode'));
    onMode(mode);
    if (mode != _DongleMode.mesh) {
      console = await console.reboot('fbm mode mesh');
      status = await _statusOf(console);
    }
    if (_valueOf(status, 'provisioned') != '0') {
      console = await console.reboot('fbm factory-reset');
      status = await _statusOf(console);
    } else {
      // The nRF52840 Dongle stops sending log lines, and with them the fbm-event lines, when it logged while no host
      // read the console. A reboot whose console is read from the start brings them back.
      console = await console.reboot('fbm reboot');
      status = await _statusOf(console);
    }
    await console.command('fbm oob reset', reply: 'oob ');
    console.clearEvents();
    return _Dongle(console, _valueOf(status, 'name'));
  }

  final FbmConsole console;

  /// The name the node advertises, for example `FBM-Mesh-6EF4`.
  final String name;

  /// Runs an `fbm oob` command that changes the OOB settings.
  Future<void> configure(String command) => console.command(command, reply: 'oob ');

  /// Switches public key OOB on and returns the public key of the node, X then Y.
  Future<List<int>> enablePublicKeyOob() async {
    final settings = await console.command('fbm oob pubkey on', reply: 'oob ');
    return _bytesOf(_valueOf(settings, 'pubkey'));
  }

  /// The `fbm status` line.
  Future<String> status() => _statusOf(console);

  /// Provisions the node over PB-GATT with the method [selectMethod] chooses and checks that it took the address.
  Future<void> provision({required ProvisioningMethodSelector selectMethod}) async {
    final address = 0x0100 + Random().nextInt(0x1000);
    final device = await _scanFor(name);
    await device.connect(timeout: const Duration(seconds: 30));
    try {
      final manager = ProvisioningManagerGatt(
        device,
        config: ProvisioningConfig(
          networkKey: _randomBytes(16),
          unicastAddress: [address >> 8, address & 0xff],
          ivIndex: const [0, 0, 0, 0],
          mtu: device.mtuNow,
        ),
        selectMethod: selectMethod,
      );
      await manager.startProvisioning();
    } finally {
      await device.disconnect();
    }

    final complete = await console.event('prov-complete');
    expect(int.parse(complete.values['address']!), address);
  }

  /// Unprovisions the node again, waits until it is back and closes the console.
  Future<void> release() async {
    final rebooted = await console.reboot('fbm factory-reset');
    await rebooted.close();
  }
}

/// The `fbm status` line, asked again while the dongle is still booting.
Future<String> _statusOf(FbmConsole console) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await console.command('fbm status', reply: 'name=', timeout: const Duration(seconds: 2));
    } on FbmConsoleException {
      if (attempt == 10) {
        rethrow;
      }
    }
  }
}

/// The value of [key] in a line of `key=value` pairs.
String _valueOf(String line, String key) {
  final pair = line.split(' ').firstWhere((word) => word.startsWith('$key='), orElse: () => '');
  if (pair.isEmpty) {
    throw StateError('No $key in "$line"');
  }
  return pair.substring(key.length + 1);
}

/// Scans for the unprovisioned node that advertises [name] with the Mesh Provisioning service.
Future<BluetoothDevice> _scanFor(String name) async {
  // A new build asks for the Bluetooth permission once, the adapter stays unauthorized until it is granted.
  if (FlutterBlueMax.adapterStateNow != BluetoothAdapterState.on) {
    final state = await FlutterBlueMax.adapterState
        .firstWhere((state) => state == BluetoothAdapterState.on)
        .timeout(const Duration(seconds: 30), onTimeout: () => FlutterBlueMax.adapterStateNow);
    if (state != BluetoothAdapterState.on) {
      throw StateError('The Bluetooth adapter is $state');
    }
  }
  final found = Completer<BluetoothDevice>();
  final subscription = FlutterBlueMax.onScanResults.listen((results) {
    if (found.isCompleted) {
      return;
    }
    for (final result in results) {
      if (result.advertisementData.advName == name || result.device.platformName == name) {
        found.complete(result.device);
        return;
      }
    }
  });
  try {
    // The scan ends on its own after the timeout, which ends the wait as well.
    await FlutterBlueMax.startScan(
      withServices: [Guid(meshProvisioningServiceUuid)],
      timeout: const Duration(seconds: 30),
    );
    final scanEnded = FlutterBlueMax.isScanning.firstWhere((on) => !on);
    return await Future.any([
      found.future,
      scanEnded.then<BluetoothDevice>((_) => throw StateError('$name did not advertise the provisioning service')),
    ]);
  } finally {
    await subscription.cancel();
    await FlutterBlueMax.stopScan();
  }
}

final _random = Random.secure();

List<int> _randomBytes(int length) => List.generate(length, (_) => _random.nextInt(256));

String _hex(List<int> bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

List<int> _bytesOf(String hex) {
  return List.generate(hex.length ~/ 2, (index) => int.parse(hex.substring(2 * index, 2 * index + 2), radix: 16));
}
