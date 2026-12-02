import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:dartx/dartx.dart';

/// In-memory implementation of [MeshStorage] for tests.
///
/// Acknowledges all writes without applying replay policy and keeps keys, nodes and groups in memory. [clear] and
/// [removeDevice] still run the real [MeshStorage] logic so address reservations behave as in production.
class MockMeshStorage extends MeshStorage {
  final Map<int, int> _mockLastReceivedSeqAuth = {};
  final Map<int, int> _mockSequenceNumber = {};
  int _mockProvisionerUnicastAddress = 0x0001;
  @override
  int networkGeneration = 0;

  /// IV Index of the test network, big-endian. A test sets it to start from another index.
  List<int>? ivIndex = [0x00, 0x00, 0x01, 0x00];

  /// Whether the stored state is the IV Update In Progress phase.
  bool ivUpdateInProgress = false;

  /// Start of the current IV Update phase in milliseconds since the epoch, `null` when none was recorded.
  int? ivUpdateStartTime;

  /// Seeds an example AppKey and NetworkKey.
  void setKeys() {
    appKeys = [
      List<int>.generate(16, (index) => index), // Example AppKey
    ];
    networkKey = List<int>.generate(16, (index) => index + 32); // Example NetworkKey
  }

  @override
  Future<void> clear() async {
    await super.clear();
    networkGeneration++;
    _mockLastReceivedSeqAuth.clear();
    _mockSequenceNumber.clear();
    _ivState = null;

    ivIndex = [0x00, 0x00, 0x01, 0x00];
    ivUpdateInProgress = false;
    ivUpdateStartTime = null;
    appKeys = [];
    deviceKeys = {};
    networkKey = [];
    _provisionedDevices.clear();
    _mockProvisionerUnicastAddress = 0x0001;
  }

  IvUpdateState? _ivState;

  @override
  Future<IvUpdateState> getIvState() async {
    final stored = _ivState;
    return IvUpdateState(
      isInProgress: ivUpdateInProgress,
      ivIndex: ivIndex,
      startTime: ivUpdateStartTime == null ? null : DateTime.fromMillisecondsSinceEpoch(ivUpdateStartTime!),
      normalStartTime: stored?.normalStartTime,
      lastRecoveryTime: stored?.lastRecoveryTime,
      lastInitiationTime: stored?.lastInitiationTime,
      phaseTimingExempt: stored?.phaseTimingExempt ?? false,
    );
  }

  @override
  Future<void> storeIvState(
    IvUpdateState state, {
    bool resetSequenceNumbers = false,
    int? expectedNetworkGeneration,
  }) async {
    _ivState = state;
    ivIndex = state.ivIndex?.toList();
    ivUpdateInProgress = state.isInProgress;
    ivUpdateStartTime = state.startTime?.millisecondsSinceEpoch;
    if (resetSequenceNumbers) {
      _mockSequenceNumber.clear();
    }
  }

  // This data fake acknowledges writes; replay policy is tested with real MeshStorage.
  @override
  Future<bool> claimReceivedSeqAuth(int sourceAddress, int fullSeqAuth, {int? networkSequence}) async {
    _mockLastReceivedSeqAuth[sourceAddress] = fullSeqAuth;
    return true;
  }

  @override
  Future<bool> claimReceivedNetworkSequence(int sourceAddress, int ivSeq) async {
    return true;
  }

  @override
  Future<bool> resetReceivedSource(int sourceAddress, int fullSeqAuth) async {
    _mockLastReceivedSeqAuth[sourceAddress] = fullSeqAuth;
    return true;
  }

  @override
  Future<void> refresh() async {
    // In mock implementation, refresh just ensures all data is loaded
    // No actual refresh needed since we're using in-memory storage
  }

  @override
  Future<int?> getProvisionerUnicastAddress() async {
    return _mockProvisionerUnicastAddress;
  }

  @override
  Future<void> storeProvisionerUnicastAddress(int unicastAddress) async {
    _mockProvisionerUnicastAddress = unicastAddress;
  }

