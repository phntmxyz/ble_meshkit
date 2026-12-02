import 'package:ble_meshkit/src/storage/mesh_storage.dart';

/// Hooks through which the `UpperTransportLayer` reads storage and reserves sequence numbers.
abstract interface class UpperTransportLayerCallback {
  /// Gets the mesh storage instance
  MeshStorage getStorage();

  /// Gets the sequence number
  Future<List<int>> getSequenceNumber(int unicastAddress);
}

/// An [UpperTransportLayerCallback] that forwards both hooks to the functions it is created with.
class UpperTransportLayerDelegator implements UpperTransportLayerCallback {
  /// Creates the delegator from [getStorage] and [getSequenceNumber].
  UpperTransportLayerDelegator({
    required MeshStorage Function() getStorage,
    required Future<List<int>> Function(int unicastAddress) getSequenceNumber,
  }) : _getStorage = getStorage,
       _getSequenceNumber = getSequenceNumber;

  final MeshStorage Function() _getStorage;
  final Future<List<int>> Function(int unicastAddress) _getSequenceNumber;

  @override
  MeshStorage getStorage() {
    return _getStorage();
  }

  @override
  Future<List<int>> getSequenceNumber(int unicastAddress) async {
    return await _getSequenceNumber(unicastAddress);
  }
}
