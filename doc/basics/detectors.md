# Detectors

A detector is something a session looks for while the picture runs: bar codes, labels such as food, your own classifier or detection model, how sharp and how moved the picture is, or the frames themselves.

- [Basic Usage](#basic-usage)
- [Quick Reference](#quick-reference)
- [Codes](#codes)
- [Labels](#labels)
- [Your Own Model](#your-own-model)
- [Objects](#objects)
- [The Model File](#the-model-file)
- [Tracks](#tracks)
    - [Rules](#rules)
- [Surfaces](#surfaces)
- [Pictures and Text](#pictures-and-text)
- [Signals](#signals)
- [Heat](#heat)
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
| `ObjectDetector` | Things and their places, with your detection model. Not on the web | `threshold` 0.35, `most` 100, `every` 200 ms |
| `SignalDetector` | Sharpness, brightness, motion, gravity, lens angle. Not on the web | `side` 160, `every` 100 ms |
| `FlowDetector` | Points of the picture and the phone's turning, for [`CameraTracks`](screen.md#camera-tracks). Not on the web | `every` 33 ms |
| `FrameSampler` | Nothing: hands you JPEG frames | `every` 1 s, `maxSide` 720, `quality` 70 |

`every` is the shortest time between two analysed frames. A slower device takes longer; frames are dropped, never queued. `state.value.of(detector)` gives `issue`, `isMuted`, `codes`, `label`, `isPresent`, `objects`, `took`, `unit` and `signals`.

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

A `ModelDetector` is a classifier of the whole picture; for places use an [`ObjectDetector`](#objects). `apple` is the asset key of an `.mlmodel`, `android` the asset key of a `.tflite`, and `web` the URL of a `.tflite`, resolved from where the app starts (Flutter serves an asset at `assets/<key>`). A platform without a file does not run and says `unsupportedPlatform`. `labels` names the outputs of a file that carries no names, in their order; without either a label has an empty `name` and its `index`. `match` limits which classes count: a model with a class for "none of it" needs it. The strongest matched class at or above `threshold` is the label.

The model is loaded at `start`. A file that is missing or does not load answers `modelFailed` and is tried again at the next start only. Apple compiles the model once and keeps it, keyed by its content. On Android a model needs `magic_camera.model=true`, on the web the [web set-up](../getting-started/installation.md#web).

<a name="objects"></a>
## Objects

```dart
import 'package:magic_camera/magic_camera.dart';

const ObjectDetector things = ObjectDetector(
  apple: 'assets/things.mlpackage.tar',
  android: 'assets/things.tflite',
  labels: <String>['cup', 'plate'],
);

Future<CameraSession> watch(void Function(List<CameraObject> objects) seen) async {
  final CameraSession session = CameraSession(detect: <CameraDetector>[things]);
  session.events.listen((CameraEvent event) {
    if (event is ObjectsSeen) seen(event.objects);
  });
  await session.start();

  return session;
}
```

A `CameraObject` has `label`, `index`, `confidence` and `bounds`, from 0 to 1 in the upright, unmirrored picture, as a code's. A `CameraViewport` turns it into a place in the view.

- `ObjectsSeen(detector, objects, took, unit, tracks, linked)` arrives for every analysed frame, empty ones too. There is no presence: nothing enters or leaves. `tracks` and `linked` belong to [`follow: true`](#tracks).
- `state.value.of(things).objects` holds the last frame. The state does **not** notify its listeners for a frame, so that nothing rebuilds which does not ask: listen to the events.
- `labels` names the model's classes in order, at least one; a class past the end has an empty `label`. Objects under `threshold` are left out, and the `most` surest are kept.
- With `readWindow`, only an object whose centre is inside counts, see [Screen](screen.md#windows).
- `took` is how long the model ran, `unit` what it was asked to run on: `neural`, `graphics` or `processor`. Core ML may still place single operations elsewhere.
- One frame is in flight; a busy model drops frames, it never queues them.

`apple` or `android` is enough; a platform without a file, and the web, say `unsupportedPlatform`. On Android it needs `magic_camera.objects=true`, see [Installation](../getting-started/installation.md#android). `Camera.read` finds the objects of a stored photo.

The model loads when the camera opens, which takes seconds the first time after an install: the picture runs, and nothing is found yet. Call `Camera.prepare(<CameraDetector>[things])` on the page before, and the next session takes the loaded model over. A session that opens before it is done waits for the same load. iOS and macOS hold one prepared model, the last, until a session takes it or the memory runs short; `Camera.read` uses it and leaves it there. While `took` and `issue` of `state.value.of(things)` are both null, nothing was looked at yet, which an app can show as getting ready.

<a name="the-model-file"></a>
## The Model File

The same model form on both platforms:

| | |
|:--|:--|
| Input | One RGB picture. Apple: an image input. Android: one `float32` tensor from 0 to 1, `1,3,H,W` or `1,H,W,3`. The size comes from the file, square or not |
| Output | The first output with 3 axes and at least 6 columns, `1, N, 6 or more`: `x1, y1, x2, y2, score, class index`, in pixels of the input, duplicates already removed. `float32`, on Apple also `float16`. Further columns and outputs are ignored |
| Android file | `.tflite` |
| Apple file | `.mlmodel`, or a `.mlpackage` in one `.mlpackage.tar` |

This is what an end-to-end export of YOLO26 and YOLOE-26 by Ultralytics gives. On Android the output must be `float32`: an export with `float16` weights keeps it so, one with `float16` tensors does not load.

A `.mlpackage` is a folder, which an asset cannot be. Pack it as a plain ustar archive that holds the folder:

```bash
COPYFILE_DISABLE=1 tar --format ustar -cf things.mlpackage.tar things.mlpackage
```

The package scales the frame into the input without changing its proportions, fills the rest with grey (114) and maps the boxes back. Rows under 0.05 and boxes that cover a surer one by more than 0.7 are dropped, across classes.

A model is loaded at `start` and tried with one picture on each processor until one runs it: all units, then graphics, then the processor on Apple; graphics, then the processor on Android. One that runs nowhere, a damaged file, the other platform's file or a wrong output answers `modelFailed`, and the camera goes on. A model that starts to fail later moves to the next processor once. Apple compiles it once, keyed by its content; Android keeps it loaded until the process ends.

<a name="tracks"></a>
## Tracks

With `follow: true`, every thing keeps its id while the camera moves, and gets the same id back when it returns to the picture.

```dart
import 'package:magic_camera/magic_camera.dart';

const ObjectDetector things = ObjectDetector(
  apple: 'assets/things.mlpackage.tar',
  android: 'assets/things.tflite',
  labels: <String>['cup', 'plate'],
  follow: true,
);
const SignalDetector signals = SignalDetector();

Future<CameraSession> track(Map<int, String> names) async {
  final CameraSession session = CameraSession(detect: <CameraDetector>[things, signals]);
  session.events.listen((CameraEvent event) {
    switch (event) {
      case TrackConfirmed(:final CameraTrack track):
        names[track.id] = track.object.label;
      case TracksJoined(:final int kept, :final int gone):
        final String? name = names.remove(gone);
        if (name != null) names.putIfAbsent(kept, () => name);
      default:
    }
  });
  await session.start();

  return session;
}
```

[`CameraTracks`](screen.md#camera-tracks) draws them on the picture.

`ObjectsSeen.tracks` and `state.value.of(things).tracks` hold every track in view and the confirmed ones out of view:

| `CameraTrack` | Meaning |
|:--------------|:--------|
| `id` | An `int`, never used twice in a session |
| `object` | The last `CameraObject` that was found of it |
| `bounds` | Where it is in the frame analysed last; for one out of view, where it was seen last |
| `isConfirmed` | Found `confirmSightings` (3) times over at least `confirmAfter` (1 s), once with `confirmScore` (0.35) or more |
| `isInView` | Whether it is in the picture |
| `sightings`, `bestScore` | How often it was found, and the highest score it had |
| `isFound` | Whether the frame analysed last found it. If not, `bounds` is where it should be |

| Event | When |
|:------|:-----|
| `TrackConfirmed(detector, track)` | Once for each id |
| `TrackLeft(detector, track)` | A confirmed track went out of view. It keeps its id and may come back |
| `TracksJoined(detector, kept:, gone:)` | Two confirmed ids are one thing: move what you know of `gone` to `kept` |

Joining runs in small portions between frames. Call `await session.joinTracks()` when the filming ends, so that nothing is left undone.

Tracking has thresholds of its own: it reads every box from 0.15, begins an id from 0.2, and leaves a part lying inside a bigger box to that box. `threshold` and `most` shape `objects` only; `readWindow` limits both. No new id begins on a frame that nothing links to an earlier one, nor, with a `SignalDetector`, on a blurred frame or in a swing faster than `fastLimit`. Ids that exist go on.

| What happens | The ids |
|:-------------|:--------|
| A pause, `stop` and `start`, `mute` and unmute | Stay: a thing seen before gets its id again |
| `setDetectors` with the same detector in the list | Stay |
| `setDetectors` without it, or with a new `ObjectDetector` object | Start anew, with new numbers |
| `switchCamera`, `switchTo` | Start anew, without `TrackLeft` |
| `dispose` | Gone with the session |

Linking a frame to earlier ones costs time beside the model: `ObjectsSeen.linked` says how long. It runs on the detector's own worker, so a slow phone analyses fewer frames and the preview stays as it was.

<a name="rules"></a>
### Rules

A model sees boxes where there is no thing: a surface, a whole view, a part of something or the same thing twice. `rules` takes such boxes out before tracking, so none of them gets an id. It needs `follow: true`.

```dart
import 'package:magic_camera/magic_camera.dart';

const ObjectDetector things = ObjectDetector(
  apple: 'assets/things.mlpackage.tar',
  android: 'assets/things.tflite',
  labels: <String>['thing', 'surface', 'board'],
  follow: true,
  rules: ObjectRules(never: <int>{1}, neverWide: <int>{2}),
);
```

`ObjectRules` judges a box by its class number, its size and the other boxes. A share of the picture is the area of the box over that of the whole picture. The rules run in this order, each over what the one before left:

| Setting | What goes |
|:--------|:----------|
| `never` | A box of these classes |
| `neverWide`, `wideRatio` (3) | A box of these classes over `wideRatio` times as wide as high, in pixels |
| `neverSmall`, `smallUnder` (0.03) | A box of these classes under that share of the picture |
| `neverLarge`, `largeOver` (0.1) | A box of these classes over that share |
| `largest` (0.4) | Any box over that share, a thing held close to the lens too |
| `partInside` (0.9), `partSize` (0.25), `holderLargest` (0.15) | A part: it lies to `partInside` in another box of at most `holderLargest` of the picture, is under `partSize` of its size and less sure |
| `twiceInside` (0.85), `twiceSize` (0.5) | The less sure of two boxes of which the smaller is over `twiceSize` of the larger and lies in it to over `twiceInside` |

The class sets are empty by default, the size limits are not. `tracks` show what the rules leave; `ObjectsSeen.objects` and `state.value.of(things).objects` hold everything the model found. Without `rules` nothing changes.

<a name="surfaces"></a>
## Surfaces

Mark a flat surface in the current picture, and hear where it is later.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

int markTable(CameraSession session, void Function(List<Offset>? corners) moved) {
  final int table = session.follow(
    const SurfaceMark(<Offset>[
      Offset(0.1, 0.5),
      Offset(0.9, 0.5),
      Offset(0.9, 0.9),
      Offset(0.1, 0.9),
    ]),
  );
  session.events.listen((CameraEvent event) {
    if (event is SurfaceSeen && event.id == table) moved(event.points);
    if (event is SurfaceLost && event.id == table) moved(null);
  });

  return table;
}
```

- The session needs an `ObjectDetector` with `follow: true` that has analysed a frame since it last started, or `follow` throws a `StateError`. Three or more `points`, from 0 to 1 as `bounds`.
- `SurfaceSeen(id, points, confidence)` arrives with every analysed frame that holds it; the points may lie beside the picture. `confidence` is the share of the matched points that agree.
- `SurfaceLost(id)` arrives once when it is not found, and it comes back under the same id. It is found only with at least 18 agreeing points inside the mark, a quarter of those there, at a tenth to fifteen times the marked size. A plain surface without texture is never found.
- A pause, `stop` or `mute` reports it lost too, and it comes back once it is found again.
- `session.unfollow(id)` stops it. A camera switch reports it lost and forgets it.

<a name="pictures-and-text"></a>
## Pictures and Text

Of a track, ask for a cut-out, for the text on it, or for one picture that holds several of them, also after they left the view.

```dart
import 'package:magic_camera/magic_camera.dart';

const ObjectDetector things = ObjectDetector(
  apple: 'assets/things.mlpackage.tar',
  android: 'assets/things.tflite',
  labels: <String>['cup', 'plate'],
  follow: true,
);

CameraSession filming() =>
    CameraSession(detect: <CameraDetector>[things], analysis: CameraAnalysis.fullHd, prepareText: true);

Future<void> look(CameraSession session) async {
  final List<CameraTrack> tracks = session.state.value.of(things).tracks;
  if (tracks.isEmpty) return;

  final CameraCutOut? cutOut = await session.cutOut(tracks.first);
  final List<CameraTextLine> lines = await session.readText(tracks.first, words: <String>['Ceylon']);
  final List<CameraRegion> regions = await session.regions(<int>[for (final CameraTrack track in tracks) track.id]);
}
```

The session keeps up to 3 views of every confirmed track: large and full of fine detail, so that it can be read best. At most 6 whole frames are held, as JPEGs; beyond that the frame that is missed least is cut down to its things, every view in it kept as a cut. `session.release(track)` drops a track's views and keeps none of it from then on. Another camera, a new detector object and `dispose` drop them all.

| Method | Answers |
|:-------|:--------|
| `cutOut(track, {edge: 448, quality: 80})` | `CameraCutOut(bytes, size)`: the thing with a margin of 8 %, from its best view. Null for a track with no view |
| `readText(track, {words, languages})` | `CameraTextLine(text, bounds, confidence, count)` for each line read on its views, those that read alike (case and accents aside) counted together, the most often first |
| `regions(ids, {edge: 1024, margin: .25, quality: 55, outlines: true})` | `CameraRegion(bytes, size, marks)`: the fewest pictures that show the tracks, each with an outline and a number beside it. `CameraMark(number, id, bounds)` says which is which |
| `release(track)` | Nothing: the track's pictures go |

- Pictures are upright, unmirrored JPEGs, cut from the analysed frame, scaled down once to `edge` at most and never enlarged.
- `regions` leaves out an id that no view is held of. Things that were never in one frame come on separate pictures. `outlines: false` gives the same pictures without marks; `marks` is filled either way.
- Nothing readable is an empty list. One text is read at a time, after detection and linking, which it never delays; a second call for a track that is being read gets the same answer. On Android the recogniser's first load does make a `CodeDetector` or `LabelDetector` of the same session wait.
- Text is read with Vision on Apple, where `words` are expected words and `languages` BCP 47 tags (none: the device's). On Android it is ML Kit for Latin script, which takes neither, behind `magic_camera.text=true`; an app without it gets a `CameraException` with `CameraFailure.missingLibrary`.
- The first text call of a process can take long. `CameraSession(prepareText: true)` makes the recogniser ready in the background when a session with a `follow: true` detector starts.
- On the web there are no tracks, and so no pictures or text.

`analysis` sets the size of the frames that are analysed, and that pictures are cut from: `standard` (the default), `fullHd` or `ultraHd`. A device that cannot give it beside the preview uses the next smaller one, and `state.value.picture.analysisSize` says which it became. A bigger size costs memory (the one raw frame that is held, and the kept JPEGs), battery and heat, and on Android a slower turn of each frame into the picture the model sees. Detector, signals and links go on working on scaled copies. On Apple the preview, photos and recordings come from the analysed frames, so a bigger size raises theirs too, and `CameraResolution.max` keeps its own size whatever `analysis` says.

<a name="signals"></a>
## Signals

```dart
import 'package:magic_camera/magic_camera.dart';

const SignalDetector signals = SignalDetector();

bool isWorthReading(CameraSignals now) =>
    now.brightness >= CameraSignals.darkLimit &&
    now.sharpness >= CameraSignals.blurLimit &&
    now.motion.sideways.abs() <= CameraSignals.fastLimit &&
    now.motion.up.abs() <= CameraSignals.fastLimit;
```

Each analysed frame arrives as `SignalsRead(detector, signals)`, and `state.value.of(signals).signals` holds the last, again without a notification.

| `CameraSignals` | Meaning |
|:----------------|:--------|
| `brightness` | 0 to 1, the mean. Under `darkLimit` (0.12) the lens is covered or the room unlit |
| `sharpness` | 0 to 1, how much of the fine detail a blur would take away. Under `blurLimit` (0.4, at a `side` of 160) it is blurred. Judge it only above the dark limit: noise looks like detail |
| `motion` | How the content moved since the last analysed frame: `sideways` (right) and `up` as shares of the picture, `scale` (1 is none), `confidence` 0 to 1. `motion.move(bounds)` carries a box along |
| `gravity` | Unit vector in the picture's axes: x right, y down, z into the picture. Null without a sensor, as on a Mac |
| `lensAngle` | Degrees across the picture's width at the current zoom and lens, null on a Mac |
| `frames` | Frames the camera delivered since it opened |

`fastLimit` (0.08) is for `every` of 100 ms. A motion larger than about a tenth of the picture between two frames is not found: `confidence` is 0 then. All of it is read from a grey copy with a long side of `side` pixels; a larger one costs more time and reads a lower sharpness. No permission is asked: the device's motion needs none.

<a name="heat"></a>
## Heat

`state.value.heat` is `normal`, `light`, `serious` or `critical`, and `HeatChanged(heat)` says when it changes. It comes from `ProcessInfo.thermalState` on Apple and from the thermal status of Android 10+ (with its headroom from Android 11); older Android and the web tell none.

A warm device runs every `ObjectDetector` less often: at most twice a second at `serious`, once at `critical`, and back only after 30 seconds of less heat. Where no heat is told, it runs half as often once the median run of 10 seconds takes twice that of the first 10. The interval changes without loading the model again. `CameraSession(slowWhenHot: false)` switches the rule off.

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
| `missingLibrary` | The app was built without the ML Kit or LiteRT library, or the web set-up is missing |
| `modelFailed` | The model could not be loaded |
| `pausedWhileRecording` | The device cannot analyse and record at once. It comes back by itself |

A detector with an issue is not one that sees nothing. Read `state.value.of(detector).issue`, and listen for `DetectorIssueChanged(detector, issue)` with `issue` null when it runs again. A detector with no rule or file for this platform has its issue in the state from the start and raises no event.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:--------|:----|
| Waiting for the state to notify about objects or signals | It does not: listen to `ObjectsSeen` and `SignalsRead` |
| Creating a detector in `build` and reading its status | A new object is a new detector: keep one in a field |
| Reading an empty `codes` as "no code" while `issue` is set | Check `issue` first |
| Waiting for a detector before letting the person take a photo | It is a hint; offer the shutter anyway |
| Expecting `CodeLeft` when you mute or stop | None follows |
| Keeping what you know by `id` and ignoring `TracksJoined` | Move it from `gone` to `kept` |
| A new `ObjectDetector` object in `setDetectors` while ids matter | Keep the one object: a new one starts new ids |
| Reusing Apple confidences on Android | The scales differ; give each platform its own threshold |
| A `readWindow` with `CameraWindow.of` or `.rect` without a `CameraView` | It cannot be placed, so nothing counts |

<a name="related-documentation"></a>
## Related Documentation

- [Session](session.md): the state and events the detectors report to.
- [Screen](screen.md#windows): read windows.
- [Platforms](../guides/platforms.md): which classifier and library each platform uses.
