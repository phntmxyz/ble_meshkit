import 'dart:async';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/bearer/discovered_mesh_device.dart';
import 'package:ble_meshkit_example/bearer/gatt_mesh_bearer.dart';
import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:ble_meshkit_example/core/mesh_commands.dart';
import 'package:ble_meshkit_example/core/mesh_controller.dart';
import 'package:ble_meshkit_example/core/mesh_proxy_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes/fake_gatt_events.dart';
import '../fakes/fake_mesh_scanner.dart';
import '../fakes/fake_proxy_device.dart';
import '../fakes/proxy_filter_replies.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGattEvents nativeEvents;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    nativeEvents = FakeGattEvents.install();
  });

  Future<MeshController> controllerFor(FakeProxyDevice device, {FakeMeshScanner? scanner}) async {
    final meshScanner = scanner ?? FakeMeshScanner();
    final controller = MeshController(
      bearer: GattMeshBearer(scanner: meshScanner),
      meshClock: MeshClock(realNow: () => DateTime.utc(2026, 10, 9, 12)),
      // The fake proxy answers at once, so a missing status is certain long before the production timeout.
      responseTimeout: const Duration(milliseconds: 500),
    );
    addTearDown(() async {
      device.remainConnected = false;
      device.dataOut.failNotifications = false;
      device.dataOut.failDisableNotifications = false;
      device.dataIn.writeError = null;
      await controller.close();
      await meshScanner.close();
      await device.close();
    });
    await controller.initialize();
    final replies = ProxyFilterReplies(networkContext: controller.network.networkContext);
    final sar = SARHelper();
    addTearDown(sar.clearAllReassembly);
    device.dataIn.onWrite = (value) async {
      final pdu = sar.processPduSegment(ProxyPduType.proxyConfiguration, value);
      if (pdu != null) {
        final reply = await replies.reply(pdu);
        for (final segment in sar.segmentPdu(ProxyPduType.proxyConfiguration, reply)) {
          device.dataOut.values.add(segment);
        }
      }
    };
    return controller;
  }

  group('BLE Mesh Kit with the real GATT proxy manager', () {
    test('filter replacement confirms type and edits accept unchanged counts', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await controller.connectProxy(_advertisement(device));
      final link = controller.activeProxy!;
      expect(link.filterStatus?.listSize, 1);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      final replies = <List<int>>[
        [1, 0, 0], // Reject list reset.
        [1, 0, 1], // Add.
        [1, 0, 1], // Duplicate add does not increase the count.
        [1, 0, 0], // Remove.
      ];
      var replyIndex = 0;
      device.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.proxyConfiguration, value) != null) {
          link.proxy.dispatchStatusMessage(
            2,
            ProxyFilterStatusMessage(
              ReceivedMessage()
                ..pduType = ProxyPduType.proxyConfiguration
                ..opcode = 3
                ..parameters = replies[replyIndex++],
            ),
          );
        }
      };
      await controller.setProxyFilter(acceptList: false, addresses: [0xC000]);
      expect(controller.lastError, isNull);
      expect(link.filterStatus?.acceptList, isFalse);
      expect(link.filterStatus?.listSize, 1);
      await controller.editProxyFilter(addresses: [0xC000], remove: false);
      expect(controller.lastError, isNull);
      expect(link.filterStatus?.listSize, 1);
      await controller.editProxyFilter(addresses: [0xC000], remove: true);
      expect(controller.lastError, isNull);
      expect(link.filterStatus?.listSize, 0);
      expect(link.filterStatus?.receivedAt, isNotNull);
      expect(replyIndex, 4);
      final writes = device.dataIn.writes.length;
      await controller.editProxyFilter(addresses: [], remove: false);
      expect(controller.lastError, contains('at least one'));
      await controller.setProxyFilter(acceptList: true, addresses: [0x10000]);
      expect(controller.lastError, contains('1–65535'));
      expect(device.dataIn.writes.length, writes);
    });

    test('filter edit requires the original proxy reply even when the active proxy changes', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await controller.connectProxy(_advertisement(device));
      final first = controller.activeProxy!;
      final alternate = FakeProxyDevice(nativeEvents, id: 'alternate-proxy');
      addTearDown(alternate.close);
      final replies = ProxyFilterReplies(networkContext: controller.network.networkContext);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      alternate.dataIn.onWrite = (value) async {
        final pdu = sar.processPduSegment(ProxyPduType.proxyConfiguration, value);
        if (pdu != null) {
          final reply = await replies.reply(pdu);
          for (final segment in sar.segmentPdu(ProxyPduType.proxyConfiguration, reply)) {
            alternate.dataOut.values.add(segment);
          }
        }
      };
      await controller.connectProxy(_advertisement(alternate));
      final second = controller.activeProxy!;
      final written = Completer<void>();
      alternate.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.proxyConfiguration, value) != null && !written.isCompleted) {
          written.complete();
        }
      };
      ProxyFilterStatusMessage status({int type = 2, int filter = 0}) => ProxyFilterStatusMessage(
        ReceivedMessage()
          ..pduType = type
          ..opcode = 3
          ..parameters = [filter, 0, 2],
      );
      var completed = false;
      final editing = controller.editProxyFilter(addresses: [0xC000], remove: false).then((_) => completed = true);
      await written.future;
      controller.selectProxy(first.id);
      first.proxy.dispatchStatusMessage(2, status());
      second.proxy.dispatchStatusMessage(3, status(type: 0));
      second.proxy.dispatchStatusMessage(3, status(filter: 2));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(completed, isFalse);
      expect(second.filterStatus?.listSize, 1);
      second.proxy.dispatchStatusMessage(3, status());
      await editing;
      expect(controller.lastError, isNull);
      expect(second.filterStatus?.listSize, 2);
      expect(controller.commands.first.proxyLabel, second.label);
    });

    test('pinned route overrides a ready direct link and survives its own disconnect without fallback', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      final alternate = FakeProxyDevice(nativeEvents, id: 'alternate-proxy');
      addTearDown(alternate.close);
      final replies = ProxyFilterReplies(networkContext: controller.network.networkContext);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      alternate.dataIn.onWrite = (value) async {
        final pdu = sar.processPduSegment(ProxyPduType.proxyConfiguration, value);
        if (pdu != null) {
          final reply = await replies.reply(pdu);
          for (final segment in sar.segmentPdu(ProxyPduType.proxyConfiguration, reply)) {
            alternate.dataOut.values.add(segment);
          }
        }
      };
      await controller.connectProxy(_advertisement(alternate));
      alternate.dataIn.onWrite = null;
      device.dataIn.onWrite = null;
      controller.setProxyRoute(MeshProxyRoute.pinned, proxyId: alternate.remoteId.str);
      final directWrites = device.dataIn.writes.length;
      final alternateWrites = alternate.dataIn.writes.length;
      await controller.sendRawSig(dst: 2, opcode: 0x8201, parameters: []);
      expect(controller.lastError, isNull);
      expect(device.dataIn.writes.length, directWrites);
      expect(alternate.dataIn.writes.length, greaterThan(alternateWrites));
      await controller.disconnectProxy(alternate.remoteId.str);
      expect(controller.hasProxy, isTrue);
      expect(controller.activeProxy!.id, device.remoteId.str);
      await controller.sendRawSig(dst: 2, opcode: 0x8201, parameters: []);
      expect(controller.lastError, contains('no fallback'));
      expect(controller.pinnedProxyId, alternate.remoteId.str);
      expect(device.dataIn.writes.length, directWrites);
      controller.setProxyRoute(MeshProxyRoute.direct);
      await controller.sendRawSig(dst: 0xC000, opcode: 0x8201, parameters: []);
      expect(controller.lastError, contains('Direct-only routing requires a stored unicast node'));
      expect(device.dataIn.writes.length, directWrites);
      controller.setProxyRoute(MeshProxyRoute.automatic);
      await controller.sendRawSig(dst: 2, opcode: 0x8201, parameters: []);
      expect(controller.lastError, isNull);
      expect(device.dataIn.writes.length, greaterThan(directWrites));
      expect(controller.commands.first.outcome, 'Sent; no status awaited');
    });

    test('Get records wrong-source reports without completing the pending command', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      final proxy = controller.activeProxy!.proxy;
      final written = Completer<void>();
      device.dataIn.onWrite = (_) async {
        if (!written.isCompleted) written.complete();
      };
      GenericOnOffStatusMessage status(bool on) => GenericOnOffStatusMessage(
        ReceivedMessage()
          ..pduType = ProxyPduType.networkPdu
          ..opcode = 0x8204
          ..parameters = [if (on) 1 else 0],
      )..parseStatusParameters();
      final get = controller.getSig(MeshSigAction.onOff, destination: 2);
      await written.future;
      proxy.dispatchStatusMessage(3, status(false));
      await Future<void>.delayed(Duration.zero);
      expect(controller.commands.first.elapsed, isNull);
      expect(controller.observations.first.source, 3);
      proxy.dispatchStatusMessage(2, status(true));
      await get;
      expect(controller.lastError, isNull);
      final command = controller.commands.first;
      expect(command.label, 'Read Generic OnOff');
      expect(command.destination, 2);
      expect(command.outcome, 'Matching status received');
      expect(command.elapsed, isNotNull);
      expect(command.failed, isFalse);
      expect(controller.observations.first.description, contains('present: true'));
      expect(controller.observations.first.proxyLabel, controller.activeProxy!.label);
      await controller.removeNode(2, resetDevice: false);
      expect(controller.observations.any((status) => status.source == 2), isFalse);
    });

    test('state read captures the node and keeps received values when a later request disconnects', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      final proxy = controller.activeProxy!.proxy;
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      var requests = 0;
      device.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) return;
        requests++;
        if (requests == 1) {
          controller.selectNode(null);
          proxy.dispatchStatusMessage(
            2,
            ConfigDefaultTtlStatusMessage(
              ReceivedMessage()
                ..pduType = ProxyPduType.networkPdu
                ..opcode = 0x800e
                ..parameters = [7],
            )..parseStatusParameters(),
          );
        } else if (requests == 2) {
          proxy.dispatchStatusMessage(
            2,
            ConfigBeaconStatusMessage(
              ReceivedMessage()
                ..pduType = ProxyPduType.networkPdu
                ..opcode = 0x800b
                ..parameters = [1],
            )..parseStatusParameters(),
          );
        } else {
          await device.disconnect();
        }
      };
      await controller.readNodeState();
      expect(requests, 3);
      expect(controller.observations.map((status) => status.opcode), [0x800b, 0x800e]);
      expect(controller.commands.take(3).map((command) => command.destination), [2, 2, 2]);
      expect(controller.commands.first.failed, isTrue);
      expect(controller.lastError, isNotNull);
    });

    test('configuration rejection is recorded as failure rather than successful application', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      device.dataIn.onWrite = (_) async {
        controller.activeProxy!.proxy.dispatchStatusMessage(
          2,
          ConfigModelAppStatusMessage(
            ReceivedMessage()
              ..pduType = ProxyPduType.networkPdu
              ..opcode = 0x803e
              ..parameters = [2, 2, 0, 0, 0, 0, 0x10],
          )..parseStatusParameters(),
        );
      };
      await controller.sendConfig(MeshConfigAction.modelAppBind, modelId: 0x1000);
      expect(controller.lastError, contains('node status'));
      expect(controller.commands.first.failed, isTrue);
      expect(controller.commands.first.outcome, contains('Node rejected request'));
      expect(controller.commands.first.elapsed, isNotNull);
    });

    for (final action in [
      MeshConfigAction.modelAppBind,
      MeshConfigAction.subscriptionAdd,
      MeshConfigAction.subscriptionGet,
    ]) {
      test('${action.label} matches the requested vendor company before accepting a response', () async {
        final device = FakeProxyDevice(nativeEvents);
        final controller = await controllerFor(device);
        await _registerNode(controller, device);
        await controller.connectProxy(_advertisement(device));
        controller.selectNode(2);
        final sar = SARHelper();
        addTearDown(sar.clearAllReassembly);
        device.dataIn.onWrite = (value) async {
          if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
            return;
          }
          // Same element/model but another company must not satisfy the request.
          for (final response in [(company: 0x01A9, status: 0), (company: 0x01A8, status: 4)]) {
            final message = ReceivedMessage()
              ..pduType = ProxyPduType.networkPdu
              ..opcode = action.statusOpcodeFor(companyId: 0x01A8)
              ..parameters = [
                response.status,
                2,
                0,
                if (action == MeshConfigAction.modelAppBind) ...[0, 0],
                if (action == MeshConfigAction.subscriptionAdd) ...[0, 0xC0],
                response.company & 0xFF,
                response.company >> 8,
                0,
                0,
              ];
            final StatusMessage status = switch (action) {
              MeshConfigAction.modelAppBind => ConfigModelAppStatusMessage(message),
              MeshConfigAction.subscriptionAdd => ConfigModelSubscriptionStatusMessage(message),
              _ => ConfigVendorModelSubscriptionListMessage(message),
            };
            status.parseStatusParameters();
            controller.activeProxy!.proxy.dispatchStatusMessage(2, status);
          }
        };
        await controller.sendConfig(action, elementAddress: 2, modelId: 0, companyId: 0x01A8);
        expect(controller.commands.first.failed, isTrue);
        expect(controller.commands.first.outcome, contains('Node rejected request'));
        expect(controller.lastError, contains('node status'));
      });
    }

    for (final action in [
      MeshConfigAction.modelAppUnbind,
      MeshConfigAction.publicationGet,
      MeshConfigAction.publicationSet,
      MeshConfigAction.publicationVirtualSet,
    ]) {
      test('${action.label} matches vendor identifiers and reports the matching rejection', () async {
        final device = FakeProxyDevice(nativeEvents);
        final controller = await controllerFor(device);
        await _registerNode(controller, device);
        await controller.connectProxy(_advertisement(device));
        controller.selectNode(2);
        final sar = SARHelper();
        addTearDown(sar.clearAllReassembly);
        device.dataIn.onWrite = (value) async {
          if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
            return;
          }
          for (final response in [(model: 0x1001, status: 0), (model: 0x1000, status: 4)]) {
            final message = ReceivedMessage()
              ..pduType = ProxyPduType.networkPdu
              ..opcode = action.statusOpcodeFor()
              ..parameters = [
                response.status,
                2,
                0,
                if (action == MeshConfigAction.modelAppUnbind) ...[0x23, 1] else ...[0, 0xC0, 0x23, 1, 7, 0, 0],
                0x0A,
                0x00,
                response.model & 0xFF,
                response.model >> 8,
              ];
            final StatusMessage status = action == MeshConfigAction.modelAppUnbind
                ? ConfigModelAppStatusMessage(message)
                : ConfigModelPublicationStatusMessage(message);
            status.parseStatusParameters();
            controller.activeProxy!.proxy.dispatchStatusMessage(2, status);
          }
        };
        await controller.sendConfig(
          action,
          modelId: 0x1000,
          companyId: 0x000A,
          appKeyIndex: 0x123,
          value: 7,
          labelUuid: List.generate(16, (index) => index),
        );
        expect(controller.commands.first.failed, isTrue);
        expect(controller.commands.first.outcome, contains('Node rejected request'));
        expect(controller.lastError, contains('node status'));
      });
    }

    for (final action in [MeshConfigAction.networkTransmitSet, MeshConfigAction.relaySet]) {
      test('${action.label} is enabled and exposes decoded retransmit observations', () async {
        final device = FakeProxyDevice(nativeEvents);
        final controller = await controllerFor(device);
        await _registerNode(controller, device);
        await controller.connectProxy(_advertisement(device));
        controller.selectNode(2);
        final sar = SARHelper();
        addTearDown(sar.clearAllReassembly);
        device.dataIn.onWrite = (value) async {
          if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
            return;
          }
          final message = ReceivedMessage()
            ..pduType = ProxyPduType.networkPdu
            ..opcode = action.statusOpcodeFor()
            ..parameters = action == MeshConfigAction.relaySet ? [1, 0] : [0x8A];
          final StatusMessage status = action == MeshConfigAction.relaySet
              ? ConfigRelayStatusMessage(message)
              : ConfigNetworkTransmitStatusMessage(message);
          status.parseStatusParameters();
          controller.activeProxy!.proxy.dispatchStatusMessage(2, status);
        };
        await controller.sendConfig(action, value: action == MeshConfigAction.relaySet ? 1 : 2, secondaryValue: 17);
        expect(controller.lastError, isNull);
        expect(controller.commands.first.failed, isFalse);
        expect(
          controller.observations.first.description,
          contains(action == MeshConfigAction.relaySet ? 'retransmitCount: 0x00' : 'count: 0x02'),
        );
        expect(controller.observations.first.description, isNot(contains('unavailable')));
      });
    }

    for (final action in [MeshConfigAction.heartbeatPublicationSet, MeshConfigAction.heartbeatSubscriptionSet]) {
      test('${action.label} reports remote rejection and retains the received configuration', () async {
        final device = FakeProxyDevice(nativeEvents);
        final controller = await controllerFor(device);
        await _registerNode(controller, device);
        await controller.connectProxy(_advertisement(device));
        controller.selectNode(2);
        final sar = SARHelper();
        addTearDown(sar.clearAllReassembly);
        device.dataIn.onWrite = (value) async {
          if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
            return;
          }
          final message = ReceivedMessage()
            ..pduType = ProxyPduType.networkPdu
            ..opcode = action.expectedStatusOpcode
            ..parameters = action == MeshConfigAction.heartbeatPublicationSet
                ? [4, 0, 0, 0, 0, 0, 0, 0, 0, 0]
                : [4, 0, 0, 0, 0, 0, 0, 0, 0];
          final StatusMessage status = action == MeshConfigAction.heartbeatPublicationSet
              ? ConfigHeartbeatPublicationStatusMessage(message)
              : ConfigHeartbeatSubscriptionStatusMessage(message);
          status.parseStatusParameters();
          controller.activeProxy!.proxy.dispatchStatusMessage(2, status);
        };
        await controller.sendConfig(action, groupAddress: 0xC123, heartbeatSource: 3, value: 7, netKeyIndex: 0x123);
        expect(controller.commands.first.failed, isTrue);
        expect(controller.lastError, contains('node status'));
        expect(controller.observations.first.opcode, action.expectedStatusOpcode);
      });
    }

    test('received heartbeat control messages reach the Traffic view through the library logger', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      final link = controller.activeProxy!;
      final received = Completer<void>();
      void observeTraffic() {
        if (!received.isCompleted &&
            controller.traffic.entries.any(
              (entry) => entry.category == 'RX' && entry.message.contains('Received heartbeat message'),
            )) {
          received.complete();
        }
      }

      controller.traffic.addListener(observeTraffic);
      addTearDown(() => controller.traffic.removeListener(observeTraffic));
      final pdu = await link.proxy.meshTransport!.networkLayer.wrap(
        pduType: ProxyPduType.networkPdu,
        transportPdu: [0x0A, 7, 0, 3],
        ctl: 1,
        ttl: 7,
        src: [0, 2],
        dst: [0, 1],
        ivIndex: [0, 0, 0, 0],
        seq: [0, 0, 10],
      );
      device.dataOut.values.add([ProxyPduType.networkPdu, ...pdu]);
      await received.future.timeout(const Duration(seconds: 2));
      expect(controller.traffic.entries.any((entry) => entry.message.contains('sourceAddress: 0x0002')), isTrue);
    });

    test('heartbeat subscription rejects another node’s unicast destination before sending', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      var writes = 0;
      device.dataIn.onWrite = (_) async {
        writes++;
      };
      await controller.sendConfig(MeshConfigAction.heartbeatSubscriptionSet, heartbeatSource: 3, groupAddress: 1);
      expect(writes, 0);
      expect(controller.lastError, contains('primary address'));
    });

    test('LPN query ignores a different LPN and retains the matching timeout', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      device.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
          return;
        }
        for (final address in [4, 3]) {
          final status = ConfigLowPowerNodePollTimeoutStatusMessage(
            ReceivedMessage()
              ..opcode = MeshConfigAction.lpnPollTimeoutGet.expectedStatusOpcode
              ..parameters = [address, 0, 10, 0, 0],
          )..parseStatusParameters();
          controller.activeProxy!.proxy.dispatchStatusMessage(2, status);
        }
      };
      await controller.sendConfig(MeshConfigAction.lpnPollTimeoutGet, lpnAddress: 3);
      expect(controller.lastError, isNull);
      expect(controller.commands.first.failed, isFalse);
      expect(controller.observations.first.description, contains('lpnAddress: 0x0003'));
    });

    test('Node Identity waits for the requested subnet and records its rejection', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      device.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
          return;
        }
        for (final parameters in [
          [0, 0, 0, 1], // Successful response for another subnet must not complete the request.
          [4, 0x23, 1, 0], // Requested subnet 0x123 rejected by the node.
        ]) {
          controller.activeProxy!.proxy.dispatchStatusMessage(
            2,
            ConfigNodeIdentityStatusMessage(
              ReceivedMessage()
                ..pduType = ProxyPduType.networkPdu
                ..opcode = 0x8048
                ..parameters = parameters,
            )..parseStatusParameters(),
          );
        }
      };
      await controller.sendConfig(MeshConfigAction.nodeIdentitySet, netKeyIndex: 0x123, value: 1);
      expect(controller.commands.first.failed, isTrue);
      expect(controller.commands.first.outcome, contains('Node rejected request'));
      expect(controller.lastError, contains('node status'));
    });

    test('vendor console validates before sending and records no implied response', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      device.dataIn.onWrite = null;
      final writes = device.dataIn.writes.length;
      await controller.sendRawVendor(dst: 2, companyId: 0x01A8, vendorOpcode: 64, parameters: []);
      expect(controller.lastError, contains('vendor opcode'));
      expect(device.dataIn.writes.length, writes);
      await controller.sendRawVendor(dst: 2, companyId: 0x01A8, vendorOpcode: 1, parameters: [0x12]);
      expect(controller.lastError, isNull);
      expect(device.dataIn.writes.length, greaterThan(writes));
      expect(controller.commands.first.expectedOpcode, isNull);
      expect(controller.commands.first.outcome, 'Sent; no status awaited');
    });

    test('Key Refresh phase waits for the requested subnet and records its rejection', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      controller.selectNode(2);
      final sar = SARHelper();
      addTearDown(sar.clearAllReassembly);
      device.dataIn.onWrite = (value) async {
        if (sar.processPduSegment(ProxyPduType.networkPdu, value) == null) {
          return;
        }
        for (final parameters in [
          [0, 0, 0, 1], // Successful response for another subnet must not complete the request.
          [4, 0x23, 1, 0], // Requested subnet 0x123 rejected by the node.
        ]) {
          controller.activeProxy!.proxy.dispatchStatusMessage(
            2,
            ConfigKeyRefreshPhaseStatusMessage(
              ReceivedMessage()
                ..pduType = ProxyPduType.networkPdu
                ..opcode = 0x8017
                ..parameters = parameters,
            )..parseStatusParameters(),
          );
        }
      };
      await controller.sendConfig(MeshConfigAction.keyRefreshPhaseGet, netKeyIndex: 0x123);
      expect(controller.commands.first.failed, isTrue);
      expect(controller.commands.first.outcome, contains('Node rejected request'));
      expect(controller.lastError, contains('node status'));
    });

    test('local removal works offline and keeps addresses reserved across restart', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await _registerNode(controller, device);
      controller.selectNode(2);
      final networkKey = await controller.network.getNetworkKey();
      final nextAddress = controller.snapshot!.nextUnicastAddress;
      expect(await controller.removeNode(2, resetDevice: false), isTrue);
      expect(controller.lastError, isNull);
      expect(controller.nodes, isEmpty);
      expect(controller.selectedNodeAddress, isNull);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), isNull);
      expect(await controller.network.getNetworkKey(), networkKey);
      expect(device.dataIn.writes, isEmpty);
      await controller.network.initialize();
      await controller.refresh();
      expect(controller.nodes, isEmpty);
      expect(controller.snapshot!.nextUnicastAddress, nextAddress);
    });

    test('reset without a ready proxy preserves the node and key', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final key = await _registerNode(controller, device);
      expect(await controller.removeNode(2, resetDevice: true), isFalse);
      expect(controller.nodes.single.unicastAddress, 2);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), key);
      expect(device.dataIn.writes, isEmpty);
    });

    test('a reset status from another node cannot authorize local deletion', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final key = await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      device.dataIn.onWrite = (_) async {
        controller.activeProxy!.proxy.dispatchStatusMessage(
          3,
          ConfigNodeResetStatusMessage(
            ReceivedMessage()
              ..pduType = ProxyPduType.networkPdu
              ..opcode = 0x804a
              ..parameters = [],
          ),
        );
      };
      expect(await controller.removeNode(2, resetDevice: true), isFalse);
      expect(controller.lastError, contains('No status 0x804a from 0x0002'));
      expect(controller.commands.first.failed, isTrue);
      expect(controller.commands.first.outcome, contains('TimeoutException'));
      expect(controller.commands.first.elapsed, isNotNull);
      expect(controller.nodes.single.unicastAddress, 2);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), key);
    });

    test('native disconnect during reset retains the local record for retry', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final key = await _registerNode(controller, device);
      await controller.connectProxy(_advertisement(device));
      expect(controller.hasProxy, isTrue);
      device.dataIn.onWrite = (_) async => await device.disconnect();
      expect(await controller.removeNode(2, resetDevice: true), isFalse);
      expect(controller.lastError, contains('Mesh transport is closed'));
      expect(controller.commands.first.failed, isTrue);
      expect(controller.commands.first.elapsed, isNotNull);
      expect(controller.nodes.single.unicastAddress, 2);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), key);
      expect(await controller.removeNode(2, resetDevice: false), isTrue);
    });

    test('does not become ready until both authenticated filter replies arrive', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final reply = device.dataIn.onWrite!;
      final firstWrite = Completer<void>();
      final release = Completer<void>();
      final secondWrite = Completer<void>();
      final secondRelease = Completer<void>();
      var gated = false;
      device.dataIn.onWrite = (value) async {
        if (!gated) {
          gated = true;
          firstWrite.complete();
          await release.future;
        }
        if (value.first == 0xc2) {
          secondWrite.complete();
          await secondRelease.future;
        }
        await reply(value);
      };
      final connecting = controller.connectProxy(_advertisement(device));
      await firstWrite.future;
      expect(controller.hasProxy, isFalse);
      expect(controller.activeProxy!.isConnected, isTrue);
      release.complete();
      await secondWrite.future;
      expect(controller.hasProxy, isFalse);
      secondRelease.complete();
      await connecting;
      expect(controller.lastError, isNull);
      expect(controller.activeProxy!.isReady, isTrue);
    });

    test('a ready proxy cannot confirm another same-name proxy connection', () async {
      final first = FakeProxyDevice(nativeEvents);
      final second = FakeProxyDevice(nativeEvents, id: 'second-proxy');
      final controller = await controllerFor(first);
      addTearDown(second.close);
      await controller.connectProxy(_advertisement(first));
      final ready = controller.activeProxy!;
      final written = Completer<void>();
      second.dataIn.onWrite = (_) async {
        if (!written.isCompleted) {
          written.complete();
        }
      };
      final connecting = controller.connectProxy(_advertisement(second));
      await written.future;
      for (final count in [0, 1]) {
        ready.proxy.dispatchStatusMessage(
          2,
          ProxyFilterStatusMessage(
            ReceivedMessage()
              ..pduType = ProxyPduType.proxyConfiguration
              ..opcode = 3
              ..parameters = [0, 0, count],
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(controller.activeProxy!.isReady, isFalse);
      expect(second.dataIn.writes, hasLength(1));
      await second.disconnect();
      await connecting;
      expect(controller.activeProxy, same(ready));
      expect(controller.proxies, [ready]);
      expect(controller.lastError, contains('second-proxy'));
    });

    test('missing filter replies time out and preserve the saved node and key', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final key = await _registerNode(controller, device);
      device.dataIn.onWrite = null;
      await controller.connectProxy(_advertisement(device));
      expect(controller.lastError, contains('No status 0x0003 from proxy server'));
      expect(controller.lastError, contains(device.remoteId.str));
      expect(controller.hasProxy, isFalse);
      expect(controller.proxies, isEmpty);
      expect(controller.nodes.single.unicastAddress, 2);
      expect(await controller.network.getStorage().getDeviceKey([0, 2]), key);
    });

    test('rejects network-PDU and wrong-list filter statuses, then cancels on native disconnect', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      final written = Completer<void>();
      device.dataIn.onWrite = (_) async {
        if (!written.isCompleted) {
          written.complete();
        }
      };
      final connecting = controller.connectProxy(_advertisement(device));
      await written.future;
      final proxy = controller.activeProxy!.proxy;
      for (final fixture in [
        (type: 0, parameters: [0, 0, 0]),
        (type: 2, parameters: [1, 0, 0]),
        (type: 2, parameters: [0, 0, 1]),
      ]) {
        proxy.dispatchStatusMessage(
          2,
          ProxyFilterStatusMessage(
            ReceivedMessage()
              ..pduType = fixture.type
              ..opcode = 3
              ..parameters = fixture.parameters,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(controller.hasProxy, isFalse);
      expect(device.dataIn.writes, hasLength(1));
      await device.disconnect();
      await connecting;
      expect(controller.lastError, contains('disconnected while awaiting status'));
      expect(controller.hasProxy, isFalse);
      expect(device.dataOut.disableAttempts, 0);
      expect(
        controller.traffic.entries.any(
          (entry) => entry.message.contains('Native disconnect: Standard proxy [standard-proxy]; reason:'),
        ),
        isTrue,
      );
    });

    test(
      'connects a locally registered PB-only discovery using its actual Proxy GATT service without scanning',
      () async {
        final device = FakeProxyDevice(nativeEvents);
        final scanner = FakeMeshScanner();
        final controller = await controllerFor(device, scanner: scanner);
        await _registerNode(controller, device);
        final discovered = _advertisement(device, provisioningOnly: true);

        await controller.connectProxy(discovered);

        expect(discovered.supportsProvisioning, isTrue);
        expect(discovered.supportsProxy, isFalse);
        expect(controller.lastError, isNull);
        expect(controller.proxies.single.isConnected, isTrue);
        expect(controller.proxies.single.device, same(device));
        expect(device.connectAttempts, 1);
        expect(device.discoveryCalls, 1);
        expect(device.dataIn.writes, isNotEmpty);
        expect(scanner.startScanCalls, 0);
      },
    );

    test('rejects an unknown PB-only discovery before connecting or scanning', () async {
      final device = FakeProxyDevice(nativeEvents);
      final scanner = FakeMeshScanner();
      final controller = await controllerFor(device, scanner: scanner);

      await controller.connectProxy(_advertisement(device, provisioningOnly: true));

      expect(controller.lastError, isNotNull);
      expect(controller.nodes, isEmpty);
      expect(controller.proxies, isEmpty);
      expect(device.connectAttempts, 0);
      expect(device.discoveryCalls, 0);
      expect(device.dataIn.writes, isEmpty);
      expect(scanner.startScanCalls, 0);
    });

    test(
      'preserves a registered node and its Device Key when the proxy service is absent, then retries without a scan',
      () async {
        final device = FakeProxyDevice(nativeEvents)..exposesProxyService = false;
        final scanner = FakeMeshScanner();
        final controller = await controllerFor(device, scanner: scanner);
        final deviceKey = await _registerNode(controller, device);
        final networkId = controller.networkIdentity!.networkIdHex;
        final networkKey = await controller.network.getNetworkKey();
        final discovered = _advertisement(device, provisioningOnly: true);

        await controller.connectProxy(discovered);

        expect(controller.lastError, contains('Mesh Proxy Service not found'));
        expect(controller.nodes.single.uuid, device.remoteId.str);
        expect(controller.nodes.single.unicastAddress, 2);
        expect(await controller.network.getStorage().getDeviceKey([0, 2]), deviceKey);
        expect(await controller.network.getNetworkKey(), networkKey);
        expect(controller.networkIdentity!.networkIdHex, networkId);
        expect(controller.proxies, isEmpty);
        expect(device.isConnected, isFalse);
        expect(device.dataOut.enableAttempts, 0);
        expect(nativeEvents.services.hasListener, isFalse);
        device.exposesProxyService = true;

        await controller.connectProxy(discovered);

        expect(controller.lastError, isNull);
        expect(controller.proxies.single.isConnected, isTrue);
        expect(controller.nodes.single.unicastAddress, 2);
        expect(await controller.network.getStorage().getDeviceKey([0, 2]), deviceKey);
        expect(device.connectAttempts, 2);
        expect(device.discoveryCalls, 2);
        expect(device.dataOut.enableAttempts, 1);
        expect(scanner.startScanCalls, 0);
        expect(discovered.supportsProxy, isFalse);
      },
    );

    test('connect is idempotent for a ready proxy without rediscovery or duplicate filter requests', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);
      await controller.connectProxy(_advertisement(device));
      final link = controller.proxies.single;
      final writes = device.dataIn.writes.length;

      await controller.connectProxy(_advertisement(device));

      expect(controller.lastError, isNull);
      expect(controller.proxies.single, same(link));
      expect(controller.activeProxyId, device.remoteId.str);
      expect(device.connectAttempts, 1);
      expect(device.discoveryCalls, 1);
      expect(device.dataOut.enableAttempts, 1);
      expect(device.dataIn.writes.length, writes);
    });

    test('retry replaces an incomplete retained native link before establishing a fresh proxy', () async {
      final device = FakeProxyDevice(nativeEvents)
        ..dataOut.failNotifications = true
        ..remainConnected = true;
      final controller = await controllerFor(device);
      await controller.connectProxy(_advertisement(device));
      final incomplete = controller.proxies.single;
      expect(incomplete.isConnected, isFalse);
      expect(device.isConnected, isTrue);
      device.remainConnected = false;
      device.dataOut.failNotifications = false;

      await controller.connectProxy(_advertisement(device));

      expect(controller.lastError, isNull);
      expect(controller.proxies.single, isNot(same(incomplete)));
      expect(controller.proxies.single.isConnected, isTrue);
      expect(device.connectAttempts, 2);
      expect(device.discoveryCalls, 2);
      expect(device.disconnectAttempts, greaterThan(1));
      expect(device.connectedBeforeConnect, [false, false]);
      expect(device.dataOut.values.hasListener, isTrue);
    });

    test(
      'a failed filter write stays unavailable after failed teardown and Connect retries the retained native link',
      () async {
        final device = FakeProxyDevice(nativeEvents)
          ..dataIn.writeError = StateError('native proxy filter write failed')
          ..dataOut.failDisableNotifications = true
          ..remainConnected = true;
        final controller = await controllerFor(device);

        await controller.connectProxy(_advertisement(device));

        final incomplete = controller.proxies.single;
        expect(controller.lastError, isNotNull);
        expect(incomplete.proxy.isConnected, isFalse, reason: 'the library releases its transport either way');
        expect(device.isConnected, isTrue);
        expect(incomplete.isConnected, isFalse);
        expect(controller.hasProxy, isFalse);
        expect(device.dataOut.values.hasListener, isFalse);
        final sequenceAfterFailure = controller.snapshot!.sequenceNumber;
        await controller.stageSequenceThreshold();
        expect(controller.lastError, contains('Disconnect every proxy'));
        expect(controller.snapshot!.sequenceNumber, sequenceAfterFailure);
        device.remainConnected = false;
        device.dataOut.failDisableNotifications = false;
        device.dataIn.writeError = null;

        await controller.connectProxy(_advertisement(device));

        expect(controller.lastError, isNull);
        expect(controller.proxies.single, isNot(same(incomplete)));
        expect(controller.proxies.single.isConnected, isTrue);
        expect(controller.hasProxy, isTrue);
        expect(device.connectAttempts, 2);
        expect(device.discoveryCalls, 2);
        expect(device.connectedBeforeConnect, [false, false]);
        expect(device.dataOut.values.hasListener, isTrue);
      },
    );

    test('disconnects native GATT when enabling and disabling notifications both fail', () async {
      final device = FakeProxyDevice(nativeEvents)..dataOut.failNotifications = true;
      final controller = await controllerFor(device);

      await controller.connectProxy(_advertisement(device));

      expect(controller.lastError, contains('characteristic not found'));
      expect(device.dataOut.enableAttempts, 1);
      expect(device.dataOut.disableAttempts, greaterThanOrEqualTo(1));
      expect(device.disconnectAttempts, greaterThanOrEqualTo(1));
      expect(device.isConnected, isFalse);
      expect(controller.proxies, isEmpty);
      expect(controller.activeProxyId, isNull);
      expect(device.connections.hasListener, isFalse);
      expect(device.dataOut.values.hasListener, isFalse);
      expect(nativeEvents.services.hasListener, isFalse);
    });

    test('retains failed native disconnects, blocks offline experiments and permits retry', () async {
      final device = FakeProxyDevice(nativeEvents)
        ..dataOut.failNotifications = true
        ..remainConnected = true;
      final controller = await controllerFor(device);

      await controller.connectProxy(_advertisement(device));

      expect(controller.lastError, contains('still connected'));
      expect(controller.proxies.single.device, same(device));
      expect(device.isConnected, isTrue);
      await controller.stageSequenceThreshold();
      expect(controller.lastError, contains('Disconnect every proxy'));
      expect(controller.snapshot!.sequenceNumber, 0);
      device.remainConnected = false;

      await controller.disconnectProxy(device.remoteId.str);

      expect(controller.lastError, isNull);
      expect(device.disconnectAttempts, greaterThanOrEqualTo(2));
      expect(device.isConnected, isFalse);
      expect(controller.proxies, isEmpty);
    });

    test('owns successful GATT links without racing their initial connection state', () async {
      final device = FakeProxyDevice(nativeEvents);
      final controller = await controllerFor(device);

      await controller.connectProxy(_advertisement(device));

      expect(controller.lastError, isNull);
      expect(controller.proxies.single.isConnected, isTrue);
      expect(controller.activeProxyId, device.remoteId.str);
      expect(device.discoveryCalls, 1);
      expect(device.disconnectAttempts, 0);
      expect(device.dataIn.writes, isNotEmpty);
      expect(device.dataOut.values.hasListener, isTrue);
      expect(device.connections.hasListener, isTrue);
      expect(nativeEvents.services.hasListener, isFalse);
      final snapshots = controller.traffic.entries.where((entry) => entry.message.contains('discovery #')).length;
      device.emitServices(outputInstance: 99);
      expect(controller.traffic.entries.where((entry) => entry.message.contains('discovery #')).length, snapshots);

      await controller.disconnectProxy(device.remoteId.str);

      expect(controller.proxies, isEmpty);
      expect(device.connections.hasListener, isFalse);
      expect(device.dataOut.values.hasListener, isFalse);
    });

    test('records only target mesh service handles and cancels discovery tracing after failure', () async {
      final device = FakeProxyDevice(nativeEvents)..dataOut.failNotifications = true;
      device.duringDiscovery = () {
        expect(nativeEvents.services.hasListener, isTrue);
        device.emitServices(outputInstance: 13);
        device.emitServices(remoteId: const DeviceIdentifier('other-device'), outputInstance: 99);
      };
      final controller = await controllerFor(device);

      await controller.connectProxy(_advertisement(device));

      final snapshots = controller.traffic.entries
          .where((entry) => entry.message.contains('discovery #'))
          .toList()
          .reversed
          .toList();
      expect(snapshots.length, 2);
      expect(snapshots.first.message, contains('Proxy GATT discovery #1'));
      expect(snapshots.first.message, contains('2ade instance=11'));
      expect(snapshots.last.message, contains('Proxy GATT discovery #2'));
      expect(snapshots.last.message, contains('2ade instance=13'));
      expect(snapshots.first.message, contains('CharacteristicProperties{'));
      expect(snapshots.first.message, contains('notify:'));
      expect(snapshots.first.message, contains('writeWithoutResponse:'));
      expect(snapshots.every((entry) => !entry.message.contains('180f')), isTrue);
      expect(snapshots.every((entry) => !entry.message.contains('other-device')), isTrue);
      expect(nativeEvents.services.hasListener, isFalse);
      device.emitServices(outputInstance: 101);
      expect(controller.traffic.entries.where((entry) => entry.message.contains('discovery #')).length, 2);
    });

    test('close during successful native setup disconnects before sending any proxy filter messages', () async {
      final device = FakeProxyDevice(nativeEvents);
      final connecting = Completer<void>();
      device.connectGate = connecting.future;
      final controller = await controllerFor(device);
      final connection = controller.connectProxy(_advertisement(device));
      await device.connectEntered.future;
      expect(nativeEvents.services.hasListener, isTrue);
      expect(controller.proxies.single.device, same(device));
      var closed = false;
      final closing = controller.close().then((_) => closed = true);
      expect(closed, isFalse);

      connecting.complete();
      await connection;
      await closing;

      expect(closed, isTrue);
      expect(device.discoveryCalls, 1);
      expect(device.dataOut.enableAttempts, 1);
      expect(device.disconnectAttempts, greaterThan(0));
      expect(device.dataIn.writes, isEmpty);
      expect(device.isConnected, isFalse);
      expect(controller.proxies, isEmpty);
      expect(nativeEvents.services.hasListener, isFalse);
      expect(device.connections.hasListener, isFalse);
      expect(device.dataOut.values.hasListener, isFalse);
    });

    test('close waits for a failing connection attempt to release its native link and discovery listener', () async {
      final device = FakeProxyDevice(nativeEvents)..dataOut.failNotifications = true;
      final connecting = Completer<void>();
      device.connectGate = connecting.future;
      final controller = await controllerFor(device);
      final connection = controller.connectProxy(_advertisement(device));
      await device.connectEntered.future;
      expect(nativeEvents.services.hasListener, isTrue);
      expect(controller.proxies.single.device, same(device));
      var closed = false;
      final closing = controller.close().then((_) => closed = true);
      expect(closed, isFalse);

      connecting.complete();
      await connection;
      await closing;

      expect(closed, isTrue);
      expect(device.disconnectAttempts, greaterThanOrEqualTo(1));
      expect(device.isConnected, isFalse);
      expect(controller.proxies, isEmpty);
      expect(nativeEvents.services.hasListener, isFalse);
      expect(device.connections.hasListener, isFalse);
      expect(device.dataOut.values.hasListener, isFalse);
    });
  });
}

Future<List<int>> _registerNode(MeshController controller, FakeProxyDevice device) async {
  final deviceKey = Uint8List.fromList(List<int>.generate(16, (index) => index));
  final storage = controller.network.getStorage();
  await storage.storeProvisionedDevice(
    ProvisionedMeshNode(
      uuid: device.remoteId.str,
      nodeName: 'Standard proxy',
      unicastAddress: 2,
      deviceKey: deviceKey,
      elements: {2: Element(elementAddress: 2)},
    ),
  );
  await storage.storeDeviceKey([0, 2], deviceKey);
  await controller.network.initialize();
  await controller.refresh();
  return deviceKey;
}

DiscoveredMeshDevice _advertisement(FakeProxyDevice device, {bool provisioningOnly = false}) => DiscoveredMeshDevice(
  ScanResult(
    device: device,
    advertisementData: AdvertisementData(
      advName: 'Standard proxy',
      txPowerLevel: null,
      appearance: null,
      connectable: true,
      manufacturerData: const {},
      serviceData: const {},
      serviceUuids: [Guid(provisioningOnly ? meshProvisioningServiceUuid : meshProxyServiceUuid)],
    ),
    rssi: -40,
    timeStamp: DateTime.utc(2026, 10, 9, 12),
  ),
);
