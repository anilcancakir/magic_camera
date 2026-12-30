---
name: magic-camera
description: "Take photos and video, read bar codes, spot food and run your own classifier or detection model with one camera session or a ready full screen page on Android, iOS, macOS and the web, and fake it in tests."
version: 1.1.0
when_to_use: "Use when code imports package:magic_camera, touches Camera, CameraSession, CameraPage or FakeCamera, or an app needs a camera screen, a code scanner or a food hint."
---

# magic_camera

One `CameraSession` for a Flutter app on Android, iOS, macOS and the web: a live picture that reads codes, recognises labels or the app's own model, finds objects and their boxes, reads sharpness and motion, takes photos, records video and hands out frames. `Camera.open` is a ready full screen page, `CameraView` and `CameraFrame` build your own, and `Camera.fake` replaces the device in a test.

This skill covers `magic_camera` only. It picks no files and uploads nothing: picking is `magic_picker`, uploading is in the `magic-framework` skill. The package takes only `MagicFile` and the tvOS check from `magic`, so the app needs no provider and no Magic boot.

## Install

```bash
flutter pub add magic_camera
```

Requires Dart >=3.13, Flutter >=3.47, Android API 24, iOS 15.0, macOS 12.0. Import only `package:magic_camera/magic_camera.dart`.

1. iOS: add `NSCameraUsageDescription` to `ios/Runner/Info.plist`. The system ends an app that asks without it.
2. macOS: add it to `macos/Runner/Info.plist`, and `com.apple.security.device.camera` to both entitlement files.
3. Android: nothing for the camera. Every ML Kit and LiteRT library is off by default; turn on what the app uses in `android/gradle.properties`: `magic_camera.codes=true` for `CodeDetector`, `magic_camera.labels=true` for `LabelDetector`, `magic_camera.model=true` for `ModelDetector`, `magic_camera.objects=true` for `ObjectDetector`, `magic_camera.text=true` for `readText`. A detector whose library is off answers `DetectorIssue.missingLibrary`.
4. Web: HTTPS or `localhost`. Codes need nothing. For `LabelDetector` and `ModelDetector` run `dart run magic:dowel install` (not in a Magic app that ran `magic:install`), then `plugin:install magic_camera`, then `camera:web-vision`.

## Rules

1. Call `start()` and `dispose()`. Nothing opens by itself, and there is one native camera: a second session interrupts the first (`CameraInterrupted(replaced)`).
2. Read `state.value.phase` after `start`: it throws nothing for a refusal or a missing camera, the phase says `CameraDenied` or `CameraUnavailable`. Do not poll after a refusal: a session that follows the lifecycle opens by itself when the person returns from the settings with the camera allowed, and the default page offers `CameraTexts.retry`.
3. Ask `state.value.abilities` before a control. A control without the ability throws `CameraException(unsupported)`, one without a live picture a `StateError`.
4. Keep detectors in fields. A session tells them apart by identity, so a new object in `build` has no status.
5. Show `state.value.of(detector).issue`. An empty result under an issue is not "nothing there". The screen stays on while the camera is live, so add no wake lock of your own; `CameraSession(keepScreenOn: false)` leaves it to the device.
6. Do not lock a shutter on a detector; small or badly lit food is often missed, and the call never waits for one.
7. Sound is off by default and can be turned on for video (`audio: true` on the session or `startRecording(audio: true)`). Then add `RECORD_AUDIO`, the microphone string and the macOS audio entitlement yourself, and call `Camera.permission(kind: CameraPermissionKind.microphone, ask: true)` first: on Android `startRecording` does not ask. Without sound, add none of these.
8. A photo or video is a `MagicFile` in the cache directory; copy what you keep. On the web it has no `path`, read its bytes.
9. A `CameraPage` with your own `session` neither starts nor disposes it.
10. A scanner that pushes its own `Route<String>` removes the shutter (`shutterBuilder: CameraPage.removed`), or gives `onCapture`: the page would pop the route with a `MagicFile`.
11. `ObjectDetector` (boxes), `SignalDetector` (sharpness, motion) and `FlowDetector` (points, for `CameraTracks`) run on Android and Apple only. Their frames do not notify `state`: listen to `ObjectsSeen` and `SignalsRead`; the points tell no event. An `ObjectDetector` needs non-empty `labels`; Apple takes `.mlmodel` or `.mlpackage.tar` (`COPYFILE_DISABLE=1 tar --format ustar` of the folder), Android `.tflite` with `float32` output `1, N, 6+`. A warm device runs it less often unless `slowWhenHot: false`.
12. A `ModelDetector` is a classifier: `.mlmodel` on Apple, `.tflite` on Android and web. Give `ModelDetector.labels` when the file carries no class names, or every label has an empty name and only its `index`.
13. In tests use `testWidgets` with `pump`, and `tearDown(Camera.unfake)`.
14. Ids over time need `ObjectDetector(follow: true)`; put widgets on them with `CameraTracks` inside the `CameraView` builder, and add a `FlowDetector` so each stays on its thing while the camera moves (a `SignalDetector` alone moves them all together). Judge that in a profile or release build only. Keep the detector object in a field: a new one starts new ids. Handle `TracksJoined` by moving your data from `gone` to `kept`, and `await session.joinTracks()` when filming ends. `session.follow(SurfaceMark(points))` follows a flat, textured surface and needs such a detector running. `ObjectDetector(rules: ObjectRules(...))` keeps wrong finds from getting an id: class numbers that are never a thing (or only when wide, small or large), boxes over `largest`, parts and doubles; it needs `follow`, and `objects` still hold everything.
15. Of a track, ask `session.cutOut(track)`, `session.readText(track)` (lines, empty when unreadable) or `session.regions(ids)` (numbered pictures, `marks` maps numbers to ids); call `session.release(track)` once you are done with one. Set `CameraSession(analysis:)` for larger source frames and `prepareText: true` if you will read text; Android text needs `magic_camera.text=true`, Latin only.

