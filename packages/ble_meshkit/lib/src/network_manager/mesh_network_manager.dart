import 'package:ble_meshkit/src/beacon/iv_update_state.dart';
import 'package:ble_meshkit/src/crypto/ecdh_helper.dart';
import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/network_manager/mesh_group.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/network_manager/unprovisioned_mesh_node.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_capabilities.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_logger.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_manager_custom.dart';
import 'package:ble_meshkit/src/provisioning/provisioning_method.dart';
import 'package:ble_meshkit/src/provisioning/shared.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager.dart';
import 'package:ble_meshkit/src/proxy/proxy_connection_manager_custom.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';
import 'package:clock/clock.dart';
import 'package:dartx/dartx.dart';
import 'package:flutter/foundation.dart';

/// Manages the BLE Mesh network configuration and device management
class MeshNetworkManager {
  /// Constructor to load provisioned devices
  MeshNetworkManager() {
    _networkContext = MeshNetworkContext(storage: _storage);
    _loadProvisionedDevices();
    _loadGroups();
  }

  // Mesh Protocol 1.1 section 3.9.4 starts a new network at IV Index zero.
  static const _initialIvIndex = [0, 0, 0, 0];

  final MeshStorage _storage = MeshStorage();
  late MeshNetworkContext _networkContext;
  final _logger = meshLogger.child(name: 'MeshNetworkManager');
  ProvisioningManager? _provisioningManager;

  // Public notifiers for provisioning state
  final ValueNotifier<ProvisioningStep?> _provisioningStep = ValueNotifier(null);

  /// Current step of a running provisioning; `null` while none is running.
  ValueListenable<ProvisioningStep?> get provisioningStep => _provisioningStep;

  final ValueNotifier<ProvisioningCapabilities?> _provisioningCapabilities = ValueNotifier(null);

  /// Capabilities reported by the device that is being provisioned; `null` until they are received.
  ValueListenable<ProvisioningCapabilities?> get provisioningCapabilities => _provisioningCapabilities;

  // Add ValueNotifier for provisioned devices
  final ValueNotifier<List<ProvisionedMeshNode>> _provisionedDevices = ValueNotifier([]);

  /// Nodes that have been provisioned, as loaded from storage.
  ValueListenable<List<ProvisionedMeshNode>> get provisionedDevices => _provisionedDevices;

  final ValueNotifier<List<MeshGroup>> _groups = ValueNotifier([]);

  /// Groups of the network, as loaded from storage.
  ValueListenable<List<MeshGroup>> get groups => _groups;

  /// Initialize the network manager
  Future<void> initialize() async {
    try {
      await _initializeStorage();
      if (_networkContext.isDisposed) {
        _networkContext = MeshNetworkContext(storage: _storage);
      }
    } catch (_) {
      _networkContext.dispose();
      rethrow;
    }
  }

  Future<void> _initializeStorage() async {
    // Load existing storage
    await _storage.refresh();

    // Only generate new keys if they don't exist
    final existingNetworkKey = await _storage.getNetworkKey();
    if (existingNetworkKey == null) {
      // Generate network key using the new function
      final networkKey = ECDHHelper.generateNetworkKey();
      await _storage.storeNetworkKey(networkKey);

      // Generate app key using the new function
      final appKeyResult = ECDHHelper.generateAppKey();
      await _storage.storeAppKey(0, appKeyResult.appKey);
    }

    // Initialize the IV procedure once for a newly created network.
    if ((await _storage.getIvState()).ivIndex == null) {
      await _storage.storeIvState(
        IvUpdateState(isInProgress: false, ivIndex: _initialIvIndex, normalStartTime: clock.now()),
      );
    }

    // Ensure provisioner address and node exist
    var provisionerAddress = await _storage.getProvisionerUnicastAddress();
    if (provisionerAddress == null) {
      provisionerAddress = 0x0001;
      await _storage.storeProvisionerUnicastAddress(provisionerAddress);
    }

    // Ensure a provisioner node exists to hold the sequence number for SRC
    final devices = await _storage.getProvisionedDevices();
    final hasProvisionerNode = devices.any((n) => n.unicastAddress == provisionerAddress);
    if (!hasProvisionerNode) {
      await _storage.storeProvisionedDevice(
        ProvisionedMeshNode(
          nodeName: 'Provisioner',
          uuid: 'provisioner',
          unicastAddress: provisionerAddress,
          sequenceNumber: 0,
        ),
      );
      await _storage.storeNodeSequenceNumber(provisionerAddress, 0);
    }

    // Load stored provisioned devices and groups
    await _loadProvisionedDevices();
    await _loadGroups();
  }

