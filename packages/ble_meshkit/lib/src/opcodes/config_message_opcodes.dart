/// Configuration message opcodes as defined in the Bluetooth Mesh specification
class ConfigMessageOpcodes {
  /// Opcode for the "ApplicationKey Add" message
  static const int configAppkeyAdd = 0x00;

  /// Opcode for the "ApplicationKey Update" message
  static const int configAppkeyUpdate = 0x01;

  /// Opcode for the "Composition Data Status" message
  static const int configCompositionDataStatus = 0x02;

  /// Opcode for the "Config Model Publication Set" message
  static const int configModelPublicationSet = 0x03;

  /// Opcode for the "Heartbeat Publication Status" message
  static const int configHeartbeatPublicationStatus = 0x06;

  /// Opcode for the "ApplicationKey Delete" message
  static const int configAppkeyDelete = 0x8000;

  /// Opcode for the "ApplicationKey Get" message
  static const int configAppkeyGet = 0x8001;

  /// Opcode for the "ApplicationKey List" message
  static const int configAppkeyList = 0x8002;

  /// Opcode for the "ApplicationKey Status" message
  static const int configAppkeyStatus = 0x8003;

  /// Opcode for the "Composition Data Get" message
  static const int configCompositionDataGet = 0x8008;

  /// Opcode for the "Config Beacon Get" message
  static const int configBeaconGet = 0x8009;

  /// Opcode for the "Config Beacon Set" message
  static const int configBeaconSet = 0x800A;

  /// Opcode for the "Config Beacon Status" message
  static const int configBeaconStatus = 0x800B;

  /// Opcode for the "Config Default TTL Get" message
  static const int configDefaultTtlGet = 0x800C;

  /// Opcode for the "Config Default TTL Set" message
  static const int configDefaultTtlSet = 0x800D;

  /// Opcode for the "Config Default TTL Status" message
  static const int configDefaultTtlStatus = 0x800E;

  /// Opcode for the "Config Friend Get" message
  static const int configFriendGet = 0x800F;

  /// Opcode for the "Config Friend Set" message
  static const int configFriendSet = 0x8010;

  /// Opcode for the "Config Friend Status" message
  static const int configFriendStatus = 0x8011;

  /// Opcode for the "Config GATT Proxy Get" message
  static const int configGattProxyGet = 0x8012;

  /// Opcode for the "Config GATT Proxy Set" message
  static const int configGattProxySet = 0x8013;

  /// Opcode for the "Config GATT Proxy Status" message
  static const int configGattProxyStatus = 0x8014;

  /// Opcode for the "Config Key Refresh Phase Get" message
  static const int configKeyRefreshPhaseGet = 0x8015;

  /// Opcode for the "Config Key Refresh Phase Set" message
  static const int configKeyRefreshPhaseSet = 0x8016;

  /// Opcode for the "Config Key Refresh Phase Status" message
  static const int configKeyRefreshPhaseStatus = 0x8017;

  /// Opcode for the "Config Model Publication Get" message
  static const int configModelPublicationGet = 0x8018;

  /// Opcode for the "Config Model Publication Status" message
  static const int configModelPublicationStatus = 0x8019;

  /// Opcode for the "Config Model Publication Virtual Address Set" message
  static const int configModelPublicationVirtualAddressSet = 0x801A;

  /// Opcode for the "Config Model Subscription Add" message
  static const int configModelSubscriptionAdd = 0x801B;

  /// Opcode for the "Config Model Subscription Delete" message
  static const int configModelSubscriptionDelete = 0x801C;

  /// Opcode for the "Config Model Subscription Delete All" message
  static const int configModelSubscriptionDeleteAll = 0x801D;

  /// Opcode for the "Config Model Subscription Overwrite" message
  static const int configModelSubscriptionOverwrite = 0x801E;

  /// Opcode for the "Config Model Subscription Status" message
  static const int configModelSubscriptionStatus = 0x801F;

  /// Opcode for the "Config Model Subscription Virtual Address Add" message
  static const int configModelSubscriptionVirtualAddressAdd = 0x8020;

  /// Opcode for the "Config Model Subscription Virtual Address Delete" message
  static const int configModelSubscriptionVirtualAddressDelete = 0x8021;

  /// Opcode for the "Config Model Subscription Virtual Address Overwrite" message
  static const int configModelSubscriptionVirtualAddressOverwrite = 0x8022;

