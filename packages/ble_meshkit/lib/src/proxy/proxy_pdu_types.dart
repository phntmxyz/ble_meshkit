// Constants for BLE Mesh proxy
/// 16-bit UUID of the Mesh Proxy service.
const String meshProxyServiceUuid = '1828';

/// 16-bit UUID of the Mesh Proxy Data In characteristic, used to write to the proxy.
const String meshProxyDataInUuid = '2add';

/// 16-bit UUID of the Mesh Proxy Data Out characteristic, used to receive from the proxy.
const String meshProxyDataOutUuid = '2ade';

/// Proxy PDU types
/// | Message Type | PDU Type | Value | Purpose |
/// |-------------|----------|--------|---------|
/// | Access Message | networkPDU | 0x00 | Application data |
/// | Control Message | networkPDU or proxyConfigurationPDU | 0x00 or 0x02 | Network control |
/// | Config Message | networkPDU | 0x00 | Node configuration |
/// | Proxy Config | proxyConfigurationPDU | 0x02 | Proxy settings |
/// | Beacon | meshBeacon | 0x01 | Network discovery |
/// | Provisioning | provisioningPDU | 0x03 | Device provisioning |
class ProxyPduType {
  /// Network PDU type.
  static const int networkPdu = 0x00;

  /// Mesh Beacon type.
  static const int meshBeacon = 0x01;

  /// Proxy Configuration type.
  static const int proxyConfiguration = 0x02;

  /// Provisioning PDU type.
  static const int provisioningPdu = 0x03;
}