  /// Load stored provisioned devices into the ValueNotifier
  Future<void> _loadProvisionedDevices() async {
    final devices = await _storage.getProvisionedDevices();
    _provisionedDevices.value = devices;
  }

  Future<void> _loadGroups() async {
    _groups.value = await _storage.getGroups();
  }

  void _onProvisioningStepChanged() {
    _provisioningStep.value = _provisioningManager?.currentStep;
  }

  void _onProvisioningCapabilitiesChanged() {
    _provisioningCapabilities.value = _provisioningManager?.capabilitiesNotifier.value;
  }

  /// Clean up the provisioning manager and its listeners
  void cleanupProvisioningManager() {
    if (_provisioningManager != null) {
      _provisioningManager?.currentStepNotifier.removeListener(_onProvisioningStepChanged);
      _provisioningManager?.capabilitiesNotifier.removeListener(_onProvisioningCapabilitiesChanged);
      _provisioningManager = null;

      // Update the notifiers
      _provisioningStep.value = null;
      // Keep the capabilities for a moment after cleanup
      _provisioningCapabilities.value = null;
    }
  }

  /// Check if a device is already provisioned
  bool isDeviceProvisioned(String deviceId) {
    return _provisionedDevices.value.any((node) => node.uuid == deviceId);
  }

  /// Get a provisioned node by device ID
  ProvisionedMeshNode? getProvisionedNode(String deviceId) {
    try {
      return _provisionedDevices.value.firstWhere((node) => node.uuid == deviceId);
    } catch (e) {
      return null;
    }
  }

  /// Get the network key
  Future<List<int>?> getNetworkKey() async {
    return await _storage.getNetworkKey();
  }

  /// Get the app key for a given index
  Future<List<int>?> getAppKey(int index) async {
    return await _storage.getAppKey(index);
  }

  /// Get the storage instance
  MeshStorage getStorage() => _storage;

  /// Shared network lifetime used by all proxies.
  ///
  /// Reset closes the old context before clearing storage and replaces it only
  /// after the new network has initialized successfully.
  MeshNetworkContext get networkContext => _networkContext;

  /// Clear all mesh storage data and reset the network
  Future<void> _clearStorage() async {
    try {
      _logger.info('Clearing all mesh storage data...');

      _networkContext.dispose();
      // Clear storage
      await _storage.clear();

      // Reset provisioned devices list
      _provisionedDevices.value = [];

      // Reinitialize with new keys
      await initialize();

      _logger.info('Mesh storage data cleared successfully');
    } catch (e) {
      _logger.error('Error clearing mesh storage data: $e');
      rethrow;
    }
  }

  /// Convert an unprovisioned node to a provisioned node and store it
  Future<void> _storeProvisionedNode(UnprovisionedMeshNode node) async {
    _logger.debug('Converting unprovisioned node to provisioned node');

    if (!node.isProvisioned) {
      throw Exception('Node is not provisioned');
    }

    // Create provisioned node from unprovisioned node
    final provisionedNode = ProvisionedMeshNode.fromUnprovisionedNode(node: node);

    _logger.debug('Storing provisioned device: $provisionedNode');
    await _storage.storeProvisionedDevice(provisionedNode);

    // Reload provisioned devices to update the ValueNotifier
    await _loadProvisionedDevices();
  }

  /// Provisions a device over a bearer that sends and receives through [callback].
  ///
  /// [selectMethod] chooses the OOB authentication and public key source once the device's capabilities are known.
  /// Without it the device is provisioned with No OOB authentication.
  Future<void> provisionDevice({
    required String deviceId,
    String deviceName = '',
    required ProvisioningConfig config,
    required ProvisioningManagerCallback callback,
    ProvisioningMethodSelector? selectMethod,
  }) async {
    await provisionDeviceWith(
      deviceId: deviceId,
      deviceName: deviceName,
      config: config,
      createProvisioningManager: (config) async {
        return ProvisioningManagerCustom(
          deviceUuid: deviceId,
          config: config,
          callback: callback,
          selectMethod: selectMethod,
        );
      },
    );
  }

