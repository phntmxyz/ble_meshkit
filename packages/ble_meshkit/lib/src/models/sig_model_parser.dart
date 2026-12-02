import 'package:ble_meshkit/src/models/sig_model.dart';

/// SIG-assigned **Model IDs** (BT Mesh Model Spec, Table 2.2).
///
/// A Model ID identifies *which model a node supports* and appears in the
/// Composition Data Page 0. It is NOT a message opcode.
///
/// Example: a node advertising [genericOnOffServer] (0x1000) in its composition
/// data means it supports the Generic OnOff Server model. To control it you
/// send a message using [SigMessageOpcodes.genericOnOffSet] (0x8202).
///
/// See also: [SigMessageOpcodes] for the corresponding message opcodes.
class SigModelParser {
  // Configuration models
  /// Configuration Server: holds the configuration state of a node (keys, bindings, publication, subscriptions). Uses
  /// the Device Key.
  static const int configurationServer = 0x0000;

  /// Configuration Client: the model a provisioner uses to configure the Configuration Server of a node. Uses the
  /// Device Key.
  static const int configurationClient = 0x0001;

  /// Health Server: reports the fault state of a node and runs self-tests.
  static const int healthServerModel = 0x0002;

  /// Health Client: reads the fault state of Health Servers and requests self-tests.
  static const int healthClientModel = 0x0003;

  // Remote provisioning models
  /// Remote Provisioning Server: provisions unprovisioned devices on behalf of a Remote Provisioning Client.
  static const int remoteProvisioningServer = 0x0004;

  /// Remote Provisioning Client: asks Remote Provisioning Servers to provision devices over the mesh.
  static const int remoteProvisioningClient = 0x0005;

  /// Directed Forwarding Configuration Server: holds the directed forwarding state of a node (Mesh 1.1). Uses the
  /// Device Key.
  static const int directedForwardingConfigurationServer = 0x0006;

  /// Directed Forwarding Configuration Client: configures directed forwarding on other nodes (Mesh 1.1). Uses the
  /// Device Key.
  static const int directedForwardingConfigurationClient = 0x0007;

  /// Bridge Configuration Server: holds the subnet bridge state of a node (Mesh 1.1).
  static const int bridgeConfigurationServer = 0x0008;

  /// Bridge Configuration Client: configures the subnet bridge state of other nodes (Mesh 1.1).
  static const int bridgeConfigurationClient = 0x0009;

  /// Mesh Private Beacon Server: holds the private beacon state of a node (Mesh 1.1).
  static const int meshPrivateBeaconServer = 0x000A;

  /// Mesh Private Beacon Client: configures the private beacon state of other nodes (Mesh 1.1).
  static const int meshPrivateBeaconClient = 0x000B;

  /// On-Demand Private Proxy Server: holds the on-demand private GATT proxy state of a node (Mesh 1.1).
  static const int onDemandPrivateProxyServer = 0x000C;

  /// On-Demand Private Proxy Client: configures the on-demand private GATT proxy state of other nodes (Mesh 1.1).
  static const int onDemandPrivateProxyClient = 0x000D;

  /// SAR Configuration Server: holds the segmentation and reassembly parameters of a node (Mesh 1.1).
  static const int sarConfigurationServer = 0x000E;

  /// SAR Configuration Client: configures the segmentation and reassembly parameters of other nodes (Mesh 1.1).
  static const int sarConfigurationClient = 0x000F;

  /// Opcodes Aggregator Server: processes several access messages that arrive aggregated in one message (Mesh 1.1).
  static const int opcodesAggregatorServer = 0x0010;

  /// Opcodes Aggregator Client: sends several access messages aggregated in one message (Mesh 1.1).
  static const int opcodesAggregatorClient = 0x0011;

  /// Large Composition Data Server: provides Composition Data pages and metadata in portions that fit into a message
  /// (Mesh 1.1).
  static const int largeCompositionDataServer = 0x0012;

  /// Large Composition Data Client: reads Composition Data pages and metadata from Large Composition Data Servers (Mesh
  /// 1.1).
  static const int largeCompositionDataClient = 0x0013;

  /// Solicitation PDU RPL Configuration Server: manages the replay protection list for solicitation PDUs of a node
  /// (Mesh 1.1).
  static const int solicitationPduRplConfigurationServer = 0x0014;

  /// Solicitation PDU RPL Configuration Client: configures the solicitation PDU replay protection list of other nodes
  /// (Mesh 1.1).
  static const int solicitationPduRplConfigurationClient = 0x0015;

