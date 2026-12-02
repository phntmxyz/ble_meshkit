# ble_meshkit_example_min

Compile check of `ble_meshkit` and `ble_meshkit_blue_max` on the minimum supported Dart and Flutter version.

It has no features and no tests.
It is not part of the workspace, because the workspace needs a newer Flutter than the minimum.
The constraints in `pubspec.yaml` must match the minimum of `packages/ble_meshkit` and `packages/ble_meshkit_blue_max`.

Build it with the minimum version:

```bash
puro create 3.35.0 3.35.0
cd example_min
puro -e 3.35.0 flutter pub get
puro -e 3.35.0 flutter analyze
puro -e 3.35.0 flutter build apk --debug
```