  /// Start the provisioning process for a device
  /// The device also is stored here
  ///
  /// [createProvisioningManager] brings up the bearer and returns the manager that
  /// provisions over it. It receives the config completed with the network's IV state.
  Future<void> provisionDeviceWith({
    required String deviceId,
    String deviceName = '',
    required ProvisioningConfig config,
    required Future<ProvisioningManager> Function(ProvisioningConfig config) createProvisioningManager,
  }) async {
    final context = _networkContext;
    final generation = _storage.networkGeneration;

    _logger.info('Starting provisioning for device: $deviceName');

    // Check if device is already provisioned
    if (isDeviceProvisioned(deviceId)) {
      throw Exception('Device is already provisioned');
    }

    Exception? error;

    final networkKey = await getNetworkKey();
    if (networkKey == null) {
      throw Exception('Network key not found');
    }

    List<int>? ivIndex = await _storage.getIvIndex();
    if (ivIndex == null || ivIndex.isEmpty) {
      ivIndex = _initialIvIndex;
      await _storage.storeIvState(
        IvUpdateState(isInProgress: false, ivIndex: ivIndex, normalStartTime: clock.now()),
        expectedNetworkGeneration: generation,
      );
    }

    final updatedConfig = ProvisioningConfig(
      networkKey: config.networkKey,
      unicastAddress: config.unicastAddress,
      ivIndex: ivIndex,
      mtu: config.mtu,
      getIvState: context.ivUpdateManager.getState,
      reserveAddresses: (count) async {
        if (context.isDisposed) {
          throw StateError('Cannot reserve addresses for a retired mesh network');
        }
        await _storage.reserveUnicastAddresses(
          address: HexUtils.int16fromBytes(config.unicastAddress),
          elementCount: count,
          expectedNetworkGeneration: generation,
        );
      },
    );

    try {
      // Create provisioning manager and start provisioning
      _provisioningManager = await createProvisioningManager(updatedConfig);

      // Set up listeners for state and capabilities
      _provisioningManager!.currentStepNotifier.addListener(_onProvisioningStepChanged);
      _provisioningManager!.capabilitiesNotifier.addListener(_onProvisioningCapabilitiesChanged);

      await _provisioningManager!.startProvisioning();

      // Get the unprovisioned node from the provisioning manager
      final unprovisionedNode = _provisioningManager!.getNode();

      // Carry over the BLE advertisement name so it shows in the provisioned node list.
      if (deviceName.isNotEmpty) {
        unprovisionedNode.nodeName = deviceName;
      }

      // Store the provisioned node
      await _storeProvisionedNode(unprovisionedNode);

      // Generate and store device key after successful provisioning
      final deviceKeyInfo = _provisioningManager!.getProvisionedDeviceKey();
      final deviceKey = deviceKeyInfo.deviceKey;
      final dst = deviceKeyInfo.dst;

      _logger.trace('Generated device key for device ${dst.toByteString()}: ${describeSecret(deviceKey)}');

      // Store the device key in persistent storage
      await _storage.storeDeviceKey(dst, deviceKey);
    } catch (e) {
      if (e is Exception) {
        error = e;
      } else {
        error = Exception('Provisioning failed with error: $e');
      }
    } finally {
      _provisioningManager?.currentStepNotifier.removeListener(_onProvisioningStepChanged);
      _provisioningManager?.capabilitiesNotifier.removeListener(_onProvisioningCapabilitiesChanged);
    }

    if (error != null) {
      throw error;
    }
  }

  /// Connects to a proxy over a bearer that sends and receives through [callback].
  ///
  /// [mtu] is the largest Proxy PDU the bearer carries in one write.
  Future<ProxyConnectionManager> connectToProxy(
    ProxyConnectionManagerCallback callback, {
    required int mtu,
    Duration? ackTimeout,
    Duration? minPduSendInterval,
  }) async {
    return await connectToProxyWith(
      (networkContext) => ProxyConnectionManagerCustom(
        callback: callback,
        networkContext: networkContext,
        mtu: mtu,
        ackTimeout: ackTimeout,
        minPduSendInterval: minPduSendInterval,
      ),
    );
  }

  /// Connect to an already provisioned device via proxy protocol
  ///
  /// [createProxyManager] returns the manager for the bearer to connect over.
  Future<ProxyConnectionManager> connectToProxyWith(
    ProxyConnectionManager Function(MeshNetworkContext networkContext) createProxyManager,
  ) async {
    // Get the network key and app key
    final networkKey = await getNetworkKey();
    final appKey = await getAppKey(0); // Get the primary app key (index 0)
    final ivIndex = await _storage.getIvIndex(); // Get stored IV index

    if (networkKey == null) {
      throw Exception('Network key not found');
    }

    if (appKey == null) {
      throw Exception('App key not found');
    }

    if (ivIndex == null || ivIndex.isEmpty) {
      throw Exception('IV index not found');
    }

    // Create proxy manager with network key, app key and stored IV index
    final proxyManager = createProxyManager(_networkContext);
    await proxyManager.connect();

    return proxyManager;
  }

