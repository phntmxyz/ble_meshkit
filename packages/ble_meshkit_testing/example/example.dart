import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Creates the network context of a test on an in-memory storage with example keys.
///
/// The code under test gets the context instead of one that reads the preferences of the device.
MeshNetworkContext createTestNetwork() {
  final storage = MockMeshStorage()..setKeys();
  return MeshNetworkContext(storage: storage);
}

/// Installs preferences that reject writes of the IV, sequence and replay record.
///
/// The real `MeshStorage` runs on top of them, so a test sees how the persistence code handles
/// the failed write. Call `SharedPreferences.resetStatic()` afterwards, so that the next
/// `SharedPreferences.getInstance()` uses the fake.
FakePreferencesStore installFailingPreferences() {
  final preferences = FakePreferencesStore()..rejectSecurityWrite = true;
  SharedPreferencesStorePlatform.instance = preferences;
  return preferences;
}
