import 'dart:async';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/beacon/iv_update_tx_context.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/sequence_number_exhausted_exception.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:clock/clock.dart';
import 'package:synchronized/synchronized.dart';

export 'package:ble_meshkit/src/beacon/iv_update_state.dart';

/// Coordinates the IV procedure and transmit sequence space for one mesh network.
///
/// Mesh Protocol 1.1 sections 3.11.5 and 3.11.6 define the transitions. Transports
/// in one network share this coordinator and its retained transmit epochs.
class IvUpdateManager {
  /// Creates the coordinator owned by a mesh network context.
  IvUpdateManager({
    required MeshStorage storage,
    this.minIvUpdateDuration = 345600000,
    this.maxIvUpdateDuration = 518400000,
    this.sequenceNumberInitiationThreshold = 0x800000,
  }) : _storage = storage,
       _networkGeneration = storage.networkGeneration {
    if (minIvUpdateDuration < 0 || maxIvUpdateDuration <= minIvUpdateDuration) {
      throw ArgumentError('IV Update durations must define a positive completion window');
    }
    if (sequenceNumberInitiationThreshold < 0 || sequenceNumberInitiationThreshold >= _maxSequenceNumber) {
      throw ArgumentError.value(sequenceNumberInitiationThreshold, 'sequenceNumberInitiationThreshold');
    }
  }

  static const _procedureInterval = Duration(hours: 192);
  static const _maxIvIndex = 0xFFFFFFFF;
  static const _maxSequenceNumber = 0xFFFFFF;

  final MeshStorage _storage;
  final int _networkGeneration;
  final _lock = Lock();
  final _sendAdmissionLock = Lock();
  DateTime? _lastSendStartedAt;
  final _changes = StreamController<IvUpdateState>.broadcast();
  final _logger = meshLogger.child(name: 'IvUpdateManager');
  Timer? _timer;
  DateTime? _timerDeadline;
  ({List<int> ivIndex, bool inProgress})? _pendingBeacon;
  int _activeTransmissions = 0;
  bool _initiationRequested = false;
  bool _disposed = false;

  /// Minimum phase duration in milliseconds, normally the required 96 hours.
  final int minIvUpdateDuration;

  /// Completion window's upper bound, retained for configurable test durations.
  ///
  /// Completion occurs at the first permitted point, within the 96–144h window.
  final int maxIvUpdateDuration;

  /// Sequence use at which a local IV Update is requested.
  ///
  /// Half the space reserves over 96 hours at a 60ms PDU interval. Networks with
  /// a higher aggregate rate must configure an earlier initiation threshold.
  final int sequenceNumberInitiationThreshold;

  /// Committed changes, announced by connected proxies using authenticated beacons.
  Stream<IvUpdateState> get stateChanges => _changes.stream;

  /// Spaces PDU starts across every proxy without waiting on another link's write.
  ///
  /// The shared rate keeps the sequence headroom valid with parallel connections.
  Future<void> waitForSendSlot(Duration minimumInterval) async {
    await _sendAdmissionLock.synchronized(() async {
      _requireUsable();
      final previous = _lastSendStartedAt;
      if (previous != null) {
        final elapsed = clock.now().difference(previous);
        final remaining = minimumInterval - (elapsed.isNegative ? Duration.zero : elapsed);
        if (remaining > Duration.zero) {
          await Future<void>.delayed(remaining);
        }
      }
      _requireUsable();
      _lastSendStartedAt = clock.now();
    });
  }

  /// Processes a beacon already authenticated by the caller for this network.
  Future<bool> processBeacon({required List<int> beaconIvIndex, required bool beaconIvUpdateFlag}) async {
    _validateIvIndex(beaconIvIndex);
    return await _lock.synchronized(() async {
      _requireUsable();
      final changedByTime = await _maintainLocked();
      final state = await _loadState();
      if (state.ivIndex == null) {
        return changedByTime;
      }
      final changedByBeacon = await _applyBeaconLocked(state, (
        ivIndex: List<int>.unmodifiable(beaconIvIndex),
        inProgress: beaconIvUpdateFlag,
      ));
      _scheduleTimer(await _loadState());
      return changedByTime || changedByBeacon;
    });
  }

