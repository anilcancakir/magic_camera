# Detectors

A detector is something a session looks for while the picture runs: bar codes, labels such as food, your own model, or the frames themselves.

- [Basic Usage](#basic-usage)
- [Quick Reference](#quick-reference)
- [Codes](#codes)
- [Labels](#labels)
- [Your Own Model](#your-own-model)
- [Frames](#frames)
- [Automatic Photo](#automatic-photo)
- [Change and Mute](#change-and-mute)
- [A Stored Photo](#a-stored-photo)
- [Issues](#issues)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="basic-usage"></a>
## Basic Usage

```dart
import 'package:magic_camera/magic_camera.dart';

Future<CameraSession> watchCodes(void Function(String value) found) async {
  const CodeDetector codes = CodeDetector();
  final CameraSession session = CameraSession(detect: <CameraDetector>[codes]);
  session.events.listen((CameraEvent event) {
    if (event is CodeEntered) found(event.code.value);
  });
  await session.start();

  return session;
}
```

A detector holds settings only, and a session tells two apart by identity: keep the object to read its status or to `mute` it. A detector is a hint; no photo waits for one.

<a name="quick-reference"></a>
## Quick Reference

| Detector | Looks for | Defaults |
|:---------|:----------|:---------|
| `CodeDetector` | Bar codes and QR codes | all formats, `leaveAfter` 900 ms, `every` 100 ms |
| `LabelDetector`, `LabelDetector.food()` | The platform's classifier | `appearAfter` 300 ms, `leaveAfter` 600 ms, `every` 200 ms |
| `ModelDetector` | Your classifier model | `threshold` 0.5, same times as labels |
| `FrameSampler` | Nothing: hands you JPEG frames | `every` 1 s, `maxSide` 720, `quality` 70 |

`every` is the shortest time between two analysed frames. A slower device takes longer; frames are dropped, never queued. `state.value.of(detector)` gives `issue`, `isMuted`, `codes`, `label` and `isPresent`.

<a name="codes"></a>
## Codes

```dart
import 'package:magic_camera/magic_camera.dart';

const CodeDetector retail = CodeDetector(
  formats: <CodeFormat>{CodeFormat.ean13, CodeFormat.ean8, CodeFormat.upcA},
  readWindow: CameraWindow.fraction(width: 0.8, height: 0.25),
);
```

`CodeFormat` is `qr`, `ean13`, `ean8`, `upcA`, `upcE`, `code128`, `code39`, `code93`, `itf`, `codabar`, `dataMatrix`, `pdf417` and `aztec`. A `CameraCode` has `value`, `format`, `bounds` and `corners`, placed from 0 to 1 in the upright, unmirrored picture. Two are equal when format and value are.

A UPC-A code is an EAN-13 that starts with 0. It is reported as `upcA` with 12 digits when `formats` holds `upcA`, else as `ean13` with 13, on every platform.

`CodeEntered` fires when a code comes into the read window, `CodeLeft` when it was missing for `leaveAfter`; a single empty frame is not a leave. A code counts when its centre is inside `readWindow`, see [Screen](screen.md#windows).

On Android codes need `magic_camera.codes=true`, see [Installation](../getting-started/installation.md#android).

<a name="labels"></a>
## Labels

```dart
import 'package:magic_camera/magic_camera.dart';

const LabelDetector food = LabelDetector.food();

const LabelDetector car = LabelDetector(
  apple: LabelRule(<String>{'car'}, threshold: 0.3),
  android: LabelRule(<String>{'Car'}, threshold: 0.7),
  web: LabelRule(<String>{'sports car', 'convertible'}, threshold: 0.2, sum: true),
);
```

`LabelDetector` uses the classifier of the platform: Vision on iOS and macOS, ML Kit on Android, EfficientNet-Lite0 on the web. Their label names and confidence scales differ, so each has its own `LabelRule(labels, threshold, sum)`; names compare without regard to case, and `sum` adds the confidences of the matched labels. A platform without a rule does not run and says `unsupportedPlatform`.

`food()` looks for `food` from 0.2 on Apple, `Food` from 0.7 on Android, and the food classes of ImageNet summed from 0.1 on the web. Small or badly lit food is often missed: use it to help, not to lock a shutter.

A label is present after it was seen for `appearAfter` (`LabelAppeared`) and gone after it was missing for `leaveAfter` (`LabelLeft`). `state.value.of(food).label` is a `CameraLabel(name, confidence, index)`.

On Android labels need `magic_camera.labels=true`, on the web the [web set-up](../getting-started/installation.md#web).

<a name="your-own-model"></a>
## Your Own Model

```dart
import 'package:magic_camera/magic_camera.dart';

const ModelDetector ripe = ModelDetector(
  apple: 'assets/ripe.mlmodel',
  android: 'assets/ripe.tflite',
  web: 'assets/assets/ripe.tflite',
  labels: <String>['ripe', 'unripe'],
  match: <String>{'ripe'},
  threshold: 0.6,
);
```

A `ModelDetector` is a classifier of the whole picture, not an object detector. `apple` is the asset key of an `.mlmodel`, `android` the asset key of a `.tflite`, and `web` the URL of a `.tflite`, resolved from where the app starts (Flutter serves an asset at `assets/<key>`). A platform without a file does not run and says `unsupportedPlatform`. `labels` names the outputs of a file that carries no names, in their order; without either a label has an empty `name` and its `index`. `match` limits which classes count: a model with a class for "none of it" needs it. The strongest matched class at or above `threshold` is the label.

The model is loaded at `start`. A file that is missing or does not load answers `modelFailed` and is tried again at the next start only. Apple compiles the model once and keeps it, keyed by its content. On Android a model needs `magic_camera.model=true`, on the web the [web set-up](../getting-started/installation.md#web).

<a name="frames"></a>
## Frames

```dart
import 'package:magic_camera/magic_camera.dart';

Future<CameraSession> sample(void Function(int bytes) got) async {
  const FrameSampler frames = FrameSampler(every: Duration(seconds: 2), maxSide: 640);
  final CameraSession session = CameraSession(detect: <CameraDetector>[frames]);
  session.events.listen((CameraEvent event) {
    if (event is FrameSampled) got(event.bytes.length);
  });
  await session.start();

  return session;
}
```

`FrameSampled` carries an upright JPEG and its `size` in pixels. Without a `FrameSampler` no picture data reaches Dart while the camera runs. A photo has no frames: `Camera.read` refuses one.

<a name="automatic-photo"></a>
## Automatic Photo

```dart
import 'package:magic_camera/magic_camera.dart';

CameraSession autoScan() {
  const CodeDetector codes = CodeDetector();

  return CameraSession(
    detect: <CameraDetector>[codes],
    autoCapture: const AutoCapture(on: codes, hold: Duration(seconds: 1)),
  );
}
```

It fires once when `on` stayed present for `hold` (1 s), arrives as `AutoCaptured(file)` or `AutoCaptureFailed(error)`, and arms again after the thing left. It never fires while a video is recorded. It takes `crop`, `maxSide`, `quality`, `flash` and `mirror` as `capture` does. `session.autoCapture = null` turns it off.

<a name="change-and-mute"></a>
## Change and Mute

`setDetectors` changes what is looked for without a restart, and one that stays in the list runs on undisturbed. `mute(detector)` stops one while the picture runs, `mute(detector, muted: false)` starts it again. What a muted detector saw is forgotten without a "left" event, and enters anew.

<a name="a-stored-photo"></a>
## A Stored Photo

```dart
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

Future<String?> codeOf(MagicFile photo) async {
  const CodeDetector codes = CodeDetector();
  final CameraReading reading = await Camera.read(photo, detect: <CameraDetector>[codes]);

  return reading.of(codes).codes.firstOrNull?.value;
}
```

`Camera.read` needs no camera and no permission and disturbs no session. Thresholds count; times and `readWindow` do not. `reading.of(detector).issue` says why one could not look. It throws an `ArgumentError` for a `FrameSampler`, and a `CameraException` where the platform is not supported or the file is no picture.

<a name="issues"></a>
## Issues

| `DetectorIssue` | Meaning |
|:----------------|:--------|
| `unsupportedPlatform` | There is no such detector here, or it has no rule or file for this platform |
| `missingLibrary` | The app was built without the ML Kit library, or the web set-up is missing |
| `modelFailed` | The model could not be loaded |
| `pausedWhileRecording` | The device cannot analyse and record at once. It comes back by itself |

A detector with an issue is not one that sees nothing. Read `state.value.of(detector).issue`, and listen for `DetectorIssueChanged(detector, issue)` with `issue` null when it runs again. A detector with no rule or file for this platform has its issue in the state from the start and raises no event.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:--------|:----|
| Creating a detector in `build` and reading its status | A new object is a new detector: keep one in a field |
| Reading an empty `codes` as "no code" while `issue` is set | Check `issue` first |
| Waiting for a detector before letting the person take a photo | It is a hint; offer the shutter anyway |
| Expecting `CodeLeft` when you mute or stop | None follows |
| Reusing Apple confidences on Android | The scales differ; give each platform its own threshold |
| A `readWindow` with `CameraWindow.of` or `.rect` without a `CameraView` | It cannot be placed, so nothing counts |

<a name="related-documentation"></a>
## Related Documentation

- [Session](session.md): the state and events the detectors report to.
- [Screen](screen.md#windows): read windows.
- [Platforms](../guides/platforms.md): which classifier and library each platform uses.
