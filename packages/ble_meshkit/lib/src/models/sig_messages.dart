import 'package:ble_meshkit/src/messages/message.dart';

// ─── Opcode constants ─────────────────────────────────────────────────────────

/// SIG-assigned **message opcodes** (BT Mesh Model Spec).
///
/// An opcode identifies the *operation* within a message (Get, Set, Status…).
/// It is NOT a Model ID.
///
/// Example: to control a Generic OnOff Server (Model ID 0x1000, see
/// [SigModelParser.genericOnOffServer]) you send a message with opcode
/// [genericOnOffSet] (0x8202).
///
/// See also: [SigModelParser] for the corresponding model IDs.
abstract final class SigMessageOpcodes {
  // Generic OnOff
  /// Generic OnOff Set: acknowledged request to set the OnOff state; answered by [genericOnOffStatus].
  static const int genericOnOffSet = 0x8202;

  /// Generic OnOff Set Unacknowledged: like [genericOnOffSet], but the node sends no status back.
  static const int genericOnOffSetUnack = 0x8203;

  /// Generic OnOff Status: reports the present OnOff state and, during a transition, the target state. Answers a Get or
  /// [genericOnOffSet].
  static const int genericOnOffStatus = 0x8204;

  // Generic Level
  /// Generic Level Set: acknowledged request to set the level; answered by [genericLevelStatus].
  static const int genericLevelSet = 0x8206;

  /// Generic Level Set Unacknowledged: like [genericLevelSet], but the node sends no status back.
  static const int genericLevelSetUnack = 0x8207;

  /// Generic Level Status: reports the present level and, during a transition, the target level. Answers a Get or
  /// [genericLevelSet].
  static const int genericLevelStatus = 0x8208;

  // Light Lightness
  /// Light Lightness Set: acknowledged request to set the lightness; answered by [lightLightnessStatus].
  static const int lightLightnessSet = 0x824C;

  /// Light Lightness Set Unacknowledged: like [lightLightnessSet], but the node sends no status back.
  static const int lightLightnessSetUnack = 0x824D;

  /// Light Lightness Status: reports the present lightness and, during a transition, the target lightness. Answers a
  /// Get or [lightLightnessSet].
  static const int lightLightnessStatus = 0x824E;

  // Light CTL
  /// Light CTL Set: acknowledged request to set lightness and color temperature together; answered by [lightCtlStatus].
  static const int lightCtlSet = 0x825E;

  /// Light CTL Set Unacknowledged: like [lightCtlSet], but the node sends no status back.
  static const int lightCtlSetUnack = 0x825F;

  /// Light CTL Status: reports the present lightness and color temperature and, during a transition, the targets.
  /// Answers a Get or [lightCtlSet].
  static const int lightCtlStatus = 0x8260;

  /// Light CTL Temperature Set: acknowledged request to set color temperature and Delta UV; answered by
  /// [lightCtlTemperatureStatus].
  static const int lightCtlTemperatureSet = 0x8264;

  /// Light CTL Temperature Set Unacknowledged: like [lightCtlTemperatureSet], but the node sends no status back.
  static const int lightCtlTemperatureSetUnack = 0x8265;

  /// Light CTL Temperature Status: reports the present color temperature and Delta UV and, during a transition, the
  /// targets. Answers a Get or [lightCtlTemperatureSet].
  static const int lightCtlTemperatureStatus = 0x8266;

  // Light HSL
  /// Light HSL Set: acknowledged request to set lightness, hue and saturation together; answered by [lightHslStatus].
  static const int lightHslSet = 0x8276;

  /// Light HSL Set Unacknowledged: like [lightHslSet], but the node sends no status back.
  static const int lightHslSetUnack = 0x8277;

  /// Light HSL Status: reports the present lightness, hue and saturation. Answers a Get or [lightHslSet].
  static const int lightHslStatus = 0x8278;

  // Scene
  /// Scene Recall: acknowledged request to recall a scene; answered by a Scene Status message, which this class does
  /// not define.
  static const int sceneRecall = 0x8242;

  /// Scene Recall Unacknowledged: like [sceneRecall], but the node sends no status back.
  static const int sceneRecallUnack = 0x8243;
}

// ─── Generic OnOff ────────────────────────────────────────────────────────────

/// Generic OnOff Set (acknowledged, opcode 0x8202)
class GenericOnOffMessage extends AccessMessage {
  GenericOnOffMessage._(bool onOff, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.genericOnOffSet;
    parameters = [if (onOff) 0x01 else 0x00, transactionId & 0xFF];
    build();
  }

