import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/core/mesh_sar_transmitter_settings.dart';

/// Standard configuration actions exposed by the example app.
///
/// Message encoding always belongs to the real mesh library.
enum MeshConfigAction {
  composition('Composition data'),
  appKeyAdd('Add AppKey 0'),
  modelAppBind('Bind AppKey'),
  modelAppUnbind('Unbind AppKey'),
  modelAppGet('Read model AppKeys'),
  subscriptionAdd('Add subscription'),
  subscriptionDelete('Delete subscription'),
  subscriptionOverwrite('Replace subscriptions'),
  subscriptionDeleteAll('Clear subscriptions'),
  subscriptionGet('Read subscriptions'),
  publicationGet('Read publication'),
  publicationSet('Set publication'),
  publicationVirtualSet('Set virtual publication'),
  defaultTtlGet('Read default TTL'),
  defaultTtlSet('Set default TTL'),
  beaconGet('Read secure beacon state'),
  beaconSet('Set secure beacon state'),
  relayGet('Read relay state'),
  relaySet('Set relay state'),
  proxyGet('Read GATT proxy state'),
  proxySet('Set GATT proxy state'),
  networkTransmitGet('Read network transmit'),
  networkTransmitSet('Set network transmit'),
  friendGet('Read Friend state'),
  friendSet('Set Friend state'),
  heartbeatPublicationGet('Read heartbeat publication'),
  heartbeatPublicationSet('Set heartbeat publication'),
  heartbeatSubscriptionGet('Read heartbeat subscription'),
  heartbeatSubscriptionSet('Set heartbeat subscription'),
  lpnPollTimeoutGet('Read LPN poll timeout'),
  directedForwardingGet('Read directed forwarding'),
  sarTransmitterSet('Set SAR transmitter'),
  keyRefreshPhaseGet('Read Key Refresh phase'),
  nodeIdentityGet('Read Node Identity'),
  nodeIdentitySet('Set Node Identity'),
  nodeReset('Reset node');

  const MeshConfigAction(this.label);

  final String label;

  /// Independent, read-only configuration requests supported by the state panel.
  static const nodeStateReads = [defaultTtlGet, beaconGet, relayGet, proxyGet, friendGet, networkTransmitGet];

  /// Operations whose target subnet is selected explicitly.
  bool get needsNetKeyIndex =>
      this == nodeIdentityGet ||
      this == nodeIdentitySet ||
      this == keyRefreshPhaseGet ||
      this == heartbeatPublicationSet;

  bool get needsElement => switch (this) {
    modelAppBind ||
    modelAppUnbind ||
    modelAppGet ||
    subscriptionAdd ||
    subscriptionDelete ||
    subscriptionOverwrite ||
    subscriptionDeleteAll ||
    subscriptionGet ||
    publicationGet ||
    publicationSet ||
    publicationVirtualSet => true,
    _ => false,
  };

  bool get needsModel => needsElement;

  bool get supportsVendorModel => switch (this) {
    modelAppBind ||
    modelAppUnbind ||
    publicationGet ||
    publicationSet ||
    publicationVirtualSet ||
    subscriptionAdd ||
    subscriptionDelete ||
    subscriptionOverwrite ||
    subscriptionDeleteAll ||
    subscriptionGet => true,
    _ => false,
  };

  int statusOpcodeFor({int? companyId}) => this == subscriptionGet && companyId != null
      ? ConfigMessageOpcodes.configVendorModelSubscriptionList
      : expectedStatusOpcode;

  bool get needsGroup => switch (this) {
    subscriptionAdd ||
    subscriptionDelete ||
    subscriptionOverwrite ||
    publicationSet ||
    heartbeatPublicationSet ||
    heartbeatSubscriptionSet => true,
    _ => false,
  };

  String? get valueLabel => switch (this) {
    defaultTtlSet => 'TTL (0 or 2–127)',
    publicationSet || publicationVirtualSet => 'Publish TTL (0–127 or 255 for default)',
    heartbeatPublicationSet => 'Heartbeat TTL (0–127)',
    beaconSet || relaySet || proxySet || friendSet => 'State (0 off / 1 on)',
    networkTransmitSet => 'Transmit count (0–7)',
    nodeIdentitySet => 'Node Identity advertising',
    _ => null,
  };

