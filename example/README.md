# magic_camera example

One screen for each way to use the package: a photo from `Camera.open` (and the same photo read again with `Camera.read`), a photo cropped to a frame (`cropWindow` with `CameraCrop.window`), a code scanner with a read window, a food hint, your own model, an automatic photo, video with a sound switch, and live frames. Every state, detector issue, failure and result is written on the screen.

```bash
cd example
flutter create --platforms=android,ios,macos,web .
flutter run
```

`flutter create` adds the platform folders once; it leaves `lib/` and `pubspec.yaml` as they are. Before the first run:

- iOS and macOS: add `NSCameraUsageDescription` to `ios/Runner/Info.plist` and `macos/Runner/Info.plist`, or the system ends the app.
- macOS: add the `com.apple.security.device.camera` entitlement to `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`.
- Video with sound: add `RECORD_AUDIO` to `android/app/src/main/AndroidManifest.xml`, `NSMicrophoneUsageDescription` to both `Info.plist` files, and `com.apple.security.device.audio-input` to both entitlement files.
- Android: set `magic_camera.codes=true`, `magic_camera.labels=true` and `magic_camera.model=true` in `android/gradle.properties`, or the code scanner, the food hint and the own model say `missingLibrary`.
- Web: for the food hint and the own model run `dart run magic:dowel install`, `dart run magic:dowel plugin:install magic_camera` and `dart run magic:dowel camera:web-vision`.

## Your own model

The example ships no model. Put a classifier at `assets/model.tflite` (Android and web) and `assets/model.mlmodel` (iOS and macOS), then list the folder in `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/
```

Without the file the screen shows `modelFailed`, once the model library (Android) or the vision engine (web) is set up; without those it shows `missingLibrary`.
