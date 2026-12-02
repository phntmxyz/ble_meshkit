import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/app.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:chirp/chirp.dart';
import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Chirp.root = ChirpLogger()
    ..addConsoleWriter(formatter: SimpleConsoleMessageFormatter())
    ..adopt(meshLogger);
  final meshClock = MeshClock();
  withClock(meshClock.clock, () {
    WidgetsFlutterBinding.ensureInitialized();
    final controller = MeshController(meshClock: meshClock);
    unawaited(controller.initialize());
    runApp(BleMeshKitApp(controller: controller));
  });
}
