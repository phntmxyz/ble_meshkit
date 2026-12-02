import 'dart:async';

import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_config_message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/opcodes/proxy_config_message_opcodes.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit/src/utils/secret_logging.dart';

/// Transport callback interface used by proxy managers over a caller-supplied bearer.
///
/// Provides:
/// - [connect] and [disconnect] to open/close the underlying transport,
/// - [onSendData] to write raw bytes to the transport, and
/// - [receiveData] stream to deliver incoming payloads.
///
/// Status messages received from the mesh network are exposed via
/// [ProxyConnectionManager.statusMessages] on the manager itself.
class ProxyConnectionManagerCallback {
  /// Creates the callback set; [abortPendingWrite] is optional.
  ProxyConnectionManagerCallback({
    required this.connect,
    required this.disconnect,
    required this.onSendData,
    this.abortPendingWrite,
  });

  /// Open the underlying proxy transport.
  final Future<void> Function() connect;

  /// Close the underlying proxy transport.
  final Future<void> Function() disconnect;

  /// Send raw bytes over the transport.
  ///
  /// The provided [data] should be a complete Proxy PDU segment as produced by
  /// the delegator used by [MeshTransport]. Returns an optional response if the
  /// transport provides one; most write-without-response transports return null.
  final Future<List<int>?> Function(List<int> data) onSendData;

  /// Stops the underlying link so a timed-out write cannot reach a later session.
  ///
  /// Bearers that reuse native streams must disconnect the device.
  /// When omitted, [disconnect] must provide the same guarantee.
  final Future<void> Function()? abortPendingWrite;

  final StreamController<List<int>> _receiveDataController = StreamController<List<int>>();

  /// Stream of payloads received from the transport; use [onReceiveData] to feed it.
  Stream<List<int>> get receiveData => _receiveDataController.stream.asBroadcastStream();

  /// Passes [data] received from the transport on to [receiveData].
  void onReceiveData(List<int> data) {
    _receiveDataController.add(data);
  }
}

/// Abstract base for BLE Mesh Proxy managers.
///
/// Concrete implementations must manage the connection lifecycle and provide a
/// [MeshTransport] once connected. This class also provides convenience
/// helpers to send common configuration and access messages.
abstract class ProxyConnectionManager {
  /// Creates a manager that works on the mesh network of [networkContext].
  ProxyConnectionManager({required this.networkContext});

  final _logger = meshLogger.child(name: 'ProxyConnectionManager');

  /// Shared owner of this proxy's mesh network state and transport lifetime.
  final MeshNetworkContext networkContext;

  /// Storage for mesh network state, keys, and addresses used by transports.
  MeshStorage get storage => networkContext.storage;

  final StreamController<({int src, StatusMessage message})> _statusController =
      StreamController<({int src, StatusMessage message})>.broadcast();

  /// Stream of parsed status messages received from the mesh network.
  ///
  /// Subscribe after connecting to receive responses (e.g. Config Composition
  /// Data Status, Config AppKey Status, vendor messages, etc.).
  Stream<({int src, StatusMessage message})> get statusMessages => _statusController.stream;

  /// Dispatch a received status message to all current subscribers.
  void dispatchStatusMessage(int src, StatusMessage message) {
    if (!_statusController.isClosed) {
      _statusController.add((src: src, message: message));
    }
  }

  /// Exposes the active [MeshTransport] once connected, or `null` if not ready.
  MeshTransport? get meshTransport;

  /// Whether the proxy connection is currently established.
  bool get isConnected;

  /// Open the proxy connection and prepare the transport.
  Future<void> connect();

  /// Close the proxy connection and tear down the transport.
  Future<void> disconnect();

  /// Send a Config Message.
  ///
  /// The [message] parameter is the Config Message to send.
  Future<void> sendConfigMessage({required ConfigMessage message, required int dst}) => sendMessage(message, dst: dst);

