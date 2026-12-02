# ble_meshkit_testing

Test doubles for code built on [`ble_meshkit`](../ble_meshkit/README.md).

## MockMeshStorage

`MockMeshStorage` is an in-memory `MeshStorage`.
It acknowledges writes without applying replay policy, so replay handling has to be tested against the real `MeshStorage`.
`setKeys()` seeds an example AppKey and NetworkKey.

```dart
import 'package:ble_meshkit_testing/ble_meshkit_testing.dart';

final storage = MockMeshStorage()..setKeys();
```

`clear()` and `removeDevice()` still run the real `MeshStorage` logic, so address reservations behave as in production.
That logic uses `SharedPreferences`, so a test that calls them needs a binding and mock values:

```dart
TestWidgetsFlutterBinding.ensureInitialized();
SharedPreferences.setMockInitialValues({});
```

## FakePreferencesStore

`FakePreferencesStore` is an in-memory `shared_preferences` store whose writes and removals a test can fail, count or hold back.
It sits below the real `MeshStorage`, so the persistence code under test runs unchanged.

```dart
final platform = FakePreferencesStore();
SharedPreferencesStorePlatform.instance = platform;
SharedPreferences.resetStatic();

platform.rejectSecurityWrite = true;
```

## Installation

The package needs Dart `^3.9.0` and Flutter `>=3.35.0`.

```yaml
dev_dependencies:
  ble_meshkit_testing: ^0.1.0
```

## License

Licensed under the Apache License 2.0. See [LICENSE](LICENSE) for details.
