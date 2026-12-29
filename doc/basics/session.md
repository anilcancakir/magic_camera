# Session

One `CameraSession` is one use of the camera: open it, read its state, drive the controls, take photos and record video.

- [Basic Usage](#basic-usage)
- [Quick Reference](#quick-reference)
- [Opening](#opening)
- [State and Events](#state-and-events)
- [Lifecycle](#lifecycle)
- [Controls](#controls)
- [Photos](#photos)
- [Video](#video)
- [Permissions](#permissions)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="basic-usage"></a>
## Basic Usage

```dart
import 'package:flutter/foundation.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> onePhoto() async {
  final CameraSession session = CameraSession();
  await session.start();

  if (session.state.value.isLive) {
    final photo = await session.capture();
    debugPrint('${photo.name}: ${photo.size} bytes');
  }

  await session.dispose();
}
```

A session shows nothing by itself: put a `CameraView` over it, see [Screen](screen.md). There is one native camera. A session that starts puts the one before it in `CameraInterrupted(replaced)`, and that one can `start` again.

<a name="quick-reference"></a>
## Quick Reference

| Member | Returns | Meaning |
|:-------|:--------|:--------|
| `CameraSession({detect, lens, cameraId, resolution, video, audio, autoCapture, cropWindow, followLifecycle, slowWhenHot, analysis, prepareText, keepScreenOn})` | `CameraSession` | Nothing opens yet. |
| `start()`, `stop()`, `dispose()` | `Future<void>` | Opens, closes, closes for good. |
| `state` | `ValueListenable<CameraState>` | How it stands now. |
| `events` | `Stream<CameraEvent>` | Everything that happens, repeats included. |
| `switchCamera()`, `switchTo({lens, cameraId})` | `Future<void>` | Another camera. |
| `setTorch`, `setZoom`, `setExposure`, `focusOn`, `lockFocus` | `Future<void>` | The controls. |
| `capture({crop, maxSide, quality, flash, mirror})` | `Future<MagicFile>` | A JPEG. |
| `startRecording({maxDuration, audio})`, `stopRecording()` | `Future<void>`, `Future<MagicFile>` | A video. |
| `setDetectors`, `mute` | `Future<void>` | See [Detectors](detectors.md). |
| `cutOut`, `regions`, `readText`, `release` | | Of a track, see [Pictures and Text](detectors.md#pictures-and-text). |
| `Camera.isSupported`, `Camera.cameras()`, `Camera.permission(...)`, `Camera.read(...)`, `Camera.open(...)` | | The facade. |

Defaults: `lens` is `CameraLens.back`, `resolution` is `CameraResolution.high`, `video` and `audio` are false, `followLifecycle` and `keepScreenOn` are true. `cameraId` wins over `lens`; a device without that side uses the camera it has.

While the camera is live the screen neither dims nor locks, because a person who films or looks for a code does not touch it. It goes back to normal when the session stops or is interrupted. Pass `keepScreenOn: false` to leave it to the device.

- iOS has one switch for the whole app, `isIdleTimerDisabled`. An app that turns it while the camera is live decides for the camera as well.
- A browser may refuse, as on a low battery or before the person touched the page. The session asks again at the next touch and when a hidden page returns. A browser without screen wake locks dims as always.

<a name="opening"></a>
## Opening

`Camera.isSupported` is synchronous and asks nothing: true on Android, iOS, macOS and a secure web page, false elsewhere. `Camera.cameras()` lists `CameraDevice(id, name, lens)` with `lens` one of `front`, `back` or `external`, without asking for a permission.

`start` asks for the camera permission if it was not asked, and completes once the picture is live or once it is clear that it will not be. It throws nothing for a refusal or a missing camera: the phase says why. It throws a `StateError` on a disposed session.

```dart
import 'package:magic_camera/magic_camera.dart';

String explain(CameraSession session) => switch (session.state.value.phase) {
  CameraIdle() => 'Stopped',
  CameraOpening() => 'Opening',
  CameraLive() => 'Live',
  CameraInterrupted(:final CameraInterruption reason) => 'Interrupted: ${reason.name}',
  CameraDenied() => 'Allow the camera in the settings',
  CameraUnavailable(:final CameraUnavailability reason) => 'No camera: ${reason.name}',
};
```

| Phase | When |
|:------|:-----|
| `CameraIdle` | Not started, or stopped by the app |
| `CameraOpening` | Asking for the permission, or waiting for the first frame |
| `CameraLive` | The picture runs |
| `CameraInterrupted(reason)` | Taken away: `replaced`, `inUse`, `background`, `multitasking`, `disconnected` or `failed`. `start` tries again |
| `CameraDenied` | The camera was refused. The person changes it in the settings, unless Android asks once more. See [Lifecycle](#lifecycle) |
| `CameraUnavailable(reason, message)` | `unsupportedPlatform`, `noCamera`, `microphoneDenied` (a session with `audio: true`, on iOS, macOS and the web) or `failed`. `message` is for a log |

<a name="state-and-events"></a>
## State and Events

`state.value` holds `phase`, `picture` (size, camera, lens, abilities, only while live), `controls`, `recording`, `isCapturing`, `isLive`, `abilities` and `of(detector)`. The listenable swallows a value it already holds, so anything that must be heard each time arrives on `events` too:

| Event | When |
|:------|:-----|
| `PhaseChanged(phase)` | The phase changed |
| `CameraResumable()` | What took the camera away is gone |
| `CodeEntered`, `CodeLeft`, `LabelAppeared`, `LabelLeft`, `ObjectsSeen`, `SignalsRead`, `FrameSampled`, `DetectorIssueChanged` | From the [detectors](detectors.md) |
| `TrackConfirmed`, `TrackLeft`, `TracksJoined` | From an `ObjectDetector` that follows, see [Tracks](detectors.md#tracks) |
| `SurfaceSeen`, `SurfaceLost` | A marked surface, see [Surfaces](detectors.md#surfaces) |
| `HeatChanged(heat)` | The device is warmer or cooler, see [Heat](detectors.md#heat) |
| `AutoCaptured(file)`, `AutoCaptureFailed(error)` | The automatic photo |
| `RecordingStarted`, `RecordingFinished(file)`, `RecordingInterrupted(file)` | A video. The file of an interrupted one is null when nothing playable was left |

`events` is a broadcast stream and ends with `dispose`. Listen before `start` so that nothing is missed.

<a name="lifecycle"></a>
## Lifecycle

With `followLifecycle` (the default) the camera closes while the app is not on screen and opens again when it returns, and after an interruption that is over. A refused session opens by itself when the person comes back from the settings with the camera allowed. `start` while the app is away leaves the session in `CameraInterrupted(background)`. A session replaced by another one does not reopen by itself. An app that only shows a system prompt is still on screen.

When `start` itself finds the camera in use, the session is in `CameraInterrupted(inUse)` and nothing tells when the camera is free: call `start` again. With `followLifecycle`, coming back to the app does so too.

`dispose` releases the camera, and an unfinished recording is deleted. `stop` keeps the session and finishes a recording.

<a name="controls"></a>
## Controls

Each control needs a live picture (else `StateError`) and a camera that has it (else `CameraException(CameraFailure.unsupported)`). Ask `state.value.abilities` first: `torch`, `flash`, `zoom` with `minZoom` and `maxZoom`, `exposure` with `minExposure` and `maxExposure` in EV, `focusPoint`, `focusLock`, `video` and `cameraSwitch`. `cameraSwitch` turns true shortly after the picture is live, once the cameras are listed.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> adjust(CameraSession session, Offset tapped) async {
  final CameraAbilities abilities = session.state.value.abilities;

  if (abilities.torch) await session.setTorch(true);
  if (abilities.zoom) await session.setZoom(2);
  if (abilities.exposure) await session.setExposure(0.5);
  if (abilities.focusPoint) await session.focusOn(tapped);
  if (abilities.focusLock) await session.lockFocus(true);
}
```

`setZoom` and `setExposure` cut the value to the camera's range. A zoom of 1 is the main lens; under 1, down to `minZoom`, is the ultra-wide one where the phone has it, which shows more and everything in it smaller. `focusOn` takes a point of the view in logical pixels and needs a `CameraView`. `switchCamera` picks the other side, or the next camera where there is none, and throws a `StateError` during a recording.

<a name="photos"></a>
## Photos

```dart
import 'package:flutter/foundation.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> photograph(CameraSession session) async {
  try {
    final photo = await session.capture(
      crop: CameraCrop.preview,
      maxSide: 2048,
      quality: 85,
      flash: CameraFlash.auto,
    );
    debugPrint(photo.name);
  } on CameraException catch (error) {
    debugPrint(error.failure.name);
  }
}
```

The file is an upright JPEG in the app's cache directory, `quality` 90 by default, as the world is: not mirrored as a front preview is, unless `mirror: true`. `maxSide` is the longest side after the crop. Keep what you need; the cache directory is not permanent storage.

| `CameraCrop` | Keeps |
|:-------------|:------|
| `none` (default) | The whole picture, also what the view cuts off |
| `preview` | Exactly what the view shows. Needs a `CameraView` |
| `window` | The session's `cropWindow`, see [Screen](screen.md#windows) |

`capture` throws a `StateError` without a live picture or while another photo is taken, and a `CameraException` when the camera fails, closes meanwhile (`interrupted`) or the crop has no place (`failed`). It never waits for a detector. The sizes a `resolution` asks for are in [Platforms](../guides/platforms.md#sizes).

<a name="video"></a>
## Video

Make the session with `video: true`, then record. The video is the whole picture, never cropped to a window. It is an MP4 with H.264 on Android, iOS and macOS, and on the web what the browser records (MP4 or WebM).

```dart
import 'package:flutter/foundation.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> record(CameraSession session) async {
  final CameraPermission microphone = await Camera.permission(
    kind: CameraPermissionKind.microphone,
    ask: true,
  );

  await session.startRecording(
    audio: microphone == CameraPermission.granted,
    maxDuration: const Duration(seconds: 30),
  );
}

Future<void> finish(CameraSession session) async {
  final video = await session.stopRecording();
  debugPrint(video.name);
}
```

- `audio` is the session's `audio` (false) unless given. Asked for without the permission, `startRecording` throws `CameraFailure.microphoneDenied` and nothing starts.
- On Android `startRecording` does not ask for the microphone: call `Camera.permission(kind: CameraPermissionKind.microphone, ask: true)` first, as above. A session with `audio: true` asks for the microphone at `start` on iOS, macOS and the web, not on Android.
- `maxDuration` ends the recording as `stopRecording` would, with `RecordingFinished`.
- `state.value.recording` holds `elapsed`, in steps of 200 ms, and `maxDuration`.
- A call, the background, a disconnect or another session ends the recording: `RecordingInterrupted(file)` brings the file when it plays.
- `startRecording` throws a `StateError` during another recording or on a session without `video: true`.

<a name="permissions"></a>
## Permissions

```dart
import 'package:magic_camera/magic_camera.dart';

Future<bool> cameraReady() async {
  final CameraPermission now = await Camera.permission();

  return now == CameraPermission.granted ||
      await Camera.permission(ask: true) == CameraPermission.granted;
}
```

`Camera.permission` answers `granted`, `denied` or `undetermined`, and asks only with `ask: true`. A session asks for the camera itself, so call this only to explain the prompt first. On Android a permission that was never asked reads `undetermined`.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:--------|:----|
| Forgetting `dispose` | The camera stays open until another session takes it |
| Catching an exception around `start` for a refusal | Read the phase: `CameraDenied` or `CameraUnavailable` |
| Calling a control or `capture` before the picture is live | Wait for `await session.start()` and check `state.value.isLive` |
| Two sessions on screen at once | The second takes the camera; the first is `CameraInterrupted(replaced)` |
| Keeping the returned file path as storage | It is in the cache directory; copy what you keep |
| Reading `file.path` on the web | There is none there; use `readAsBytes` |
| Recording with sound on Android without asking first | `CameraFailure.microphoneDenied`: ask with `Camera.permission` |

<a name="related-documentation"></a>
## Related Documentation

- [Detectors](detectors.md): what a session reads from the picture.
- [Screen](screen.md): showing the session.
- [Testing](../guides/testing.md): a session in a test.