  String? get secondaryValueLabel => switch (this) {
    networkTransmitSet => 'Interval steps (0–31)',
    publicationSet || publicationVirtualSet => 'Publish period (encoded byte, 0–255)',
    _ => null,
  };

  int get initialValue => switch (this) {
    defaultTtlSet || publicationSet || publicationVirtualSet || heartbeatPublicationSet => 7,
    beaconSet || relaySet || proxySet || friendSet => 1,
    _ => 0,
  };

  int get expectedStatusOpcode => switch (this) {
    composition => ConfigMessageOpcodes.configCompositionDataStatus,
    appKeyAdd => ConfigMessageOpcodes.configAppkeyStatus,
    modelAppBind || modelAppUnbind => ConfigMessageOpcodes.configModelAppStatus,
    modelAppGet => ConfigMessageOpcodes.configSigModelAppList,
    subscriptionAdd ||
    subscriptionDelete ||
    subscriptionOverwrite ||
    subscriptionDeleteAll => ConfigMessageOpcodes.configModelSubscriptionStatus,
    subscriptionGet => ConfigMessageOpcodes.configSigModelSubscriptionList,
    publicationGet || publicationSet || publicationVirtualSet => ConfigMessageOpcodes.configModelPublicationStatus,
    defaultTtlGet || defaultTtlSet => ConfigMessageOpcodes.configDefaultTtlStatus,
    beaconGet || beaconSet => ConfigMessageOpcodes.configBeaconStatus,
    relayGet || relaySet => ConfigMessageOpcodes.configRelayStatus,
    proxyGet || proxySet => ConfigMessageOpcodes.configGattProxyStatus,
    networkTransmitGet || networkTransmitSet => ConfigMessageOpcodes.configNetworkTransmitStatus,
    friendGet || friendSet => ConfigMessageOpcodes.configFriendStatus,
    heartbeatPublicationGet || heartbeatPublicationSet => ConfigMessageOpcodes.configHeartbeatPublicationStatus,
    heartbeatSubscriptionGet || heartbeatSubscriptionSet => ConfigMessageOpcodes.configHeartbeatSubscriptionStatus,
    lpnPollTimeoutGet => ConfigMessageOpcodes.configLowPowerNodePollTimeoutStatus,
    directedForwardingGet => DirectedForwardingOpcodes.directedForwardingControlStatus,
    sarTransmitterSet => ConfigMessageOpcodes.sarTransmitterStatus,
    keyRefreshPhaseGet => ConfigMessageOpcodes.configKeyRefreshPhaseStatus,
    nodeIdentityGet || nodeIdentitySet => ConfigMessageOpcodes.configNodeIdentityStatus,
    nodeReset => ConfigMessageOpcodes.configNodeResetStatus,
  };

  /// Whether byte zero is a status code rather than a feature's current value.
  bool get hasStatusCode => switch (this) {
    appKeyAdd ||
    modelAppBind ||
    modelAppUnbind ||
    modelAppGet ||
    subscriptionAdd ||
    subscriptionDelete ||
    subscriptionOverwrite ||
    subscriptionDeleteAll ||
    subscriptionGet ||
    publicationGet ||
    publicationSet ||
    publicationVirtualSet ||
    heartbeatPublicationGet ||
    heartbeatPublicationSet ||
    heartbeatSubscriptionGet ||
    heartbeatSubscriptionSet ||
    directedForwardingGet ||
    keyRefreshPhaseGet ||
    nodeIdentityGet ||
    nodeIdentitySet => true,
    _ => false,
  };

  bool get setsPublication => this == publicationSet || this == publicationVirtualSet;

  bool get needsAppKeyIndex => this == modelAppBind || this == modelAppUnbind || setsPublication;

  bool get needsRetransmit => setsPublication || this == relaySet;

