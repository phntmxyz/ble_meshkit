import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_blue_max/src/proxy_gatt_bearer.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// Proxy manager that communicates over the Mesh Proxy GATT service of a `flutter_blue_max` device.
///
/// A [ProxyConnectionManagerCustom] whose bearer is a [ProxyGattBearer]. It serves one connection,
/// a new connection needs a new manager.
class ProxyConnectionManagerGatt extends ProxyConnectionManagerCustom {
  /// [mtu] is the largest Proxy PDU written to the device at once.
  ProxyConnectionManagerGatt({
    required BluetoothDevice device,
    required MeshNetworkContext networkContext,
    int mtu = SARHelper.defaultMtu,
    Duration? ackTimeout,
    Duration? minPduSendInterval,
  }) : this._(
         ProxyGattBearer(device),
         networkContext: networkContext,
         mtu: mtu,
         ackTimeout: ackTimeout,
         minPduSendInterval: minPduSendInterval,
       );

  ProxyConnectionManagerGatt._(
    this._bearer, {
    required super.networkContext,
    required super.mtu,
    super.ackTimeout,
    super.minPduSendInterval,
  }) : super(callback: _bearer.callback);

  final ProxyGattBearer _bearer;

  /// The device this manager connects to.
  BluetoothDevice get device => _bearer.device;

  @override
  String toString() => 'ProxyConnectionManagerGatt';
}