  /// Creates an acknowledged request that switches the state to [onOff].
  ///
  /// [transactionId] is truncated to its low 8 bits.
  factory GenericOnOffMessage.set({required bool onOff, required int transactionId}) =>
      GenericOnOffMessage._(onOff, transactionId);
}

/// Generic OnOff Set Unacknowledged (opcode 0x8203)
class GenericOnOffSetUnackMessage extends AccessMessage {
  GenericOnOffSetUnackMessage._(bool onOff, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.genericOnOffSetUnack;
    parameters = [if (onOff) 0x01 else 0x00, transactionId & 0xFF];
    build();
  }

  /// Creates an unacknowledged request that switches the state to [onOff].
  ///
  /// [transactionId] is truncated to its low 8 bits.
  factory GenericOnOffSetUnackMessage.set({required bool onOff, required int transactionId}) =>
      GenericOnOffSetUnackMessage._(onOff, transactionId);
}

/// Generic OnOff Status (opcode 0x8204)
class GenericOnOffStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.genericOnOffStatus].
  GenericOnOffStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == SigMessageOpcodes.genericOnOffStatus);

  /// Present OnOff state reported by the node.
  ///
  /// Unset when the status carried no parameters.
  late bool presentOnOff;

  /// Target OnOff state of a running transition, or null when the status carried none.
  bool? targetOnOff;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.isEmpty) return;
    presentOnOff = params[0] != 0;
    if (params.length >= 2) targetOnOff = params[1] != 0;
  }

  @override
  String toString() => 'GenericOnOffStatusMessage(present: $presentOnOff, target: $targetOnOff)';
}

// ─── Generic Level ────────────────────────────────────────────────────────────

/// Generic Level Set (acknowledged, opcode 0x8206)
///
/// Level range: -32768 to 32767 (signed 16-bit, little-endian).
class GenericLevelSetMessage extends AccessMessage {
  GenericLevelSetMessage._(int level, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.genericLevelSet;
    final lvl = level.clamp(-32768, 32767) & 0xFFFF;
    parameters = [lvl & 0xFF, (lvl >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an acknowledged request that sets the level to [level].
  ///
  /// [level] is clamped to -32768..32767; [transactionId] is truncated to its low 8 bits.
  factory GenericLevelSetMessage.set({required int level, required int transactionId}) =>
      GenericLevelSetMessage._(level, transactionId);
}

/// Generic Level Set Unacknowledged (opcode 0x8207)
class GenericLevelSetUnackMessage extends AccessMessage {
  GenericLevelSetUnackMessage._(int level, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.genericLevelSetUnack;
    final lvl = level.clamp(-32768, 32767) & 0xFFFF;
    parameters = [lvl & 0xFF, (lvl >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an unacknowledged request that sets the level to [level].
  ///
  /// [level] is clamped to -32768..32767; [transactionId] is truncated to its low 8 bits.
  factory GenericLevelSetUnackMessage.set({required int level, required int transactionId}) =>
      GenericLevelSetUnackMessage._(level, transactionId);
}

/// Generic Level Status (opcode 0x8208)
class GenericLevelStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.genericLevelStatus].
  GenericLevelStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == SigMessageOpcodes.genericLevelStatus);

  /// Present level reported by the node, as a signed 16-bit value.
  ///
  /// Unset when the status was shorter than two bytes.
  late int presentLevel;

  /// Target level of a running transition, or null when the status carried none.
  int? targetLevel;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length < 2) return;
    final raw = params[0] | (params[1] << 8);
    presentLevel = raw > 0x7FFF ? raw - 0x10000 : raw;
    if (params.length >= 4) {
      final rawTarget = params[2] | (params[3] << 8);
      targetLevel = rawTarget > 0x7FFF ? rawTarget - 0x10000 : rawTarget;
    }
  }

  @override
  String toString() => 'GenericLevelStatusMessage(present: $presentLevel, target: $targetLevel)';
}

// ─── Light Lightness ──────────────────────────────────────────────────────────

/// Light Lightness Set (acknowledged, opcode 0x824C)
class LightLightnessSetMessage extends AccessMessage {
  LightLightnessSetMessage._(int lightness, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightLightnessSet;
    final lvl = lightness.clamp(0, 0xFFFF);
    parameters = [lvl & 0xFF, (lvl >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an acknowledged request that sets the lightness to [lightness].
  ///
  /// [lightness] is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightLightnessSetMessage.set({required int lightness, required int transactionId}) =>
      LightLightnessSetMessage._(lightness, transactionId);
}

/// Light Lightness Set Unacknowledged (opcode 0x824D)
class LightLightnessSetUnackMessage extends AccessMessage {
  LightLightnessSetUnackMessage._(int lightness, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightLightnessSetUnack;
    final lvl = lightness.clamp(0, 0xFFFF);
    parameters = [lvl & 0xFF, (lvl >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an unacknowledged request that sets the lightness to [lightness].
  ///
  /// [lightness] is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightLightnessSetUnackMessage.set({required int lightness, required int transactionId}) =>
      LightLightnessSetUnackMessage._(lightness, transactionId);
}

/// Light Lightness Status (opcode 0x824E)
///
/// Parameters: Present Lightness (2B), optionally Target Lightness (2B) and Remaining Time (1B)
class LightLightnessStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.lightLightnessStatus].
  LightLightnessStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == SigMessageOpcodes.lightLightnessStatus);

  /// Present lightness reported by the node.
  ///
  /// Unset when the status was shorter than two bytes.
  late int presentLightness;

  /// Target lightness of a running transition, or null when the status carried none.
  int? targetLightness;

  /// Remaining time of a running transition as the raw byte of the status, or null when the status carried none.
  int? remainingTime;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length < 2) return;
    presentLightness = params[0] | (params[1] << 8);
    if (params.length >= 5) {
      targetLightness = params[2] | (params[3] << 8);
      remainingTime = params[4];
    }
  }

  @override
  String toString() => 'LightLightnessStatusMessage(present: $presentLightness, target: $targetLightness)';
}

// ─── Light CTL ────────────────────────────────────────────────────────────────

/// Light CTL Set (acknowledged, opcode 0x825E)
///
/// Sent to the CTL Server element. Controls lightness + color temperature together.
class LightCtlSetMessage extends AccessMessage {
  LightCtlSetMessage._(int lightness, int temperatureKelvin, int deltaUv, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightCtlSet;
    final lvl = lightness.clamp(0, 0xFFFF);
    final temp = temperatureKelvin.clamp(0, 0xFFFF);
    final duv = deltaUv & 0xFFFF;
    parameters = [
      lvl & 0xFF,
      (lvl >> 8) & 0xFF,
      temp & 0xFF,
      (temp >> 8) & 0xFF,
      duv & 0xFF,
      (duv >> 8) & 0xFF,
      transactionId & 0xFF,
    ];
    build();
  }