  // Generic models
  /// Generic OnOff Server: exposes a binary on/off state, controlled with the `genericOnOffSet` opcode.
  static const int genericOnOffServer = 0x1000;

  /// Generic OnOff Client: sends requests to and reads the state of Generic OnOff Servers.
  static const int genericOnOffClient = 0x1001;

  /// Generic Level Server: exposes a signed 16-bit level state, controlled with the `genericLevelSet` opcode.
  static const int genericLevelServer = 0x1002;

  /// Generic Level Client: sends requests to and reads the state of Generic Level Servers.
  static const int genericLevelClient = 0x1003;

  /// Generic Default Transition Time Server: holds the default transition time that other models use when a message
  /// carries none.
  static const int genericDefaultTransitionTimeServer = 0x1004;

  /// Generic Default Transition Time Client: reads and sets the default transition time of Generic Default Transition
  /// Time Servers.
  static const int genericDefaultTransitionTimeClient = 0x1005;

  /// Generic Power OnOff Server: holds the OnPowerUp behaviour, i.e. the state a node takes when it powers up.
  static const int genericPowerOnOffServer = 0x1006;

  /// Generic Power OnOff Setup Server: allows to configure the OnPowerUp state held by [genericPowerOnOffServer].
  static const int genericPowerOnOffSetupServer = 0x1007;

  /// Generic Power OnOff Client: reads and sets the OnPowerUp state of Generic Power OnOff Servers.
  static const int genericPowerOnOffClient = 0x1008;

  /// Generic Power Level Server: exposes the power level state and its default and range values.
  static const int genericPowerLevelServer = 0x1009;

  /// Generic Power Level Setup Server: allows to configure the default and range of the level held by
  /// [genericPowerLevelServer].
  static const int genericPowerLevelSetupServer = 0x100A;

  /// Generic Power Level Client: reads and sets the power level state of Generic Power Level Servers.
  static const int genericPowerLevelClient = 0x100B;

  /// Generic Battery Server: reports the battery state of a node.
  static const int genericBatteryServer = 0x100C;

  /// Generic Battery Client: reads the battery state of Generic Battery Servers.
  static const int genericBatteryClient = 0x100D;

  /// Generic Location Server: reports the global and local location of a node.
  static const int genericLocationServer = 0x100E;

  /// Generic Location Setup Server: allows to configure the location held by [genericLocationServer].
  static const int genericLocationSetupServer = 0x100F;

  /// Generic Location Client: reads and sets the location of Generic Location Servers.
  static const int genericLocationClient = 0x1010;

  /// Generic Admin Property Server: exposes device properties that an administrator can read and write.
  static const int genericAdminPropertyServer = 0x1011;

  /// Generic Manufacturer Property Server: exposes device properties that the manufacturer defines and that are
  /// readable by users.
  static const int genericManufacturerPropertyServer = 0x1012;

  /// Generic User Property Server: exposes device properties that users can read and write.
  static const int genericUserPropertyServer = 0x1013;

  /// Generic Client Property Server: lists the device properties a node is interested in, so that a client can supply
  /// them.
  static const int genericClientPropertyServer = 0x1014;

  /// Generic Property Client: reads and writes the properties of the Generic Admin, Manufacturer, User and Client
  /// Property Servers.
  static const int genericPropertyClient = 0x1015;

  // Sensor models
  /// Sensor Server: reports sensor measurements and their descriptors.
  static const int sensorServer = 0x1100;

  /// Sensor Setup Server: allows to configure the cadence and settings of the sensors of a [sensorServer].
  static const int sensorSetupServer = 0x1101;

  /// Sensor Client: reads measurements and configuration of Sensor Servers.
  static const int sensorClient = 0x1102;

  // Time and Scene models
  /// Time Server: holds the time, time zone and TAI-UTC delta of a node and reports them.
  static const int timeServer = 0x1200;

  /// Time Setup Server: allows to set the time state held by [timeServer].
  static const int timeSetupServer = 0x1201;

  /// Time Client: reads and sets the time of Time Servers.
  static const int timeClient = 0x1202;

  /// Scene Server: stores and recalls scenes, which are snapshots of the states of a node. Recalled with the
  /// `sceneRecall` opcode.
  static const int sceneServer = 0x1203;

  /// Scene Setup Server: allows to store and delete the scenes held by [sceneServer].
  static const int sceneSetupServer = 0x1204;

