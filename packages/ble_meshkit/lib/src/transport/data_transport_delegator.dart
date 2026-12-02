import 'package:ble_meshkit/src/logger.dart';
import 'package:ble_meshkit/src/provisioning/sar_helper.dart';
import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:chirp/chirp.dart';

/// Adapts the mesh transport layer to a bearer, which defines how PDUs are framed on the wire.
abstract class DataTransportDelegator {
  /// Writes one already segmented PDU to the bearer.
  ///
  /// The mesh transport layer calls it once per PDU that [processDataToSend] returned, in order.
  abstract final Future<void> Function(List<int> data) sendData;

  /// Called when reassembly of a segmented message from `src` timed out, `segO` is the next segment that was expected.
  ///
  /// The mesh transport layer calls it after it logged the timeout.
  abstract final void Function(List<int> src, int segO) onIncompleteTimerExpired;

  /// This function gets called by the mesh transport layer when data needs to be sent
  Future<List<List<int>>> processDataToSend({required int pduType, required List<int> data});

  /// This function gets called by the mesh transport layer when data is received
  /// [data] is usually a single network PDU
  Future<List<int>?> processReceivedData(List<int> data);
}

/// A [DataTransportDelegator] that does no segmentation.
///
/// Every PDU is sent as one write, prefixed with a header byte that holds the PDU type.
class NoOpTransportDelegator implements DataTransportDelegator {
  /// Creates the delegator with the [sendData] and [onIncompleteTimerExpired] functions of the bearer.
  NoOpTransportDelegator({required this.sendData, required this.onIncompleteTimerExpired});

  @override
  final Future<void> Function(List<int> data) sendData;

  @override
  final void Function(List<int> src, int segO) onIncompleteTimerExpired;

  @override
  Future<List<List<int>>> processDataToSend({required int pduType, required List<int> data}) => Future.value([
    [SarValue.complete | pduType, ...data],
  ]);

  @override
  Future<List<int>?> processReceivedData(List<int> data) {
    if (data.isEmpty) return Future.value();
    // Extract PDU type from SAR header (first byte)
    final firstByte = data[0];
    final pduType = firstByte & 0x3F; // Lower 6 bits
    final payload = data.length > 1 ? data.sublist(1) : <int>[];
    // Return in format [pduType, ...payload]
    return Future.value([pduType, ...payload]);
  }
}

/// A [DataTransportDelegator] for a proxy bearer that segments and reassembles PDUs with the proxy protocol SAR.
///
/// The first byte of every segment holds the SAR bits and the PDU type, see [SARHelper].
class SarTransportDelegator implements DataTransportDelegator {
  /// Creates the delegator with the [sendData] and [onIncompleteTimerExpired] functions of the bearer.
  ///
  /// [mtu] is the payload size in bytes of one write, which is the ATT_MTU minus the 3 bytes of the ATT header. It
  /// defaults to [SARHelper.defaultMtu].
  SarTransportDelegator({
    required this.sendData,
    required this.onIncompleteTimerExpired,
    int mtu = SARHelper.defaultMtu,
  }) : _mtu = mtu;
  final _logger = meshLogger.child(name: 'SarTransport');

  final int _mtu;
  late final _sarHelper = SARHelper()..mtu = _mtu;

  @override
  final Future<void> Function(List<int> data) sendData;

  @override
  final void Function(List<int> src, int segO) onIncompleteTimerExpired;

  @override
  Future<List<List<int>>> processDataToSend({required int pduType, required List<int> data}) async {
    // Segment the network PDU if needed using SAR
    return _sarHelper.segmentPdu(pduType, data);
  }

  @override
  Future<List<int>?> processReceivedData(List<int> data) async {
    _logger.rx('Received data: ${data.toByteString()}', level: ChirpLogLevel.trace);

    if (data.isEmpty) return null;
    // First byte contains SAR|Type
    final firstByte = data[0];
    final type = firstByte & 0x3F;

    // Reassemble using the type as PDU ID; returns payload without SAR header
    final reassembledData = _sarHelper.processPduSegment(type, data);

    if (reassembledData == null) {
      _logger.rx('Waiting for more SAR segments', level: ChirpLogLevel.trace);
      return null;
    }
    _logger.rx(
      'Reassembled data (type=0x${type.toByteString()}): ${reassembledData.toByteString()}',
      level: ChirpLogLevel.trace,
    );

    // Return Proxy PDU with single-byte header: [type, payload]
    return [type, ...reassembledData];
  }
}