  /// Creates an acknowledged request that sets [lightness] and [temperatureKelvin], with [deltaUv] defaulting to 0.
  ///
  /// [lightness] and [temperatureKelvin] are clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightCtlSetMessage.set({
    required int lightness,
    required int temperatureKelvin,
    int deltaUv = 0,
    required int transactionId,
  }) => LightCtlSetMessage._(lightness, temperatureKelvin, deltaUv, transactionId);
}

/// Light CTL Set Unacknowledged (opcode 0x825F)
///
/// Sent to the CTL Server element. Controls lightness + color temperature together.
class LightCtlSetUnackMessage extends AccessMessage {
  LightCtlSetUnackMessage._(int lightness, int temperatureKelvin, int deltaUv, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightCtlSetUnack;
    final lvl = lightness.clamp(0, 0xFFFF);
    final temp = temperatureKelvin.clamp(0, 0xFFFF);
    final duv = deltaUv & 0xFFFF;
    parameters = [
      lvl & 0xFF,
      (lvl >> 8) & 0xFF,
      temp & 0xFF,
      (temp >> 8) & 0xFF,
      duv & 0xFF,
      (duv >> 8) & 0xFF,
      transactionId & 0xFF,
    ];
    build();
  }

  /// Creates an unacknowledged request that sets [lightness] and [temperatureKelvin], with [deltaUv] defaulting to 0.
  ///
  /// [lightness] and [temperatureKelvin] are clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightCtlSetUnackMessage.set({
    required int lightness,
    required int temperatureKelvin,
    int deltaUv = 0,
    required int transactionId,
  }) => LightCtlSetUnackMessage._(lightness, temperatureKelvin, deltaUv, transactionId);
}