## Recipes

A photo in one call:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> takePhoto(BuildContext context) async {
  final photo = await Camera.open(context);
  if (photo != null) debugPrint(photo.name);
}
```

A code scanner that returns the first code in the window:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<String?> scanCode(BuildContext context) async {
  const CodeDetector codes = CodeDetector(
    readWindow: CameraWindow.fraction(width: 0.8, height: 0.3),
  );
  String? value;

  await Camera.open(
    context,
    page: CameraPage(
      detect: <CameraDetector>[codes],
      shutterBuilder: CameraPage.removed,
      onEvent: (CameraEvent event) {
        if (event is CodeEntered && value == null) {
          value = event.code.value;
          Navigator.of(context).pop();
        }
      },
    ),
  );

  return value;
}
```

An automatic photo of food, under your own widgets:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

class FoodCamera extends StatefulWidget {
  const FoodCamera({super.key, required this.onPhoto});

  final void Function(String name) onPhoto;

  @override
  State<FoodCamera> createState() => _FoodCameraState();
}

class _FoodCameraState extends State<FoodCamera> {
  static const LabelDetector _food = LabelDetector.food();

  final CameraSession _session = CameraSession(
    detect: <CameraDetector>[_food],
    autoCapture: const AutoCapture(on: _food),
  );

  @override
  void initState() {
    super.initState();
    _session.events.listen((CameraEvent event) {
      if (event is AutoCaptured) widget.onPhoto(event.file.name);
    });
    _session.start();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CameraView(
    session: _session,
    builder: (BuildContext context, CameraState state) => CameraFrame(
      session: _session,
      window: const CameraWindow.fraction(width: 0.8, height: 0.5),
      detector: _food,
    ),
  );
}
```

Load a detection model on the page before the camera, so that the first look needs no seconds:

```dart
import 'package:magic_camera/magic_camera.dart';

Future<void> getReady(ObjectDetector things) => Camera.prepare(<CameraDetector>[things]);
```

Read a stored photo:

```dart
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

Future<List<String>> codesOf(MagicFile photo) async {
  const CodeDetector codes = CodeDetector();
  final CameraReading reading = await Camera.read(photo, detect: <CameraDetector>[codes]);

  return <String>[for (final CameraCode code in reading.of(codes).codes) code.value];
}
```

## Testing

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

void main() {
  tearDown(Camera.unfake);

  testWidgets('a code is heard', (WidgetTester tester) async {
    final FakeCamera camera = Camera.fake();
    const CodeDetector codes = CodeDetector();
    final CameraSession session = CameraSession(detect: <CameraDetector>[codes]);
    await session.start();

    camera.seeCode('4006381333931', format: CodeFormat.ean13);

    expect(session.state.value.of(codes).codes.single.value, '4006381333931');
    camera.assertOpen();
    await session.dispose();
  });
}
```

`Camera.fake(supported: false)` is a platform without a camera, `permission: CameraPermission.denied` a refusal, and `camera.permission = CameraPermission.granted` changes the answer during a test. Play `seeFood`, `seeObjects`, `seeSignals`, `seePoints`, `setHeat`, `seeNothing`, `sendFrame`, `interrupt`, `setStored`; a label is present after two frames with `appearAfter` between them. Assert with `assertOpen`, `assertClosed`, `assertCaptured` and `assertNothingCaptured`.