  /// Scene Client: recalls, stores and deletes scenes on Scene Servers.
  static const int sceneClient = 0x1205;

  /// Scheduler Server: holds a schedule of timed actions, for example recalling a scene at a given time.
  static const int schedulerServer = 0x1206;

  /// Scheduler Setup Server: allows to set the schedule register held by [schedulerServer].
  static const int schedulerSetupServer = 0x1207;

  /// Scheduler Client: reads and sets the schedule of Scheduler Servers.
  static const int schedulerClient = 0x1208;

  // Lighting models
  /// Light Lightness Server: exposes the lightness of a light, controlled with the `lightLightnessSet` opcode.
  static const int lightLightnessServer = 0x1300;

  /// Light Lightness Setup Server: allows to configure the default and range of the lightness held by
  /// [lightLightnessServer].
  static const int lightLightnessSetupServer = 0x1301;

  /// Light Lightness Client: sends requests to and reads the state of Light Lightness Servers.
  static const int lightLightnessClient = 0x1302;

  /// Light CTL Server: exposes lightness and color temperature of a light together, controlled with the `lightCtlSet`
  /// opcode.
  static const int lightCtlServer = 0x1303;

  /// Light CTL Setup Server: allows to configure the defaults and range of the state held by [lightCtlServer].
  static const int lightCtlSetupServer = 0x1304;

  /// Light CTL Client: sends requests to and reads the state of Light CTL Servers.
  static const int lightCtlClient = 0x1305;

  /// Light CTL Temperature Server: exposes the color temperature and Delta UV of a light, controlled with the
  /// `lightCtlTemperatureSet` opcode.
  static const int lightCtlTemperatureServer = 0x1306;

  /// Light HSL Server: exposes hue, saturation and lightness of a light together, controlled with the `lightHslSet`
  /// opcode.
  static const int lightHslServer = 0x1307;

  /// Light HSL Setup Server: allows to configure the defaults and ranges of the state held by [lightHslServer].
  static const int lightHslSetupServer = 0x1308;

  /// Light HSL Client: sends requests to and reads the state of Light HSL Servers.
  static const int lightHslClient = 0x1309;

  /// Light HSL Hue Server: exposes the hue part of the HSL state of a light.
  static const int lightHslHueServer = 0x130A;

  /// Light HSL Saturation Server: exposes the saturation part of the HSL state of a light.
  static const int lightHslSaturationServer = 0x130B;

  /// Light xyL Server: exposes lightness and CIE 1931 chromaticity coordinates (x, y) of a light.
  static const int lightXylServer = 0x130C;

  /// Light xyL Setup Server: allows to configure the defaults and ranges of the state held by [lightXylServer].
  static const int lightXylSetupServer = 0x130D;

  /// Light xyL Client: sends requests to and reads the state of Light xyL Servers.
  static const int lightXylClient = 0x130E;

  /// Light LC Server: runs the light controller that switches a light depending on occupancy and ambient light.
  static const int lightLcServer = 0x130F;

  /// Light LC Setup Server: allows to configure the light controller properties of a [lightLcServer].
  static const int lightLcSetupServer = 0x1310;

  /// Light LC Client: reads and sets the state and properties of Light LC Servers.
  static const int lightLcClient = 0x1311;

  // BLOB Transfer models
  /// BLOB Transfer Server: receives a binary large object, in blocks and chunks, from a BLOB Transfer Client (Mesh
  /// 1.1).
  static const int blobTransferServer = 0x1400;

  /// BLOB Transfer Client: sends a binary large object to BLOB Transfer Servers (Mesh 1.1).
  static const int blobTransferClient = 0x1401;

  // Firmware Update models
  /// Firmware Update Server: receives and applies a firmware image on a node (Mesh 1.1).
  static const int firmwareUpdateServer = 0x1402;

  /// Firmware Update Client: starts and monitors a firmware update on Firmware Update Servers (Mesh 1.1).
  static const int firmwareUpdateClient = 0x1403;

  /// Firmware Distribution Server: distributes a stored firmware image to a set of Firmware Update Servers (Mesh 1.1).
  static const int firmwareDistributionServer = 0x1404;

  /// Firmware Distribution Client: controls a Firmware Distribution Server (Mesh 1.1).
  static const int firmwareDistributionClient = 0x1405;

  /// Returns true if this model ID uses the Device Key (not an AppKey).
  ///
  /// Config Server and Config Client are encrypted with the Device Key and
  /// must not have an AppKey bound to them.
  static bool usesDeviceKey(int modelId) =>
      modelId == configurationServer ||
      modelId == configurationClient ||
      modelId == directedForwardingConfigurationServer ||
      modelId == directedForwardingConfigurationClient;