/// Light CTL Temperature Set (acknowledged, opcode 0x8264)
///
/// Sent to the CTL Temperature Server element.
class LightCtlTemperatureSetMessage extends AccessMessage {
  LightCtlTemperatureSetMessage._(int temperatureKelvin, int deltaUv, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightCtlTemperatureSet;
    final temp = temperatureKelvin.clamp(0, 0xFFFF);
    final duv = deltaUv & 0xFFFF;
    parameters = [temp & 0xFF, (temp >> 8) & 0xFF, duv & 0xFF, (duv >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an acknowledged request that sets [temperatureKelvin], with [deltaUv] defaulting to 0.
  ///
  /// [temperatureKelvin] is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightCtlTemperatureSetMessage.set({
    required int temperatureKelvin,
    int deltaUv = 0,
    required int transactionId,
  }) => LightCtlTemperatureSetMessage._(temperatureKelvin, deltaUv, transactionId);
}

/// Light CTL Temperature Set Unacknowledged (opcode 0x8265)
class LightCtlTemperatureSetUnackMessage extends AccessMessage {
  LightCtlTemperatureSetUnackMessage._(int temperatureKelvin, int deltaUv, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightCtlTemperatureSetUnack;
    final temp = temperatureKelvin.clamp(0, 0xFFFF);
    final duv = deltaUv & 0xFFFF;
    parameters = [temp & 0xFF, (temp >> 8) & 0xFF, duv & 0xFF, (duv >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an unacknowledged request that sets [temperatureKelvin], with [deltaUv] defaulting to 0.
  ///
  /// [temperatureKelvin] is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightCtlTemperatureSetUnackMessage.set({
    required int temperatureKelvin,
    int deltaUv = 0,
    required int transactionId,
  }) => LightCtlTemperatureSetUnackMessage._(temperatureKelvin, deltaUv, transactionId);
}

/// Light CTL Status (opcode 0x8260)
///
/// Parameters: Present CTL Lightness (2B), Present CTL Temperature (2B),
///             optionally Target CTL Lightness (2B), Target CTL Temperature (2B) and Remaining Time (1B)
class LightCtlStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.lightCtlStatus].
  LightCtlStatusMessage(super.receivedMessage) : assert(receivedMessage.opcode == SigMessageOpcodes.lightCtlStatus);

  /// Present CTL lightness reported by the node.
  ///
  /// Unset when the status was shorter than four bytes.
  late int presentLightness;

  /// Present CTL color temperature reported by the node.
  ///
  /// Unset when the status was shorter than four bytes.
  late int presentTemperature;

  /// Target CTL lightness of a running transition, or null when the status carried none.
  int? targetLightness;

  /// Target CTL color temperature of a running transition, or null when the status carried none.
  int? targetTemperature;

  /// Remaining time of a running transition as the raw byte of the status, or null when the status carried none.
  int? remainingTime;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length < 4) return;
    presentLightness = params[0] | (params[1] << 8);
    presentTemperature = params[2] | (params[3] << 8);
    if (params.length >= 9) {
      targetLightness = params[4] | (params[5] << 8);
      targetTemperature = params[6] | (params[7] << 8);
      remainingTime = params[8];
    }
  }

  @override
  String toString() => 'LightCtlStatusMessage(lightness: $presentLightness, temp: $presentTemperature)';
}

/// Light CTL Temperature Status (opcode 0x8266)
class LightCtlTemperatureStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.lightCtlTemperatureStatus].
  LightCtlTemperatureStatusMessage(super.receivedMessage)
    : assert(receivedMessage.opcode == SigMessageOpcodes.lightCtlTemperatureStatus);

  /// Present color temperature reported by the node.
  ///
  /// Unset when the status was shorter than four bytes.
  late int presentTemperature;

  /// Present Delta UV reported by the node, as the raw 16-bit value.
  ///
  /// Unset when the status was shorter than four bytes.
  late int presentDeltaUv;

  /// Target color temperature of a running transition, or null when the status carried none.
  int? targetTemperature;

  /// Target Delta UV of a running transition as the raw 16-bit value, or null when the status carried none.
  int? targetDeltaUv;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length < 4) return;
    presentTemperature = params[0] | (params[1] << 8);
    presentDeltaUv = params[2] | (params[3] << 8);
    if (params.length >= 9) {
      targetTemperature = params[4] | (params[5] << 8);
      targetDeltaUv = params[6] | (params[7] << 8);
    }
  }

  @override
  String toString() => 'LightCtlTemperatureStatusMessage(temp: $presentTemperature, deltaUv: $presentDeltaUv)';
}

// ─── Light HSL ────────────────────────────────────────────────────────────────

/// Light HSL Set (acknowledged, opcode 0x8276)
///
/// [lightness] 0–65535, [hue] 0–65535 (maps to 0°–360°), [saturation] 0–65535.
class LightHslSetMessage extends AccessMessage {
  LightHslSetMessage._(int lightness, int hue, int saturation, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightHslSet;
    final l = lightness.clamp(0, 0xFFFF);
    final h = hue.clamp(0, 0xFFFF);
    final s = saturation.clamp(0, 0xFFFF);
    parameters = [
      l & 0xFF,
      (l >> 8) & 0xFF,
      h & 0xFF,
      (h >> 8) & 0xFF,
      s & 0xFF,
      (s >> 8) & 0xFF,
      transactionId & 0xFF,
    ];
    build();
  }

