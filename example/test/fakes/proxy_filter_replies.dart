import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit/src/transport/network_layer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Literal peripheral replies encoded and authenticated by production codecs.
class ProxyFilterReplies {
  ProxyFilterReplies({required MeshNetworkContext networkContext, this.address = 2})
    : network = NetworkLayer(storage: networkContext.storage, ivUpdateManager: networkContext.ivUpdateManager);

  final NetworkLayer network;
  final int address;
  int sequence = 1;

  Future<List<int>> reply(List<int> pdu) async {
    final decoded = (await network.unwrap(pdu, pduType: ProxyPduType.proxyConfiguration))!;
    final isSet = decoded.transportPdu.first == 0;
    expect(decoded.transportPdu, isSet ? [0, 0] : [1, 0, 1]);
    return await network.wrap(
      pduType: ProxyPduType.proxyConfiguration,
      transportPdu: isSet ? [3, 0, 0, 0] : [3, 0, 0, 1],
      ctl: 1,
      ttl: 0,
      src: HexUtils.int16toBytes(address),
      dst: [0, 0],
      ivIndex: decoded.ivIndex,
      seq: HexUtils.int24toBytes(sequence++),
    );
  }
}
