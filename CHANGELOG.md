# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

## [1.2.0] - 2026-12-30

### Added

- `Camera.prepare(detect)` loads the model of an `ObjectDetector` before the camera opens, so that the first look comes with the first picture instead of seconds later. iOS and macOS hold one model, the last. `FakeCamera.prepared` says what was asked for.
- On Apple platforms `FlowDetector` reads every second line of a 4K frame: a fifth of the time for its grey copy, with the points within a fifth of a pixel of where they were.
- `ObjectDetector(rules:)` with `ObjectRules`: rules over the boxes of one frame that take wrong finds out before tracking, by class number, size and the other boxes (never a thing, only when wide, small or large, too large, part of a thing, the same thing twice). Null by default, which changes nothing; it needs `follow`.
- The screen neither dims nor locks while a camera is live, on Android, iOS, macOS and in a browser with screen wake locks. `CameraSession(keepScreenOn: false)` and `CameraPage(keepScreenOn: false)` leave it to the device. An app that kept its screen on before the camera opened goes on doing so after it closed.
- `FlowDetector`, on Android, iOS and macOS: follows hundreds of points of the picture 30 times a second and reads how the phone turns. With one in the session `CameraTracks` keeps every frame on its own thing while the camera moves, also when a detection arrives late, and lets frames fade in and out instead of jumping. It asks for no permission, and without it nothing changes.
- `CameraTracks(shows:)` says which tracks get a frame, and `CameraTrack` tells `sightings`, `bestScore` and `isFound`, so that an app can show a thing before it is confirmed.
- `FakeCamera.seePoints`.

### Changed

- `CameraDetector` has a new kind. An app that switches over all of them needs a case for `FlowDetector`, and one that switches over `DetectorKind` for `flow`.
- The views kept of a track are the ones it can be read best in: the side of its box times the root of the detail in it, which Android, iOS and macOS now read from the box's own pixels instead of a copy of 160 pixels. A view cut by the edge of the picture counts fully, and a new one replaces another from 1.1 times as good. At most 6 whole frames are held instead of 12, and every view in a frame that goes is kept as a cut.
- Two ids of one thing are joined more often after the camera comes back: a frame in which a thing meets nothing known no longer speaks against it.
- iOS: the back camera zooms out to the ultra-wide lens. `CameraAbilities.minZoom` is 0.5 there instead of 1, as on Android, and a pinch in `CameraPage` reaches it. A session still opens at 1 with the main lens. `CameraResolution.max` without video keeps the main lens alone and `minZoom` 1, because the two lenses together do not give its largest photos.
- iOS: `CameraSignals.lensAngle` is the angle after the system has straightened the picture of a wide lens.

## [1.1.0] - 2026-12-29

### Added

- `ObjectDetector`: the app's own detection model on Android, iOS and macOS gives class, score and box of everything in each analysed frame, as `ObjectsSeen`, with how long it ran and on what. Apple runs an `.mlmodel` or a `.mlpackage.tar` with Core ML, Android a `.tflite` with LiteRT, behind the new switch `magic_camera.objects` (off by default).
- `SignalDetector`: sharpness, brightness, motion, gravity and lens angle of each analysed frame, as `SignalsRead`. It asks for no permission.
- The device's heat as `CameraState.heat` and `HeatChanged`. A warm device runs object detectors less often, without loading the model again; `CameraSession(slowWhenHot: false)` switches that off.
- `Camera.host()`: the device's model, system and battery.
- `FakeCamera.seeObjects`, `seeSignals`, `setHeat` and `setStored(objects:)`.
- `ObjectDetector(follow: true)`: every thing keeps its id while the camera moves and gets it back when it returns, as `CameraTrack` in `ObjectsSeen.tracks` and `DetectorStatus.tracks`, with `TrackConfirmed`, `TrackLeft`, `TracksJoined` and `CameraSession.joinTracks()`. Frames are linked on Android and Apple with the package's own corners and matching, without a new library; `ObjectsSeen.linked` is what that took.
- `CameraTracks`: a widget of yours on every track, moved with the picture on every shown frame.
- `CameraSession.follow(SurfaceMark)`: a marked flat surface is reported as `SurfaceSeen` or `SurfaceLost`.
- `FakeCamera.seeTracks`, `joinTracks`, `seeSurface` and `loseSurface`.
- Pictures and text of a track, also after it left the view: `CameraSession.cutOut`, `regions` (the fewest numbered pictures that show several things), `readText` and `release`. The session keeps up to 3 views of every confirmed track in at most 12 frames. Text is read with Vision on Apple and with ML Kit text recognition (Latin) on Android, behind the new switch `magic_camera.text` (off by default).
- `CameraSession(analysis: CameraAnalysis.fullHd or ultraHd)` analyses larger frames where the device can, `CameraPicture.analysisSize` says which; `CameraSession(prepareText: true)` readies the text recogniser at the start.
- `FakeCamera.setTrackPicture`, `setText`, `viewDelay`, `viewFailure` and `framesKept`.