  /// Creates an acknowledged request that sets [lightness], [hue] and [saturation].
  ///
  /// Each is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightHslSetMessage.set({
    required int lightness,
    required int hue,
    required int saturation,
    required int transactionId,
  }) => LightHslSetMessage._(lightness, hue, saturation, transactionId);
}

/// Light HSL Set Unacknowledged (opcode 0x8277)
class LightHslSetUnackMessage extends AccessMessage {
  LightHslSetUnackMessage._(int lightness, int hue, int saturation, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.lightHslSetUnack;
    final l = lightness.clamp(0, 0xFFFF);
    final h = hue.clamp(0, 0xFFFF);
    final s = saturation.clamp(0, 0xFFFF);
    parameters = [
      l & 0xFF,
      (l >> 8) & 0xFF,
      h & 0xFF,
      (h >> 8) & 0xFF,
      s & 0xFF,
      (s >> 8) & 0xFF,
      transactionId & 0xFF,
    ];
    build();
  }

  /// Creates an unacknowledged request that sets [lightness], [hue] and [saturation].
  ///
  /// Each is clamped to 0..65535; [transactionId] is truncated to its low 8 bits.
  factory LightHslSetUnackMessage.set({
    required int lightness,
    required int hue,
    required int saturation,
    required int transactionId,
  }) => LightHslSetUnackMessage._(lightness, hue, saturation, transactionId);
}

/// Light HSL Status (opcode 0x8278)
///
/// Parameters: HSL Lightness (2B), HSL Hue (2B), HSL Saturation (2B), optionally Remaining Time (1B)
class LightHslStatusMessage extends StatusMessage {
  /// Creates the status from a [receivedMessage] with opcode [SigMessageOpcodes.lightHslStatus].
  LightHslStatusMessage(super.receivedMessage) : assert(receivedMessage.opcode == SigMessageOpcodes.lightHslStatus);

  /// HSL lightness reported by the node.
  ///
  /// Unset when the status was shorter than six bytes.
  late int lightness;

  /// HSL hue reported by the node, where 0..65535 maps to 0 to 360 degrees.
  ///
  /// Unset when the status was shorter than six bytes.
  late int hue;

  /// HSL saturation reported by the node.
  ///
  /// Unset when the status was shorter than six bytes.
  late int saturation;

  /// Remaining time of a running transition as the raw byte of the status, or null when the status carried none.
  int? remainingTime;

  @override
  void parseStatusParameters() {
    final params = receivedMessage.parameters ?? const <int>[];
    if (params.length < 6) return;
    lightness = params[0] | (params[1] << 8);
    hue = params[2] | (params[3] << 8);
    saturation = params[4] | (params[5] << 8);
    if (params.length >= 7) remainingTime = params[6];
  }

  @override
  String toString() => 'LightHslStatusMessage(lightness: $lightness, hue: $hue, sat: $saturation)';
}

// ─── Scene ────────────────────────────────────────────────────────────────────

/// Scene Recall (acknowledged, opcode 0x8242)
class SceneRecallMessage extends AccessMessage {
  SceneRecallMessage._(int sceneNumber, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.sceneRecall;
    parameters = [sceneNumber & 0xFF, (sceneNumber >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an acknowledged request that recalls the scene [sceneNumber].
  ///
  /// [transactionId] is truncated to its low 8 bits.
  factory SceneRecallMessage.set({required int sceneNumber, required int transactionId}) =>
      SceneRecallMessage._(sceneNumber, transactionId);
}

/// Scene Recall Unacknowledged (opcode 0x8243)
class SceneRecallUnackMessage extends AccessMessage {
  SceneRecallUnackMessage._(int sceneNumber, int transactionId) {
    akf = 1;
    opcode = SigMessageOpcodes.sceneRecallUnack;
    parameters = [sceneNumber & 0xFF, (sceneNumber >> 8) & 0xFF, transactionId & 0xFF];
    build();
  }

  /// Creates an unacknowledged request that recalls the scene [sceneNumber].
  ///
  /// [transactionId] is truncated to its low 8 bits.
  factory SceneRecallUnackMessage.set({required int sceneNumber, required int transactionId}) =>
      SceneRecallUnackMessage._(sceneNumber, transactionId);
}
