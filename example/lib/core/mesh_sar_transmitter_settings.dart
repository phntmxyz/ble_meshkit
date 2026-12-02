import 'package:ble_meshkit/ble_meshkit.dart';

/// Editable SAR Transmitter values; wire encoding belongs to the mesh library.
class MeshSarTransmitterSettings {
  const MeshSarTransmitterSettings({
    this.segmentIntervalStep = 5,
    this.unicastRetransmissionsCount = 7,
    this.unicastRetransmissionsWithoutProgressCount = 2,
    this.unicastRetransmissionsIntervalStep = 7,
    this.unicastRetransmissionsIntervalIncrement = 1,
    this.multicastRetransmissionsCount = 2,
    this.multicastRetransmissionsIntervalStep = 0,
  });

  final int segmentIntervalStep;
  final int unicastRetransmissionsCount;
  final int unicastRetransmissionsWithoutProgressCount;
  final int unicastRetransmissionsIntervalStep;
  final int unicastRetransmissionsIntervalIncrement;
  final int multicastRetransmissionsCount;
  final int multicastRetransmissionsIntervalStep;

  /// Validates user input before passing it to the production encoder.
  ConfigMessage build() {
    final values = <String, int>{
      'segmentIntervalStep': segmentIntervalStep,
      'unicastRetransmissionsCount': unicastRetransmissionsCount,
      'unicastRetransmissionsWithoutProgressCount': unicastRetransmissionsWithoutProgressCount,
      'unicastRetransmissionsIntervalStep': unicastRetransmissionsIntervalStep,
      'unicastRetransmissionsIntervalIncrement': unicastRetransmissionsIntervalIncrement,
      'multicastRetransmissionsCount': multicastRetransmissionsCount,
      'multicastRetransmissionsIntervalStep': multicastRetransmissionsIntervalStep,
    };
    for (final entry in values.entries) {
      if (entry.value < 0 || entry.value > 15) {
        throw ArgumentError.value(entry.value, entry.key, 'Must be between 0 and 15');
      }
    }
    return ConfigMessage.sarTransmitterSet(
      segmentIntervalStep: segmentIntervalStep,
      unicastRetransmissionsCount: unicastRetransmissionsCount,
      unicastRetransmissionsWithoutProgressCount: unicastRetransmissionsWithoutProgressCount,
      unicastRetransmissionsIntervalStep: unicastRetransmissionsIntervalStep,
      unicastRetransmissionsIntervalIncrement: unicastRetransmissionsIntervalIncrement,
      multicastRetransmissionsCount: multicastRetransmissionsCount,
      multicastRetransmissionsIntervalStep: multicastRetransmissionsIntervalStep,
    );
  }
}
