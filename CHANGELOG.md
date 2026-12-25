# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Added

- The Dart side of the camera. Requires Dart 3.13 and Flutter 3.47. The web, tvOS, Windows and Linux answer that they are not supported.
  - `CameraSession`: opens, closes and follows the app's lifecycle, with its state in a listenable and every event on a stream. One session has the camera at a time.
  - `CodeDetector`, `LabelDetector` (with `LabelDetector.food()`), `ModelDetector` and `FrameSampler`, which change or mute while the picture runs.
  - `capture` with a crop to the view or to a `CameraWindow`, `AutoCapture`, `startRecording` and `stopRecording`, torch, zoom, exposure and focus.
  - `Camera`: `isSupported`, `cameras`, `permission`, `read` for a stored photo, and `fake` for tests.
  - `CameraView` and `CameraFrame` for an app's own screen, and `Camera.open` with `CameraPage`, a full screen camera whose every part an app can replace.
- The camera on iOS 15.0 and later and macOS 12.0 and later: live picture, photos, MP4 video with or without sound, torch, zoom, exposure and focus. Codes and labels are read with Vision, and an app's own `.mlmodel` runs with Core ML. It uses system frameworks only.
- The camera on Android (API 24 and later) with CameraX: live picture, photos, MP4 video with or without sound, torch, zoom, exposure and focus. Codes, labels and an app's own `.tflite` model run with ML Kit.
- Three switches in the app's `gradle.properties` decide which ML Kit library ships: `magic_camera.codes` (on by default), `magic_camera.labels` and `magic_camera.model` (off by default). A detector whose library was left out answers `missingLibrary`.
- The Android manifest entries (`CAMERA`, the camera as an optional feature), merged into the app by Gradle.
- `install.yaml` for `dart run magic:dowel plugin:install magic_camera`, which lists the usage string and the macOS entitlement the app has to add.
