import 'package:ble_meshkit/src/messages/config_message.dart';
import 'package:ble_meshkit/src/messages/message.dart';
import 'package:ble_meshkit/src/network_manager/mesh_network_context.dart';
import 'package:ble_meshkit/src/provisioning/sar_helper.dart';
import 'package:ble_meshkit/src/proxy/proxy_pdu_types.dart';
import 'package:ble_meshkit/src/transport/data_transport_delegator.dart';
import 'package:ble_meshkit/src/transport/mesh_transport.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:ble_meshkit/src/utils/hex_utils.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/test_messages.dart';

void main() {
  late MockMeshStorage mockStorage;
  late MeshNetworkContext networkContext;

  final netKey = HexUtils.fromHex('7dd7364cd842ad18c17c2b820c84c3d6');
  final appKey = HexUtils.fromHex('63964771734fbd76e3b40519d1d94a48');
  final deviceKey = HexUtils.fromHex('9d6dd0e96eb25dc19a40ed9914f8f03f');
  final ivIndex = HexUtils.fromHex('12345678');

  setUp(() {
    mockStorage = MockMeshStorage();
    networkContext = MeshNetworkContext(storage: mockStorage);
    addTearDown(networkContext.dispose);
    mockStorage.ivIndex = ivIndex;
    mockStorage.appKeys = [appKey];
    mockStorage.networkKey = netKey;
    mockStorage.storeProvisionerUnicastAddress(0x0001);
  });

  tearDown(() {
    mockStorage.deviceKeys.clear();
    mockStorage.appKeys = [];
    mockStorage.networkKey = [];
    mockStorage.ivIndex = [];
  });

  test('Send Segmented Messages with SAR', () async {
    final List<List<int>> sentPdus = [];

    final gattTransportDelegator = SarTransportDelegator(
      sendData: (pdu) async {
        sentPdus.add(pdu);
      },
      onIncompleteTimerExpired: (dst, segO) {
        // Handle incomplete timer expiration
      },
    );

    final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: gattTransportDelegator);

    final configMessage = ConfigMessage.appKeyAdd(
      netKeyIndex: TestMessage06.netKeyIndex,
      appKeyIndex: TestMessage06.appKeyIndex,
      appKey: TestMessage06.appKey,
    );

    configMessage.ttl = HexUtils.int8fromBytes(TestMessage06.ttl);
    configMessage.src = TestMessage06.src;
    configMessage.dst = TestMessage06.dst;
    await mockStorage.storeNodeSequenceNumber(
      HexUtils.int16fromBytes(TestMessage06.src),
      HexUtils.int24fromBytes(TestMessage06.seq) - 1,
    );
    mockStorage.storeDeviceKey(configMessage.dst!, deviceKey);

    await meshTransport.sendMessage(configMessage);
    expect(configMessage.networkLayerPdu[0].toByteString(), TestMessage06.networkPdu0.toByteString());
    expect(configMessage.networkLayerPdu[1].toByteString(), TestMessage06.networkPdu1.toByteString());

    final sarHelper = SARHelper();
    final expectedPdu0Sar = sarHelper.segmentPdu(configMessage.pduType!, TestMessage06.networkPdu0);
    expect(sentPdus[0].toByteString(), expectedPdu0Sar[0].toByteString());
    expect(sentPdus[1].toByteString(), expectedPdu0Sar[1].toByteString());

    final expectedPdu1Sar = sarHelper.segmentPdu(configMessage.pduType!, TestMessage06.networkPdu1);
    expect(sentPdus[2].toByteString(), expectedPdu1Sar[0].toByteString());
    expect(sentPdus[3].toByteString(), expectedPdu1Sar[1].toByteString());
  });

  test('Receive Segmented Message with SAR', () async {
    final List<List<int>> sentPdus = [];

    final gattTransportDelegator = SarTransportDelegator(
      sendData: (pdu) async {
        sentPdus.add(pdu);
      },
      onIncompleteTimerExpired: (src, segO) {
        // Handle incomplete timer expiration
      },
    );
    mockStorage.storeDeviceKey(TestMessage06.dst, deviceKey);

    final meshTransport = MeshTransport(networkContext: networkContext, dataTransportDelegator: gattTransportDelegator);

    final sarHelper = SARHelper();
    final givenPdu0Sar = sarHelper.segmentPdu(ProxyPduType.networkPdu, TestMessage06.networkPdu0);
    final givenPdu1Sar = sarHelper.segmentPdu(ProxyPduType.networkPdu, TestMessage06.networkPdu1);

    ({ReceivedMessage rawMessage, StatusMessage? parsedMessage})? receivedMessage;
    receivedMessage = await meshTransport.receiveData(givenPdu0Sar[0]);
    expect(receivedMessage, isNull);
    receivedMessage = await meshTransport.receiveData(givenPdu0Sar[1]);
    expect(receivedMessage, isNotNull);

    receivedMessage = await meshTransport.receiveData(givenPdu1Sar[0]);
    expect(receivedMessage, isNull);
    receivedMessage = await meshTransport.receiveData(givenPdu1Sar[1]);
    expect(receivedMessage, isNotNull);
  });
}
