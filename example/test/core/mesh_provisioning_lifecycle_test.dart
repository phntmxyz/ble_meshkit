import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer.dart';
import 'package:ble_meshkit/src/transport/lower_transport_layer_callback.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer.dart';
import 'package:ble_meshkit/src/transport/upper_transport_layer_callback.dart';
import 'package:ble_meshkit/src/utils/nonce_builder.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_provisioning_lifecycle_device.dart';
import '../fakes/proxy_filter_replies.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults to automatic setup, allows manual setup and restores the same network', () async {
    SharedPreferences.setMockInitialValues({});
    ECDHHelper.newInstance();
    final native = FakeGattEvents.install();
    final controllers = <MeshController>[];
    final scanners = <FakeMeshScanner>[];
    final devices = <FakeProvisioningLifecycleDevice>[];
    addTearDown(() async {
      for (final controller in controllers.reversed) {
        await controller.close();
      }
      ECDHHelper.newInstance();
      for (final scanner in scanners) {
        await scanner.close();
      }
      for (final device in devices) {
        await device.close();
      }
    });

    Future<MeshController> createController() async {
      final scanner = FakeMeshScanner();
      scanners.add(scanner);
      final controller = MeshController(
        bearer: GattMeshBearer(scanner: scanner),
        meshClock: MeshClock(realNow: () => DateTime.utc(2026, 10, 9, 12)),
      );
      controllers.add(controller);
      await controller.initialize();
      expect(controller.lastError, isNull);
      return controller;
    }

    final controller = await createController();
    final originalKey = List<int>.of((await controller.network.getNetworkKey())!);
    final originalIv = List<int>.of((await controller.network.getStorage().getIvIndex())!);
    final originalNetworkId = controller.networkIdentity!.networkIdHex;
    var checkedBeforeComplete = 0;

    for (var index = 0; index < 2; index++) {
      final address = index + 2;
      final device = FakeProvisioningLifecycleDevice(
        id: 'native-provisioning-lifecycle-$index',
        notifications: native.notifications,
        written: native.written,
      );
      devices.add(device);
      final replies = ProxyFilterReplies(networkContext: controller.network.networkContext, address: address);
      device.onProxyPdu = (pdu) async {
        expect(pdu.type, ProxyPduType.proxyConfiguration);
        await device.emitProxyNetworkPdu(await replies.reply(pdu.value), type: ProxyPduType.proxyConfiguration);
      };
      device.beforeComplete = (data) async {
        // Assert against the key captured before either attempt, not a value
        // read back from the same session or its diagnostic audit.
        expect(data.length, 25);
        expect(data.sublist(0, 16), originalKey);
        expect(data.sublist(16, 19), [0, 0, 0]);
        expect(data.sublist(19, 23), originalIv);
        expect(data.sublist(23), HexUtils.int16toBytes(address));
        expect(controller.nodes.length, index);
        expect(controller.network.isDeviceProvisioned(device.remoteId.str), isFalse);
        expect(await controller.network.getStorage().getDeviceKey(HexUtils.int16toBytes(address)), isNull);
        expect(device.proxyPdus, isEmpty);
        checkedBeforeComplete++;
      };

      if (index == 0) {
        await _setUpNode(
          controller,
          device,
          address: address,
          networkKey: originalKey,
          ivIndex: originalIv,
          provision: () async {
            expect(await controller.provision(_advertisement(device)), address);
          },
        );
      } else {
        expect(await controller.provision(_advertisement(device), setupAutomatically: false), address);
        expect(controller.busy, isFalse);
        expect(controller.lastError, isNull);
        expect(controller.compositions.containsKey(address), isFalse);
        expect(device.proxyPdus.length, 2);
        expect(device.proxyPdus.every((pdu) => pdu.type == ProxyPduType.proxyConfiguration), isTrue);
        controller.selectProxy(devices.first.remoteId.str);
        await _setUpNode(controller, device, address: address, networkKey: originalKey, ivIndex: originalIv);
      }
      expect(controller.busy, isFalse);

      expect(controller.lastError, isNull);
      expect(checkedBeforeComplete, index + 1);
      expect(device.provisioningOpcodes, [0, 2, 3, 5, 6, 7]);
      expect(device.provisioningData, isNotNull);
      expect(device.dataIn.writes.every((write) => write.withoutResponse), isTrue);
      expect(device.dataIn.writes.every((write) => write.value.length <= 20), isTrue);
      expect(device.connectCalls, 2);
      expect(device.connectedBeforeConnect, [false, false]);
      expect(device.disconnectCalls, 1);
      expect(device.discoveryCalls, 1);
      expect(device.proxyDiscoveryCalls, 1);
      expect(device.proxyNotificationsActive, isTrue);
      expect(native.notifications.hasListener, isFalse);
      expect(native.written.hasListener, isFalse);
      expect(controller.provisioningAddress, isNull);
      expect(controller.nodes.length, index + 1);
      expect(controller.nodes.singleWhere((node) => node.uuid == device.remoteId.str).unicastAddress, address);
      expect(await controller.network.getStorage().getDeviceKey(HexUtils.int16toBytes(address)), device.deviceKey);
      expect(await controller.network.getNetworkKey(), originalKey);
      expect(await controller.network.getStorage().getIvIndex(), originalIv);
      expect(controller.networkIdentity!.networkIdHex, originalNetworkId);
      expect(controller.proxies.singleWhere((proxy) => proxy.id == device.remoteId.str).isReady, isTrue);
      expect(controller.activeProxy!.isConnected, isTrue);
      expect(controller.snapshot!.nextUnicastAddress, address + 1);
      expect(scanners.single.startScanCalls, 0);
      expect(
        controller.traffic.entries.any(
          (entry) =>
              entry.message.startsWith('PB-GATT data audit for ${device.remoteId.str}:') &&
              entry.message.endsWith('NetKey MATCH; IV Index MATCH; address MATCH'),
        ),
        isTrue,
      );

      await _authenticateFilterWrites(controller, device, networkKey: originalKey, ivIndex: originalIv);
    }

    expect(controller.proxies.length, 2);
    for (final link in controller.proxies) {
      expect(link.proxy.networkContext, same(controller.network.networkContext));
      expect(link.proxy.meshTransport!.ivUpdateManager, same(controller.network.networkContext.ivUpdateManager));
    }
    final sequence = controller.snapshot!.sequenceNumber;
    expect(sequence, greaterThan(0));
    await controller.close();
    expect(devices.every((device) => !device.isConnected && !device.proxyNotificationsActive), isTrue);
    expect(native.services.hasListener, isFalse);
    SharedPreferences.resetStatic();

    final restored = await createController();

    expect(await restored.network.getNetworkKey(), originalKey);
    expect(await restored.network.getStorage().getIvIndex(), originalIv);
    expect(restored.networkIdentity!.networkIdHex, originalNetworkId);
    expect(restored.snapshot!.sequenceNumber, sequence);
    expect(restored.snapshot!.nextUnicastAddress, 4);
    expect(restored.nodes.map((node) => node.unicastAddress), unorderedEquals([2, 3]));
    expect(restored.proxies, isEmpty);
    for (var index = 0; index < devices.length; index++) {
      final composition = restored.compositions[index + 2];
      expect(composition, isNotNull);
      expect(composition!.companyId, 0x1234);
      expect(composition.productId, 0x5678);
      expect(composition.versionId, 0x0102);
      expect(composition.crpl, 0x80);
      expect(composition.features, 3);
      expect(composition.elements.single.address, index + 2);
      expect(composition.elements.single.sigModels, [0, 0x1000]);
      expect(composition.elements.single.vendorModels.single.companyId, 0xCDAB);
      expect(composition.elements.single.vendorModels.single.modelId, 0x0102);
      expect(restored.nodes.singleWhere((node) => node.unicastAddress == index + 2).uuid, devices[index].remoteId.str);
      expect(
        await restored.network.getStorage().getDeviceKey(HexUtils.int16toBytes(index + 2)),
        devices[index].deviceKey,
      );
    }
    final firstDevice = devices.first;
    final filterReplies = ProxyFilterReplies(networkContext: restored.network.networkContext);
    firstDevice.onProxyPdu = (pdu) async {
      await firstDevice.emitProxyNetworkPdu(
        await filterReplies.reply(pdu.value),
        type: ProxyPduType.proxyConfiguration,
      );
    };
    await restored.connectProxy(_advertisement(firstDevice));
    expect(restored.lastError, isNull);
    await _setUpNode(restored, firstDevice, address: 2, networkKey: originalKey, ivIndex: originalIv, resetAfter: true);
    expect(restored.nodes.single.unicastAddress, 3);
    expect(await restored.network.getStorage().getDeviceKey([0, 2]), isNull);
    expect(await restored.network.getStorage().getDeviceKey([0, 3]), devices.last.deviceKey);
    expect(restored.compositions.containsKey(2), isFalse);
    expect(restored.nodeStatuses.containsKey(2), isFalse);
    expect(firstDevice.isConnected, isFalse);
    expect(restored.proxies, isEmpty);
    expect(restored.snapshot!.nextUnicastAddress, 4);
    await restored.network.initialize();
    expect(restored.nodes.single.unicastAddress, 3);
  });
}