  /// Remove a specific device from the network
  Future<void> removeDevice(String uuid) async {
    try {
      final node = _provisionedDevices.value.firstOrNullWhere((node) => node.uuid == uuid);
      if (node == null) {
        _logger.trace('Device $uuid not found');
        return;
      }

      _logger.info('Removing device ${node.nodeName} with uuid: $uuid and unicast address: ${node.unicastAddress}');

      // Remove the device from storage
      await _storage.removeDevice(node);

      // Reload the provisioned devices list
      await _loadProvisionedDevices();
    } catch (e) {
      _logger.error('Error removing device: $e');
      throw Exception('Failed to remove device: $e');
    }
  }

  /// Reset the network configuration
  Future<void> resetNetwork() async {
    await _clearStorage();
  }

  // ---------------------------------------------------------------------------
  // Group management
  // ---------------------------------------------------------------------------

  /// Fixed group address range defined by the BLE Mesh spec.
  static const int _groupAddressStart = 0xC000;

  /// Last allocatable user-group address. The very last spec address
  /// (0xFEFF) is reserved for [kMultiSelectGroupAddress] so the app can use
  /// it as a transient broadcast target without colliding with user groups.
  static const int _groupAddressEnd = 0xFEFE;

  /// Create a new group with a fixed address auto-allocated from the range
  /// 0xC000–0xFEFE. 0xFEFF is reserved app-side as the multi-select group.
  ///
  /// Throws if the group address space is exhausted.
  Future<MeshGroup> createGroup(String name) async {
    final existing = await _storage.getGroups();
    final usedAddresses = existing.map((g) => g.address).toSet();

    int? address;
    for (int candidate = _groupAddressStart; candidate <= _groupAddressEnd; candidate++) {
      if (!usedAddresses.contains(candidate)) {
        address = candidate;
        break;
      }
    }

    if (address == null) {
      throw Exception('No available group addresses in range 0xC000–0xFEFE');
    }

    final group = MeshGroup(address: address, name: name);
    await _storage.storeGroup(group);
    await _loadGroups();
    _logger.info('Created group "$name" at 0x${address.toRadixString(16).toUpperCase().padLeft(4, '0')}');
    return group;
  }

  /// Create a virtual address group from a 128-bit [addressLabel] UUID string.
  ///
  /// The caller is responsible for providing the correct 16-bit [address]
  /// derived from the label UUID (via AES-CMAC per the BLE Mesh spec).
  Future<MeshGroup> createVirtualGroup({
    required String name,
    required String addressLabel,
    required int address,
  }) async {
    assert(address >= 0x8000 && address <= 0xBFFF, 'Virtual address must be in range 0x8000–0xBFFF');

    final group = MeshGroup(address: address, name: name, addressLabel: addressLabel);
    await _storage.storeGroup(group);
    await _loadGroups();
    _logger.info('Created virtual group "$name" at 0x${address.toRadixString(16).toUpperCase().padLeft(4, '0')}');
    return group;
  }

  /// Delete a group by its [address]. No-op if the group does not exist.
  Future<void> deleteGroup(int address) async {
    await _storage.removeGroup(address);
    await _loadGroups();
    _logger.info('Deleted group at 0x${address.toRadixString(16).toUpperCase().padLeft(4, '0')}');
  }

  // ---------------------------------------------------------------------------
  // App keys
  // ---------------------------------------------------------------------------

  /// Gets a list of all available app keys in the network
  /// Returns a list of maps containing the app key index and the key itself
  Future<List<Map<String, dynamic>>> getAvailableAppKeys() async {
    final appKeys = <Map<String, dynamic>>[];

    // Try to get app keys from index 0 to 10 (we can adjust this range if needed)
    for (int i = 0; i < 10; i++) {
      try {
        final appKey = await _storage.getAppKey(i);
        if (appKey != null) {
          appKeys.add({'index': i, 'key': appKey});
        }
      } catch (e) {
        // Skip if key doesn't exist
        continue;
      }
    }

    return appKeys;
  }
}