  /// Requests a local update while preserving the procedure's timing restrictions.
  Future<void> initiateIvUpdate() async {
    await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      final state = await _loadState();
      _requireIvIndex(state);
      if (!state.isInProgress) {
        _initiationRequested = true;
        await _initiateLocked(state);
      }
      _scheduleTimer(await _loadState());
    });
  }

  /// Captures an epoch before preparation and retains it through writes and ACKs.
  Future<IvUpdateTxContext> retainTransmission() async {
    return await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      return _retainContext(_transmitIvIndex(await _loadState()));
    });
  }

  IvUpdateTxContext _retainContext(List<int> ivIndex) {
    _requireUsable();
    _activeTransmissions++;
    return IvUpdateTxContext(
      ivIndex: ivIndex,
      onRetain: () => _retainContext(ivIndex),
      onRelease: () async {
        await _lock.synchronized(() async {
          _activeTransmissions--;
          if (_networkGeneration != _storage.networkGeneration) {
            dispose();
          }
          if (!_disposed) {
            await _maintainLocked();
          }
        });
      },
    );
  }

  /// Allocates and persists a unique sequence across all network transports.
  Future<List<int>> allocateSequenceNumber(int unicastAddress) async {
    return await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      var state = await _loadState();
      _requireIvIndex(state);
      final previous = await _storage.getNodeSequenceNumber(unicastAddress);
      if (previous != null && previous >= _maxSequenceNumber) {
        throw SequenceNumberExhaustedException(unicastAddress: unicastAddress, currentSeq: previous);
      }
      final next = previous == null ? 0 : previous + 1;
      if (next >= sequenceNumberInitiationThreshold && !state.isInProgress) {
        _initiationRequested = true;
        await _initiateLocked(state);
        state = await _loadState();
      }
      await _storage.storeNodeSequenceNumber(unicastAddress, next, expectedNetworkGeneration: _networkGeneration);
      _scheduleTimer(state);
      return HexUtils.int24toBytes(next);
    });
  }

  /// Returns the epoch used for network and upper-transport encryption.
  Future<List<int>> getIvIndexForTransmission() async {
    return await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      return _transmitIvIndex(await _loadState());
    });
  }

  /// Selects current or previous receive epoch from the network PDU's IVI bit.
  ///
  /// Both epochs are accepted in either state; IV zero has no previous epoch.
  Future<List<int>?> getIvIndexForReception(int ivi) async {
    if (ivi != 0 && ivi != 1) {
      throw ArgumentError.value(ivi, 'ivi');
    }
    return await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      final state = await _loadState();
      final current = _requireIvIndex(state);
      if ((current & 1) == ivi) {
        return List<int>.unmodifiable(state.ivIndex!);
      }
      return current == 0 ? null : HexUtils.int32toBytes(current - 1);
    });
  }

  /// Returns a coherent persisted protocol snapshot.
  Future<IvUpdateState> getState() async {
    return await _lock.synchronized(() async {
      _requireUsable();
      await _maintainLocked();
      return await _loadState();
    });
  }

  /// Rechecks deferred authenticated observations and elapsed phase timers.
  Future<bool> maintain() async {
    return await _lock.synchronized(() async {
      _requireUsable();
      return await _maintainLocked();
    });
  }

  /// Compatibility entry point for explicit timing checks.
  Future<bool> checkTimeConstraints() async {
    return await maintain();
  }

  /// Rewinds the persisted timing history so hardware tests need not wait out the phase minimums.
  ///
  /// Every recorded phase, initiation and recovery timestamp moves [amount] into the past. The IV Index,
  /// phase, exemption and sequence numbers stay unchanged, so the storage epoch guards still apply.
  /// Any transition the rewound history now permits is applied before returning, as by [maintain].
  Future<bool> rewindTimingHistory(Duration amount) async {
    if (amount.isNegative) {
      throw ArgumentError.value(amount, 'amount', 'Timing history can only move into the past');
    }
    return await _lock.synchronized(() async {
      _requireUsable();
      final state = await _loadState();
      if (state.ivIndex == null) {
        return false;
      }
      DateTime? rewound(DateTime? time) => time?.subtract(amount);
      await _storage.storeIvState(
        IvUpdateState(
          ivIndex: state.ivIndex,
          isInProgress: state.isInProgress,
          startTime: rewound(state.startTime),
          normalStartTime: rewound(state.normalStartTime),
          lastRecoveryTime: rewound(state.lastRecoveryTime),
          lastInitiationTime: rewound(state.lastInitiationTime),
          phaseTimingExempt: state.phaseTimingExempt,
        ),
        expectedNetworkGeneration: _networkGeneration,
      );
      return await _maintainLocked();
    });
  }

  Future<IvUpdateState> _loadState() async {
    final state = await _storage.getIvState();
    _requireUsable();
    if (state.ivIndex == null) {
      return state;
    }
    _requireIvIndex(state);
    final now = clock.now();
    final phaseStart = state.isInProgress ? state.startTime : state.normalStartTime;
    final recoveryInFuture = state.lastRecoveryTime?.isAfter(now) ?? false;
    final initiationInFuture = state.lastInitiationTime?.isAfter(now) ?? false;
    if (phaseStart == null || phaseStart.isAfter(now) || recoveryInFuture || initiationInFuture) {
      final repairedPhaseStart = phaseStart == null || phaseStart.isAfter(now) ? now : phaseStart;
      final initialized = IvUpdateState(
        ivIndex: state.ivIndex,
        isInProgress: state.isInProgress,
        startTime: state.isInProgress ? repairedPhaseStart : null,
        normalStartTime: state.isInProgress ? null : repairedPhaseStart,
        lastRecoveryTime: recoveryInFuture ? now : state.lastRecoveryTime,
        lastInitiationTime: initiationInFuture ? now : state.lastInitiationTime,
        phaseTimingExempt: state.phaseTimingExempt,
      );
      await _storage.storeIvState(initialized, expectedNetworkGeneration: _networkGeneration);
      return initialized;
    }
    return state;
  }

  Future<bool> _maintainLocked() async {
    var changed = false;
    var state = await _loadState();
    if (state.ivIndex == null) {
      return false;
    }
    final pending = _pendingBeacon;
    if (pending != null) {
      changed = await _applyBeaconLocked(state, pending);
      state = await _loadState();
    }
    if (state.isInProgress && _elapsed(state.startTime, minIvUpdateDuration) && _activeTransmissions == 0) {
      await _completeLocked(state);
      changed = true;
      state = await _loadState();
    }
    if (_initiationRequested && !state.isInProgress) {
      changed = await _initiateLocked(state) || changed;
      state = await _loadState();
    }
    _scheduleTimer(state);
    return changed;
  }

  Future<bool> _applyBeaconLocked(IvUpdateState state, ({List<int> ivIndex, bool inProgress}) beacon) async {
    final current = _requireIvIndex(state);
    final observed = HexUtils.int32fromBytes(beacon.ivIndex);
    final delta = observed - current;
    if (delta < 0 || delta > 42) {
      if (identical(_pendingBeacon, beacon)) {
        _pendingBeacon = null;
      }
      return false;
    }
    if (delta == 0) {
      if (!state.isInProgress || beacon.inProgress) {
        if (identical(_pendingBeacon, beacon)) {
          _pendingBeacon = null;
        }
        return false;
      }
      if ((!state.phaseTimingExempt && !_elapsed(state.startTime, minIvUpdateDuration)) || _activeTransmissions > 0) {
        _rememberBeacon(beacon);
        return false;
      }
      await _completeLocked(state);
      return true;
    }
    // A one-step update indication uses the regular procedure, never recovery
    // to bypass the normal-state and initiation timing restrictions.
    if (!state.isInProgress && delta == 1 && beacon.inProgress) {
      if (!_canInitiate(state)) {
        _rememberBeacon(beacon);
        return false;
      }
      await _startLocked(state, beacon.ivIndex);
      return true;
    }
    if (!_elapsed(state.lastRecoveryTime, _procedureInterval.inMilliseconds, allowMissing: true)) {
      // Cooldown observations require fresh authenticated evidence later.
      if (identical(_pendingBeacon, beacon)) {
        _pendingBeacon = null;
      }
      return false;
    }
    if (_activeTransmissions > 0) {
      _rememberBeacon(beacon);
      return false;
    }
    final now = clock.now();
    await _commit(
      IvUpdateState(
        ivIndex: beacon.ivIndex,
        isInProgress: beacon.inProgress,
        startTime: beacon.inProgress ? now : null,
        normalStartTime: beacon.inProgress ? null : now,
        lastRecoveryTime: now,
        lastInitiationTime: state.lastInitiationTime,
        phaseTimingExempt: true,
      ),
      resetSequenceNumbers: state.isInProgress || delta > 1 || !beacon.inProgress,
    );
    _pendingBeacon = null;
    _initiationRequested = false;
    return true;
  }

  void _rememberBeacon(({List<int> ivIndex, bool inProgress}) beacon) {
    final pending = _pendingBeacon;
    if (pending != null) {
      final pendingIndex = HexUtils.int32fromBytes(pending.ivIndex);
      final observedIndex = HexUtils.int32fromBytes(beacon.ivIndex);
      if (observedIndex < pendingIndex || (observedIndex == pendingIndex && !pending.inProgress)) {
        return;
      }
    }
    _pendingBeacon = beacon;
  }

  Future<bool> _initiateLocked(IvUpdateState state) async {
    if (!_canInitiate(state)) {
      return false;
    }
    final current = _requireIvIndex(state);
    if (current == _maxIvIndex) {
      throw StateError('IV Index exhausted; an IV Update cannot wrap around');
    }
    await _startLocked(state, HexUtils.int32toBytes(current + 1));
    return true;
  }

  bool _canInitiate(IvUpdateState state) {
    return !state.isInProgress &&
        (state.phaseTimingExempt || _elapsed(state.normalStartTime, minIvUpdateDuration)) &&
        _elapsed(state.lastInitiationTime, _procedureInterval.inMilliseconds, allowMissing: true);
  }

  Future<void> _startLocked(IvUpdateState previous, List<int> ivIndex) async {
    final now = clock.now();
    await _commit(
      IvUpdateState(
        ivIndex: ivIndex,
        isInProgress: true,
        startTime: now,
        lastRecoveryTime: previous.lastRecoveryTime,
        lastInitiationTime: now,
      ),
    );
    _clearHandledObservation(HexUtils.int32fromBytes(ivIndex));
    _initiationRequested = false;
  }

  Future<void> _completeLocked(IvUpdateState previous) async {
    await _commit(
      IvUpdateState(
        ivIndex: previous.ivIndex,
        isInProgress: false,
        normalStartTime: clock.now(),
        lastRecoveryTime: previous.lastRecoveryTime,
        lastInitiationTime: previous.lastInitiationTime,
      ),
      resetSequenceNumbers: true,
    );
    _clearHandledObservation(HexUtils.int32fromBytes(previous.ivIndex!));
  }

  void _clearHandledObservation(int ivIndex) {
    final pending = _pendingBeacon;
    if (pending != null && HexUtils.int32fromBytes(pending.ivIndex) <= ivIndex) {
      _pendingBeacon = null;
    }
  }

  Future<void> _commit(IvUpdateState state, {bool resetSequenceNumbers = false}) async {
    await _storage.storeIvState(
      state,
      resetSequenceNumbers: resetSequenceNumbers,
      expectedNetworkGeneration: _networkGeneration,
    );
    _changes.add(state);
  }

  bool _elapsed(DateTime? start, int durationMs, {bool allowMissing = false}) {
    return start == null ? allowMissing : clock.now().difference(start).inMilliseconds >= durationMs;
  }

  List<int> _transmitIvIndex(IvUpdateState state) {
    final current = _requireIvIndex(state);
    if (state.isInProgress && current == 0) {
      throw StateError('IV Update in Progress cannot use IV Index zero');
    }
    return List<int>.unmodifiable(HexUtils.int32toBytes(state.isInProgress ? current - 1 : current));
  }

  int _requireIvIndex(IvUpdateState state) {
    final ivIndex = state.ivIndex;
    if (ivIndex == null) {
      throw StateError('IV Index not found');
    }
    _validateIvIndex(ivIndex);
    return HexUtils.int32fromBytes(ivIndex);
  }

  void _validateIvIndex(List<int> ivIndex) {
    if (ivIndex.length != 4 || ivIndex.any((byte) => byte < 0 || byte > 0xFF)) {
      throw ArgumentError.value(ivIndex, 'ivIndex', 'IV Index must contain four octets');
    }
  }

  void _scheduleTimer(IvUpdateState state) {
    DateTime? deadline;
    if (state.isInProgress && state.startTime != null && !_elapsed(state.startTime, minIvUpdateDuration)) {
      deadline = state.startTime!.add(Duration(milliseconds: minIvUpdateDuration));
    } else if (!state.isInProgress && (_pendingBeacon != null || _initiationRequested)) {
      if (!state.phaseTimingExempt && state.normalStartTime != null) {
        deadline = state.normalStartTime!.add(Duration(milliseconds: minIvUpdateDuration));
      }
      final lastInitiation = state.lastInitiationTime;
      if (lastInitiation != null) {
        final nextInitiation = lastInitiation.add(_procedureInterval);
        if (deadline == null || nextInitiation.isAfter(deadline)) {
          deadline = nextInitiation;
        }
      }
      if (deadline != null && !deadline.isAfter(clock.now())) {
        deadline = null;
      }
    }
    if (_timerDeadline == deadline) {
      return;
    }
    _timer?.cancel();
    _timerDeadline = deadline;
    _timer = deadline == null
        ? null
        : Timer(deadline.difference(clock.now()), () {
            _timer = null;
            _timerDeadline = null;
            unawaited(
              maintain().catchError((Object error, StackTrace stackTrace) {
                _logger.error('IV Update maintenance failed: $error');
                _logger.error('Stack trace: $stackTrace');
                return false;
              }),
            );
          });
  }

  void _requireUsable() {
    if (_networkGeneration != _storage.networkGeneration) {
      dispose();
    }
    if (_disposed) {
      throw StateError('IV Update coordinator has been disposed');
    }
  }

  /// Cancels protocol timers when the owning network is released.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _timerDeadline = null;
    _pendingBeacon = null;
    unawaited(_changes.close());
  }
}
