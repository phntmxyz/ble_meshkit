/// Builds the 13-byte nonces used to encrypt Mesh network, application, device and proxy messages.
class NonceBuilder {
  // Nonce types
  /// Nonce type byte of a network nonce.
  static const int nonceTypeNetwork = 0x00;

  /// Nonce type byte of an application nonce.
  static const int nonceTypeApplication = 0x01;

  /// Nonce type byte of a device nonce.
  static const int nonceTypeDevice = 0x02;

  /// Nonce type byte of a proxy nonce.
  static const int nonceTypeProxy = 0x03;

  /// Generate network nonce according to Bluetooth Mesh Profile Specification v1.1, Section 3.9.5.1
  /// Format:
  /// | Field      | Size (octets) | Description          |
  /// |------------|---------------|----------------------|
  /// | Nonce Type | 1             | 0x00                 |
  /// | CTL and TTL| 1             | 1 bit CTL, 7 bit TTL |
  /// | SEQ        | 3             | Sequence number      |
  /// | SRC        | 2             | Source address       |
  /// | Pad        | 2             | 0x0000               |
  /// | IV Index   | 4             | IV Index             |
  ///
  /// [ctl] - 1 bit CTL (1 = Control Message, 0 = Access Message)
  /// [ttl] - 7 bit TTL
  /// [seq] - 3 bytes sequence number
  /// [src] - 2 bytes source address
  /// [ivIndex] - 4 bytes IV Index
  static List<int> generateNetworkNonce({
    required int ctl,
    required int ttl,
    required List<int> seq,
    required List<int> src,
    required List<int> ivIndex,
  }) {
    assert(seq.length == 3, 'Sequence number must be 3 bytes');
    assert(src.length == 2, 'Source address must be 2 bytes');
    assert(ivIndex.length == 4, 'IV Index must be 4 bytes');
    assert(ctl == 0 || ctl == 1, 'CTL must be 0 or 1');
    assert(ttl >= 0 && ttl <= 127, 'TTL must be between 0 and 127');

    final nonce = [
      nonceTypeNetwork, // Nonce type (network nonce)
      (ctl << 7) | ttl, // CTL and TTL (1 byte)
      ...seq, // SEQ (3 bytes)
      ...src, // SRC (2 bytes)
      0x00, 0x00, // Pad (2 bytes)
      ...ivIndex, // IV Index (4 bytes)
    ];

    assert(nonce.length == 13, 'Network nonce must be 13 bytes');
    return nonce;
  }

  /// Generate application nonce according to Bluetooth Mesh Profile Specification v1.1, Section 3.9.5.2
  /// Format:
  /// | Field        | Size (octets) | Description        |
  /// |--------------|---------------|--------------------|
  /// | Nonce Type   | 1             | 0x01               |
  /// | ASZMIC & Pad | 1             | ASZMIC (1 bit) Pad (7bit) |
  /// | SEQ          | 3             | Sequence number    |
  /// | SRC          | 2             | Source address     |
  /// | DST          | 2             | Destination address|
  /// | IV Index     | 4             | IV Index           |
  ///
  /// [aszmic] - 1 bit ASZMIC (1 = Segmented Access Message, 0 = all other messages)
  /// [seq] - 3 bytes sequence number
  /// [src] - 2 bytes source address
  /// [dst] - 2 bytes destination address
  /// [ivIndex] - 4 bytes IV Index
  static List<int> generateApplicationNonce({
    required int aszmic,
    required List<int> seq,
    required List<int> src,
    required List<int> dst,
    required List<int> ivIndex,
  }) {
    assert(aszmic == 0 || aszmic == 1, 'ASZMIC must be 0 or 1');
    assert(seq.length == 3, 'Sequence number must be 3 bytes');
    assert(src.length == 2, 'Source address must be 2 bytes');
    assert(dst.length == 2, 'Destination address must be 2 bytes');
    assert(ivIndex.length == 4, 'IV Index must be 4 bytes');

    final nonce = [
      nonceTypeApplication, // Nonce type (application nonce)
      (aszmic << 7) | 0x00, // ASZMIC (1 bit) and Pad (7 bits)
      ...seq, // SEQ (3 bytes)
      ...src, // SRC (2 bytes)
      ...dst, // DST (2 bytes)
      ...ivIndex, // IV Index (4 bytes)
    ];

    assert(nonce.length == 13, 'Application nonce must be 13 bytes');
    return nonce;
  }

