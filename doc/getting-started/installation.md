# Installation

Add `magic_camera` to a Flutter app, write the camera usage string of iOS and macOS and add the macOS entitlement.

- [Install](#install)
- [Requirements](#requirements)
- [iOS](#ios)
- [macOS](#macos)
- [Android](#android)

<a name="install"></a>
## Install

```bash
flutter pub add magic_camera
```

The package has no camera API yet. In a Magic app you can also run the installer, which registers the package with dowel and prints the steps below:

```bash
dart run magic:dowel plugin:install magic_camera
```

<a name="requirements"></a>
## Requirements

| Requirement | Value |
|:------------|:------|
| Dart | `>=3.13.0` |
| Flutter | `>=3.47.0` |
| CocoaPods | Works for this package, but `magic` brings `app_settings`, which has no podspec from 8.0.0 on. An app that builds with a `Podfile` adds `app_settings: ^7.0.0` to its own dependencies. Swift Package Manager needs nothing |
| Android | 7.0 (API 24) and later |
| iOS | 15.0 and later |
| macOS | 12.0 and later |
| Dependencies | `magic` and `dowel`, pulled in automatically. `magic` brings its own dependencies, such as `go_router`, `dio` and `flutter_secure_storage`, and their versions must fit the app's |

<a name="ios"></a>
## iOS

Say in `ios/Runner/Info.plist` why the app uses the camera, in the app's own words:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

The system shows the text in its permission prompt, and ends an app that asks without it. The installer does not write it, because the words are the app's. An app in more than one language translates them in `InfoPlist.strings`.

<a name="macos"></a>
## macOS

Add the same usage string to `macos/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

A sandboxed app, as `flutter create` makes it, also needs the camera entitlement, in both `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.device.camera</key>
<true/>
```

<a name="android"></a>
## Android

Nothing to do. The package's own `AndroidManifest.xml` carries these entries, and Gradle merges them into the app:

| Entry | Why |
|:------|:----|
| `android.permission.CAMERA` | The camera. |
| `android.hardware.camera.any`, not required | Asking for the permission does not by itself require that feature of the device. |

The package declares no `RECORD_AUDIO`. An app that records sound adds its own audio permissions and entitlement, which the installer's message lists.
