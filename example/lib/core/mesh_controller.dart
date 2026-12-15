import 'dart:async';
import 'dart:math';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/bearer/gatt_provisioning.dart';
import 'package:ble_meshkit_example/bearer/provisioning_data_audit.dart';
import 'package:ble_meshkit_example/bearer/provisioning_gatt_device.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_command_record.dart';
import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_network_snapshot.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_link.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_route.dart';
import 'package:ble_meshkit_example/core/mesh_sar_transmitter_settings.dart';
import 'package:ble_meshkit_example/core/mesh_status_observation.dart';
import 'package:ble_meshkit_example/network/mesh_network_identity.dart';
import 'package:ble_meshkit_example/nodes/mesh_addressing.dart';
import 'package:ble_meshkit_example/nodes/mesh_composition.dart';
import 'package:ble_meshkit_example/nodes/mesh_node_setup.dart';
import 'package:ble_meshkit_example/nodes/mesh_node_setup_result.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_store.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_writer.dart';
import 'package:chirp/chirp.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Orchestrates the mesh APIs of `ble_meshkit` for the example app.
class MeshController extends ChangeNotifier {
  MeshController({
    MeshNetworkManager? network,
    GattMeshBearer? bearer,
    MeshClock? meshClock,
    MeshTrafficStore? traffic,
    this.responseTimeout = const Duration(seconds: 10),
  }) : network = network ?? MeshNetworkManager(),
       bearer = bearer ?? GattMeshBearer(),
       meshClock = meshClock ?? MeshClock(),
       traffic = traffic ?? MeshTrafficStore();

  /// How long a command waits for its status message.
  final Duration responseTimeout;
  final MeshNetworkManager network;
  final GattMeshBearer bearer;
  final MeshClock meshClock;
  final MeshTrafficStore traffic;
  final Map<String, MeshProxyLink> _links = {};
  final Map<String, Set<void Function()>> _pendingResponses = {};
  final _statuses = StreamController<({int src, StatusMessage message})>.broadcast();
  final Map<int, MeshComposition> _compositions = {};
  final Map<int, String> _nodeStatuses = {};
  final List<MeshStatusObservation> _observations = [];
  final List<MeshCommandRecord> _commands = [];
  MeshProxyRoute proxyRoute = MeshProxyRoute.automatic;
  String? pinnedProxyId;
  List<MeshStatusObservation> get observations => List.unmodifiable(_observations.reversed);
  List<MeshCommandRecord> get commands => List.unmodifiable(_commands.reversed);

  int? _nextAddress;
  IvUpdateManager? _iv;
  MeshTransport? _simulation;
  StreamSubscription<IvUpdateState>? _ivSubscription;
  Timer? _refreshTimer;
  MeshTrafficWriter? _trafficWriter;
  bool _closed = false;
  Future<void>? _refreshTask;
  Future<void>? _initialization;
  Future<void>? _closing;
  Completer<void>? _operationDone;
  int? _provisionerAddress;
  int _transactionId = Random.secure().nextInt(256);

  bool initialized = false;
  bool busy = false;
  String? activeAction;
  String? lastError;

  /// Whether the last action finished without an error of its own.
  ///
  /// Background errors, such as a failed scan or state read, set [lastError] but leave this untouched.
  bool lastActionSucceeded = true;
  String? activeProxyId;
  int? selectedNodeAddress;
  int? provisioningAddress;
  MeshNetworkIdentity? networkIdentity;
  MeshNetworkSnapshot? snapshot;

  bool get scanning => bearer.scanning;
  BluetoothAdapterState get adapterState => bearer.adapterState;
  List<DiscoveredMeshDevice> get discoveries => bearer.discoveries;
  List<MeshProxyLink> get proxies => List.unmodifiable(_links.values);
  bool get hasProxy => _links.values.any((link) => link.isReady);
  MeshProxyLink? get activeProxy => _links[activeProxyId];
  List<ProvisionedMeshNode> get nodes =>
      List.unmodifiable(network.provisionedDevices.value.where((node) => node.unicastAddress != _provisionerAddress));
  Map<int, MeshComposition> get compositions => Map.unmodifiable(_compositions);
  List<MeshGroup> get groups => List.unmodifiable(network.groups.value.where((group) => !group.isVirtual));
  Map<int, String> get nodeStatuses => Map.unmodifiable(_nodeStatuses);
  ProvisioningStep? get provisioningStep => network.provisioningStep.value;
  ProvisioningCapabilities? get provisioningCapabilities => network.provisioningCapabilities.value;

  ProvisionedMeshNode? get selectedNode {
    for (final node in nodes) {
      if (node.unicastAddress == selectedNodeAddress) {
        return node;
      }
    }
    return null;
  }

  /// Initializes the sole storage owner before opening any proxy transports.
  ///
  /// A failed attempt can be repeated.
  Future<void> initialize() async {
    await (_initialization ??= _initialize());
  }

