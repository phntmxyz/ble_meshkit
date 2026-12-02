import 'dart:async';

import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// In-memory preferences whose writes and removals a test can fail, count or hold back.
///
/// Install it with `SharedPreferencesStorePlatform.instance = FakePreferencesStore()` and call
/// `SharedPreferences.resetStatic()`. The storage behavior under test stays the real `MeshStorage`.
class FakePreferencesStore extends InMemorySharedPreferencesStore {
  /// Creates a store that starts with [data], or empty.
  ///
  /// The keys are the platform keys, which carry the `flutter.` prefix of `SharedPreferences`.
  FakePreferencesStore([Map<String, Object>? data]) : super.withData(data ?? {});

  static const _securityKey = 'flutter.mesh_iv_state';
  static const _exclusionKey = 'flutter.mesh_unicast_exclusions';

  /// Makes every write fail: it returns false, or throws when [throwsWrite] is set.
  bool failWrites = false;

  /// Lets a write failed by [failWrites] throw instead of returning false.
  bool throwsWrite = false;

  /// Makes writes of the IV, sequence and replay record return false.
  bool rejectSecurityWrite = false;

  /// Makes writes of the IV, sequence and replay record throw.
  bool throwSecurityWrite = false;

  /// Makes writes of the unicast address exclusions return false.
  bool rejectExclusionWrite = false;

  /// Number of attempted writes of the IV, sequence and replay record.
  int securityWrites = 0;

  /// Holds back writes of the IV, sequence and replay record until it completes.
  Completer<void>? writeGate;

  /// Makes every removal return false.
  bool rejectRemovals = false;

  /// Makes the removal of this key return false, or throw when [throwRemoval] is set.
  String? rejectRemoval;

  /// Lets the removal failed by [rejectRemoval] throw instead of returning false.
  bool throwRemoval = false;

  /// Completes when the write held back by [blockNext] has started.
  Completer<void> writeStarted = Completer<void>();

  /// Complete it to let the write held back by [blockNext] continue.
  Completer<void> releaseWrite = Completer<void>();

  bool _blockNextWrite = false;

  /// Holds back the next write of any key until [releaseWrite] completes.
  void blockNext() {
    _blockNextWrite = true;
    writeStarted = Completer<void>();
    releaseWrite = Completer<void>();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (_blockNextWrite) {
      _blockNextWrite = false;
      writeStarted.complete();
      await releaseWrite.future;
    }
    if (failWrites) {
      if (throwsWrite) {
        throw StateError('Injected preferences write failure');
      }
      return false;
    }
    if (key == _exclusionKey && rejectExclusionWrite) {
      return false;
    }
    if (key == _securityKey) {
      securityWrites++;
      await writeGate?.future;
      if (throwSecurityWrite) {
        throw StateError('Injected preferences write failure');
      }
      if (rejectSecurityWrite) {
        return false;
      }
    }
    return await super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (rejectRemovals) {
      return false;
    }
    if (key == rejectRemoval) {
      if (throwRemoval) {
        throw StateError('Injected preferences removal failure');
      }
      return false;
    }
    return await super.remove(key);
  }
}