  @override
  Future<int?> getNodeSequenceNumber(int unicastAddress) async {
    return _mockSequenceNumber.entries.firstOrNullWhere((e) => e.key == unicastAddress)?.value;
  }

  @override
  Future<void> storeNodeSequenceNumber(int unicastAddress, int sequenceNumber, {int? expectedNetworkGeneration}) async {
    _mockSequenceNumber[unicastAddress] = sequenceNumber;
  }

  @override
  Future<int?> getLastReceivedSeqAuth(int sourceAddress) async {
    return _mockLastReceivedSeqAuth[sourceAddress];
  }

  @override
  Future<void> storeLastReceivedSeqAuth(int sourceAddress, int seqAuth) async {
    _mockLastReceivedSeqAuth[sourceAddress] = seqAuth;
  }

  @override
  Future<List<int>?> getIvIndex() async {
    return ivIndex;
  }

  @override
  Future<void> storeIvIndex(List<int> ivIndex) async {
    this.ivIndex = ivIndex;
  }

  @override
  Future<bool> getIvUpdateInProgress() async {
    return ivUpdateInProgress;
  }

  @override
  Future<void> storeIvUpdateInProgress(bool inProgress) async {
    ivUpdateInProgress = inProgress;
  }

  @override
  Future<int?> getIvUpdateStartTime() async {
    return ivUpdateStartTime;
  }

  @override
  Future<void> storeIvUpdateStartTime(int timestamp) async {
    ivUpdateStartTime = timestamp;
  }

  @override
  Future<void> clearIvUpdateStartTime() async {
    ivUpdateStartTime = null;
  }

  /// The stored AppKeys by AppKey index, an empty list marks an index without a key.
  List<List<int>> appKeys = [];
  @override
  Future<List<int>?> getAppKey(int index) async {
    if (index >= appKeys.length) return null;
    return appKeys[index];
  }

  @override
  Future<void> storeAppKey(int index, List<int> appKey) async {
    while (appKeys.length <= index) {
      appKeys.add([]);
    }
    appKeys[index] = appKey;
  }

  /// The stored device keys by the unicast address of their node as a hex string without separators.
  Map<String, List<int>> deviceKeys = {};
  @override
  Future<List<int>?> getDeviceKey(List<int> dst) async {
    return deviceKeys[dst.toByteString('')];
  }

  @override
  Future<void> storeDeviceKey(List<int> dst, List<int> deviceKey) async {
    deviceKeys[dst.toByteString('')] = deviceKey;
  }

  /// The stored NetworkKey, empty until a test sets one or calls [setKeys].
  List<int> networkKey = [];
  @override
  Future<List<int>?> getNetworkKey() async {
    return networkKey;
  }

  @override
  Future<void> storeNetworkKey(List<int> networkKey) async {
    this.networkKey = networkKey;
  }

  final Map<String, ProvisionedMeshNode> _provisionedDevices = {};

  @override
  Future<List<ProvisionedMeshNode>> getProvisionedDevices() async {
    return _provisionedDevices.values.toList();
  }

  @override
  Future<void> storeProvisionedDevice(ProvisionedMeshNode node) async {
    if (node.uuid == null) {
      throw Exception('Cannot store device with null UUID');
    }
    _provisionedDevices[node.uuid!] = node;
  }

  @override
  Future<void> removeDevice(ProvisionedMeshNode node) async {
    await super.removeDevice(node);
    if (node.uuid == null) {
      throw Exception('Cannot remove device with null UUID');
    }
    _provisionedDevices.remove(node.uuid);
  }

  final List<MeshGroup> _groups = [];

  @override
  Future<List<MeshGroup>> getGroups() async => List<MeshGroup>.from(_groups);

  @override
  Future<void> storeGroup(MeshGroup group) async {
    _groups.removeWhere((g) => g.address == group.address);
    _groups.add(group);
  }

  @override
  Future<void> removeGroup(int address) async {
    _groups.removeWhere((g) => g.address == address);
  }

  @override
  Future<void> deleteLastReceivedSeqAuth(int sourceAddress) async {
    _mockLastReceivedSeqAuth.remove(sourceAddress);
  }
}
