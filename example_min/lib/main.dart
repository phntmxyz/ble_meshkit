import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:flutter/material.dart';

void main() {
  runApp(const MinApp());
}

/// Only exists to compile `ble_meshkit` and its BLE bindings on the minimum supported Flutter version.
///
/// It is built in CI to check that the package still compiles there and has no features of its own.
class MinApp extends StatelessWidget {
  const MinApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text(
            '${(ProvisioningGattBearer).toString()} ${(ProxyGattBearer).toString()} ${meshLogger.runtimeType}',
          ),
        ),
      ),
    );
  }
}
