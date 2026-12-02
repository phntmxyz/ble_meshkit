import 'dart:convert';

import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/network_manager/mesh_group.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:deep_pick/deep_pick.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';

/// Manages storage of mesh network keys and device information using SharedPreferences
class MeshStorage {
  // SharedPreferences keys
  static const String _networkKeyKey = 'network_key';
  static const String _deviceKeysKey = 'device_keys';
  static const String _appKeysKey = 'app_keys';
  static const String _provisionedDevicesKey = 'provisioned_devices';
  static const String _lastReceivedSeqAuthKey = 'last_received_seq_auth';
  static const String _ivIndexKey = 'iv_index';
  static const String _provisionerUnicastAddressKey = 'provisioner_unicast_address';
  static const String _ivUpdateInProgressKey = 'iv_update_in_progress';
  static const String _ivUpdateStartTimeKey = 'iv_update_start_time';
  static const String _groupsKey = 'mesh_groups';
  static const String _ivStateKey = 'mesh_iv_state';
  static const String _unicastExclusionsKey = 'mesh_unicast_exclusions';
  static const int _ivStateVersion = 1;

  final _logger = meshLogger.child(name: 'MeshStorage');

  // In-memory cache
  Map<String, List<int>>? _deviceKeys;
  List<ProvisionedMeshNode>? _provisionedDevices;
  List<int>? _networkKey;
  Map<int, List<int>>? _appKeys;
  Map<int, int>? _lastReceivedSeqAuth;
  int? _provisionerUnicastAddress;
  List<MeshGroup>? _groups;
  final Lock _securityLock = Lock(reentrant: true);
  bool _cacheInitialized = false;
  IvUpdateState? _ivState;
  Map<int, int> _outgoingSequences = {};
  Map<int, int> _receivedNetworkSequences = {};
  final Map<int, int> _pendingReceivedSeqAuth = {};
  final Map<int, int> _pendingReceivedNetworkSequences = {};
  int _networkGeneration = 0;

  /// Returns a fresh candidate; provisioning must reserve its full element range.
  Future<int> nextUnicastAddress() async {
    final highest = await _securityLock.synchronized(_highestUnicastAddress);
    if (highest == 0x7FFF) {
      throw StateError('Mesh unicast address space exhausted');
    }
    return highest + 1;
  }

  /// Excludes all element addresses before the Provisioning Data can reach the device.
  /// Failed attempts keep their exclusion because the device may have received the data.
  ///
  /// Use a candidate from [nextUnicastAddress]. If another allocation makes it
  /// stale, obtain a new candidate and restart provisioning.
  Future<void> reserveUnicastAddresses({
    required int address,
    required int elementCount,
    int? expectedNetworkGeneration,
  }) async {
    await _securityLock.synchronized(() async {
      _checkNetworkGeneration(expectedNetworkGeneration);
      final lastAddress = address + elementCount - 1;
      if (address < 1 || elementCount < 1 || elementCount > 0xFF || lastAddress > 0x7FFF) {
        throw ArgumentError(
          'Invalid mesh unicast range at $address with $elementCount elements '
          '(last address $lastAddress, maximum 32767)',
        );
      }
      final highestAddress = await _highestUnicastAddress();
      if (address <= highestAddress) {
        throw StateError(
          'Cannot reserve mesh unicast range at $address with $elementCount elements. '
          'Highest allocated address is $highestAddress.',
        );
      }
      await _excludeUnicastAddresses([for (var a = address; a <= lastAddress; a++) a]);
    });
  }

  Future<int> _highestUnicastAddress() async {
    await _initializeCache();
    final transmitIv = _transmitIv(_ivState!) ?? 0;
    var highest = 0;
    // Legacy histories can still identify deleted nodes missing from metadata.
    for (final address in [
      await getProvisionerUnicastAddress() ?? 0,
      ..._outgoingSequences.keys,
      for (final entry in _sarFloors.entries)
        if ((entry.value >> 24) >= transmitIv) entry.key,
      for (final entry in _networkFloors.entries)
        if ((entry.value >> 24) >= transmitIv) entry.key,
      for (final node in await getProvisionedDevices()) ...[node.unicastAddress ?? 0, ...?node.elements?.keys],
      for (final exclusion in await _activeUnicastExclusions()) ...exclusion.addresses,
    ]) {
      if (address < 0 || address > 0x7FFF) {
        throw const FormatException('Invalid provisioned unicast address');
      }
      if (address > highest) {
        highest = address;
      }
    }
    return highest;
  }