Future<void> _setUpNode(
  MeshController controller,
  FakeProvisioningLifecycleDevice device, {
  required int address,
  required List<int> networkKey,
  required List<int> ivIndex,
  bool resetAfter = false,
  Future<void> Function()? provision,
}) async {
  final storage = controller.network.getStorage();
  expect(await storage.getNetworkKey(), networkKey);
  final network = NetworkLayer(storage: storage, ivUpdateManager: controller.network.networkContext.ivUpdateManager);
  var peerSequence = device.nextMeshSequence;
  late final LowerTransportLayer lower;
  lower = LowerTransportLayer(
    storage: storage,
    callback: LowerTransportLayerDelegator(
      sendSegmentAcknowledgementMessage: (message) async {
        final sequence = HexUtils.int24toBytes(peerSequence++);
        final transport = lower
            .wrapControlMessage(opcode: message.opcode!, upperTransportPdu: message.parameters!, seq: sequence)
            .single;
        final response = await network.wrap(
          pduType: ProxyPduType.networkPdu,
          transportPdu: transport,
          ctl: 1,
          ttl: 5,
          src: message.src!,
          dst: message.dst!,
          ivIndex: ivIndex,
          seq: sequence,
        );
        await device.emitProxyNetworkPdu(response);
      },
      onIncompleteTimerExpired: (_, _) {},
    ),
  );
  final upper = UpperTransportLayer(
    callback: UpperTransportLayerDelegator(
      getStorage: () => storage,
      getSequenceNumber: (_) async => throw StateError('The peer supplies its own sequence numbers'),
    ),
  );
  final appKey = (await controller.network.getAppKey(0))!;
  final expectedRequests = [
    [0x80, 0x08, 0],
    [0x00, 0, 0, 0, ...appKey],
    [0x80, 0x3D, address, 0, 0, 0, 0, 0x10],
    [0x80, 0x3D, address, 0, 0, 0, 0xAB, 0xCD, 2, 1],
    [0x80, 0x49],
  ];
  final replies = [
    ConfigMessage.custom(
      opcode: 0x02,
      parameters: [
        0,
        0x34,
        0x12,
        0x78,
        0x56,
        0x02,
        0x01,
        0x80,
        0,
        0x03,
        0,
        0,
        0,
        2,
        1,
        0,
        0,
        0,
        0x10,
        0xAB,
        0xCD,
        2,
        1,
      ],
    ),
    ConfigMessage.custom(opcode: 0x8003, parameters: [0, 0, 0, 0]),
    ConfigMessage.custom(opcode: 0x803E, parameters: [0, address, 0, 0, 0, 0, 0x10]),
    ConfigMessage.custom(opcode: 0x803E, parameters: [0, address, 0, 0, 0, 0xAB, 0xCD, 2, 1]),
    ConfigMessage.custom(opcode: 0x804A, parameters: []),
  ];
  var requestCount = 0;
  final filterHandler = device.onProxyPdu;
  device.onProxyPdu = (pdu) async {
    if (pdu.type == ProxyPduType.proxyConfiguration) {
      await filterHandler!(pdu);
      return;
    }
    expect(controller.busy, isTrue);
    expect(pdu.type, ProxyPduType.networkPdu);
    final decoded = await network.unwrap(pdu.value, pduType: pdu.type);
    expect(decoded, isNotNull);
    if (decoded!.ctl == 1) {
      // The real transport acknowledges the segmented Composition response.
      return;
    }
    expect(decoded.src, [0, 1]);
    expect(decoded.dst, HexUtils.int16toBytes(address));
    expect(decoded.ivIndex, ivIndex);
    final access = await lower.unwrapAccessMessage(
      lowerTransportPdu: decoded.transportPdu,
      src: decoded.src,
      dst: decoded.dst,
      ttl: decoded.ttl,
      seq: decoded.seq,
      ivIndex: decoded.ivIndex,
    );
    if (access == null) {
      return; // AppKey Add is segmented; reassembly and acknowledgements use the real lower layer.
    }
    expect(access.akf, 0);
    expect(access.aid, 0);
    final requestNonce = NonceBuilder.generateDeviceNonce(
      aszmic: access.aszmic,
      seq: HexUtils.int24toBytes(access.sequenceNumber),
      src: decoded.src,
      dst: decoded.dst,
      ivIndex: ivIndex,
    );
    expect(
      upper.decryptAccessMessageWithDeviceKey(
        deviceKey: device.deviceKey!,
        deviceNonce: requestNonce,
        encryptedData: access.upperTransportPdu,
        micSize: 4,
      ),
      expectedRequests[requestCount],
    );
    if (requestCount == 0 && provision != null) {
      // No new provisioning operation may start between PB-GATT and setup.
      expect(await controller.provision(_advertisement(device)), isNull);
      expect(controller.lastError, isNull);
      controller.selectNode(null);
      controller.selectProxy(controller.proxies.first.id);
    }
    // Literal peer responses pass through the production crypto and SAR codecs.
    final status = replies[requestCount++];
    final responseSequence = HexUtils.int24toBytes(peerSequence);
    final responseNonce = NonceBuilder.generateDeviceNonce(
      aszmic: 0,
      seq: responseSequence,
      src: decoded.dst,
      dst: decoded.src,
      ivIndex: ivIndex,
    );
    final encrypted = upper.encryptAccessMessageWithDeviceKey(
      deviceKey: device.deviceKey!,
      deviceNonce: responseNonce,
      message: status.accessPdu!,
      micSize: 4,
    );
    final segments = lower.wrapAccessMessage(
      upperTransportPdu: encrypted,
      transMicLength: 4,
      akf: 0,
      aid: 0,
      seq: responseSequence,
    );
    for (var index = 0; index < segments.length; index++) {
      final response = await network.wrap(
        pduType: ProxyPduType.networkPdu,
        transportPdu: segments[index],
        ctl: 0,
        ttl: 5,
        src: decoded.dst,
        dst: decoded.src,
        ivIndex: ivIndex,
        seq: HexUtils.int24toBytes(peerSequence++),
      );
      await device.emitProxyNetworkPdu(response);
    }
  };
  try {
    // Changing the selected node must not redirect an in-flight setup.
    controller.selectNode(null);
    if (provision != null) {
      await provision();
    } else {
      final result = await controller.setupNode(address);
      expect(result, isNotNull);
      expect(result!.bound, 2);
      expect(result.skipped, 1);
      expect(result.failures, isEmpty);
    }
    expect(controller.lastError, isNull);
    expect(requestCount, 4);
    final composition = controller.compositions[address];
    expect(composition, isNotNull);
    expect(composition!.companyId, 0x1234);
    expect(composition.productId, 0x5678);
    expect(composition.versionId, 0x0102);
    expect(composition.elements.single.address, address);
    expect(composition.elements.single.sigModels, [0, 0x1000]);
    expect(composition.elements.single.vendorModels.single.companyId, 0xCDAB);
    if (resetAfter) {
      controller.selectNode(3);
      expect(await controller.removeNode(address, resetDevice: true), isTrue);
      expect(controller.lastError, isNull);
      expect(controller.selectedNodeAddress, 3);
      expect(requestCount, 5);
    }
  } finally {
    device.nextMeshSequence = peerSequence;
    device.onProxyPdu = null;
    lower.dispose();
  }
}