  /// Opcode for the "Config Network Transmit Get" message
  static const int configNetworkTransmitGet = 0x8023;

  /// Opcode for the "Config Network Transmit Set" message
  static const int configNetworkTransmitSet = 0x8024;

  /// Opcode for the "Config Network Transmit Status" message
  static const int configNetworkTransmitStatus = 0x8025;

  /// Opcode for the "Config Relay Get" message
  static const int configRelayGet = 0x8026;

  /// Opcode for the "Config Relay Set" message
  static const int configRelaySet = 0x8027;

  /// Opcode for the "Config Relay Status" message
  static const int configRelayStatus = 0x8028;

  /// Opcode for the "Config SIG Model Subscription Get" message
  static const int configSigModelSubscriptionGet = 0x8029;

  /// Opcode for the "Config SIG Model Subscription List" message
  static const int configSigModelSubscriptionList = 0x802A;

  /// Opcode for the "Config Vendor Model Subscription Get" message
  static const int configVendorModelSubscriptionGet = 0x802B;

  /// Opcode for the "Config Vendor Model Subscription List" message
  static const int configVendorModelSubscriptionList = 0x802C;

  /// Opcode for the "Config Low Power Node PollTimeout Get" message
  static const int configLowPowerNodePollTimeoutGet = 0x802D;

  /// Opcode for the "Config Low Power Node PollTimeout Status" message
  static const int configLowPowerNodePollTimeoutStatus = 0x802E;

  /// Opcode for the "Heartbeat Publication Get" message
  static const int configHeartbeatPublicationGet = 0x8038;

  /// Opcode for the "Heartbeat Publication Set" message
  static const int configHeartbeatPublicationSet = 0x8039;

  /// Opcode for the "Heartbeat Subscription Get" message
  static const int configHeartbeatSubscriptionGet = 0x803A;

  /// Opcode for the "Heartbeat Subscription Set" message
  static const int configHeartbeatSubscriptionSet = 0x803B;

  /// Opcode for the "Heartbeat Subscription Status" message
  static const int configHeartbeatSubscriptionStatus = 0x803C;

  /// Opcode for the "Model App Bind" message
  static const int configModelAppBind = 0x803D;

  /// Opcode for the "Model App Status" message
  static const int configModelAppStatus = 0x803E;

  /// Opcode for the "Model App Unbind" message
  static const int configModelAppUnbind = 0x803F;

  /// Opcode for the "NetKey Add" message
  static const int configNetKeyAdd = 0x8040;

  /// Opcode for the "NetKey Delete" message
  static const int configNetKeyDelete = 0x8041;

  /// Opcode for the "NetKey Get" message
  static const int configNetKeyGet = 0x8042;

  /// Opcode for the "NetKey List" message
  static const int configNetKeyList = 0x8043;

  /// Opcode for the "NetKey Status" message
  static const int configNetKeyStatus = 0x8044;

  /// Opcode for the "NetKey Update" message
  static const int configNetKeyUpdate = 0x8045;

  /// Opcode for the "Node Identity Get" message
  static const int configNodeIdentityGet = 0x8046;

  /// Opcode for the "Node Identity Set" message
  static const int configNodeIdentitySet = 0x8047;

  /// Opcode for the "Node Identity Status" message
  static const int configNodeIdentityStatus = 0x8048;

  /// Opcode for the "Node Reset" message
  static const int configNodeReset = 0x8049;

  /// Opcode for the "Node Reset Status" message
  static const int configNodeResetStatus = 0x804A;

  /// Opcode for the "SIG Model App Get" message
  static const int configSigModelAppGet = 0x804B;

  /// Opcode for the "SIG Model App List" message
  static const int configSigModelAppList = 0x804C;

  /// Opcode for the "Vendor Model App Get" message
  static const int configVendorModelAppGet = 0x804D;

  /// Opcode for the "Vendor Model App List" message
  static const int configVendorModelAppList = 0x804E;

  // ── SAR Configuration (Mesh 1.1) ─────────────────────────────────────────

  /// Opcode for the "SAR Transmitter Get" message
  static const int sarTransmitterGet = 0x806C;

  /// Opcode for the "SAR Transmitter Set" message
  static const int sarTransmitterSet = 0x806D;

  /// Opcode for the "SAR Transmitter Status" message
  static const int sarTransmitterStatus = 0x806E;
}