  /// Builds standard configuration messages using the library codecs after input validation.
  ConfigMessage build({
    required List<int> appKey,
    required int elementAddress,
    required int modelId,
    required int groupAddress,
    required int value,
    required int secondaryValue,
    int netKeyIndex = 0,
    int appKeyIndex = 0,
    bool credentialFlag = false,
    int retransmitCount = 0,
    int retransmitIntervalSteps = 0,
    List<int>? labelUuid,
    int heartbeatSource = 0,
    int countLog = 0xFF,
    int periodLog = 4,
    int heartbeatFeatures = 0,
    int lpnAddress = 0,
    int? companyId,
    MeshSarTransmitterSettings sarSettings = const MeshSarTransmitterSettings(),
  }) {
    if (companyId != null) {
      if (!supportsVendorModel) {
        throw UnsupportedError('This operation has no supported vendor model preset');
      }
      _range(companyId, 0, 0xFFFF, 'Company ID');
    }
    if (needsNetKeyIndex) {
      _range(netKeyIndex, 0, 0xFFF, 'NetKey index');
    }
    if (needsElement) {
      _range(elementAddress, 1, 0x7FFF, 'Element address');
      _range(modelId, 0, 0xFFFF, 'Model ID');
    }
    if (needsGroup) {
      if (this == publicationSet || this == heartbeatPublicationSet || this == heartbeatSubscriptionSet) {
        _range(groupAddress, 0, 0xFFFF, 'Destination');
        if (groupAddress >= 0x8000 && groupAddress < 0xC000) {
          throw ArgumentError('Virtual addresses require a Label UUID and cannot be used for heartbeats');
        }
      } else {
        _range(groupAddress, 0xC000, 0xFEFF, 'Group address');
      }
    }
    if (needsAppKeyIndex) {
      _range(appKeyIndex, 0, 0xFFF, 'AppKey index');
    }
    if (needsRetransmit) {
      _range(retransmitCount, 0, 7, 'Retransmit count');
      _range(retransmitIntervalSteps, 0, 31, 'Retransmit interval steps');
    }
    if (this == publicationVirtualSet &&
        (labelUuid == null || labelUuid.length != 16 || labelUuid.any((byte) => byte < 0 || byte > 255))) {
      throw ArgumentError('Enter a 16-byte Label UUID');
    }
    if (this == heartbeatPublicationSet || this == heartbeatSubscriptionSet) {
      _range(periodLog, 0, 0x11, 'Heartbeat period log');
    }
    if (this == heartbeatPublicationSet) {
      if (countLog != 0xFF) {
        _range(countLog, 0, 0x11, 'Heartbeat count log (or 255 for indefinite)');
      }
      _range(heartbeatFeatures, 0, 15, 'Heartbeat feature triggers');
    }
    if (this == heartbeatSubscriptionSet) {
      _range(heartbeatSource, 0, 0x7FFF, 'Heartbeat source');
    }
    if (this == lpnPollTimeoutGet) {
      _range(lpnAddress, 1, 0x7FFF, 'LPN address');
    }
    if (valueLabel != null) {
      switch (this) {
        case defaultTtlSet:
          _range(value, 0, 127, 'TTL');
          if (value == 1) {
            throw ArgumentError('TTL 1 is prohibited');
          }
        case publicationSet:
        case publicationVirtualSet:
          if (value != 255) {
            _range(value, 0, 127, 'Publish TTL (or 255 for default)');
          }
        case heartbeatPublicationSet:
          _range(value, 0, 127, 'Heartbeat TTL');
        case networkTransmitSet:
          _range(value, 0, 7, 'Transmit count');
        default:
          _range(value, 0, 1, 'Feature state');
      }
    }
    if (secondaryValueLabel != null) {
      _range(secondaryValue, 0, setsPublication ? 255 : 31, 'Secondary value');
    }
    return switch (this) {
      composition => ConfigMessage.compositionDataGet(),
      appKeyAdd => ConfigMessage.appKeyAdd(appKey: appKey, appKeyIndex: 0, netKeyIndex: 0),
      modelAppBind => ConfigMessage.modelAppBind(
        elementAddress: elementAddress,
        modelId: modelId,
        appKeyIndex: appKeyIndex,
        companyId: companyId,
      ),
      modelAppUnbind => ConfigMessage.modelAppUnbind(
        elementAddress: elementAddress,
        modelId: modelId,
        appKeyIndex: appKeyIndex,
        companyId: companyId,
      ),
      modelAppGet => ConfigMessage.sigModelAppGet(elementAddress: elementAddress, modelId: modelId),
      subscriptionAdd => ConfigMessage.modelSubscriptionAdd(
        elementAddress: elementAddress,
        subscriptionAddress: groupAddress,
        modelId: modelId,
        companyId: companyId,
      ),
      subscriptionDelete => ConfigMessage.modelSubscriptionDelete(
        elementAddress: elementAddress,
        subscriptionAddress: groupAddress,
        modelId: modelId,
        companyId: companyId,
      ),
      subscriptionOverwrite => ConfigMessage.modelSubscriptionOverwrite(
        elementAddress: elementAddress,
        subscriptionAddress: groupAddress,
        modelId: modelId,
        companyId: companyId,
      ),
      subscriptionDeleteAll => ConfigMessage.modelSubscriptionDeleteAll(
        elementAddress: elementAddress,
        modelId: modelId,
        companyId: companyId,
      ),
      subscriptionGet =>
        companyId == null
            ? ConfigMessage.sigModelSubscriptionGet(elementAddress: elementAddress, modelId: modelId)
            : ConfigMessage.vendorModelSubscriptionGet(
                elementAddress: elementAddress,
                modelId: modelId,
                companyId: companyId,
              ),
      publicationGet => ConfigMessage.modelPublicationGet(
        elementAddress: elementAddress,
        modelId: modelId,
        companyId: companyId,
      ),
      publicationSet => ConfigMessage.modelPublicationSet(
        elementAddress: elementAddress,
        publishAddress: groupAddress,
        appKeyIndex: appKeyIndex,
        credentialFlag: credentialFlag,
        publishTtl: value,
        publishPeriod: secondaryValue,
        retransmitCount: retransmitCount,
        retransmitIntervalSteps: retransmitIntervalSteps,
        modelId: modelId,
        companyId: companyId,
      ),
      publicationVirtualSet => ConfigMessage.modelPublicationVirtualAddressSet(
        elementAddress: elementAddress,
        publishAddress: labelUuid!,
        appKeyIndex: appKeyIndex,
        credentialFlag: credentialFlag,
        publishTtl: value,
        publishPeriod: secondaryValue,
        retransmitCount: retransmitCount,
        retransmitIntervalSteps: retransmitIntervalSteps,
        modelId: modelId,
        companyId: companyId,
      ),
      defaultTtlGet => ConfigMessage.defaultTtlGet(),
      defaultTtlSet => ConfigMessage.defaultTtlSet(ttl: value),
      beaconGet => ConfigMessage.beaconGet(),
      beaconSet => ConfigMessage.beaconSet(beacon: value),
      relayGet => ConfigMessage.relayGet(),
      relaySet => ConfigMessage.relaySet(
        relay: value,
        retransmitCount: retransmitCount,
        retransmitIntervalSteps: retransmitIntervalSteps,
      ),
      proxyGet => ConfigMessage.gattProxyGet(),
      proxySet => ConfigMessage.gattProxySet(gattProxy: value),
      networkTransmitGet => ConfigMessage.networkTransmitGet(),
      networkTransmitSet => ConfigMessage.networkTransmitSet(count: value, intervalSteps: secondaryValue),
      friendGet => ConfigMessage.friendGet(),
      friendSet => ConfigMessage.friendSet(friend: value),
      heartbeatPublicationGet => ConfigMessage.heartbeatPublicationGet(),
      heartbeatSubscriptionGet => ConfigMessage.heartbeatSubscriptionGet(),
      heartbeatPublicationSet => ConfigMessage.heartbeatPublicationSet(
        destination: groupAddress,
        countLog: countLog,
        periodLog: periodLog,
        ttl: value,
        features: heartbeatFeatures,
        netKeyIndex: netKeyIndex,
      ),
      heartbeatSubscriptionSet => ConfigMessage.heartbeatSubscriptionSet(
        source: heartbeatSource,
        destination: groupAddress,
        periodLog: periodLog,
      ),
      lpnPollTimeoutGet => ConfigMessage.lowPowerNodePollTimeoutGet(lpnAddress: lpnAddress),
      directedForwardingGet => ConfigMessage.directedForwardingControlGet(netKeyIndex: 0),
      sarTransmitterSet => sarSettings.build(),
      keyRefreshPhaseGet => ConfigMessage.keyRefreshPhaseGet(netKeyIndex: netKeyIndex),
      nodeIdentityGet => ConfigMessage.nodeIdentityGet(netKeyIndex: netKeyIndex),
      nodeIdentitySet => ConfigMessage.nodeIdentitySet(netKeyIndex: netKeyIndex, identity: value),
      nodeReset => ConfigMessage.nodeReset(),
    };
  }
}

