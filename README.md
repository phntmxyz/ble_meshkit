# ble_meshkit

A Dart implementation of the Bluetooth Mesh protocol, split into packages that share one workspace.

| Package | Purpose |
|---|---|
| [`ble_meshkit`](packages/ble_meshkit/README.md) | Protocol stack, storage and network management. Bytes enter and leave through callbacks, so it works with any BLE library and depends on none. |
| [`ble_meshkit_blue_max`](packages/ble_meshkit_blue_max/README.md) | GATT bearers built on `flutter_blue_max`. They implement the callbacks of `ble_meshkit`. |
| [`ble_meshkit_testing`](packages/ble_meshkit_testing/README.md) | Test doubles: `MockMeshStorage` and `FakePreferencesStore`. |
| [`example`](example/README.md) | BLE Mesh Kit app, a standalone app that provisions and controls standard mesh nodes over PB-GATT and Mesh Proxy GATT. |
| [`example_min`](example_min/README.md) | Compile check of `ble_meshkit` and `ble_meshkit_blue_max` on the minimum supported Dart and Flutter version. No features and no tests. |

Another BLE library gets a package of its own next to `ble_meshkit_blue_max`.

## Status

The [feature checklist](packages/ble_meshkit/doc/feature_checklist.md) tracks how much of the [Bluetooth Mesh Protocol Specification 1.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html) is implemented.
It lists every feature per specification chapter and shows the progress per chapter and overall.
The [documentation index](packages/ble_meshkit/doc/README.md) lists the design documents.

## Layout

```text
ble_meshkit/
  pubspec.yaml            # workspace root
  packages/
    ble_meshkit/
    ble_meshkit_blue_max/
    ble_meshkit_testing/
  example/                # BLE Mesh Kit app, built with Flutter stable
  example_min/            # compile check on the minimum version, not part of the workspace
  .github/workflows/      # CI and publishing
```

The packages are members of a [Dart workspace](https://dart.dev/tools/pub/workspaces) and are resolved together.
Run `puro flutter pub get` in this directory or in any member.
`ble_meshkit` and `ble_meshkit_blue_max` have `ble_meshkit_testing` as a dev dependency, which is allowed because they resolve in the same workspace.

The packages depend on each other through version constraints, which the workspace resolves to its members.
Packages outside the workspace use the members through path dependencies on `packages/<name>` until they are published.

Each package has its own `analysis_options.yaml` with the `package` profile of [`lint`](https://pub.dev/packages/lint) and `public_member_api_docs`, so every public member needs a doc comment.
The `example` uses the `casual` profile.

`example_min` is not a workspace member, because the workspace needs a newer Flutter than the minimum version.

The directory is self-contained and can move into a repository of its own.

## Supported versions

| | Version |
|---|---|
| Dart | `^3.9.0` |
| Flutter | `>=3.35.0` |

The `ble_meshkit`, `ble_meshkit_blue_max` and `ble_meshkit_testing` packages compile and pass their tests on these minimum versions.
The workspace itself needs Flutter stable, because the `example` does and `lint` needs Dart 3.13 or newer.
Keep the minimum in the `pubspec.yaml` files, in `example_min/pubspec.yaml` and in the `min-version` job of `.github/workflows/ci.yaml` in sync.

## CI

Every push and pull request runs `dart format`, `flutter analyze` and the tests on Flutter stable.
It also builds `example_min` for Android, macOS and iOS with Flutter 3.35.0.

## Releasing

Each package is released on its own, with a tag named `<package>-v<version>`.
The tag starts `.github/workflows/publish.yaml`, which runs the checks of the CI and publishes the package to pub.dev.

| Tag | Publishes | Builds the example app |
|---|---|---|
| `ble_meshkit-v0.1.1` | `ble_meshkit` 0.1.1 | Yes |
| `ble_meshkit_blue_max-v0.1.1` | `ble_meshkit_blue_max` 0.1.1 | No |
| `ble_meshkit_testing-v0.1.1` | `ble_meshkit_testing` 0.1.1 | No |

To release a package:

1. Set the new `version` in the `pubspec.yaml` of the package.
2. Add a section for the version with the release date to its `CHANGELOG.md`.
3. If the release needs a newer version of another package of this repository, raise that constraint in the `pubspec.yaml`.
4. Merge these changes to `main` and wait for the CI.
5. Tag the commit on `main` and push the tag:

   ```bash
   git tag ble_meshkit-v0.1.1
   git push origin ble_meshkit-v0.1.1
   ```

The workflow fails before publishing when the version in the tag and the one in the `pubspec.yaml` differ.
A published version cannot be replaced, a mistake needs a new version.

Release the packages in the order of their dependencies: `ble_meshkit` first, then `ble_meshkit_testing` and `ble_meshkit_blue_max`.
Wait until a package is on pub.dev before tagging one that requires its new version.

A tag of `ble_meshkit` also builds the `example` as an Android APK and a macOS app and attaches both to a GitHub release.
The APK is signed with the debug key and the macOS app is not signed or notarized.
There is no iOS build, because it needs signing.
The build runs after the publishing, also when the publishing failed.

### First release of a package

pub.dev accepts an upload from GitHub Actions only for a package that already exists.
The first version is therefore published by hand:

1. Run `puro flutter pub publish` in the directory of the package.
2. Open the admin page of the package on pub.dev and enable the automated publishing from GitHub Actions.
3. Enter the repository `phntmxyz/ble_meshkit` and the tag pattern `<package>-v{{version}}`, for example `ble_meshkit-v{{version}}`.

A tag for a version that was published by hand fails in the publishing step, because the version exists.
For `ble_meshkit` it still builds the example app.

## License

Licensed under the Apache License 2.0. See [LICENSE](LICENSE) for details.
