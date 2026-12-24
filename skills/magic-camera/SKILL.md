---
name: magic-camera
description: "Add the magic_camera plugin to a Flutter app on Android, iOS and macOS and set up its camera permission; it has no camera API yet."
version: 1.0.0
when_to_use: "Use when an app adds or imports package:magic_camera, or needs its camera usage string or entitlement."
---

# magic_camera

A camera plugin for Flutter apps on Android, iOS and macOS. This version registers the native plugin and declares the camera permission. It has no camera API yet: the library exports nothing.

This skill covers `magic_camera` only. The Magic framework is the `magic-framework` skill.

## Install

```bash
flutter pub add magic_camera
```

Requires Dart >=3.13, Flutter >=3.47, Android API 24, iOS 15.0 and macOS 12.0. There is no provider and no config.

1. iOS: add `NSCameraUsageDescription` to `ios/Runner/Info.plist`, in the app's own words.
2. macOS: add it to `macos/Runner/Info.plist`, and `com.apple.security.device.camera` to both `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`.
3. Leave the Android manifest alone for the camera. The package brings `CAMERA`.

## Rules

1. Do not call or invent a camera API. None exists in this version, so tell the user instead of writing code against a guess.
2. Add the usage string before the app asks for the camera. The system ends an app that asks without it.
3. Do not add `RECORD_AUDIO` or an audio entitlement for this package: it records no sound. Only an app that records sound adds them.

## Testing

The package has nothing to fake yet. `flutter build apk --debug` and `flutter build macos --debug` show that the plugin links into the app.
