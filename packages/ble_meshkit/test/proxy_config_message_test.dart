import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/messages/proxy_config_message.dart';
import 'package:ble_meshkit/src/messages/proxy_configuration_message_handler.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/network_manager/provisioned_mesh_node.dart';
import 'package:ble_meshkit/src/opcodes/proxy_config_message_opcodes.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/storage/mesh_storage.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final add in [true, false]) {
    final action = add ? 'Add' : 'Remove';
    final opcode = add ? ProxyConfigMessageOpcodes.addAddress : ProxyConfigMessageOpcodes.removeAddress;

    ProxyConfigMessage message() {
      const addresses = [0x0001, 0x1234, 0xC045, 0xFFFF];
      return add
          ? ProxyConfigMessage.addAddress(addresses: addresses)
          : ProxyConfigMessage.removeAddress(addresses: addresses);
    }

    test('$action Address encodes every filter address in big-endian order', () {
      final outgoing = message();

      expect(outgoing.build(), [opcode, 0x00, 0x01, 0x12, 0x34, 0xC0, 0x45, 0xFF, 0xFF]);
      expect(outgoing.pduType, ProxyPduType.proxyConfiguration);
      expect(outgoing.ctl, 1);
      expect(outgoing.ttl, 0);
      expect(outgoing.dst, [0, 0]);
    });

    test('$action Address keeps standard byte order through authenticated proxy-network transport', () async {
      _setup();
      final storage = MeshStorage();
      final context = MeshNetworkContext(storage: storage);
      await storage.storeNetworkKey(List.generate(16, (index) => index));
      await storage.storeIvIndex([0, 0, 0, 0]);
      await storage.storeProvisionerUnicastAddress(1);
      await storage.storeProvisionedDevice(ProvisionedMeshNode(uuid: 'provisioner', unicastAddress: 1));
      final sent = <List<int>>[];
      final transport = MeshTransport(
        networkContext: context,
        dataTransportDelegator: NoOpTransportDelegator(
          sendData: (bytes) async => sent.add(bytes),
          onIncompleteTimerExpired: (_, _) {},
        ),
      );
      addTearDown(() {
        transport.cancelAllTransactions();
        context.dispose();
      });
      final outgoing = message()..src = [0, 1];

      await transport.sendMessage(outgoing);
      expect(sent.single.first, ProxyPduType.proxyConfiguration);
      final decoded = await transport.networkLayer.unwrap(
        sent.single.sublist(1),
        pduType: ProxyPduType.proxyConfiguration,
      );

      expect(decoded, isNotNull);
      expect(decoded!.ctl, 1);
      expect(decoded.ttl, 0);
      expect(decoded.src, [0, 1]);
      expect(decoded.dst, [0, 0]);
      expect(decoded.transportPdu, [opcode, 0x00, 0x01, 0x12, 0x34, 0xC0, 0x45, 0xFF, 0xFF]);
    });
  }

  test('Filter Status parses its non-palindromic list size in big-endian order', () {
    _setup();
    final parsed = ProxyConfigurationMessageHandler().handle(
      ReceivedMessage()
        ..opcode = ProxyConfigMessageOpcodes.filterStatus
        ..transportControlPdu = [ProxyConfigMessageFilterType.acceptList, 0x01, 0x23],
    );

    expect(parsed, isA<ProxyFilterStatusMessage>());
    final status = parsed! as ProxyFilterStatusMessage;
    expect(status.isAcceptList, isTrue);
    expect(status.listSize, 0x0123);
  });
}

void _setup() {
  SharedPreferences.setMockInitialValues({});
}