  /// Get SigModel instance based on model ID
  static SigModel getSigModel(int modelId) {
    switch (modelId) {
      // ── Configuration ────────────────────────────────────────────────────
      case configurationServer:
        return NamedSigModel(modelId, 'Configuration Server');
      case configurationClient:
        return NamedSigModel(modelId, 'Configuration Client');
      case healthServerModel:
        return NamedSigModel(modelId, 'Health Server');
      case healthClientModel:
        return NamedSigModel(modelId, 'Health Client');
      // ── Remote Provisioning / Mesh 1.1 ───────────────────────────────────
      case remoteProvisioningServer:
        return NamedSigModel(modelId, 'Remote Provisioning Server');
      case remoteProvisioningClient:
        return NamedSigModel(modelId, 'Remote Provisioning Client');
      case meshPrivateBeaconServer:
        return NamedSigModel(modelId, 'Mesh Private Beacon Server');
      case meshPrivateBeaconClient:
        return NamedSigModel(modelId, 'Mesh Private Beacon Client');
      case onDemandPrivateProxyServer:
        return NamedSigModel(modelId, 'On-Demand Private Proxy Server');
      case onDemandPrivateProxyClient:
        return NamedSigModel(modelId, 'On-Demand Private Proxy Client');
      case sarConfigurationServer:
        return NamedSigModel(modelId, 'SAR Configuration Server');
      case sarConfigurationClient:
        return NamedSigModel(modelId, 'SAR Configuration Client');
      case opcodesAggregatorServer:
        return NamedSigModel(modelId, 'Opcodes Aggregator Server');
      case opcodesAggregatorClient:
        return NamedSigModel(modelId, 'Opcodes Aggregator Client');
      case largeCompositionDataServer:
        return NamedSigModel(modelId, 'Large Composition Data Server');
      case largeCompositionDataClient:
        return NamedSigModel(modelId, 'Large Composition Data Client');
      case solicitationPduRplConfigurationServer:
        return NamedSigModel(modelId, 'Solicitation PDU RPL Configuration Server');
      case solicitationPduRplConfigurationClient:
        return NamedSigModel(modelId, 'Solicitation PDU RPL Configuration Client');
      case directedForwardingConfigurationServer:
        return NamedSigModel(modelId, 'Directed Forwarding Configuration Server');
      case directedForwardingConfigurationClient:
        return NamedSigModel(modelId, 'Directed Forwarding Configuration Client');
      case bridgeConfigurationServer:
        return NamedSigModel(modelId, 'Bridge Configuration Server');
      case bridgeConfigurationClient:
        return NamedSigModel(modelId, 'Bridge Configuration Client');
      // ── Generic ──────────────────────────────────────────────────────────
      case genericOnOffServer:
        return NamedSigModel(modelId, 'Generic OnOff Server');
      case genericOnOffClient:
        return NamedSigModel(modelId, 'Generic OnOff Client');
      case genericLevelServer:
        return NamedSigModel(modelId, 'Generic Level Server');
      case genericLevelClient:
        return NamedSigModel(modelId, 'Generic Level Client');
      case genericDefaultTransitionTimeServer:
        return NamedSigModel(modelId, 'Generic Default Transition Time Server');
      case genericDefaultTransitionTimeClient:
        return NamedSigModel(modelId, 'Generic Default Transition Time Client');
      case genericPowerOnOffServer:
        return NamedSigModel(modelId, 'Generic Power OnOff Server');
      case genericPowerOnOffSetupServer:
        return NamedSigModel(modelId, 'Generic Power OnOff Setup Server');
      case genericPowerOnOffClient:
        return NamedSigModel(modelId, 'Generic Power OnOff Client');
      case genericPowerLevelServer:
        return NamedSigModel(modelId, 'Generic Power Level Server');
      case genericPowerLevelSetupServer:
        return NamedSigModel(modelId, 'Generic Power Level Setup Server');
      case genericPowerLevelClient:
        return NamedSigModel(modelId, 'Generic Power Level Client');
      case genericBatteryServer:
        return NamedSigModel(modelId, 'Generic Battery Server');
      case genericBatteryClient:
        return NamedSigModel(modelId, 'Generic Battery Client');
      case genericLocationServer:
        return NamedSigModel(modelId, 'Generic Location Server');
      case genericLocationSetupServer:
        return NamedSigModel(modelId, 'Generic Location Setup Server');
      case genericLocationClient:
        return NamedSigModel(modelId, 'Generic Location Client');
      case genericAdminPropertyServer:
        return NamedSigModel(modelId, 'Generic Admin Property Server');
      case genericManufacturerPropertyServer:
        return NamedSigModel(modelId, 'Generic Manufacturer Property Server');
      case genericUserPropertyServer:
        return NamedSigModel(modelId, 'Generic User Property Server');
      case genericClientPropertyServer:
        return NamedSigModel(modelId, 'Generic Client Property Server');
      case genericPropertyClient:
        return NamedSigModel(modelId, 'Generic Property Client');
      // ── Sensor ───────────────────────────────────────────────────────────
      case sensorServer:
        return NamedSigModel(modelId, 'Sensor Server');
      case sensorSetupServer:
        return NamedSigModel(modelId, 'Sensor Setup Server');
      case sensorClient:
        return NamedSigModel(modelId, 'Sensor Client');
      // ── Time & Scene ─────────────────────────────────────────────────────
      case timeServer:
        return NamedSigModel(modelId, 'Time Server');
      case timeSetupServer:
        return NamedSigModel(modelId, 'Time Setup Server');
      case timeClient:
        return NamedSigModel(modelId, 'Time Client');
      case sceneServer:
        return NamedSigModel(modelId, 'Scene Server');
      case sceneSetupServer:
        return NamedSigModel(modelId, 'Scene Setup Server');
      case sceneClient:
        return NamedSigModel(modelId, 'Scene Client');
      case schedulerServer:
        return NamedSigModel(modelId, 'Scheduler Server');
      case schedulerSetupServer:
        return NamedSigModel(modelId, 'Scheduler Setup Server');
      case schedulerClient:
        return NamedSigModel(modelId, 'Scheduler Client');
      // ── Lighting ─────────────────────────────────────────────────────────
      case lightLightnessServer:
        return NamedSigModel(modelId, 'Light Lightness Server');
      case lightLightnessSetupServer:
        return NamedSigModel(modelId, 'Light Lightness Setup Server');
      case lightLightnessClient:
        return NamedSigModel(modelId, 'Light Lightness Client');
      case lightCtlServer:
        return NamedSigModel(modelId, 'Light CTL Server');
      case lightCtlSetupServer:
        return NamedSigModel(modelId, 'Light CTL Setup Server');
      case lightCtlClient:
        return NamedSigModel(modelId, 'Light CTL Client');
      case lightCtlTemperatureServer:
        return NamedSigModel(modelId, 'Light CTL Temperature Server');
      case lightHslServer:
        return NamedSigModel(modelId, 'Light HSL Server');
      case lightHslSetupServer:
        return NamedSigModel(modelId, 'Light HSL Setup Server');
      case lightHslClient:
        return NamedSigModel(modelId, 'Light HSL Client');
      case lightHslHueServer:
        return NamedSigModel(modelId, 'Light HSL Hue Server');
      case lightHslSaturationServer:
        return NamedSigModel(modelId, 'Light HSL Saturation Server');
      case lightXylServer:
        return NamedSigModel(modelId, 'Light xyL Server');
      case lightXylSetupServer:
        return NamedSigModel(modelId, 'Light xyL Setup Server');
      case lightXylClient:
        return NamedSigModel(modelId, 'Light xyL Client');
      case lightLcServer:
        return NamedSigModel(modelId, 'Light LC Server');
      case lightLcSetupServer:
        return NamedSigModel(modelId, 'Light LC Setup Server');
      case lightLcClient:
        return NamedSigModel(modelId, 'Light LC Client');
      // ── BLOB Transfer & Firmware Update ──────────────────────────────────
      case blobTransferServer:
        return NamedSigModel(modelId, 'BLOB Transfer Server');
      case blobTransferClient:
        return NamedSigModel(modelId, 'BLOB Transfer Client');
      case firmwareUpdateServer:
        return NamedSigModel(modelId, 'Firmware Update Server');
      case firmwareUpdateClient:
        return NamedSigModel(modelId, 'Firmware Update Client');
      case firmwareDistributionServer:
        return NamedSigModel(modelId, 'Firmware Distribution Server');
      case firmwareDistributionClient:
        return NamedSigModel(modelId, 'Firmware Distribution Client');
      default:
        return UnknownModel(modelId);
    }
  }
}