  /// Exclusions whose addresses other nodes may still associate with old sequence numbers.
  ///
  /// An address may be reused once the IV Index has increased by at least 2 since its
  /// exclusion, so every new SeqAuth exceeds those of the removed node (Mesh 1.1, 3.11.7).
  Future<List<({int ivIndex, List<int> addresses})>> _activeUnicastExclusions() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_unicastExclusionsKey);
    if (saved == null) {
      return [];
    }
    final currentIv = _ivState!.ivIndex == null ? 0 : _ivAsInt(_ivState!.ivIndex!);
    final exclusions = <({int ivIndex, List<int> addresses})>[];
    try {
      for (final entry in pick(jsonDecode(saved)).asListOrThrow((it) => it, whenNull: (it) => it.required())) {
        final ivIndex = _exclusionInteger(entry('iv_index'), 'iv_index', min: 0, max: 0xFFFFFFFF);
        final addresses = entry('addresses').asListOrThrow(
          (it) => _exclusionInteger(it, 'addresses', min: 1, max: 0x7FFF),
          whenNull: (it) => _exclusionInteger(it, 'addresses', min: 1, max: 0x7FFF),
        );
        if (ivIndex + 2 > currentIv) {
          exclusions.add((ivIndex: ivIndex, addresses: addresses));
        }
      }
    } on PickException catch (error, stackTrace) {
      Error.throwWithStackTrace(FormatException('Invalid mesh unicast exclusion: $error'), stackTrace);
    }
    return exclusions;
  }

  int _exclusionInteger(Pick field, String name, {required int min, required int max}) {
    final value = field.required().value;
    if (value is! int || value < min || value > max) {
      throw FormatException(
        'Invalid mesh unicast exclusion field $name. Expected an integer in $min..$max, found $value',
      );
    }
    return value;
  }

  /// Adds [addresses] to the exclusion of the current IV Index and drops expired exclusions.
  Future<void> _excludeUnicastAddresses(List<int> addresses) async {
    await _securityLock.synchronized(() async {
      await _initializeCache();
      final currentIv = _ivState!.ivIndex == null ? 0 : _ivAsInt(_ivState!.ivIndex!);
      final exclusions = await _activeUnicastExclusions();
      final current = exclusions.where((e) => e.ivIndex == currentIv).firstOrNull;
      final merged = {...?current?.addresses, ...addresses}.toList()..sort();
      final record = jsonEncode([
        for (final exclusion in exclusions)
          if (exclusion.ivIndex != currentIv) {'iv_index': exclusion.ivIndex, 'addresses': exclusion.addresses},
        {'iv_index': currentIv, 'addresses': merged},
      ]);
      final prefs = await SharedPreferences.getInstance();
      try {
        if (!await prefs.setString(_unicastExclusionsKey, record)) {
          throw StateError('Mesh unicast exclusion was not acknowledged');
        }
      } catch (_) {
        await prefs.reload();
        rethrow;
      }
    });
  }

  /// Changes when this owner clears its network, invalidating old coordinators.
  int get networkGeneration => _networkGeneration;

  /// Load data from SharedPreferences into cache
  Future<void> _loadFromPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Load network key
      final networkKeyStr = prefs.getString(_networkKeyKey);
      if (networkKeyStr != null) {
        try {
          final dynamic decoded = jsonDecode(networkKeyStr);
          if (decoded is List) {
            _networkKey = decoded.map((x) => x as int).toList();
          }
        } catch (e) {
          _logger.error('Error decoding network key: $e');
        }
      }

      // Load device keys
      final deviceKeysStr = prefs.getString(_deviceKeysKey);
      if (deviceKeysStr != null) {
        try {
          final dynamic decoded = jsonDecode(deviceKeysStr);
          if (decoded is Map) {
            _deviceKeys = {};
            decoded.forEach((key, value) {
              if (value is List) {
                _deviceKeys![key.toString()] = value.map((x) => x as int).toList();
              }
            });
          }
        } catch (e) {
          _logger.error('Error decoding device keys: $e');
        }
      }
      _deviceKeys ??= {};

      // Load app keys
      final appKeysStr = prefs.getString(_appKeysKey);
      if (appKeysStr != null) {
        try {
          final dynamic decoded = jsonDecode(appKeysStr);
          if (decoded is Map) {
            _appKeys = {};
            decoded.forEach((key, value) {
              if (value is List) {
                _appKeys![int.parse(key.toString())] = value.map((x) => x as int).toList();
              }
            });
          }
        } catch (e) {
          _logger.error('Error decoding app keys: $e');
        }
      }
      _appKeys ??= {};

      // Load provisioned devices
      final provisionedDevicesStr = prefs.getString(_provisionedDevicesKey);
      if (provisionedDevicesStr != null) {
        try {
          final List<dynamic> decoded = jsonDecode(provisionedDevicesStr) as List<dynamic>;
          _provisionedDevices = decoded
              .map((device) => ProvisionedMeshNode.fromJson(device as Map<String, dynamic>))
              .toList();
          _logger.info('Loaded provisioned devices: ${_provisionedDevices!.length}');
        } catch (e) {
          _logger.error('Error decoding provisioned devices: $e');
        }
      }
      _provisionedDevices ??= [];

      // Load provisioner unicast address
      final provisionerUnicastAddressStr = prefs.getString(_provisionerUnicastAddressKey);
      if (provisionerUnicastAddressStr != null) {
        _provisionerUnicastAddress = int.parse(provisionerUnicastAddressStr);
      }

      // Load groups
      final groupsStr = prefs.getString(_groupsKey);
      if (groupsStr != null) {
        try {
          final dynamic decoded = jsonDecode(groupsStr);
          if (decoded is List) {
            _groups = decoded.whereType<Map<String, dynamic>>().map(MeshGroup.fromJson).toList();
          }
        } catch (e) {
          _logger.error('Error decoding groups: $e');
        }
      }
      _groups ??= [];

      // Log loaded data for debugging
      _logger.trace('Loaded network key: ${describeSecret(_networkKey)}');
      _logger.trace('Loaded device keys:');
      for (final entry in _deviceKeys!.entries) {
        _logger.trace('  ${entry.key}: ${describeSecret(entry.value)}');
      }
      _logger.trace('Loaded app keys:');
      for (final entry in _appKeys!.entries) {
        _logger.trace('  ${entry.key}: ${describeSecret(entry.value)}');
      }
      _logger.debug('Loaded provisioned devices:');
      for (final device in _provisionedDevices!) {
        _logger.debug('  UUID: ${device.uuid}, Unicast: ${device.unicastAddress}, Seq: ${device.sequenceNumber}');
      }
      _logger.debug(
        'Loaded provisioner unicast address: ${_provisionerUnicastAddress != null ? _provisionerUnicastAddress!.toByteString() : 'null'}',
      );
    } catch (e) {
      _logger.error('Error loading from preferences: $e');
      // Initialize empty caches if loading fails
      _deviceKeys ??= {};
      _appKeys ??= {};
      _provisionedDevices ??= [];
      _groups ??= [];
    }
  }

  /// Initialize or refresh the cache
  Future<void> _initializeCache({bool forceRefresh = false}) async {
    await _securityLock.synchronized(() async {
      if (!_cacheInitialized || forceRefresh) {
        _cacheInitialized = false;
        await _loadFromPreferences();
        await _loadIvState();
        _logger.debug('Loaded IV index: ${_ivState!.ivIndex?.toByteString('') ?? 'null'}');
        _logger.debug('Loaded last received sequence auth entries: ${_lastReceivedSeqAuth!.length}');
        _cacheInitialized = true;
      }
    });
  }

  Future<void> _loadIvState() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = prefs.getString(_ivStateKey);
    if (encoded != null) {
      final dynamic record = jsonDecode(encoded);
      if (record is! Map<String, dynamic> || record['version'] is! int || record['version'] != _ivStateVersion) {
        throw const FormatException('Invalid mesh IV state record');
      }
      for (final field in [
        'iv_index',
        'in_progress',
        'update_start',
        'normal_start',
        'last_recovery',
        'last_initiation',
        'phase_timing_exempt',
        'sequences',
        'received_seq_auth',
        'received_network_sequence',
      ]) {
        if (!record.containsKey(field)) {
          throw FormatException('Missing mesh IV state field: $field');
        }
      }
      final state = _decodeIvState(record);
      final sequences = _decodeCounters(record['sequences'], maximum: 0xFFFFFF);
      final received = _decodeCounters(record['received_seq_auth'], maximum: 0xFFFFFFFFFFFFFF);
      final networkSequences = _decodeCounters(record['received_network_sequence'], maximum: 0xFFFFFFFFFFFFFF);
      _validateSecurityHistory(state, sequences, received, networkSequences);
      _acceptIvState(state, sequences, received, networkSequences);
      await _removeLegacyIvState(prefs);
      return;
    }

    // Metadata loading may tolerate malformed unrelated records; security
    // migration must read the original epoch and counters strictly.
    final legacyIvText = prefs.getString(_ivIndexKey);
    final legacyIv = _decodeIvIndex(legacyIvText == null ? null : jsonDecode(legacyIvText));
    final legacyProgress = prefs.getString(_ivUpdateInProgressKey)?.toLowerCase();
    if (legacyProgress != null && legacyProgress != 'true' && legacyProgress != 'false') {
      throw const FormatException('Invalid legacy IV Update flag');
    }
    final legacyTimeText = prefs.getString(_ivUpdateStartTimeKey);
    final legacyTime = legacyTimeText == null ? null : int.parse(legacyTimeText);
    final legacyNodesText = prefs.getString(_provisionedDevicesKey);
    if (legacyNodesText != null) {
      final dynamic nodes = jsonDecode(legacyNodesText);
      if (nodes is! List) {
        throw const FormatException('Invalid legacy provisioned nodes');
      }
      _provisionedDevices = nodes
          .map((dynamic node) => ProvisionedMeshNode.fromJson(node as Map<String, dynamic>))
          .toList();
    }
    final state = IvUpdateState(
      isInProgress: legacyProgress == 'true',
      ivIndex: legacyIv,
      startTime: _decodeTime(legacyTime),
    );
    _validateIvState(state);
    final sequences = <int, int>{
      for (final node in _provisionedDevices!)
        if (node.unicastAddress != null && node.sequenceNumber != null) node.unicastAddress!: node.sequenceNumber!,
    };
    final legacyReceivedText = prefs.getString(_lastReceivedSeqAuthKey);
    final received = legacyReceivedText == null
        ? <int, int>{}
        : _decodeCounters(jsonDecode(legacyReceivedText), maximum: 0xFFFFFFFFFFFFFF);
    if (legacyIv == null && (received.isNotEmpty || sequences.values.any((value) => value > 0))) {
      throw const FormatException('Legacy sequence history has no IV Index');
    }
    if (legacyIv != null) {
      var transmitIv = _ivAsInt(legacyIv);
      if (state.isInProgress) {
        transmitIv--;
      }
      received.updateAll((_, value) => value <= 0xFFFFFF ? (transmitIv << 24) | value : value);
    }
    await _persistIvState(state, sequences, received, received);
    await _removeLegacyIvState(prefs);
  }

  Future<void> _removeLegacyIvState(SharedPreferences prefs) async {
    // Only call after accepting a valid journal or acknowledging its write.
    // remove() clears the preferences cache even on failure, so retry without
    // consulting that cache on the next load.
    for (final key in [_ivIndexKey, _ivUpdateInProgressKey, _ivUpdateStartTimeKey, _lastReceivedSeqAuthKey]) {
      try {
        if (!await prefs.remove(key)) {
          throw StateError('Legacy mesh IV state removal was not acknowledged for $key');
        }
      } catch (error, stackTrace) {
        _logger.warning('Failed to remove legacy mesh IV state key $key: $error');
        _logger.warning('Stack trace: $stackTrace');
      }
    }
  }

  IvUpdateState _decodeIvState(Map<String, dynamic> record) {
    final progress = record['in_progress'];
    if (progress is! bool || record['phase_timing_exempt'] is! bool) {
      throw const FormatException('Invalid IV Update flag');
    }
    final state = IvUpdateState(
      isInProgress: progress,
      ivIndex: _decodeIvIndex(record['iv_index']),
      startTime: _decodeTime(record['update_start']),
      normalStartTime: _decodeTime(record['normal_start']),
      lastRecoveryTime: _decodeTime(record['last_recovery']),
      lastInitiationTime: _decodeTime(record['last_initiation']),
      phaseTimingExempt: record['phase_timing_exempt'] == true,
    );
    _validateIvState(state);
    return state;
  }

  List<int>? _decodeIvIndex(dynamic value) {
    if (value == null) {
      return null;
    }
    if (value is! List || value.length != 4 || value.any((dynamic byte) => byte is! int || byte < 0 || byte > 255)) {
      throw const FormatException('Invalid IV Index');
    }
    return value.cast<int>();
  }

  DateTime? _decodeTime(dynamic value) {
    if (value == null) {
      return null;
    }
    if (value is! int || value < 0) {
      throw const FormatException('Invalid IV state timestamp');
    }
    return DateTime.fromMillisecondsSinceEpoch(value);
  }

  Map<int, int> _decodeCounters(dynamic value, {required int maximum}) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid mesh sequence map');
    }
    final result = <int, int>{};
    for (final entry in value.entries) {
      final address = int.tryParse(entry.key);
      final dynamic counter = entry.value;
      if (address == null || address < 1 || address > 0x7FFF || counter is! int || counter < 0 || counter > maximum) {
        throw const FormatException('Invalid mesh sequence counter');
      }
      result[address] = counter;
    }
    return result;
  }

  int _ivAsInt(List<int> bytes) => bytes.fold(0, (value, byte) => (value << 8) | byte);

  void _validateSecurityHistory(
    IvUpdateState state,
    Map<int, int> sequences,
    Map<int, int> received,
    Map<int, int> networkSequences,
  ) {
    if (state.ivIndex == null &&
        (sequences.values.any((value) => value > 0) || received.isNotEmpty || networkSequences.isNotEmpty)) {
      throw const FormatException('Mesh sequence history has no IV Index');
    }
  }

  void _validateIvState(IvUpdateState state) {
    _decodeIvIndex(state.ivIndex);
    for (final timestamp in [
      state.startTime,
      state.normalStartTime,
      state.lastRecoveryTime,
      state.lastInitiationTime,
    ]) {
      _decodeTime(timestamp?.millisecondsSinceEpoch);
    }
    if (state.isInProgress && (state.ivIndex == null || _ivAsInt(state.ivIndex!) == 0)) {
      throw const FormatException('Incomplete IV Update in Progress state');
    }
  }

  Future<void> _persistIvState(
    IvUpdateState state,
    Map<int, int> sequences,
    Map<int, int> received, [
    Map<int, int>? networkSequences,
  ]) async {
    _validateIvState(state);
    if (_ivState?.ivIndex != null && state.ivIndex == null) {
      throw StateError('An initialized IV Index cannot be cleared without resetting the network');
    }
    final record = <String, dynamic>{
      'version': _ivStateVersion,
      'iv_index': state.ivIndex,
      'in_progress': state.isInProgress,
      'update_start': state.startTime?.millisecondsSinceEpoch,
      'normal_start': state.normalStartTime?.millisecondsSinceEpoch,
      'last_recovery': state.lastRecoveryTime?.millisecondsSinceEpoch,
      'last_initiation': state.lastInitiationTime?.millisecondsSinceEpoch,
      'phase_timing_exempt': state.phaseTimingExempt,
      'sequences': sequences.map((key, value) => MapEntry(key.toString(), value)),
      'received_seq_auth': received.map((key, value) => MapEntry(key.toString(), value)),
      'received_network_sequence': (networkSequences ?? _networkFloors).map(
        (key, value) => MapEntry(key.toString(), value),
      ),
    };
    _decodeCounters(record['sequences'], maximum: 0xFFFFFF);
    _decodeCounters(record['received_seq_auth'], maximum: 0xFFFFFFFFFFFFFF);
    _decodeCounters(record['received_network_sequence'], maximum: 0xFFFFFFFFFFFFFF);
    _validateSecurityHistory(state, sequences, received, networkSequences ?? _networkFloors);
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setString(_ivStateKey, jsonEncode(record))) {
        throw StateError('Mesh IV state persistence was not acknowledged');
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
    _acceptIvState(state, sequences, received, networkSequences ?? _networkFloors);
    _pendingReceivedSeqAuth.removeWhere((key, value) => (_lastReceivedSeqAuth![key] ?? -1) >= value);
    _pendingReceivedNetworkSequences.removeWhere((key, value) => (_receivedNetworkSequences[key] ?? -1) >= value);
  }

  void _acceptIvState(
    IvUpdateState state,
    Map<int, int> sequences,
    Map<int, int> received,
    Map<int, int> networkSequences,
  ) {
    _ivState = state;
    _outgoingSequences = Map<int, int>.from(sequences);
    _lastReceivedSeqAuth = Map<int, int>.from(received);
    _receivedNetworkSequences = Map<int, int>.from(networkSequences);
    for (final node in _provisionedDevices!) {
      node.sequenceNumber = _outgoingSequences[node.unicastAddress] ?? 0;
    }
  }

  /// Returns an immutable snapshot of the acknowledged IV Update state.
  Future<IvUpdateState> getIvState() async {
    await _initializeCache();
    return _ivState!;
  }

  /// Persists IV state and any outgoing sequence reset in one acknowledged write.
  Future<void> storeIvState(
    IvUpdateState state, {
    bool resetSequenceNumbers = false,
    int? expectedNetworkGeneration,
  }) async {
    await _securityLock.synchronized(() async {
      await _initializeCache();
      _checkNetworkGeneration(expectedNetworkGeneration);
      _validateIvState(state);
      final previousTransmitIv = _transmitIv(_ivState!);
      final nextTransmitIv = _transmitIv(state);
      if (previousTransmitIv != null && (nextTransmitIv == null || nextTransmitIv < previousTransmitIv)) {
        throw StateError('The outgoing IV Index cannot move backwards');
      }
      if (resetSequenceNumbers &&
          _outgoingSequences.isNotEmpty &&
          (previousTransmitIv == null || nextTransmitIv == null || nextTransmitIv <= previousTransmitIv)) {
        throw StateError('Outgoing sequence numbers can only reset in a newer transmit epoch');
      }
      await _persistIvState(state, resetSequenceNumbers ? {} : _outgoingSequences, _sarFloors);
    });
  }

  void _checkNetworkGeneration(int? expected) {
    if (expected != null && expected != _networkGeneration) {
      throw StateError('The mesh network has been reset');
    }
  }

  int? _transmitIv(IvUpdateState state) {
    final bytes = state.ivIndex;
    if (bytes == null) {
      return null;
    }
    return _ivAsInt(bytes) - (state.isInProgress ? 1 : 0);
  }

  /// Force refresh all data from SharedPreferences
  Future<void> refresh() async {
    await _securityLock.synchronized(() async {
      // Reload must not replace the preferences cache while a security write
      // is awaiting acknowledgement, or its committed sequence could roll back.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await _initializeCache(forceRefresh: true);
    });
  }

  /// Get the device key for a specific device
  Future<List<int>?> getDeviceKey(List<int> dst) async {
    await _initializeCache();
    return _deviceKeys![dst.toByteString('')];
  }

  /// Store a device key
  Future<void> storeDeviceKey(List<int> dst, List<int> deviceKey) async {
    await _initializeCache();
    _deviceKeys![dst.toByteString('')] = deviceKey;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_deviceKeysKey, jsonEncode(_deviceKeys));
    } catch (e) {
      _logger.error('Error storing device key: $e');
      throw Exception('Failed to store device key: $e');
    }
  }

  /// Get the network key
  Future<List<int>?> getNetworkKey() async {
    await _initializeCache();
    return _networkKey;
  }

  /// Store the network key
  Future<void> storeNetworkKey(List<int> networkKey) async {
    await _initializeCache();
    _networkKey = networkKey;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_networkKeyKey, jsonEncode(networkKey));
    } catch (e) {
      _logger.error('Error storing network key: $e');
      throw Exception('Failed to store network key: $e');
    }
  }

  /// Get an app key by index
  Future<List<int>?> getAppKey(int index) async {
    await _initializeCache();
    return _appKeys![index];
  }

  /// Store an app key
  Future<void> storeAppKey(int index, List<int> appKey) async {
    await _initializeCache();
    _appKeys![index] = appKey;

    try {
      final prefs = await SharedPreferences.getInstance();
      // Convert the map to a JSON-friendly format by converting integer keys to strings
      final jsonMap = _appKeys!.map((key, value) => MapEntry(key.toString(), value));
      await prefs.setString(_appKeysKey, jsonEncode(jsonMap));
    } catch (e) {
      _logger.error('Error storing app key: $e');
      throw Exception('Failed to store app key: $e');
    }
  }

  /// Store a provisioned device
  Future<void> storeProvisionedDevice(ProvisionedMeshNode node) async {
    if (node.uuid == null) {
      throw Exception('Cannot store device with null UUID');
    }
    _logger.debug('Storing provisioned device: ${node.uuid}');

    await _initializeCache();

    // The security record owns allocations, including an empty map after an epoch reset.
    node.sequenceNumber = _outgoingSequences[node.unicastAddress] ?? 0;

    // Find and update existing device or add new one
    final existingIndex = _provisionedDevices!.indexWhere((device) => device.uuid == node.uuid);
    if (existingIndex != -1) {
      _provisionedDevices![existingIndex] = node;
    } else {
      _provisionedDevices!.add(node);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_provisionedDevicesKey, jsonEncode(_provisionedDevices!.map((n) => n.toJson()).toList()));
      _logger.info('Stored provisioned device: ${_provisionedDevices!.length}');
    } catch (e) {
      _logger.error('Error storing provisioned device: $e');
      throw Exception('Failed to store provisioned device: $e');
    }
  }

  /// Get all provisioned devices
  Future<List<ProvisionedMeshNode>> getProvisionedDevices() async {
    await _initializeCache();
    try {
      return List<ProvisionedMeshNode>.from(_provisionedDevices!);
    } catch (e) {
      _logger.error('Error getting provisioned devices: $e');
      return [];
    }
  }

  /// Remove a specific device and its associated keys
  Future<void> removeDevice(ProvisionedMeshNode node) async {
    if (node.uuid == null) {
      throw Exception('Cannot remove device with null UUID');
    }

    await _initializeCache();
    await _excludeUnicastAddresses(
      {if (node.unicastAddress != null) node.unicastAddress!, ...?node.elements?.keys}.toList(),
    );

    // Remove from provisioned devices list
    _provisionedDevices!.removeWhere((device) => device.uuid == node.uuid);
    // Remove associated device key
    if (node.unicastAddress != null) {
      _deviceKeys!.remove(node.unicastAddress?.toByteString(4));
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      // Update provisioned devices
      await prefs.setString(_provisionedDevicesKey, jsonEncode(_provisionedDevices!.map((n) => n.toJson()).toList()));

      // Update device keys
      await prefs.setString(_deviceKeysKey, jsonEncode(_deviceKeys));
    } catch (e) {
      _logger.error('Error removing device from storage: $e');
      throw Exception('Failed to remove device from storage: $e');
    }
    // Replay floors stay: removing them could accept repeated messages from the removed node.
  }

  /// Returns the last allocated outgoing SEQ, or null before the first allocation.
  Future<int?> getNodeSequenceNumber(int unicastAddress) async {
    await _initializeCache();
    return _outgoingSequences[unicastAddress];
  }

  /// Persists an outgoing SEQ before it can be used in a nonce.
  Future<void> storeNodeSequenceNumber(int unicastAddress, int sequenceNumber, {int? expectedNetworkGeneration}) async {
    await _securityLock.synchronized(() async {
      await _initializeCache();
      _checkNetworkGeneration(expectedNetworkGeneration);
      if (unicastAddress < 1 || unicastAddress > 0x7FFF || sequenceNumber < 0 || sequenceNumber > 0xFFFFFF) {
        throw ArgumentError('Invalid outgoing mesh sequence number');
      }
      if (!_provisionedDevices!.any((node) => node.unicastAddress == unicastAddress)) {
        throw StateError('Node with address $unicastAddress not found');
      }
      final previous = _outgoingSequences[unicastAddress];
      if (previous != null && sequenceNumber < previous) {
        throw StateError('Outgoing sequence numbers cannot move backwards within an IV epoch');
      }
      final sequences = Map<int, int>.from(_outgoingSequences)..[unicastAddress] = sequenceNumber;
      await _persistIvState(_ivState!, sequences, _sarFloors);
    });
  }

  Map<int, int> get _sarFloors => _mergeFloors(_lastReceivedSeqAuth!, _pendingReceivedSeqAuth);
  Map<int, int> get _networkFloors => _mergeFloors(_receivedNetworkSequences, _pendingReceivedNetworkSequences);

  Map<int, int> _mergeFloors(Map<int, int> stored, Map<int, int> pending) {
    final result = Map<int, int>.from(stored);
    for (final entry in pending.entries) {
      if (entry.value > (result[entry.key] ?? -1)) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  /// Gets the full IV Index and SeqAuth replay floor for a source.
  Future<int?> getLastReceivedSeqAuth(int sourceAddress) async {
    await _initializeCache();
    return _sarFloors[sourceAddress];
  }

  /// Advances the shared replay floor and retries any earlier failed persistence.
  Future<void> storeLastReceivedSeqAuth(int sourceAddress, int seqAuth) async {
    await _securityLock.synchronized(() async {
      await _initializeCache();
      _validateReceivedSequence(sourceAddress, seqAuth);
      if (seqAuth > (_sarFloors[sourceAddress] ?? -1)) {
        _pendingReceivedSeqAuth[sourceAddress] = seqAuth;
      }
      await _persistIvState(_ivState!, _outgoingSequences, _sarFloors);
    });
  }

  /// Claims a completed segmented message once across all proxies using this storage.
  Future<bool> claimReceivedSeqAuth(int sourceAddress, int fullSeqAuth, {int? networkSequence}) async {
    return await _claimReceivedSequence(sourceAddress, fullSeqAuth, segmented: true, networkSequence: networkSequence);
  }

  /// Claims an unsegmented network message once across all proxies using this storage.
  Future<bool> claimReceivedNetworkSequence(int sourceAddress, int ivSeq) async {
    return await _claimReceivedSequence(sourceAddress, ivSeq, segmented: false);
  }

  Future<bool> _claimReceivedSequence(
    int sourceAddress,
    int sequence, {
    required bool segmented,
    int? networkSequence,
  }) async {
    return await _securityLock.synchronized(() async {
      await _initializeCache();
      _validateReceivedSequence(sourceAddress, sequence);
      final networkValue = networkSequence ?? sequence;
      _validateReceivedSequence(sourceAddress, networkValue);
      if (segmented && ((networkValue >> 24) != (sequence >> 24) || networkValue < sequence)) {
        throw ArgumentError('The network sequence must belong to the same segmented message epoch');
      }
      final floors = segmented ? _sarFloors : _networkFloors;
      final pending = segmented ? _pendingReceivedSeqAuth : _pendingReceivedNetworkSequences;
      final networkFloor = _networkFloors[sourceAddress];
      final accepted =
          sequence > (floors[sourceAddress] ?? -1) &&
          (!segmented || networkFloor == null || (sequence >> 24) >= (networkFloor >> 24));
      if (accepted) {
        pending[sourceAddress] = sequence;
        if (segmented && networkValue > (_networkFloors[sourceAddress] ?? -1)) {
          _pendingReceivedNetworkSequences[sourceAddress] = networkValue;
        }
      }
      if (!accepted && _pendingReceivedSeqAuth.isEmpty && _pendingReceivedNetworkSequences.isEmpty) {
        return false;
      }
      try {
        await _persistIvState(_ivState!, _outgoingSequences, _sarFloors);
      } catch (error, stackTrace) {
        // Delivery remains protected in memory; subsequent packets retry the durable floor.
        _logger.error('Failed to persist received replay floor: $error');
        _logger.error('Stack trace: $stackTrace');
      }
      return accepted;
    });
  }

  void _validateReceivedSequence(int sourceAddress, int sequence) {
    if (sourceAddress < 1 || sourceAddress > 0x7FFF || sequence < 0 || sequence > 0xFFFFFFFFFFFFFF) {
      throw ArgumentError('Invalid received mesh sequence number');
    }
  }

  /// Deletes both replay floors for an intentionally reset or removed source.
  Future<void> deleteLastReceivedSeqAuth(int sourceAddress) async {
    await _securityLock.synchronized(() async {
      await _initializeCache();
      final received = _sarFloors..remove(sourceAddress);
      final networkSequences = _networkFloors..remove(sourceAddress);
      await _persistIvState(_ivState!, _outgoingSequences, received, networkSequences);
      _pendingReceivedSeqAuth.remove(sourceAddress);
      _pendingReceivedNetworkSequences.remove(sourceAddress);
    });
  }

  /// Resets a source's SAR floor within its receive epoch without lowering the network floor.
  ///
  /// The epoch comparison and reset share one write so another proxy cannot
  /// advance the source between the check and the reset.
  Future<bool> resetReceivedSource(int sourceAddress, int fullSeqAuth) async {
    return await _securityLock.synchronized(() async {
      await _initializeCache();
      _validateReceivedSequence(sourceAddress, fullSeqAuth);
      final sar = _sarFloors;
      final network = _networkFloors;
      for (final floor in [sar[sourceAddress], network[sourceAddress]]) {
        if (floor != null && (floor >> 24) > (fullSeqAuth >> 24)) {
          return false;
        }
      }
      sar[sourceAddress] = fullSeqAuth;
      if (fullSeqAuth > (network[sourceAddress] ?? -1)) {
        network[sourceAddress] = fullSeqAuth;
      }
      await _persistIvState(_ivState!, _outgoingSequences, sar, network);
      _pendingReceivedSeqAuth.remove(sourceAddress);
      _pendingReceivedNetworkSequences.remove(sourceAddress);
      return true;
    });
  }

  /// Returns the current network IV Index.
  Future<List<int>?> getIvIndex() async {
    return (await getIvState()).ivIndex;
  }

  /// Persists the current network IV Index without changing its procedure phase.
  Future<void> storeIvIndex(List<int> ivIndex) async {
    await _securityLock.synchronized(() async {
      final current = await getIvState();
      await storeIvState(
        IvUpdateState(
          isInProgress: current.isInProgress,
          ivIndex: ivIndex.isEmpty ? null : ivIndex,
          startTime: current.startTime,
          normalStartTime: current.normalStartTime,
          lastRecoveryTime: current.lastRecoveryTime,
          lastInitiationTime: current.lastInitiationTime,
          phaseTimingExempt: current.phaseTimingExempt,
        ),
      );
    });
  }

  /// Returns the unicast address of the local provisioner, or `null` if none has been stored.
  Future<int?> getProvisionerUnicastAddress() async {
    await _initializeCache();
    return _provisionerUnicastAddress;
  }

  /// Stores [unicastAddress] as the unicast address of the local provisioner.
  Future<void> storeProvisionerUnicastAddress(int unicastAddress) async {
    await _initializeCache();
    _provisionerUnicastAddress = unicastAddress;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_provisionerUnicastAddressKey, unicastAddress.toString());
    } catch (e) {
      _logger.error('Error storing provisioner unicast address: $e');
      throw Exception('Failed to store provisioner unicast address: $e');
    }
  }

  /// Returns whether IV Update is in progress.
  Future<bool> getIvUpdateInProgress() async {
    return (await getIvState()).isInProgress;
  }

  /// Persists the IV Update phase, preserving all other state.
  Future<void> storeIvUpdateInProgress(bool inProgress) async {
    await _securityLock.synchronized(() async {
      final current = await getIvState();
      await storeIvState(
        IvUpdateState(
          isInProgress: inProgress,
          ivIndex: current.ivIndex,
          startTime: current.startTime,
          normalStartTime: current.normalStartTime,
          lastRecoveryTime: current.lastRecoveryTime,
          lastInitiationTime: current.lastInitiationTime,
          phaseTimingExempt: current.phaseTimingExempt,
        ),
      );
    });
  }

  /// Returns the IV Update start time in milliseconds since epoch.
  Future<int?> getIvUpdateStartTime() async {
    return (await getIvState()).startTime?.millisecondsSinceEpoch;
  }

  /// Persists the IV Update start time.
  Future<void> storeIvUpdateStartTime(int timestamp) async {
    await _storeIvUpdateStartTime(DateTime.fromMillisecondsSinceEpoch(timestamp));
  }

  /// Clears the IV Update start time.
  Future<void> clearIvUpdateStartTime() async {
    await _storeIvUpdateStartTime(null);
  }

  Future<void> _storeIvUpdateStartTime(DateTime? startTime) async {
    await _securityLock.synchronized(() async {
      final current = await getIvState();
      await storeIvState(
        IvUpdateState(
          isInProgress: current.isInProgress,
          ivIndex: current.ivIndex,
          startTime: startTime,
          normalStartTime: current.normalStartTime,
          lastRecoveryTime: current.lastRecoveryTime,
          lastInitiationTime: current.lastInitiationTime,
          phaseTimingExempt: current.phaseTimingExempt,
        ),
      );
    });
  }

  /// Get all stored mesh groups.
  Future<List<MeshGroup>> getGroups() async {
    await _initializeCache();
    return List<MeshGroup>.from(_groups!);
  }

  /// Store or update a mesh group (matched by address).
  Future<void> storeGroup(MeshGroup group) async {
    await _initializeCache();
    _groups!.removeWhere((g) => g.address == group.address);
    _groups!.add(group);
    await _persistGroups();
  }

  /// Remove a mesh group by address.
  Future<void> removeGroup(int address) async {
    await _initializeCache();
    _groups!.removeWhere((g) => g.address == address);
    await _persistGroups();
  }

  Future<void> _persistGroups() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_groupsKey, jsonEncode(_groups!.map((g) => g.toJson()).toList()));
    } catch (e) {
      _logger.error('Error persisting groups: $e');
      throw Exception('Failed to persist groups: $e');
    }
  }

  /// Clears stored network keys, metadata, IV state and sequence allocations.
  Future<void> clear() async {
    await _securityLock.synchronized(() async {
      final prefs = await SharedPreferences.getInstance();
      try {
        // Remove legacy inputs before the authoritative record to prevent remigration after a partial reset.
        for (final key in [
          _networkKeyKey,
          _deviceKeysKey,
          _appKeysKey,
          _provisionedDevicesKey,
          _lastReceivedSeqAuthKey,
          _ivIndexKey,
          _provisionerUnicastAddressKey,
          _ivUpdateInProgressKey,
          _ivUpdateStartTimeKey,
          _groupsKey,
          _ivStateKey,
          _unicastExclusionsKey,
        ]) {
          if (!await prefs.remove(key)) {
            throw StateError('Mesh storage removal was not acknowledged for $key');
          }
        }
      } catch (error, stackTrace) {
        await prefs.reload();
        _logger.error('Failed to clear mesh storage: $error');
        _logger.error('Stack trace: $stackTrace');
        rethrow;
      }

      _networkKey = null;
      _deviceKeys = null;
      _appKeys = null;
      _provisionedDevices = null;
      _lastReceivedSeqAuth = null;
      _groups = null;
      _provisionerUnicastAddress = null;
      _ivState = null;
      _outgoingSequences.clear();
      _receivedNetworkSequences.clear();
      _pendingReceivedSeqAuth.clear();
      _pendingReceivedNetworkSequences.clear();
      _cacheInitialized = false;
      _networkGeneration++;
    });
  }
}
