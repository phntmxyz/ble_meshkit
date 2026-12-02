import 'package:flutter_blue_max/flutter_blue_max.dart';
import 'package:flutter_test/flutter_test.dart';

/// A discovered GATT service holding the given characteristics.
class FakeGattService extends Fake implements BluetoothService {
  FakeGattService(this.uuid, this.characteristics);

  @override
  final Guid uuid;

  @override
  final List<BluetoothCharacteristic> characteristics;
}