/// Existing SIG models; no vendor opcode or vendor-model builder is used.
enum MeshSigAction {
  onOff('Generic OnOff'),
  level('Generic Level'),
  lightness('Light Lightness'),
  ctl('Light CTL'),
  ctlTemperature('CTL Temperature'),
  hsl('Light HSL'),
  sceneRecall('Scene Recall');

  const MeshSigAction(this.label);
  final String label;

  /// Standard Get presets use the library's generic access-message encoder.
  int? get getOpcode => switch (this) {
    onOff => 0x8201,
    level => 0x8205,
    lightness => 0x824B,
    ctl => 0x825D,
    ctlTemperature => 0x8261,
    hsl => 0x826D,
    sceneRecall => null,
  };

  int? get expectedStatusOpcode => switch (this) {
    onOff => SigMessageOpcodes.genericOnOffStatus,
    level => SigMessageOpcodes.genericLevelStatus,
    lightness => SigMessageOpcodes.lightLightnessStatus,
    ctl => SigMessageOpcodes.lightCtlStatus,
    ctlTemperature => SigMessageOpcodes.lightCtlTemperatureStatus,
    hsl => SigMessageOpcodes.lightHslStatus,
    sceneRecall => null,
  };

  /// Uses the production message factories after validating user-entered values.
  AccessMessage build({
    required int transactionId,
    required int value,
    required int secondaryValue,
    required int tertiaryValue,
    required bool acknowledged,
  }) {
    switch (this) {
      case onOff:
        _range(value, 0, 1, 'OnOff');
        return acknowledged
            ? GenericOnOffMessage.set(onOff: value == 1, transactionId: transactionId)
            : GenericOnOffSetUnackMessage.set(onOff: value == 1, transactionId: transactionId);
      case level:
        _range(value, -32768, 32767, 'Level');
        return acknowledged
            ? GenericLevelSetMessage.set(level: value, transactionId: transactionId)
            : GenericLevelSetUnackMessage.set(level: value, transactionId: transactionId);
      case lightness:
        _range(value, 0, 65535, 'Lightness');
        return acknowledged
            ? LightLightnessSetMessage.set(lightness: value, transactionId: transactionId)
            : LightLightnessSetUnackMessage.set(lightness: value, transactionId: transactionId);
      case ctl:
        _range(value, 0, 65535, 'Lightness');
        _range(secondaryValue, 800, 20000, 'Temperature');
        _range(tertiaryValue, -32768, 32767, 'Delta UV');
        return acknowledged
            ? LightCtlSetMessage.set(
                lightness: value,
                temperatureKelvin: secondaryValue,
                deltaUv: tertiaryValue,
                transactionId: transactionId,
              )
            : LightCtlSetUnackMessage.set(
                lightness: value,
                temperatureKelvin: secondaryValue,
                deltaUv: tertiaryValue,
                transactionId: transactionId,
              );
      case ctlTemperature:
        _range(value, 800, 20000, 'Temperature');
        _range(secondaryValue, -32768, 32767, 'Delta UV');
        return acknowledged
            ? LightCtlTemperatureSetMessage.set(
                temperatureKelvin: value,
                deltaUv: secondaryValue,
                transactionId: transactionId,
              )
            : LightCtlTemperatureSetUnackMessage.set(
                temperatureKelvin: value,
                deltaUv: secondaryValue,
                transactionId: transactionId,
              );
      case hsl:
        _range(value, 0, 65535, 'Lightness');
        _range(secondaryValue, 0, 65535, 'Hue');
        _range(tertiaryValue, 0, 65535, 'Saturation');
        return acknowledged
            ? LightHslSetMessage.set(
                lightness: value,
                hue: secondaryValue,
                saturation: tertiaryValue,
                transactionId: transactionId,
              )
            : LightHslSetUnackMessage.set(
                lightness: value,
                hue: secondaryValue,
                saturation: tertiaryValue,
                transactionId: transactionId,
              );
      case sceneRecall:
        _range(value, 1, 65535, 'Scene number');
        return acknowledged
            ? SceneRecallMessage.set(sceneNumber: value, transactionId: transactionId)
            : SceneRecallUnackMessage.set(sceneNumber: value, transactionId: transactionId);
    }
  }
}

void _range(int value, int min, int max, String field) {
  if (value < min || value > max) {
    throw ArgumentError('$field must be $min–$max');
  }
}