  // send Config Composition Data Get
  /// Send a Config Composition Data Get message.
  ///
  /// The [dst] parameter is the unicast address of the destination node.
  Future<void> sendConfigCompositionDataGet({required int dst}) async {
    _logger.debug('Sending Config Composition Data Get');

    final message = ConfigMessage.compositionDataGet();
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Send a Proxy Configuration Message
  ///
  /// Proxy Config Messages are sent directly as PDU Type 0x02 (Proxy Configuration)
  /// without going through the mesh transport encryption.
  Future<void> sendProxyConfigMessage(ProxyConfigMessage message) async {
    if (!isConnected) {
      throw Exception('Not connected or callback not initialized');
    }

    _logger.trace('Sending Proxy Config Message: ${message.build().toByteString()}');

    // Send directly via callback (PDU Type 0x02 is handled by the transport layer)
    final srcAddr = await storage.getProvisionerUnicastAddress();
    if (srcAddr == null) {
      throw Exception('Provisioner unicast address not found');
    }
    message.src = HexUtils.int16toBytes(srcAddr);
    await meshTransport!.sendMessage(message);
  }

  /// Set proxy filter type to Whitelist (Accept List)
  ///
  /// After setting to whitelist, you must add addresses using [addAddressToProxyFilter]
  /// to allow messages to those addresses to pass through the proxy.
  Future<void> setProxyFilterToWhitelist() async {
    _logger.debug('Setting Proxy Filter to Whitelist (Accept List)');

    final message = ProxyConfigMessage.setFilterType(filterType: ProxyConfigMessageFilterType.acceptList);
    await sendProxyConfigMessage(message);
  }

  /// Set proxy filter type to Blacklist (Reject List)
  ///
  /// After setting to blacklist, all addresses are accepted except those added
  /// using [addAddressToProxyFilter].
  Future<void> setProxyFilterToBlacklist() async {
    _logger.debug('Setting Proxy Filter to Blacklist (Reject List)');

    final message = ProxyConfigMessage.setFilterType(filterType: ProxyConfigMessageFilterType.rejectList);
    await sendProxyConfigMessage(message);
  }

  /// Add one or more addresses to the proxy filter list
  ///
  /// [addresses] List of unicast/group addresses to add to the filter.
  ///
  /// If filter is in Whitelist mode: Only messages to these addresses will pass.
  /// If filter is in Blacklist mode: Messages to these addresses will be blocked.
  Future<void> addAddressToProxyFilter(List<int> addresses) async {
    _logger.debug(
      'Adding ${addresses.length} address(es) to Proxy Filter: ${addresses.map((a) => '0x${a.toByteString(4)}').join(', ')}',
    );

    final message = ProxyConfigMessage.addAddress(addresses: addresses);
    await sendProxyConfigMessage(message);
  }

  /// Remove one or more addresses from the proxy filter list
  ///
  /// [addresses] List of addresses to remove from the filter.
  Future<void> removeAddressFromProxyFilter(List<int> addresses) async {
    _logger.debug(
      'Removing ${addresses.length} address(es) from Proxy Filter: ${addresses.map((a) => '0x${a.toByteString(4)}').join(', ')}',
    );

    final message = ProxyConfigMessage.removeAddress(addresses: addresses);
    await sendProxyConfigMessage(message);
  }

  /// Configure proxy filter to accept all addresses
  ///
  /// This is typically called after connecting to a proxy node to ensure all
  /// messages destined for the provisioner are forwarded by the proxy.
  Future<void> configureProxyFilterForProvisioner() async {
    _logger.debug('Configuring Proxy Filter for Provisioner');

    await setProxyFilterToWhitelist();

    final provisionerAddress = await storage.getProvisionerUnicastAddress();
    if (provisionerAddress == null) {
      _logger.warning('Provisioner address not found, cannot configure proxy filter');
      return;
    }

    await addAddressToProxyFilter([provisionerAddress]);

    _logger.debug(
      'Proxy Filter configured: Whitelist with provisioner address 0x${provisionerAddress.toByteString(4)}',
    );
  }

  /// Add an app key to the node
  ///
  /// [dst] is the unicast address of the destination node
  /// [appKey] is the 16-byte application key to add
  /// [appKeyIndex] is the index to store the key at (usually 0)
  /// [netKeyIndex] is the index of the network key this app key is bound to (usually 0)
  Future<void> addAppKey({
    required int dst,
    required List<int> appKey,
    required int appKeyIndex,
    int netKeyIndex = 0,
  }) async {
    if (appKey.length != 16) {
      throw Exception('App key must be 16 bytes');
    }

    _logger.debug(
      'Adding app key at index $appKeyIndex (network key index: $netKeyIndex) to node 0x${dst.toByteString()}',
    );
    _logger.trace('App key: ${describeSecret(appKey)}');

    final message = ConfigMessage.appKeyAdd(appKey: appKey, appKeyIndex: appKeyIndex, netKeyIndex: netKeyIndex);
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Bind an app key to a model on a node
  ///
  /// [elementAddress] is the address of the element containing the model
  /// [modelId] is the ID of the model to bind the app key to
  /// [appKeyIndex] is the index of the app key to bind (usually 0)
  /// [companyId] is the company ID
  Future<void> bindAppKeyToModel({
    required int elementAddress,
    required int modelId,
    required int appKeyIndex,
    int? companyId,
  }) async {
    _logger.debug(
      'Binding app key index $appKeyIndex to model 0x${modelId.toByteString(4)} on element 0x${elementAddress.toByteString(4)}',
    );

    final message = ConfigMessage.modelAppBind(
      elementAddress: elementAddress,
      modelId: modelId,
      appKeyIndex: appKeyIndex,
      companyId: companyId,
    );
    await sendConfigMessage(message: message, dst: elementAddress);
  }

  /// Subscribe a model on a node to a group address.
  ///
  /// [dst] is the unicast address of the node (used for config message routing).
  /// [elementAddress] is the address of the element containing the model.
  /// [subscriptionAddress] is the group address to subscribe to (0xC000–0xFEFF).
  /// [modelId] is the SIG or vendor model ID.
  /// [companyId] is required for vendor models.
  Future<void> addModelSubscription({
    required int dst,
    required int elementAddress,
    required int subscriptionAddress,
    required int modelId,
    int? companyId,
  }) async {
    _logger.debug(
      'Subscribing model 0x${modelId.toByteString(4)} on element 0x${elementAddress.toByteString(4)} '
      'to group 0x${subscriptionAddress.toByteString(4)}',
    );
    final message = ConfigMessage.modelSubscriptionAdd(
      elementAddress: elementAddress,
      subscriptionAddress: subscriptionAddress,
      modelId: modelId,
      companyId: companyId,
    );
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Remove a model subscription from a group address.
  Future<void> removeModelSubscription({
    required int dst,
    required int elementAddress,
    required int subscriptionAddress,
    required int modelId,
    int? companyId,
  }) async {
    _logger.debug(
      'Removing subscription of model 0x${modelId.toByteString(4)} on element 0x${elementAddress.toByteString(4)} '
      'from group 0x${subscriptionAddress.toByteString(4)}',
    );
    final message = ConfigMessage.modelSubscriptionDelete(
      elementAddress: elementAddress,
      subscriptionAddress: subscriptionAddress,
      modelId: modelId,
      companyId: companyId,
    );
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Subscribe multiple models on a single element to a fixed group address.
  ///
  /// Sends one `Config Model Subscription Add` per model ID.
  /// [dst] is the node's unicast address, [elementAddress] the element within
  /// that node, [groupAddress] the target group (0xC000–0xFEFF).
  /// [companyId] is required for vendor models.
  Future<void> subscribeNodeModelsToGroup({
    required int dst,
    required int elementAddress,
    required int groupAddress,
    required List<int> modelIds,
    int? companyId,
  }) async {
    _logger.debug(
      'Subscribing ${modelIds.length} model(s) on element 0x${elementAddress.toByteString(4)} '
      'to group 0x${groupAddress.toByteString(4)}',
    );
    for (final modelId in modelIds) {
      await addModelSubscription(
        dst: dst,
        elementAddress: elementAddress,
        subscriptionAddress: groupAddress,
        modelId: modelId,
        companyId: companyId,
      );
    }
  }

  /// Unsubscribe multiple models on a single element from a fixed group address.
  ///
  /// Sends one `Config Model Subscription Delete` per model ID.
  /// [companyId] is required for vendor models.
  Future<void> unsubscribeNodeModelsFromGroup({
    required int dst,
    required int elementAddress,
    required int groupAddress,
    required List<int> modelIds,
    int? companyId,
  }) async {
    _logger.debug(
      'Unsubscribing ${modelIds.length} model(s) on element 0x${elementAddress.toByteString(4)} '
      'from group 0x${groupAddress.toByteString(4)}',
    );
    for (final modelId in modelIds) {
      await removeModelSubscription(
        dst: dst,
        elementAddress: elementAddress,
        subscriptionAddress: groupAddress,
        modelId: modelId,
        companyId: companyId,
      );
    }
  }

  /// Subscribe multiple models on a single element to a virtual address group.
  ///
  /// Uses `Config Model Subscription Virtual Address Add` which carries the
  /// full 128-bit [virtualAddress] (Label UUID) bytes rather than the derived
  /// 16-bit address.
  Future<void> subscribeNodeModelsToVirtualGroup({
    required int dst,
    required int elementAddress,
    required List<int> virtualAddress,
    required List<int> modelIds,
  }) async {
    assert(virtualAddress.length == 16, 'Virtual address (Label UUID) must be 16 bytes');
    _logger.debug(
      'Subscribing ${modelIds.length} model(s) on element 0x${elementAddress.toByteString(4)} '
      'to virtual group (label: ${virtualAddress.map((b) => b.toByteString()).join()})',
    );
    for (final modelId in modelIds) {
      final message = ConfigMessage.modelSubscriptionVirtualAddressAdd(
        elementAddress: elementAddress,
        virtualAddress: virtualAddress,
        modelId: modelId,
      );
      await sendConfigMessage(message: message, dst: dst);
    }
  }

  /// Unsubscribe multiple models on a single element from a virtual address group.
  Future<void> unsubscribeNodeModelsFromVirtualGroup({
    required int dst,
    required int elementAddress,
    required List<int> virtualAddress,
    required List<int> modelIds,
  }) async {
    assert(virtualAddress.length == 16, 'Virtual address (Label UUID) must be 16 bytes');
    _logger.debug(
      'Unsubscribing ${modelIds.length} model(s) on element 0x${elementAddress.toByteString(4)} '
      'from virtual group (label: ${virtualAddress.map((b) => b.toByteString()).join()})',
    );
    for (final modelId in modelIds) {
      final message = ConfigMessage.modelSubscriptionVirtualAddressDelete(
        elementAddress: elementAddress,
        virtualAddress: virtualAddress,
        modelId: modelId,
      );
      await sendConfigMessage(message: message, dst: dst);
    }
  }

  /// Get the subscription list for a SIG model on an element.
  Future<void> getSigModelSubscriptions({required int dst, required int elementAddress, required int modelId}) async {
    _logger.debug(
      'Getting SIG model subscription list for model 0x${modelId.toByteString(4)} '
      'on element 0x${elementAddress.toByteString(4)}',
    );
    final message = ConfigMessage.sigModelSubscriptionGet(elementAddress: elementAddress, modelId: modelId);
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Get the subscription list for a vendor model on an element.
  Future<void> getVendorModelSubscriptions({
    required int dst,
    required int elementAddress,
    required int companyId,
    required int modelId,
  }) async {
    _logger.debug(
      'Getting vendor model subscription list for model 0x${modelId.toByteString(4)} '
      'on element 0x${elementAddress.toByteString(4)}',
    );
    final message = ConfigMessage.vendorModelSubscriptionGet(
      elementAddress: elementAddress,
      companyId: companyId,
      modelId: modelId,
    );
    await sendConfigMessage(message: message, dst: dst);
  }

  /// Send any mesh message (Access or Config) to a destination node.
  ///
  /// Sets [src], [dst] and — for application-layer messages (akf=1) — the
  /// App Key from storage. Config Messages (akf=0) use the Device Key which
  /// is resolved by the transport layer based on [dst].
  ///
  /// [supersedeKey] opts the message into transport-queue superseding: if a
  /// message with an equal key is still waiting in the queue, it is replaced
  /// by this one instead of appending. See [MeshTransport.sendMessage].
  ///
  /// [ProxyConfigMessage] is not covered here as it uses a different PDU type;
  /// use [sendProxyConfigMessage] for those.
  Future<void> sendMessage(AccessMessage message, {required int dst, Object? supersedeKey}) async {
    if (!isConnected || meshTransport == null) {
      throw Exception('Not connected or mesh transport not initialized');
    }

    final srcAddr = await storage.getProvisionerUnicastAddress();
    if (srcAddr == null) {
      throw Exception('Provisioner unicast address not found');
    }
    message.src = HexUtils.int16toBytes(srcAddr);
    message.dst = HexUtils.int16toBytes(dst);

    if (message.akf == 1) {
      final appKey = await storage.getAppKey(0);
      if (appKey != null) {
        message.applicationKey = appKey;
      }
    }

    await meshTransport!.sendMessage(message, supersedeKey: supersedeKey);
  }

  /// Send a custom vendor message
  /// [dst] is the destination address
  /// [companyId] is the company ID
  /// [vendorOpcode] is the vendor opcode
  /// [parameters] is the parameters in bytes
  /// [supersedeKey] opts the message into transport-queue superseding: a
  /// still-waiting queued message with an equal key is replaced by this one
  /// instead of appending. See [MeshTransport.sendMessage].
  Future<void> sendVendorMessage({
    required int dst,
    required int companyId,
    required int vendorOpcode,
    required List<int> parameters,
    Object? supersedeKey,
  }) async {
    if (!isConnected || meshTransport == null) {
      throw Exception('Not connected or mesh transport not initialized');
    }

    // Create a custom Access Message
    final message = CustomAccessMessage.vendor(
      companyId: companyId,
      vendorOpcode: vendorOpcode,
      parameters: parameters,
    );

    final srcAddr = await storage.getProvisionerUnicastAddress();
    if (srcAddr == null) {
      throw Exception('Provisioner unicast address not found');
    }
    message.src = HexUtils.int16toBytes(srcAddr);
    message.dst = HexUtils.int16toBytes(dst);

    final appKey = await storage.getAppKey(0);
    if (appKey != null) {
      message.applicationKey = appKey;
    }

    await meshTransport!.sendMessage(message, supersedeKey: supersedeKey);
  }
}
