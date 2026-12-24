<p align="center">
  <img src="https://raw.githubusercontent.com/anilcancakir/magic_camera/master/.github/logo.png" width="120" alt="Magic Camera logo" />
</p>

<h1 align="center">Magic Camera</h1>

<p align="center">
  <strong>A camera plugin for Flutter apps on Android, iOS and macOS.</strong><br/>
  This version registers the native plugin and declares the camera permission. It has no camera API yet.
</p>

<p align="center">
  <a href="https://pub.dev/packages/magic_camera"><img src="https://img.shields.io/pub/v/magic_camera.svg" alt="pub package"></a>
  <a href="https://github.com/anilcancakir/magic_camera/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/anilcancakir/magic_camera/ci.yml?branch=master&label=CI" alt="CI"></a>
  <a href="https://codecov.io/gh/anilcancakir/magic_camera"><img src="https://codecov.io/gh/anilcancakir/magic_camera/graph/badge.svg" alt="codecov"></a>
  <a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a>
  <a href="https://pub.dev/packages/magic_camera/score"><img src="https://img.shields.io/pub/points/magic_camera" alt="pub points"></a>
</p>

<p align="center">
  <a href="https://anilcancakir.com/magic/docs/camera">Documentation</a> ·
  <a href="https://pub.dev/packages/magic_camera">pub.dev</a> ·
  <a href="https://github.com/anilcancakir/magic_camera/issues">Issues</a>
</p>

## At a glance

| Fact | Value |
|---|---|
| Package | [`magic_camera`](https://pub.dev/packages/magic_camera) |
| Install | `flutter pub add magic_camera`, then the usage string on iOS and macOS |
| Import | `package:magic_camera/magic_camera.dart` |
| Entry points | None yet: the library exports nothing |
| Platforms | Android 7.0 (API 24) and later, iOS 15.0 and later, macOS 12.0 and later |
| Requires | Dart >=3.13, Flutter >=3.47 |
| Dependencies | `magic`, `dowel` (runs the installer) |
| License | MIT |

## Install

```bash
flutter pub add magic_camera
```

On iOS and macOS, say in `ios/Runner/Info.plist` and `macos/Runner/Info.plist` why the app uses the camera. The system shows the text when it asks, and ends an app that asks without it:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

A sandboxed macOS app also needs the camera entitlement, in both `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.device.camera</key>
<true/>
```

Android needs nothing for the camera: the `CAMERA` permission is in the package's own manifest, which Gradle merges into the app. In a Magic app, `dart run magic:dowel plugin:install magic_camera` prints these steps. The package declares no `RECORD_AUDIO`: an app that records sound adds its own audio permissions, which the installer's message lists.

## For AI coding agents

Rules for an agent working with this package.

| Do | Because |
|----|---------|
| Do not call or invent a camera API | The library exports nothing yet. |
| Add `NSCameraUsageDescription` on iOS and macOS, and the camera entitlement on macOS, before the app asks for the camera | The system ends an app that asks without the string, and the sandbox keeps the camera from an app without the entitlement. |
| Leave the Android manifest alone for the camera | The package's manifest already declares `CAMERA`. |

## Dependencies

`magic`, the base of the ecosystem, which nothing here imports yet. `dowel`, to run the installer through `dart run magic:dowel`.

## Links

- [Documentation](https://anilcancakir.com/magic/docs/camera/getting-started/installation): installation
- [API reference](https://pub.dev/documentation/magic_camera/latest/)
- [llms.txt](llms.txt) and the [agent skill](skills/magic-camera/SKILL.md) for AI coding agents: `npx skills add anilcancakir/magic_camera`
- [Changelog](CHANGELOG.md)
- [Report an issue](https://github.com/anilcancakir/magic_camera/issues)
- [Security policy](SECURITY.md)

## License

MIT, see [LICENSE](LICENSE). Built by [Anılcan Çakır](https://anilcancakir.com).