  Future<void> _initialize() async {
    final succeeded = await _run('Initialize mesh', () async {
      await meshClock.restore();
      if (_trafficWriter == null) {
        _trafficWriter = MeshTrafficWriter(traffic);
        meshLogger
          ..addWriter(_trafficWriter!)
          ..setMinLogLevel(ChirpLogLevel.debug);
      }
      try {
        final savedKey = await network.getNetworkKey();
        traffic.add(
          'NETWORK',
          savedKey == null
              ? 'Before initialization: no stored Network Key'
              : 'Before initialization: stored Network ID ${MeshNetworkIdentity.fromNetworkKey(savedKey).networkIdHex}',
        );
      } catch (_) {
        traffic.add('NETWORK', 'Could not read stored Network ID before initialization', isError: true);
      }
      await network.initialize();
      _provisionerAddress = await network.getStorage().getProvisionerUnicastAddress();
      for (final node in nodes) {
        final composition = MeshComposition.fromNode(node);
        if (composition != null) {
          _compositions[node.unicastAddress!] = composition;
        }
      }
      await _loadNetworkIdentity();
      await _bindCoordinator();
      _removeListeners();
      bearer.addListener(_onBearerChanged);
      network.provisionedDevices.addListener(_notify);
      network.provisioningStep.addListener(_notify);
      network.provisioningCapabilities.addListener(_notify);
      await bearer.initialize();
      await _refresh();
      initialized = true;
      _refreshTimer?.cancel();
      _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_refreshSafely()));
      traffic.add('NETWORK', 'Persistent mesh loaded. PB-GATT and Proxy GATT ready.');
    });
    if (!succeeded) {
      _initialization = null;
    }
  }

  void _removeListeners() {
    bearer.removeListener(_onBearerChanged);
    network.provisionedDevices.removeListener(_notify);
    network.provisioningStep.removeListener(_notify);
    network.provisioningCapabilities.removeListener(_notify);
  }

  Future<void> _bindCoordinator() async {
    await _ivSubscription?.cancel();
    _iv = network.networkContext.ivUpdateManager;
    _ivSubscription = _iv!.stateChanges.listen((state) {
      traffic.add(
        'IV',
        'Committed IV ${_ivNumber(state.ivIndex)}; ${state.isInProgress ? 'update in progress' : 'normal operation'}',
      );
      unawaited(_refreshSafely());
    });
    // Offline experiments use the exact production transport and authenticated
    // receive path. Its output is a local sink, never a Bluetooth connection.
    _simulation = MeshTransport(
      networkContext: network.networkContext,
      minPduSendInterval: Duration.zero,
      dataTransportDelegator: NoOpTransportDelegator(
        sendData: (data) async {
          traffic.add('SIM', 'Local simulation output (${data.length} bytes); no radio transmission');
        },
        onIncompleteTimerExpired: (src, segment) {
          traffic.add('SIM', 'Local simulation SAR timeout: ${_bytes(src)}, segment $segment', isError: true);
        },
      ),
    );
  }

  void _onBearerChanged() {
    final error = bearer.error;
    if (error != null && error != lastError) {
      lastError = error;
      traffic.add('BLE', error, isError: true);
    }
    _notify();
  }

  void _notify() {
    if (!_closed) {
      notifyListeners();
    }
  }

  void clearError() {
    lastError = null;
    _notify();
  }

  void selectNode(int? address) {
    selectedNodeAddress = address;
    _notify();
  }

  void selectProxy(String id) {
    if (_links.containsKey(id)) {
      activeProxyId = id;
      _notify();
    }
  }

  /// Pins transmit routing independently of automatic active-proxy replacement.
  void setProxyRoute(MeshProxyRoute route, {String? proxyId}) {
    if (busy) {
      return;
    }
    proxyRoute = route;
    if (proxyId != null) {
      pinnedProxyId = proxyId;
    }
    if (route == MeshProxyRoute.pinned) {
      pinnedProxyId ??= activeProxyId;
    }
    _notify();
  }

  Future<void> startScan() async => await _run('Scan standard mesh services', bearer.startScan);
  Future<void> stopScan() async => await _run('Stop scan', bearer.stopScan);

  /// Provisions, connects Proxy GATT and configures models by default.
  ///
  /// [selectMethod] chooses the OOB authentication once the device reported its capabilities, without it the device
  /// is provisioned with No OOB.
  /// Set [setupAutomatically] to false for manual configuration experiments.
  /// Keeps the operation busy through enabled setup to prevent interleaved provisioning.
  /// Returns the persisted primary address even if the proxy handoff or setup fails.
  Future<int?> provision(
    DiscoveredMeshDevice discovered, {
    int? unicastAddress,
    bool setupAutomatically = true,
    ProvisioningMethodSelector? selectMethod,
  }) async {
    int? provisionedAddress;
    await _run('Provision ${discovered.name}', () async {
      if (!initialized) {
        throw StateError('Initialize the local mesh before provisioning');
      }
      if (!discovered.supportsProvisioning) {
        throw StateError('Device does not advertise the standard Mesh Provisioning service');
      }
      if (network.isDeviceProvisioned(discovered.id)) {
        throw StateError(
          'This lamp is already registered in this local mesh. A different address cannot provision it again.',
        );
      }
      // The library reads the IV state again for the Provisioning Data and sets the IV Update flag itself.
      final state = await _iv!.getState();
      await bearer.stopScan();
      await _readNextAddress();
      final address = unicastAddress ?? _nextAddress;
      if (address == null) {
        throw StateError('No unused unicast addresses remain in this network');
      }
      validateProvisioningAddress(address);
      final key = await network.getNetworkKey();
      if (key == null || state.ivIndex == null) {
        throw StateError('Network security state is unavailable');
      }
      _logNetworkIdentity('PB-GATT ${discovered.name}', key);
      network.cleanupProvisioningManager();
      provisioningAddress = address;
      traffic.add('PROVISION', 'PB-GATT ${discovered.name} → ${_hex(address)}');
      final discoveryEvents = _traceGattDiscoveries(discovered.device, 'PB-GATT');
      final dataAudit = ProvisioningDataAudit(
        expectedNetworkKey: key,
        expectedIvIndex: state.ivIndex!,
        expectedUnicastAddress: address,
        traffic: traffic,
        deviceId: discovered.id,
      );
      final writtenEvents = FlutterBlueMax.events.onCharacteristicWritten
          .where((event) {
            return event.device.remoteId == discovered.device.remoteId &&
                event.characteristic.serviceUuid == Guid(meshProvisioningServiceUuid) &&
                event.characteristic.characteristicUuid == Guid(meshProvisioningDataInUuid) &&
                event.error == null;
          })
          .listen((event) => dataAudit.observeWrite(event.value));
      final provisioningDevice = ProvisioningGattDevice(device: discovered.device);
      try {
        await network.provisionDeviceGatt(
          device: provisioningDevice,
          config: ProvisioningConfig(
            networkKey: key,
            unicastAddress: HexUtils.int16toBytes(address),
            ivIndex: state.ivIndex!,
            mtu: discovered.device.mtuNow,
          ),
          selectMethod: (caps) async {
            final method = await selectMethod?.call(caps) ?? ProvisioningMethod();
            traffic.add('PROVISION', 'Method for ${discovered.name}: ${_describeMethod(method)}');
            return method;
          },
        );
        provisionedAddress = address;
        selectedNodeAddress = address;
        traffic.add('PROVISION', 'Provisioning completed and Device Key persisted for ${_hex(address)}');
        try {
          final persistedKey = await network.getNetworkKey();
          final matches = listEquals(persistedKey, key);
          final identity = persistedKey == null ? null : MeshNetworkIdentity.fromNetworkKey(persistedKey);
          traffic.add(
            'NETWORK',
            'After PB-GATT ${discovered.name}: stored Network ID ${identity?.networkIdHex ?? 'missing'}; '
                'NetKey ${matches ? 'MATCH' : 'MISMATCH'} against provisioning attempt',
            isError: !matches,
          );
        } catch (_) {
          // An observer failure must not relabel completed provisioning or expose key material.
          traffic.add('NETWORK', 'Could not verify the stored Network Key after provisioning', isError: true);
        }
        if (!dataAudit.dataSeen) {
          traffic.add('PROVISION', 'No native Provisioning Data write event observed; outgoing data audit unavailable');
        }
      } finally {
        // A cleanup failure must not replace the provisioning result, so each step only reports its own error.
        network.cleanupProvisioningManager();
        provisioningAddress = null;
        for (final step in <Future<void> Function()>[
          provisioningDevice.close,
          discovered.device.disconnect,
          discoveryEvents.cancel,
          writtenEvents.cancel,
        ]) {
          try {
            await step();
          } catch (error, stackTrace) {
            traffic.add('PROVISION', 'PB-GATT cleanup: $error', details: stackTrace.toString(), isError: true);
          }
        }
        dataAudit.clear();
      }
      if (_closed) {
        return;
      }
      activeAction = 'Connect Proxy GATT: ${discovered.name}';
      _notify();
      try {
        await _connectProxy(discovered);
      } catch (error, stackTrace) {
        _recordError('Provisioning completed; Proxy GATT connection failed. Retry Connect proxy', error, stackTrace);
        return;
      }
      if (_closed) {
        return;
      }
      if (!setupAutomatically) {
        traffic.add('PROVISION', 'Provisioning completed for ${_hex(address)}; automatic setup disabled');
        return;
      }
      try {
        final result = await _setupNode(address);
        if (result.failures.isNotEmpty) {
          throw StateError('Setup finished with rejected bindings: ${result.failures.join('; ')}');
        }
        traffic.add('PROVISION', 'Provisioning and setup completed for ${_hex(address)}');
      } catch (error, stackTrace) {
        _recordError(
          'Provisioning completed; setup incomplete for ${_hex(address)}. Retry Set up models in Nodes',
          error,
          stackTrace,
        );
      }
    });
    return provisionedAddress;
  }

  /// Validates a primary address against the addresses the library has not used or excluded.
  ///
  /// The library checks the complete element range itself once the device has reported its element count.
  void validateProvisioningAddress(int address, {int numberOfElements = 1}) {
    if (!initialized) {
      throw StateError('Initialize the local mesh before selecting an address');
    }
    MeshAddressing.validateRange(address, numberOfElements: numberOfElements, minimumAddress: _nextAddress ?? 0x8000);
  }

  Future<void> _loadNetworkIdentity() async {
    final key = await network.getNetworkKey();
    if (key == null) {
      throw StateError('Network security state is unavailable');
    }
    networkIdentity = MeshNetworkIdentity.fromNetworkKey(key);
    await _readNextAddress();
    _logNetworkIdentity('Loaded local mesh', key);
  }

  /// Reads the next address the library would assign, or null when the address space is exhausted.
  Future<void> _readNextAddress() async {
    try {
      _nextAddress = await network.getStorage().nextUnicastAddress();
    } on StateError {
      // The library reports an exhausted address space this way.
      _nextAddress = null;
    }
  }

  void _logNetworkIdentity(String phase, List<int> key) {
    final identity = MeshNetworkIdentity.fromNetworkKey(key);
    if (identity.networkIdHex != networkIdentity?.networkIdHex) {
      throw StateError('Local network identity changed unexpectedly. Restart BLE Mesh Kit before continuing.');
    }
    traffic.add(
      'NETWORK',
      '$phase: Network ID ${identity.networkIdHex}; managed NID ${_hex(identity.nid, 2)}; '
          'directed NID ${_hex(identity.directedNid, 2)}',
    );
  }

  /// Connects an advertised proxy or checks GATT for a locally registered device.
  ///
  /// A saved node may still have an old PB-GATT advertisement after provisioning.
  /// Fresh service discovery verifies its current Proxy GATT service instead.
  Future<void> connectProxy(DiscoveredMeshDevice discovered) async {
    await _run('Connect Proxy GATT: ${discovered.name}', () => _connectProxy(discovered));
  }

  Future<void> _connectProxy(DiscoveredMeshDevice discovered) async {
    if (_closed) {
      return;
    }
    if (!initialized) {
      throw StateError('Initialize the local mesh before connecting a proxy');
    }
    if (!discovered.supportsProxy && !network.isDeviceProvisioned(discovered.id)) {
      throw StateError('Device does not advertise the standard Mesh Proxy service and is not registered locally');
    }
    final existing = _links[discovered.id];
    if (existing?.isReady ?? false) {
      activeProxyId = discovered.id;
      return;
    }
    if (existing != null) {
      await _dropProxy(discovered.id);
    }
    await bearer.stopScan();
    final key = await network.getNetworkKey();
    if (key == null) {
      throw StateError('Network security state is unavailable');
    }
    if (_closed) {
      return;
    }
    _logNetworkIdentity('Proxy GATT ${discovered.name} [${discovered.id}]', key);
    if (discovered.supportsProxy) {
      final serviceData = discovered.proxyServiceData;
      final advertisedId = discovered.advertisedNetworkIdHex;
      final comparison = advertisedId == null
          ? 'no public Network ID to compare'
          : 'Network ID $advertisedId '
                '${advertisedId == networkIdentity!.networkIdHex ? 'matches' : 'differs from'} local mesh';
      traffic.add(
        'BLE',
        'Proxy advertisement ${discovered.result.timeStamp.toUtc()} for ${discovered.id}: '
            'service data ${serviceData == null ? 'absent' : _bytes(serviceData)}; $comparison',
      );
    } else {
      traffic.add(
        'BLE',
        'Checking current Proxy GATT services for locally registered ${discovered.name}; '
            'last advertisement was PB-GATT',
      );
    }
    final proxy = ProxyConnectionManagerGatt(device: discovered.device, networkContext: network.networkContext);
    final link = MeshProxyLink(id: discovered.id, name: discovered.name, device: discovered.device, proxy: proxy);
    // Own the native link before connecting so a partially established
    // connection reaches the same fallback teardown as a ready proxy.
    _links[link.id] = link;
    activeProxyId = link.id;
    StreamSubscription<OnDiscoveredServicesEvent>? discoveryEvents;
    try {
      discoveryEvents = _traceGattDiscoveries(discovered.device, 'Proxy GATT');
      await proxy.connect();
      if (_closed) {
        await _dropProxy(link.id);
        return;
      }
      link.statusSubscription = proxy.statusMessages.listen((event) => _onStatus(link, event.src, event.message));
      // A fresh connectionState listener immediately emits its current state.
      // Subscribe after connect so its initial "disconnected" cannot close it.
      link.connectionSubscription = discovered.device.connectionState.listen(
        (state) {
          if (state == BluetoothConnectionState.disconnected && _links[link.id] == link) {
            traffic.add(
              'BLE',
              'Native disconnect: ${link.label}; reason: ${link.device.disconnectReason ?? 'unavailable'}',
              isError: true,
            );
            unawaited(_dropLostProxy(link.id));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          _recordError('Proxy GATT connection', error, stackTrace, background: true);
          unawaited(_dropLostProxy(link.id));
        },
      );
      await _confirmProxyFilter(link, listSize: 0, send: proxy.setProxyFilterToWhitelist);
      await _confirmProxyFilter(link, listSize: 1, send: () => proxy.addAddressToProxyFilter([_requireProvisioner()]));
      if (_closed || !link.isConnected) {
        throw StateError('Proxy disconnected during filter configuration: ${link.label}');
      }
      link.filterConfirmed = true;
      traffic.add('BLE', 'Proxy GATT ready: ${link.label}; provisioner accept-list confirmed');
    } catch (_) {
      await _dropProxy(link.id);
      rethrow;
    } finally {
      await discoveryEvents?.cancel();
    }
  }

  Future<void> _confirmProxyFilter(
    MeshProxyLink link, {
    bool acceptList = true,
    int? listSize,
    required Future<void> Function() send,
  }) async {
    activeAction = 'Confirm proxy filter: ${link.label}';
    _notify();
    await _sendAndAwait(
      link,
      src: null,
      opcode: ProxyConfigMessageOpcodes.filterStatus,
      statuses: link.proxy.statusMessages,
      matches: (status) =>
          status is ProxyFilterStatusMessage &&
          status.receivedMessage.pduType == ProxyPduType.proxyConfiguration &&
          status.filterType == (acceptList ? 0 : 1) &&
          status.listSize != null &&
          (listSize == null || status.listSize == listSize),
      send: send,
    );
  }

  StreamSubscription<OnDiscoveredServicesEvent> _traceGattDiscoveries(BluetoothDevice device, String operation) {
    var snapshotNumber = 0;
    return FlutterBlueMax.events.onDiscoveredServices
        .where((event) => event.device.remoteId == device.remoteId)
        .listen(
          (event) {
            snapshotNumber++;
            final error = event.error;
            if (error != null) {
              traffic.add(
                'BLE',
                '$operation discovery #$snapshotNumber for ${device.remoteId}: ${error.errorString}',
                isError: true,
              );
              return;
            }
            final meshServices = event.services.where(
              (service) =>
                  service.uuid == Guid(meshProvisioningServiceUuid) || service.uuid == Guid(meshProxyServiceUuid),
            );
            final description = meshServices
                .map((service) {
                  final characteristics = service.characteristics
                      .map(
                        (characteristic) =>
                            '${characteristic.uuid} instance=${characteristic.instanceId} '
                            '${characteristic.properties}',
                      )
                      .join('; ');
                  return '${service.uuid}: [$characteristics]';
                })
                .join(' | ');
            traffic.add(
              'BLE',
              '$operation discovery #$snapshotNumber for ${device.remoteId}: '
                  '${description.isEmpty ? 'no standard mesh service' : description}',
            );
          },
          onError: (Object error, StackTrace stackTrace) {
            traffic.add(
              'BLE',
              '$operation discovery events for ${device.remoteId}: $error',
              details: stackTrace.toString(),
              isError: true,
            );
          },
        );
  }

  Future<void> disconnectProxy(String id) async => await _run('Disconnect Proxy GATT', () => _dropProxy(id));

  /// Drops a link from a native callback, where nothing awaits the result.
  Future<void> _dropLostProxy(String id) async {
    try {
      await _dropProxy(id);
    } catch (error, stackTrace) {
      _recordError('Close lost Proxy GATT link', error, stackTrace, background: true);
    }
  }

  Future<void> _dropProxy(String id) async {
    final link = _links[id];
    if (link == null) {
      return;
    }
    for (final cancel in _pendingResponses.remove(id)?.toList() ?? <void Function()>[]) {
      cancel();
    }
    try {
      await link.close();
    } finally {
      // Retain a failed native disconnect so local-only experiments remain
      // blocked until the physical link really closes or a retry succeeds.
      if (!link.device.isConnected) {
        _links.remove(id);
        if (activeProxyId == id) {
          activeProxyId = _links.values.where((link) => link.isReady).firstOrNull?.id;
        }
      }
      _notify();
    }
    traffic.add('BLE', 'Proxy GATT disconnected: ${link.label}');
    _notify();
  }

  void _onStatus(MeshProxyLink link, int src, StatusMessage message) {
    if (!_closed) {
      // The shared RPL may accept a response on any proxy before discarding the
      // sender link's copy. Match commands against the entire network, not a link.
      _statuses.add((src: src, message: message));
    }
    final raw = message.receivedMessage;
    if (!_closed &&
        raw.pduType == ProxyPduType.proxyConfiguration &&
        message is ProxyFilterStatusMessage &&
        (message.filterType == 0 || message.filterType == 1) &&
        message.listSize != null) {
      link.filterStatus = (
        acceptList: message.filterType == 0,
        listSize: message.listSize!,
        receivedAt: DateTime.now(),
      );
    }
    if (!_closed && raw.pduType != ProxyPduType.proxyConfiguration) {
      String decoded;
      try {
        decoded = message.toString();
      } catch (_) {
        decoded = '${message.runtimeType}: inspect raw parameters';
      }
      _observations.add(
        MeshStatusObservation(
          source: src,
          opcode: raw.opcode ?? 0,
          timestamp: DateTime.now(),
          proxyLabel: link.label,
          description: decoded,
          parameters: _bytes(raw.parameters ?? []),
        ),
      );
      if (_observations.length > traffic.capacity) {
        _observations.removeAt(0);
      }
    }
    final description =
        'From ${_hex(src)} via ${link.label}: ${message.runtimeType}, '
        'opcode ${_hex(raw.opcode ?? 0)}, parameters ${_bytes(raw.parameters ?? [])}';
    _nodeStatuses[src] = description;
    traffic.add('RX', description);
    _notify();
  }

  /// Saves a named address using the library's allocator and persistence.
  Future<bool> createGroup(String name) async {
    var created = false;
    await _run('Create group', () async {
      final trimmed = name.trim();
      if (trimmed.isEmpty) {
        throw ArgumentError('Enter a group name');
      }
      final group = await network.createGroup(trimmed);
      traffic.add('GROUPS', '${group.name} saved at ${_hex(group.address)}; no model subscriptions changed');
      created = true;
    });
    return created;
  }

  /// Deletes only the local group record; remote subscriptions remain intact.
  Future<void> forgetGroup(int address) async {
    await _run('Forget group ${_hex(address)}', () async {
      await network.deleteGroup(address);
      traffic.add('GROUPS', '${_hex(address)} forgotten locally; remote subscriptions unchanged');
    });
  }

  /// Sends to the node's PRIMARY address, including models on secondary elements.
  Future<void> sendConfig(
    MeshConfigAction action, {
    int? elementAddress,
    int? modelId,
    int? companyId,
    int groupAddress = 0xC000,
    int value = 0,
    int secondaryValue = 0,
    int netKeyIndex = 0,
    int appKeyIndex = 0,
    bool credentialFlag = false,
    int retransmitCount = 0,
    int retransmitIntervalSteps = 0,
    List<int>? labelUuid,
    int heartbeatSource = 0,
    int countLog = 0xFF,
    int periodLog = 4,
    int heartbeatFeatures = 0,
    int lpnAddress = 0,
    MeshSarTransmitterSettings sarSettings = const MeshSarTransmitterSettings(),
  }) async {
    await _run(action.label, () async {
      final node = selectedNode;
      if (node == null || node.unicastAddress == null) {
        throw StateError('Select a provisioned node first');
      }
      final link = _proxyForNode(node);
      final primary = node.unicastAddress!;
      final element = elementAddress ?? primary;
      if (action == MeshConfigAction.heartbeatSubscriptionSet &&
          groupAddress > 0 &&
          groupAddress < 0x8000 &&
          groupAddress != primary) {
        throw ArgumentError('Heartbeat subscription destination must be this node’s primary address, a group, or 0');
      }
      if (action.needsElement && !(node.elements?.containsKey(element) ?? element == primary)) {
        throw ArgumentError('Element ${_hex(element)} does not belong to the selected node');
      }
      final appKey = await network.getAppKey(0);
      if (appKey == null) {
        throw StateError('AppKey 0 is unavailable');
      }
      final message = action.build(
        appKey: appKey,
        elementAddress: element,
        modelId: modelId ?? 0,
        companyId: companyId,
        groupAddress: groupAddress,
        value: value,
        secondaryValue: secondaryValue,
        netKeyIndex: netKeyIndex,
        appKeyIndex: appKeyIndex,
        credentialFlag: credentialFlag,
        retransmitCount: retransmitCount,
        retransmitIntervalSteps: retransmitIntervalSteps,
        labelUuid: labelUuid,
        heartbeatSource: heartbeatSource,
        countLog: countLog,
        periodLog: periodLog,
        heartbeatFeatures: heartbeatFeatures,
        lpnAddress: lpnAddress,
        sarSettings: sarSettings,
      );
      final statusOpcode = action.statusOpcodeFor(companyId: companyId);
      traffic.add('TX', '${action.label} → ${_hex(primary)}; awaiting status ${_hex(statusOpcode)}');
      final response = await _sendAndAwait(
        link,
        src: primary,
        opcode: statusOpcode,
        hasStatusCode: action.hasStatusCode,
        matches: (status) => _matchesConfig(
          action,
          status,
          element,
          modelId,
          groupAddress,
          netKeyIndex,
          companyId,
          appKeyIndex,
          lpnAddress,
        ),
        send: () => link.proxy.sendConfigMessage(message: message, dst: primary),
      );
      if (action.hasStatusCode) {
        final parameters = response.receivedMessage.parameters ?? [];
        if (parameters.isEmpty || parameters.first != 0) {
          throw StateError('${action.label}: node status ${parameters.isEmpty ? 'missing' : _hex(parameters.first)}');
        }
      }
      if (response is ConfigCompositionDataStatusMessage) {
        await _storeComposition(node, response);
      }
      if (action == MeshConfigAction.nodeReset) {
        await _forgetNode(node);
      }
      traffic.add('STATUS', '${action.label}: matching status received from ${_hex(primary)}');
    });
  }

  /// Removes one saved node, optionally after a confirmed physical Node Reset.
  ///
  /// An unconfirmed reset retains the node and Device Key for retry. Local-only
  /// removal does not send a mesh command or make the physical device unprovisioned.
  Future<bool> removeNode(int primaryAddress, {required bool resetDevice}) async {
    var removed = false;
    await _run('Remove node ${_hex(primaryAddress)}', () async {
      final node = nodes.where((node) => node.unicastAddress == primaryAddress).firstOrNull;
      if (node == null || node.uuid == null) {
        throw StateError('The provisioned node is no longer available');
      }
      if (resetDevice) {
        final link = _proxyForNode(node);
        await _sendAndAwait(
          link,
          src: primaryAddress,
          opcode: ConfigMessageOpcodes.configNodeResetStatus,
          matches: (status) => (status.receivedMessage.parameters ?? []).isEmpty,
          send: () => link.proxy.sendConfigMessage(message: ConfigMessage.nodeReset(), dst: primaryAddress),
        );
      }
      await _forgetNode(node);
      removed = true;
      traffic.add(
        'NODES',
        '${_hex(primaryAddress)} removed locally; '
            '${resetDevice ? 'physical Node Reset confirmed' : 'physical device was not reset'}',
      );
    });
    return removed;
  }

  Future<void> _forgetNode(ProvisionedMeshNode node) async {
    await _dropProxy(node.uuid!);
    await network.removeDevice(node.uuid!);
    _observations.removeWhere(
      (status) => status.source == node.unicastAddress || (node.elements?.containsKey(status.source) ?? false),
    );
    _compositions.remove(node.unicastAddress);
    _nodeStatuses.remove(node.unicastAddress);
    for (final address in node.elements?.keys ?? <int>[]) {
      _nodeStatuses.remove(address);
    }
    if (selectedNodeAddress == node.unicastAddress) {
      selectedNodeAddress = null;
    }
  }

  /// Configures a fixed node even if the UI selection changes during setup.
  Future<MeshNodeSetupResult?> setupNode(int primaryAddress) async {
    MeshNodeSetupResult? result;
    await _run('Set up node ${_hex(primaryAddress)}', () async {
      result = await _setupNode(primaryAddress);
    });
    return result;
  }

  Future<MeshNodeSetupResult> _setupNode(int primaryAddress) async {
    final node = nodes.where((node) => node.unicastAddress == primaryAddress).firstOrNull;
    if (node == null) {
      throw StateError('The provisioned node is no longer available');
    }
    final link = _proxyForNode(node);
    traffic.add('SETUP', '${_hex(primaryAddress)} via ${link.label}');
    final appKey = await network.getAppKey(0);
    if (appKey == null) {
      throw StateError('AppKey 0 is unavailable');
    }
    final setup = MeshNodeSetup(
      exchange: (message, opcode, matches) async {
        if (_closed || !link.isConnected) {
          throw StateError('Proxy disconnected during node setup');
        }
        return await _sendAndAwait(
          link,
          src: primaryAddress,
          opcode: opcode,
          hasStatusCode:
              opcode == ConfigMessageOpcodes.configAppkeyStatus || opcode == ConfigMessageOpcodes.configModelAppStatus,
          matches: matches,
          send: () => link.proxy.sendConfigMessage(message: message, dst: primaryAddress),
        );
      },
      storeComposition: (status) async => await _storeComposition(node, status),
      onProgress: (message) {
        activeAction = message;
        traffic.add('SETUP', '${_hex(primaryAddress)}: $message');
        _notify();
      },
    );
    final result = await setup.run(primaryAddress: primaryAddress, appKey: appKey);
    traffic.add(
      'SETUP',
      '${result.bound} models bound, ${result.skipped} Device Key models skipped, ${result.failures.length} rejected',
      isError: result.failures.isNotEmpty,
    );
    return result;
  }

  bool _matchesConfig(
    MeshConfigAction action,
    StatusMessage status,
    int element,
    int? modelId,
    int group,
    int netKeyIndex,
    int? companyId,
    int appKeyIndex,
    int lpnAddress,
  ) {
    if (action == MeshConfigAction.keyRefreshPhaseGet) {
      return status is ConfigKeyRefreshPhaseStatusMessage && status.netKeyIndex == netKeyIndex && status.phase != null;
    }
    if (action == MeshConfigAction.nodeIdentityGet || action == MeshConfigAction.nodeIdentitySet) {
      return status is ConfigNodeIdentityStatusMessage && status.netKeyIndex == netKeyIndex && status.identity != null;
    }
    if (action == MeshConfigAction.modelAppBind || action == MeshConfigAction.modelAppUnbind) {
      return status is ConfigModelAppStatusMessage &&
          status.elementAddress == element &&
          status.modelId == modelId &&
          status.appKeyIndex == appKeyIndex &&
          status.isSigModel == (companyId == null) &&
          status.companyId == companyId;
    }
    if (action == MeshConfigAction.publicationGet || action.setsPublication) {
      return status is ConfigModelPublicationStatusMessage &&
          status.elementAddress == element &&
          status.modelId == modelId &&
          status.companyId == companyId;
    }
    if (action == MeshConfigAction.subscriptionGet) {
      return companyId == null
          ? status is ConfigSigModelSubscriptionListMessage &&
                status.elementAddress == element &&
                status.modelId == modelId
          : status is ConfigVendorModelSubscriptionListMessage &&
                status.elementAddress == element &&
                status.modelId == modelId &&
                status.companyId == companyId;
    }
    if (action == MeshConfigAction.subscriptionAdd ||
        action == MeshConfigAction.subscriptionDelete ||
        action == MeshConfigAction.subscriptionOverwrite ||
        action == MeshConfigAction.subscriptionDeleteAll) {
      return status is ConfigModelSubscriptionStatusMessage &&
          status.elementAddress == element &&
          status.modelId == modelId &&
          status.companyId == companyId &&
          status.subscriptionAddress == (action == MeshConfigAction.subscriptionDeleteAll ? 0 : group);
    }
    if (action == MeshConfigAction.lpnPollTimeoutGet) {
      return status is ConfigLowPowerNodePollTimeoutStatusMessage &&
          status.lpnAddress == lpnAddress &&
          status.pollTimeout != null;
    }
    if (action == MeshConfigAction.heartbeatPublicationGet || action == MeshConfigAction.heartbeatPublicationSet) {
      return status is ConfigHeartbeatPublicationStatusMessage && status.netKeyIndex != null;
    }
    if (action == MeshConfigAction.heartbeatSubscriptionGet || action == MeshConfigAction.heartbeatSubscriptionSet) {
      return status is ConfigHeartbeatSubscriptionStatusMessage && status.maxHops != null;
    }
    return !action.needsElement;
  }

  Future<void> _storeComposition(ProvisionedMeshNode node, ConfigCompositionDataStatusMessage status) async {
    final composition = MeshComposition.fromStatus(status, primaryAddress: node.unicastAddress!);
    final oldAddresses = node.elements?.keys.toSet();
    if (oldAddresses != null &&
        (oldAddresses.length != composition.elements.length ||
            !composition.elements.every((element) => oldAddresses.contains(element.address)))) {
      throw StateError('Composition element range differs from provisioning capabilities');
    }
    final previous = (
      company: node.companyIdentifier,
      product: node.productIdentifier,
      version: node.versionIdentifier,
      crpl: node.crpl,
      features: node.nodeFeatures,
      elements: node.elements,
    );
    node.companyIdentifier = composition.companyId;
    node.productIdentifier = composition.productId;
    node.versionIdentifier = composition.versionId;
    node.crpl = composition.crpl;
    node.nodeFeatures = NodeFeatures(feature: status.features!);
    node.elements = {
      for (final element in composition.elements)
        element.address: Element(
          elementAddress: element.address,
          locationDescriptor: element.location,
          meshModels: {
            for (final model in element.sigModels) model: NodeModel(modelId: model),
            // Negative packed vendor IDs keep Company ID 0 distinct from SIG IDs.
            for (final model in element.vendorModels)
              ~((model.companyId << 16) | model.modelId): NodeModel(modelId: model.modelId, companyId: model.companyId),
          },
        ),
    };
    try {
      await network.getStorage().storeProvisionedDevice(node);
    } catch (_) {
      // The node is shared with the library's list, so a failed save must not leave it changed in memory only.
      node.companyIdentifier = previous.company;
      node.productIdentifier = previous.product;
      node.versionIdentifier = previous.version;
      node.crpl = previous.crpl;
      node.nodeFeatures = previous.features;
      node.elements = previous.elements;
      rethrow;
    }
    _compositions[node.unicastAddress!] = composition;
  }

  /// SIG access uses AppKey zero, with distinct transactions for each user send.
  Future<void> sendSig(
    MeshSigAction action, {
    required int destination,
    int value = 0,
    int secondaryValue = 0,
    int tertiaryValue = 0,
    bool acknowledged = true,
  }) async {
    await _run(action.label, () async {
      _validateDestination(destination);
      final link = _proxyForDestination(destination);
      final message = action.build(
        transactionId: _transactionId++ & 0xFF,
        value: value,
        secondaryValue: secondaryValue,
        tertiaryValue: tertiaryValue,
        acknowledged: acknowledged,
      );
      traffic.add('TX', '${action.label} → ${_hex(destination)}; ${acknowledged ? 'acknowledged' : 'unacknowledged'}');
      final opcode = action.expectedStatusOpcode;
      if (acknowledged && opcode != null && destination <= 0x7FFF) {
        await _sendAndAwait(
          link,
          src: destination,
          opcode: opcode,
          send: () => link.proxy.sendMessage(message, dst: destination),
        );
        traffic.add('STATUS', '${action.label}: matching status received');
      } else {
        await _sendOnly(link, destination, () => link.proxy.sendMessage(message, dst: destination));
        traffic.add('TX', 'Transport send finished; no model-status confirmation claimed');
      }
    });
  }

  /// Reads a model without changing its state or allocating a transaction ID.
  Future<void> getSig(MeshSigAction action, {required int destination}) async {
    await _run('Read ${action.label}', () async {
      if (destination < 1 || destination > 0x7FFF) {
        throw ArgumentError('Select a unicast element address for Get');
      }
      final opcode = action.getOpcode;
      final status = action.expectedStatusOpcode;
      if (opcode == null || status == null) {
        throw StateError('Get is unavailable for this model');
      }
      final link = _proxyForDestination(destination);
      await _sendAndAwait(
        link,
        src: destination,
        opcode: status,
        send: () => link.proxy.sendMessage(
          CustomAccessMessage(opcode: opcode, parameters: []),
          dst: destination,
        ),
      );
    });
  }

  /// Reads independent configuration states through a fixed proxy and node.
  Future<void> readNodeState() async {
    await _run('Read node state', () async {
      final node = selectedNode;
      if (node == null || node.unicastAddress == null) {
        throw StateError('Select a provisioned node first');
      }
      final link = _proxyForNode(node);
      final appKey = await network.getAppKey(0);
      if (appKey == null) {
        throw StateError('AppKey 0 is unavailable');
      }
      for (final action in MeshConfigAction.nodeStateReads) {
        if (_closed || !link.isReady) {
          throw StateError('Proxy disconnected during state read');
        }
        activeAction = action.label;
        _notify();
        final message = action.build(
          appKey: appKey,
          elementAddress: node.unicastAddress!,
          modelId: 0,
          groupAddress: 0,
          value: 0,
          secondaryValue: 0,
        );
        await _sendAndAwait(
          link,
          src: node.unicastAddress,
          opcode: action.expectedStatusOpcode,
          send: () => link.proxy.sendConfigMessage(message: message, dst: node.unicastAddress!),
        );
      }
    });
  }

  /// Raw SIG access lets the example app exercise library-supported extensions.
  Future<void> sendRawSig({required int dst, required int opcode, required List<int> parameters}) async {
    await _run('Send raw SIG access', () async {
      _validateRaw(dst, opcode, parameters);
      final link = _proxyForDestination(dst);
      await _sendOnly(
        link,
        dst,
        () => link.proxy.sendMessage(
          CustomAccessMessage(opcode: opcode, parameters: parameters),
          dst: dst,
        ),
      );
      traffic.add('TX', 'Raw SIG opcode ${_hex(opcode)} → ${_hex(dst)} sent; inspect RX for response');
    });
  }

  /// Sends opaque vendor parameters through the production vendor opcode builder.
  Future<void> sendRawVendor({
    required int dst,
    required int companyId,
    required int vendorOpcode,
    required List<int> parameters,
  }) async {
    await _run('Send raw vendor access', () async {
      _validateDestination(dst);
      if (companyId < 0 || companyId > 0xFFFF || vendorOpcode < 0 || vendorOpcode > 0x3F) {
        throw ArgumentError('Use a 16-bit Company ID and vendor opcode 0–63');
      }
      if (parameters.length > 377 || parameters.any((byte) => byte < 0 || byte > 255)) {
        throw ArgumentError('Parameters must be bytes, with at most 377 bytes');
      }
      final link = _proxyForDestination(dst);
      final message = CustomAccessMessage.vendor(
        companyId: companyId,
        vendorOpcode: vendorOpcode,
        parameters: parameters,
      );
      await _sendOnly(link, dst, () => link.proxy.sendMessage(message, dst: dst));
      traffic.add(
        'TX',
        'Vendor ${_hex(companyId)} opcode ${_hex(vendorOpcode, 2)} → ${_hex(dst)} sent; '
            'no status awaited; inspect RX for response',
      );
    });
  }

  /// Raw standard configuration uses the existing Device Key encryption path.
  Future<void> sendRawConfig({required int dst, required int opcode, required List<int> parameters}) async {
    await _run('Send raw SIG configuration', () async {
      _validateRaw(dst, opcode, parameters);
      if (!nodes.any((node) => node.unicastAddress == dst)) {
        throw ArgumentError('Configuration destination must be a stored primary node address');
      }
      final link = _proxyForDestination(dst);
      await _sendOnly(
        link,
        dst,
        () => link.proxy.sendConfigMessage(
          message: ConfigMessage.custom(opcode: opcode, parameters: parameters),
          dst: dst,
        ),
      );
      traffic.add('TX', 'Raw SIG configuration ${_hex(opcode)} → ${_hex(dst)} sent; inspect RX for response');
    });
  }

  void _validateRaw(int dst, int opcode, List<int> parameters) {
    _validateDestination(dst);
    if (!(opcode >= 0 && opcode <= 0x7E || opcode >= 0x8000 && opcode <= 0xBFFF)) {
      throw ArgumentError('Only one- or two-octet SIG opcodes are allowed');
    }
    if (parameters.any((byte) => byte < 0 || byte > 255) || parameters.length > 378) {
      throw ArgumentError('Parameters must be bytes, with at most 378 bytes');
    }
  }

  void _validateDestination(int destination) {
    final error = MeshAddressing.destinationError(destination);
    if (error != null) {
      throw ArgumentError(error);
    }
  }

  /// Replaces a filter, reserving the first accept-list entry for node replies.
  Future<void> setProxyFilter({required bool acceptList, required List<int> addresses}) async {
    await _run('Set proxy filter', () async {
      final link = _requireProxy();
      _validateFilterAddresses(addresses);
      await _confirmProxyFilter(
        link,
        acceptList: acceptList,
        listSize: 0,
        send: acceptList ? link.proxy.setProxyFilterToWhitelist : link.proxy.setProxyFilterToBlacklist,
      );
      await _editProxyFilter(
        link,
        acceptList: acceptList,
        remove: false,
        addresses: {if (acceptList) _requireProvisioner(), ...addresses}.toList(),
      );
    });
  }

  /// Edits the active connection's existing filter without changing its type.
  Future<void> editProxyFilter({required List<int> addresses, required bool remove}) async {
    await _run(remove ? 'Remove proxy filter addresses' : 'Add proxy filter addresses', () async {
      final link = _requireProxy();
      _validateFilterAddresses(addresses);
      if (addresses.isEmpty) {
        throw ArgumentError('Enter at least one filter address');
      }
      final status = link.filterStatus;
      if (status == null) {
        throw StateError('No confirmed filter type on this connection');
      }
      await _editProxyFilter(link, acceptList: status.acceptList, remove: remove, addresses: addresses);
    });
  }

  void _validateFilterAddresses(List<int> addresses) {
    if (addresses.any((address) => address < 1 || address > 0xFFFF)) {
      throw ArgumentError('Use filter addresses 1–65535');
    }
  }

  Future<void> _editProxyFilter(
    MeshProxyLink link, {
    required bool acceptList,
    required bool remove,
    required List<int> addresses,
  }) async {
    // Confirm each address separately. Counts may stay unchanged for duplicates,
    // absent removals or a full filter; a status never proves membership.
    for (final address in addresses.toSet()) {
      await _confirmProxyFilter(
        link,
        acceptList: acceptList,
        send: () =>
            remove ? link.proxy.removeAddressFromProxyFilter([address]) : link.proxy.addAddressToProxyFilter([address]),
      );
    }
    traffic.add(
      'BLE',
      'Filter status from ${link.label}: ${acceptList ? 'accept' : 'reject'} list, '
          '${link.filterStatus?.listSize} entries; membership is not reported',
    );
  }

  Future<StatusMessage> _sendAndAwait(
    MeshProxyLink link, {
    required int? src,
    required int opcode,
    Stream<({int src, StatusMessage message})>? statuses,
    required Future<void> Function() send,
    bool Function(StatusMessage)? matches,
    bool hasStatusCode = false,
  }) async {
    final command = _startCommand(link, src, opcode);
    final stopwatch = Stopwatch()..start();
    final response = Completer<StatusMessage>();
    final subscription = (statuses ?? _statuses.stream).listen((event) {
      if (!response.isCompleted &&
          (src == null || event.src == src) &&
          event.message.receivedMessage.opcode == opcode &&
          (matches == null || matches(event.message))) {
        response.complete(event.message);
      }
    });
    void cancel() {
      if (!response.isCompleted) {
        response.completeError(
          StateError(
            'Proxy ${link.label} disconnected while awaiting status ${_hex(opcode)} '
            'from ${src == null ? 'proxy server' : _hex(src)}',
          ),
        );
      }
    }

    (_pendingResponses[link.id] ??= {}).add(cancel);
    // Attach the error handler immediately: a disconnect can race the send.
    final result = response.future.timeout(
      responseTimeout,
      onTimeout: () => throw TimeoutException(
        'No status ${_hex(opcode)} from ${src == null ? 'proxy server' : _hex(src)} via ${link.label}',
        responseTimeout,
      ),
    );
    unawaited(result.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    try {
      await send();
      final status = await result;
      final parameters = status.receivedMessage.parameters ?? [];
      command.failed = hasStatusCode && (parameters.isEmpty || parameters.first != 0);
      command.outcome = command.failed
          ? 'Node rejected request: ${parameters.isEmpty ? 'missing status code' : _hex(parameters.first)}'
          : 'Matching status received';
      return status;
    } catch (error) {
      command.failed = true;
      command.outcome = '$error';
      rethrow;
    } finally {
      _finishCommand(command, stopwatch);
      _pendingResponses[link.id]?.remove(cancel);
      await subscription.cancel();
    }
  }

  MeshCommandRecord _startCommand(MeshProxyLink link, int? destination, int? opcode) {
    final record = MeshCommandRecord(
      label: activeAction ?? 'Mesh command',
      destination: destination,
      proxyLabel: link.label,
      timestamp: DateTime.now(),
      expectedOpcode: opcode,
    );
    _commands.add(record);
    if (_commands.length > traffic.capacity) {
      _commands.removeAt(0);
    }
    _notify();
    return record;
  }

  void _finishCommand(MeshCommandRecord record, Stopwatch stopwatch) {
    stopwatch.stop();
    record.elapsed = stopwatch.elapsed;
    traffic.add(
      'COMMAND',
      '${record.label} → ${record.destination == null ? 'proxy server' : _hex(record.destination!)}; '
          'TX via ${record.proxyLabel}; ${record.outcome}; ${record.elapsed!.inMilliseconds} ms',
      isError: record.failed,
    );
    _notify();
  }

  Future<void> _sendOnly(MeshProxyLink link, int destination, Future<void> Function() send) async {
    final command = _startCommand(link, destination, null)..outcome = 'Sending';
    final stopwatch = Stopwatch()..start();
    try {
      await send();
      command.outcome = 'Sent; no status awaited';
    } catch (error) {
      command.failed = true;
      command.outcome = '$error';
      rethrow;
    } finally {
      _finishCommand(command, stopwatch);
    }
  }

  Future<void> requestIvUpdate() async {
    await _run('Request IV Update', () async {
      final before = await _iv!.getState();
      await _iv!.initiateIvUpdate();
      final after = await _iv!.getState();
      traffic.add(
        'IV',
        _ivNumber(after.ivIndex) == _ivNumber(before.ivIndex)
            ? 'IV request deferred by production timing/state guards; current state retained'
            : 'IV Update initiated by the production coordinator',
      );
    });
  }

  Future<void> sendBeacon() async {
    await _run('Send Secure Network Beacon', () async {
      await _requireProxy().proxy.meshTransport!.sendMeshBeacon();
      traffic.add('TX', 'Secure Network Beacon sent over the selected Proxy GATT link');
    });
  }

  /// Remote nodes keep their real timers; only this app's clock advances.
  Future<void> advanceLocalTime(Duration duration) async {
    await _run('Advance local time', () async {
      await meshClock.advance(duration);
      await _iv!.maintain();
      traffic.add(
        'SIM',
        'Local clock advanced ${duration.inHours}h; total offset ${meshClock.offset.inHours}h. '
            'Remote clocks unchanged.',
      );
    });
  }

  /// Stages a forward-only SEQ allocation so the NEXT real send crosses threshold.
  Future<void> stageSequenceThreshold() async {
    await _run('Stage local SEQ near threshold', () async {
      _requireOffline();
      if ((await _iv!.getState()).isInProgress) {
        throw StateError('Stage SEQ only during Normal Operation');
      }
      final address = _requireProvisioner();
      final storage = network.getStorage();
      final current = await storage.getNodeSequenceNumber(address) ?? 0;
      final target = _iv!.sequenceNumberInitiationThreshold - 1;
      if (current >= target) {
        throw StateError('SEQ is already at or above the staging point; it will not be lowered');
      }
      await storage.storeNodeSequenceNumber(address, target, expectedNetworkGeneration: storage.networkGeneration);
      traffic.add(
        'SIM',
        'SEQ moved forwards ${_hex(current, 6)} → ${_hex(target, 6)}. Next allocated PDU crosses the IV threshold.',
      );
    });
  }

  /// Locally injects an authenticated (or deliberately invalid) beacon offline.
  Future<void> simulateBeacon({
    required int ivIndex,
    required bool ivUpdateFlag,
    bool invalidAuthentication = false,
  }) async {
    await _run('Simulate received Secure Network Beacon', () async {
      _requireOffline();
      if (ivIndex < 0 || ivIndex > 0xFFFFFFFF) {
        throw ArgumentError('IV Index must be an unsigned 32-bit value');
      }
      final key = await network.getNetworkKey();
      if (key == null) {
        throw StateError('Network Key unavailable');
      }
      final before = await _iv!.getState();
      final beacon = SecureNetworkBeacon.create(
        networkKey: key,
        ivIndex: HexUtils.int32toBytes(ivIndex),
        keyRefreshFlag: false,
        ivUpdateFlag: ivUpdateFlag,
      ).toPdu();
      if (invalidAuthentication) {
        beacon[beacon.length - 1] ^= 1;
      }
      await _simulation!.receiveData([ProxyPduType.meshBeacon, ...beacon]);
      final after = await _iv!.getState();
      traffic.add(
        'SIM',
        'LOCAL RX simulation (${invalidAuthentication ? 'invalid authentication' : 'signed by current NetKey'}): '
            'IV ${_ivNumber(before.ivIndex)} → ${_ivNumber(after.ivIndex)}, '
            'IVU ${before.isInProgress} → ${after.isInProgress}. No radio input.',
      );
    });
  }

  Future<void> refresh() async => await _run('Refresh mesh state', _refresh);

  Future<void> _refreshSafely() async {
    try {
      await withClock(meshClock.clock, _refresh);
    } catch (error, stackTrace) {
      _recordError('Read mesh state', error, stackTrace, background: true);
    }
  }

  Future<void> _refresh() async {
    if (_closed || _iv == null) {
      return;
    }
    // Serialize snapshots rather than dropping a refresh that follows a commit.
    // The caller of an action must observe its final state, even if a stream
    // notification started reading the previous state a moment earlier.
    final previous = _refreshTask ?? Future<void>.value();
    final task = previous.then((_) => _readSnapshot());
    // A failed read belongs to its caller; it must not poison later reads or
    // prevent shutdown/reset from draining the snapshot queue.
    final completion = task.then<void>((_) {}, onError: (Object error, StackTrace stackTrace) {});
    _refreshTask = completion;
    try {
      await task;
    } finally {
      if (identical(_refreshTask, completion)) {
        _refreshTask = null;
      }
    }
  }

  Future<void> _readSnapshot() async {
    if (_closed || _iv == null) {
      return;
    }
    final storage = network.getStorage();
    final state = await _iv!.getState();
    final provisioner = _requireProvisioner();
    final replay = <int, int?>{};
    await _readNextAddress();
    for (final node in nodes) {
      for (final address in node.elements?.keys ?? [if (node.unicastAddress != null) node.unicastAddress!]) {
        replay[address] = await storage.getLastReceivedSeqAuth(address);
      }
    }
    snapshot = MeshNetworkSnapshot(
      ivState: state,
      ivIndex: _ivNumber(state.ivIndex),
      txIvIndex: _ivNumber(await _iv!.getIvIndexForTransmission()),
      provisionerAddress: provisioner,
      sequenceNumber: await storage.getNodeSequenceNumber(provisioner) ?? 0,
      nextUnicastAddress: _nextAddress,
      networkGeneration: storage.networkGeneration,
      sequenceThreshold: _iv!.sequenceNumberInitiationThreshold,
      queueSize: _links.values.fold(0, (count, link) => count + (link.proxy.meshTransport?.queueSize ?? 0)),
      activeTransactionCount: _links.values.fold(
        0,
        (count, link) => count + (link.proxy.meshTransport?.activeTransactionCount ?? 0),
      ),
      replayFloors: Map.unmodifiable(replay),
      updatedAt: DateTime.now(),
    );
    _notify();
  }

  /// A local network replacement; does not send reset commands to remote nodes.
  Future<void> resetNetwork() async {
    await _run('Replace local mesh network', () async {
      _refreshTimer?.cancel();
      try {
        await _refreshTask;
        await bearer.stopScan();
        for (final id in _links.keys.toList()) {
          await _dropProxy(id);
        }
        _simulation?.cancelAllTransactions();
        await _ivSubscription?.cancel();
        network.networkContext.dispose();
        _iv = null;
        _simulation = null;
        networkIdentity = null;
        snapshot = null;
        initialized = false;
        await meshClock.resetForNewNetwork();
        await network.resetNetwork();
        _compositions.clear();
        _nodeStatuses.clear();
        _observations.clear();
        _commands.clear();
        proxyRoute = MeshProxyRoute.automatic;
        pinnedProxyId = null;
        selectedNodeAddress = null;
        _provisionerAddress = await network.getStorage().getProvisionerUnicastAddress();
        await _loadNetworkIdentity();
        await _bindCoordinator();
        initialized = true;
        traffic.add(
          'NETWORK',
          'New local mesh created with new keys, IV zero, cleared SEQ/replay history, and real local time',
        );
      } finally {
        if (!_closed && initialized) {
          _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_refreshSafely()));
        }
      }
    });
  }

  MeshProxyLink _proxyForNode(ProvisionedMeshNode node) {
    if (proxyRoute == MeshProxyRoute.pinned) {
      return _requirePinnedProxy();
    }
    final direct = _links[node.uuid];
    if (direct?.isReady == true) {
      return direct!;
    }
    if (proxyRoute == MeshProxyRoute.direct) {
      throw StateError(
        'Connect a ready direct proxy for node ${_hex(node.unicastAddress!)}; direct-only routing has no fallback',
      );
    }
    return _requireProxy();
  }

  MeshProxyLink _proxyForDestination(int destination) {
    if (proxyRoute == MeshProxyRoute.pinned) {
      return _requirePinnedProxy();
    }
    final node = nodes
        .where((node) => node.unicastAddress == destination || (node.elements?.containsKey(destination) ?? false))
        .firstOrNull;
    if (node != null) {
      return _proxyForNode(node);
    }
    if (proxyRoute == MeshProxyRoute.direct) {
      throw StateError('Direct-only routing requires a stored unicast node; use Automatic or Pinned proxy for groups');
    }
    return _requireProxy();
  }

  MeshProxyLink _requirePinnedProxy() {
    final link = _links[pinnedProxyId];
    if (link == null || !link.isReady) {
      throw StateError('Pinned proxy ${pinnedProxyId ?? 'not selected'} is unavailable; no fallback');
    }
    return link;
  }

  MeshProxyLink _requireProxy() {
    final link = activeProxy;
    if (link == null || !link.isReady) {
      throw StateError('Connect and select a Mesh Proxy GATT link first');
    }
    return link;
  }

  int _requireProvisioner() {
    final address = _provisionerAddress;
    if (address == null) {
      throw StateError('Provisioner address is unavailable');
    }
    return address;
  }

  void _requireOffline() {
    if (_links.isNotEmpty) {
      throw StateError('Disconnect every proxy before a local security-state experiment');
    }
  }

  /// Runs [body] as the only action and returns whether it finished without an error.
  ///
  /// Returns false without running [body] while another action is busy or after [close].
  Future<bool> _run(String action, Future<void> Function() body) async {
    if (_closed || busy) {
      return false;
    }
    busy = true;
    final operationDone = Completer<void>();
    _operationDone = operationDone;
    activeAction = action;
    lastError = null;
    lastActionSucceeded = true;
    _notify();
    await withClock(meshClock.clock, () async {
      try {
        await body();
      } catch (error, stackTrace) {
        _recordError(action, error, stackTrace);
      } finally {
        if (!_closed) {
          await _refreshSafely();
          busy = false;
          activeAction = null;
          _notify();
        }
        operationDone.complete();
      }
    });
    return lastActionSucceeded;
  }

  /// Shows an error. A [background] error does not belong to the running action and is only logged once.
  void _recordError(String action, Object error, StackTrace stackTrace, {bool background = false}) {
    if (_closed) {
      return;
    }
    final message = '$action: $error';
    if (background && message == lastError) {
      return;
    }
    if (!background) {
      lastActionSucceeded = false;
    }
    lastError = message;
    traffic.add('ERROR', message, details: stackTrace.toString(), isError: true);
    _notify();
  }

  /// Stops callbacks, transactions, native links and timers without deleting keys.
  Future<void> close() async {
    await (_closing ??= _close());
  }

  Future<void> _close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    // Cancel current radio transactions first; then let an in-flight action
    // reach its own cleanup before disposing the state it may still access.
    for (final link in _links.values) {
      link.proxy.meshTransport?.cancelAllTransactions();
    }
    for (final cancel in _pendingResponses.values.expand((callbacks) => callbacks).toList()) {
      cancel();
    }
    await _operationDone?.future;
    await _refreshTask;
    _refreshTimer?.cancel();
    _removeListeners();
    for (final id in _links.keys.toList()) {
      try {
        await _dropProxy(id);
      } catch (error, stackTrace) {
        traffic.add('ERROR', 'Close native proxy: $error', details: stackTrace.toString(), isError: true);
      }
    }
    _simulation?.cancelAllTransactions();
    await _ivSubscription?.cancel();
    network.networkContext.dispose();
    await bearer.close();
    await _statuses.close();
    if (_trafficWriter != null) {
      meshLogger
        ..removeWriter(_trafficWriter!)
        ..setMinLogLevel(null);
    }
    bearer.dispose();
    meshClock.dispose();
    traffic.dispose();
    super.dispose();
  }

  static int _ivNumber(List<int>? bytes) => (bytes ?? []).fold(0, (value, byte) => (value << 8) | byte);
  static String _hex(int value, [int width = 4]) => '0x${value.toRadixString(16).padLeft(width, '0')}';
  static String _bytes(List<int> bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ');
}

/// The provisioning method for the traffic log, without the static OOB value or the public key.
String _describeMethod(ProvisioningMethod method) {
  final authentication = switch (method.authentication) {
    StaticOobAuthentication(:final staticOob) => 'static OOB of ${staticOob.length} bytes',
    OutputOobAuthentication(:final action, :final size) => 'output OOB ${action.name}, size $size',
    InputOobAuthentication(:final action, :final size) => 'input OOB ${action.name}, size $size',
    _ => 'No OOB',
  };
  return method.usesPublicKeyOob ? '$authentication, OOB public key' : authentication;
}
