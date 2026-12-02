import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:flutter_blue_max/flutter_blue_max.dart';

/// A standard Mesh Provisioning or Mesh Proxy advertisement.
class DiscoveredMeshDevice {
  /// Wraps an advertisement without interpreting manufacturer data.
  const DiscoveredMeshDevice(this.result);

  /// Original platform advertisement, including service data for inspection.
  final ScanResult result;

  BluetoothDevice get device => result.device;
  String get id => device.remoteId.str;
  int get rssi => result.rssi;

  String get name {
    final advertisedName = result.advertisementData.advName.trim();
    if (advertisedName.isNotEmpty) {
      return advertisedName;
    }
    final platformName = device.platformName.trim();
    return platformName.isEmpty ? id : platformName;
  }

  bool get supportsProvisioning => _advertises(meshProvisioningServiceUuid);
  bool get supportsProxy => _advertises(meshProxyServiceUuid);

  /// Raw Mesh Proxy service data, copied so diagnostic callers cannot change it.
  List<int>? get proxyServiceData {
    final bytes = result.advertisementData.serviceData[Guid(meshProxyServiceUuid)];
    return bytes == null ? null : List<int>.unmodifiable(bytes);
  }

  /// The advertised Network ID for an exact standard type 0x00 advertisement.
  ///
  /// Node Identity and private identity advertisements need separate verification
  /// and are deliberately left uninterpreted here.
  String? get advertisedNetworkIdHex {
    final bytes = proxyServiceData;
    if (bytes == null || bytes.length != 9 || bytes.first != 0x00 || bytes.any((byte) => byte < 0 || byte > 0xff)) {
      return null;
    }
    return HexUtils.toHex(bytes.sublist(1));
  }

  bool _advertises(String uuid) {
    final guid = Guid(uuid);
    final advertisement = result.advertisementData;
    return advertisement.serviceUuids.contains(guid) || advertisement.serviceData.containsKey(guid);
  }
}