  /// Generate device nonce according to Bluetooth Mesh Profile Specification v1.1, Section 3.9.5.3
  /// Format:
  /// | Field        | Size (octets) | Description        |
  /// |--------------|---------------|--------------------|
  /// | Nonce Type   | 1             | 0x02               |
  /// | ASZMIC & Pad | 1             | ASZMIC (1 bit) Pad (7bit) |
  /// | SEQ          | 3             | Sequence number    |
  /// | SRC          | 2             | Source address     |
  /// | DST          | 2             | Destination address|
  /// | IV Index     | 4             | IV Index           |
  ///
  /// [aszmic] - 1 bit ASZMIC (1 = Segmented Access Message, 0 = all other messages)
  /// [seq] - 3 bytes sequence number
  /// [src] - 2 bytes source address
  /// [dst] - 2 bytes destination address
  /// [ivIndex] - 4 bytes IV Index
  static List<int> generateDeviceNonce({
    required int aszmic,
    required List<int> seq,
    required List<int> src,
    required List<int> dst,
    required List<int> ivIndex,
  }) {
    assert(aszmic == 0 || aszmic == 1, 'ASZMIC must be 0 or 1');
    assert(seq.length == 3, 'Sequence number must be 3 bytes');
    assert(src.length == 2, 'Source address must be 2 bytes');
    assert(dst.length == 2, 'Destination address must be 2 bytes');
    assert(ivIndex.length == 4, 'IV Index must be 4 bytes');

    final nonce = [
      nonceTypeDevice, // Nonce type (device nonce)
      (aszmic << 7) | 0x00, // ASZMIC (1 bit) and Pad (7 bits)
      ...seq, // SEQ (3 bytes)
      ...src, // SRC (2 bytes)
      ...dst, // DST (2 bytes)
      ...ivIndex, // IV Index (4 bytes)
    ];

    assert(nonce.length == 13, 'Device nonce must be 13 bytes');
    return nonce;
  }

  /// Generate proxy nonce according to Bluetooth Mesh Profile Specification v1.1, Section 3.9.5.4
  /// Format:
  /// | Field        | Size (octets) | Description        |
  /// |--------------|---------------|--------------------|
  /// | Nonce Type   | 1             | 0x03               |
  /// | Pad          | 1             | 0x00               |
  /// | SEQ          | 3             | Sequence number    |
  /// | SRC          | 2             | Source address     |
  /// | Pad          | 2             | 0x0000             |
  /// | IV Index     | 4             | IV Index           |
  ///
  /// [seq] - 3 bytes sequence number
  /// [src] - 2 bytes source address
  /// [ivIndex] - 4 bytes IV Index
  static List<int> generateProxyNonce({required List<int> seq, required List<int> src, required List<int> ivIndex}) {
    assert(seq.length == 3, 'Sequence number must be 3 bytes');
    assert(src.length == 2, 'Source address must be 2 bytes');
    assert(ivIndex.length == 4, 'IV Index must be 4 bytes');

    final nonce = [
      nonceTypeProxy, // Nonce type (proxy nonce)
      0x00, // Pad (1 byte)
      ...seq, // SEQ (3 bytes)
      ...src, // SRC (2 bytes)
      0x00, 0x00, // Pad (2 bytes)
      ...ivIndex, // IV Index (4 bytes)
    ];

    assert(nonce.length == 13, 'Proxy nonce must be 13 bytes');
    return nonce;
  }
}