Future<void> _authenticateFilterWrites(
  MeshController controller,
  FakeProvisioningLifecycleDevice device, {
  required List<int> networkKey,
  required List<int> ivIndex,
}) async {
  // Verify the stored key still matches the captured pre-provisioning key,
  // then authenticate through the production NetworkLayer, not just its NID.
  expect(await controller.network.getNetworkKey(), networkKey);
  final network = NetworkLayer(
    storage: controller.network.getStorage(),
    ivUpdateManager: controller.network.networkContext.ivUpdateManager,
  );
  final filterPdus = device.proxyPdus.where((pdu) => pdu.type == ProxyPduType.proxyConfiguration).toList();
  expect(filterPdus.length, 2);
  final filters = <List<int>>[];
  for (final pdu in filterPdus) {
    expect(pdu.type, ProxyPduType.proxyConfiguration);
    final decoded = await network.unwrap(pdu.value, pduType: pdu.type);
    expect(decoded, isNotNull);
    expect(decoded!.ctl, 1);
    expect(decoded.ttl, 0);
    expect(decoded.src, [0, 1]);
    expect(decoded.dst, [0, 0]);
    expect(decoded.ivIndex, ivIndex);
    filters.add(decoded.transportPdu);
  }
  expect(filters, [
    [0, 0],
    [1, 0, 1],
  ]);
}

DiscoveredMeshDevice _advertisement(FakeProvisioningLifecycleDevice device) => DiscoveredMeshDevice(
  ScanResult(
    device: device,
    advertisementData: AdvertisementData(
      advName: 'Standard provisioning fixture',
      txPowerLevel: null,
      appearance: null,
      connectable: true,
      manufacturerData: const {},
      serviceData: const {},
      serviceUuids: [Guid(meshProvisioningServiceUuid)],
    ),
    rssi: -40,
    timeStamp: DateTime.utc(2026, 10, 9, 12),
  ),
);