### Changed

- `CameraDetector`, `CameraEvent`, `DetectorKind` and `CameraFailure` (`missingLibrary`) have new cases: an exhaustive `switch` over one of them needs them to compile.
- Linking a frame of a `follow: true` detector takes much less time, with 600 corners a frame instead of 1200; the ids are the same.

## [1.0.1] - 2026-12-25

### Documentation

- The Platforms page covers what the package does on each platform, and nothing else.

## [1.0.0] - 2026-12-25

### Added

- The Dart side of the camera. Requires Dart 3.13 and Flutter 3.47. tvOS, Windows and Linux answer that they are not supported.
  - `CameraSession`: opens, closes and follows the app's lifecycle, with its state in a listenable and every event on a stream. One session has the camera at a time.
  - `CodeDetector`, `LabelDetector` (with `LabelDetector.food()`), `ModelDetector` and `FrameSampler`, which change or mute while the picture runs.
  - `capture` with a crop to the view or to a `CameraWindow`, `AutoCapture`, `startRecording` and `stopRecording`, torch, zoom, exposure and focus.
  - `Camera`: `isSupported`, `cameras`, `permission`, `read` for a stored photo, and `fake` for tests.
  - `CameraView` and `CameraFrame` for an app's own screen, and `Camera.open` with `CameraPage`, a full screen camera whose every part an app can replace.
- The camera on iOS 15.0 and later and macOS 12.0 and later: live picture, photos, MP4 video with or without sound, torch, zoom, exposure and focus. Codes and labels are read with Vision, and an app's own `.mlmodel` runs with Core ML. It uses system frameworks only.
- The camera on Android (API 24 and later) with CameraX: live picture, photos, MP4 video with or without sound, torch, zoom, exposure and focus. Codes, labels and an app's own `.tflite` model run with ML Kit.
- Three switches in the app's `gradle.properties` decide which ML Kit library ships: `magic_camera.codes`, `magic_camera.labels` and `magic_camera.model`. All are off until the app turns them on, and a detector whose library was left out answers `missingLibrary`.
- The camera in a browser, in JavaScript and WebAssembly builds: preview, photos, codes, labels, the app's own model, frames, video, and `Camera.read`. Torch, zoom, exposure and focus only where the browser offers them for the camera.
  - Codes are read with the browser's `BarcodeDetector` where it knows every format asked for and says what is in the code, and otherwise with a copy of `zxing-wasm` 3.1.9 that is part of a web build only and fetched only when it is needed.
  - `dart run magic:dowel camera:web-vision` writes the vision engine (MediaPipe Tasks Vision 0.10.35) and the default model into the app's `web/magic_camera/`, each checked against a pinned SHA-256. `LabelDetector` and `ModelDetector` need it in a browser and answer `DetectorIssue.missingLibrary` without it.
- The Android manifest entries (`CAMERA`, the camera as an optional feature), merged into the app by Gradle.
- `install.yaml` for `dart run magic:dowel plugin:install magic_camera`, which lists the usage string and the macOS entitlement the app has to add.
