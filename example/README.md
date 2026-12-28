# magic_camera example

One screen for each way to use the package: a photo from `Camera.open` (and the same photo read again with `Camera.read`), a photo cropped to a frame (`cropWindow` with `CameraCrop.window`), a code scanner with a read window, a food hint, your own model, objects with their boxes and a three minute measurement, an automatic photo, video with a sound switch, and live frames. Every state, detector issue, failure and result is written on the screen.

```bash
cd example
flutter create --platforms=android,ios,macos,web .
flutter run
```

`flutter create` adds the platform folders once; it leaves `lib/` and `pubspec.yaml` as they are. Before the first run:

- iOS and macOS: add `NSCameraUsageDescription` to `ios/Runner/Info.plist` and `macos/Runner/Info.plist`, or the system ends the app.
- macOS: add the `com.apple.security.device.camera` entitlement to `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`.
- Video with sound: add `RECORD_AUDIO` to `android/app/src/main/AndroidManifest.xml`, `NSMicrophoneUsageDescription` to both `Info.plist` files, and `com.apple.security.device.audio-input` to both entitlement files.
- Android: set `magic_camera.codes=true`, `magic_camera.labels=true` and `magic_camera.model=true` in `android/gradle.properties` (and `magic_camera.objects=true` for Objects, `magic_camera.text=true` for the text on a thing), or the code scanner, the food hint and the own model say `missingLibrary`.
- Web: for the food hint and the own model run `dart run magic:dowel install`, `dart run magic:dowel plugin:install magic_camera` and `dart run magic:dowel camera:web-vision`.

## Your own model

The example ships no model. Put a classifier at `assets/model.tflite` (Android and web) and `assets/model.mlmodel` (iOS and macOS), then list the folder in `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/
```

Without the file the screen shows `modelFailed`, once the model library (Android) or the vision engine (web) is set up; without those it shows `missingLibrary`.

## Objects and the measurement

The Objects screen draws what a detection model finds. Put the model at `assets/objects.tflite` (Android) and `assets/objects.mlpackage.tar` (iOS and macOS, `COPYFILE_DISABLE=1 tar --format ustar -cf objects.mlpackage.tar objects.mlpackage`), in the form [Detectors](../doc/basics/detectors.md#the-model-file) names, and list the folder in `pubspec.yaml` as above. Without them the screen says so.

A tap on a frame shows the thing's cut-out, the text read on it and the time each took. "Region" shows every thing in view on as few pictures as hold them.

"Measure 3 minutes" runs the model every 200 ms and the signals every 100 ms from a 640 pixel copy, then shows one JSON line and prints it after `MAGIC_CAMERA_MEASURE`. Run it in a release or profile build (`flutter run --release`), with the phone uncharged and the screen on:

| Key | Meaning |
|---|---|
| `model`, `system`, `file` | Device, system version, model file |
| `unit` | `neural`, `graphics` or `processor` |
| `tookP50`, `tookP95` | How long the model ran, ms |
| `detectionsPerSecond`, `detectionsPerSecondLastMinute` | Analysed frames of the object detector per second |
| `previewFps` | Frames the camera delivered per second |
| `lateFrames` | Share of interface frames whose build or raster took longer than the display's frame time |
| `highestHeat`, `heatSteps` | The warmest, and the second each step was first told |
| `textFirstMs`, `textTenthMs` | How long the first and the tenth text call of the screen took, ms; calls that taps did not bring are made at the end |
| `regionMs` | How long the last region took, ms |
| `batteryChange` | From 0 to 1, negative for a loss; null where the device does not tell |
