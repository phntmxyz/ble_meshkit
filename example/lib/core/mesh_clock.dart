import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A persistent, forward-only local clock for exercising the real IV timers.
///
/// The offset belongs to this example app, not to remote nodes or the OS clock.
class MeshClock extends ChangeNotifier {
  MeshClock({DateTime Function()? realNow}) : _realNow = realNow ?? DateTime.now;

  static const _offsetKey = 'ble_meshkit_example_clock_offset_ms';
  final DateTime Function() _realNow;
  Duration _offset = Duration.zero;

  /// Clock passed to the app zone so mesh callbacks share the same time source.
  late final Clock clock = Clock(() => _realNow().add(_offset));

  /// Acceleration already applied to the local example app.
  Duration get offset => _offset;

  /// Restores time before loading mesh state with persisted phase timestamps.
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    _offset = Duration(milliseconds: prefs.getInt(_offsetKey) ?? 0);
    notifyListeners();
  }

  /// Moves time forwards without changing the production IV timing rules.
  Future<void> advance(Duration duration) async {
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration', 'Time must move forwards');
    }
    final next = _offset + duration;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setInt(_offsetKey, next.inMilliseconds)) {
      throw StateError('Could not persist the local clock');
    }
    _offset = next;
    notifyListeners();
  }

  /// Returns to real time only when the controller replaces the whole network.
  Future<void> resetForNewNetwork() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_offsetKey)) {
      throw StateError('Could not clear the local clock');
    }
    _offset = Duration.zero;
    notifyListeners();
  }
}
