import 'package:ble_meshkit/src/messages/message.dart';

/// Hooks through which the `LowerTransportLayer` reaches the rest of the transport.
abstract interface class LowerTransportLayerCallback {
  /// Sends the Segment Acknowledgment [controlMessage] for a segmented message that is being received.
  ///
  /// Called by the lower transport layer whenever it has to acknowledge segments.
  Future<void> sendSegmentAcknowledgementMessage(ControlMessage controlMessage);

  /// Called when the SAR discard timer of a segmented message from [src] expires before all segments arrived.
  ///
  /// [segO] is the number of the next segment the layer expected.
  void onIncompleteTimerExpired(List<int> src, int segO);
}

/// A [LowerTransportLayerCallback] that forwards both hooks to the functions it is created with.
class LowerTransportLayerDelegator implements LowerTransportLayerCallback {
  /// Creates the delegator from [sendSegmentAcknowledgementMessage] and [onIncompleteTimerExpired].
  LowerTransportLayerDelegator({
    required Future<void> Function(ControlMessage controlMessage) sendSegmentAcknowledgementMessage,
    required void Function(List<int> src, int segO) onIncompleteTimerExpired,
  }) : _sendSegmentAcknowledgementMessage = sendSegmentAcknowledgementMessage,
       _onIncompleteTimerExpired = onIncompleteTimerExpired;

  final Future<void> Function(ControlMessage controlMessage) _sendSegmentAcknowledgementMessage;
  final void Function(List<int> src, int segO) _onIncompleteTimerExpired;

  @override
  Future<void> sendSegmentAcknowledgementMessage(ControlMessage controlMessage) {
    return _sendSegmentAcknowledgementMessage(controlMessage);
  }

  @override
  void onIncompleteTimerExpired(List<int> src, int segO) {
    _onIncompleteTimerExpired(src, segO);
  }
}
