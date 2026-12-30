<p align="center">
  <img src="https://raw.githubusercontent.com/anilcancakir/magic_camera/master/.github/logo.png" width="120" alt="Magic Camera logo" />
</p>

<h1 align="center">Magic Camera</h1>

<p align="center">
  <strong>One camera session for a Flutter app: photos, video, bar codes, a food hint and your own model, with a ready camera page.</strong><br/>
  <code>Camera.open(context)</code> is a full screen camera that answers with a file. A <code>CameraSession</code> is the same camera under your own widgets, on Android, iOS, macOS and the web.
</p>

<p align="center">
  <a href="https://pub.dev/packages/magic_camera"><img src="https://img.shields.io/pub/v/magic_camera.svg" alt="pub package"></a>
  <a href="https://github.com/anilcancakir/magic_camera/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/anilcancakir/magic_camera/ci.yml?branch=master&label=CI" alt="CI"></a>
  <a href="https://codecov.io/gh/anilcancakir/magic_camera"><img src="https://codecov.io/gh/anilcancakir/magic_camera/graph/badge.svg" alt="codecov"></a>
  <a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a>
  <a href="https://pub.dev/packages/magic_camera/score"><img src="https://img.shields.io/pub/points/magic_camera" alt="pub points"></a>
</p>

<p align="center">
  <a href="https://anilcancakir.com/magic/docs/camera">Documentation</a> ·
  <a href="https://pub.dev/packages/magic_camera">pub.dev</a> ·
  <a href="https://github.com/anilcancakir/magic_camera/issues">Issues</a>
</p>

## At a glance

| Fact | Value |
|---|---|
| Package | [`magic_camera`](https://pub.dev/packages/magic_camera) |
| Install | `flutter pub add magic_camera`, then the usage string on iOS and macOS |
| Import | `package:magic_camera/magic_camera.dart` |
| Entry points | `Camera` (facade), `CameraSession`, `CameraPage`, `CameraView`, `CameraFrame`, `CameraTracks`, `CodeDetector`, `LabelDetector`, `ModelDetector`, `ObjectDetector`, `SignalDetector`, `FlowDetector`, `FrameSampler`, `AutoCapture`, `FakeCamera` (what `Camera.fake` returns) |
| Platforms | Android 7.0 (API 24) and later, iOS 15.0 and later, macOS 12.0 and later, and browsers over HTTPS or `localhost`. tvOS, Windows and Linux answer "not supported" |
| Requires | Dart >=3.13, Flutter >=3.47. The app does not have to be a Magic app: there is no provider to register and no Magic boot to wait for |
| Dependencies | `magic`, `dowel`, `crypto`, `web` |
| License | MIT |

## Install

```bash
flutter pub add magic_camera
```

On iOS and macOS, say in `ios/Runner/Info.plist` and `macos/Runner/Info.plist` why the app uses the camera. The system shows the text when it asks, and ends an app that asks without it:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

A sandboxed macOS app also needs the camera entitlement, in both `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.device.camera</key>
<true/>
```

Android needs nothing for the camera. See [Installation](https://anilcancakir.com/magic/docs/camera/getting-started/installation) for CocoaPods, the web and video with sound.

## A photo in one call

```dart
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

Future<MagicFile?> takePhoto(BuildContext context) => Camera.open(context);
```

The page has a shutter, torch, flash, camera switch and close button, where the camera has them, and a "Try again" button after a refusal, an interruption or a failure. The result is `null` when the person closed it, else a JPEG in the app's cache directory. `MagicFile` is the file type of `magic`: add `magic` to your `pubspec.yaml` to name it, or leave the type to Dart.

## A code scanner

On Android this needs `magic_camera.codes=true` ([below](#optional-libraries-on-android)).

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<String?> scanCode(BuildContext context) async {
  const CodeDetector codes = CodeDetector(
    formats: <CodeFormat>{CodeFormat.ean13, CodeFormat.qr},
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

The page draws a frame around the read window and only a code whose centre is inside it counts. A detector never closes the page by itself.

## A food hint

```dart
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

Future<MagicFile?> photoMeal(BuildContext context) {
  const LabelDetector food = LabelDetector.food();

  return Camera.open(
    context,
    page: CameraPage(
      detect: <CameraDetector>[food],
      hintBuilder: (BuildContext context, CameraPageScope page) =>
          Text(page.state.of(food).isPresent ? 'Food in view' : 'Point at your meal'),
    ),
  );
}
```

It is a hint: small or badly lit food is often missed, so do not lock the shutter on it. On Android it needs `magic_camera.labels=true` (below), in a browser the [web set-up](#web).

## Objects, signals and heat

```dart
import 'package:magic_camera/magic_camera.dart';

const ObjectDetector things = ObjectDetector(
  apple: 'assets/things.mlpackage.tar',
  android: 'assets/things.tflite',
  labels: <String>['cup', 'plate'],
);
const SignalDetector signals = SignalDetector();

CameraSession watch(void Function(List<CameraObject> objects) seen) {
  final CameraSession session = CameraSession(detect: <CameraDetector>[things, signals]);
  session.events.listen((CameraEvent event) {
    if (event is ObjectsSeen) seen(event.objects);
  });

  return session;
}
```

`ObjectDetector` runs your detection model on Android, iOS and macOS and gives class, score and box for every analysed frame; on Android it needs `magic_camera.objects=true`. `SignalDetector` reads sharpness, brightness, motion, gravity and the lens angle. A warm device runs the model less often by itself. [Detectors](https://anilcancakir.com/magic/docs/camera/basics/detectors) says what the model file has to look like.

With `follow: true` every thing keeps its id while the camera moves, and `CameraTracks` puts your widget on it:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Widget numberedThings(CameraSession session, ObjectDetector things) => CameraView(
  session: session,
  builder: (BuildContext context, CameraState state) => CameraTracks(
    session: session,
    detector: things,
    builder: (BuildContext context, CameraTrack track) => Text('${track.id}'),
  ),
);
```

Add a `FlowDetector` to the session, and each widget stays on its thing while the phone sweeps.

`session.follow(SurfaceMark(points))` does the same for a flat surface you mark: it says where it is later, or that it is lost.

Of a track you can then ask for `session.cutOut(track)`, the text on it with `session.readText(track)`, and `session.regions(ids)`: the fewest pictures that show several things, each with a number beside its outline. They also work after a thing left the view. `CameraSession(analysis: CameraAnalysis.fullHd)` cuts them from larger frames. [Pictures and text](https://anilcancakir.com/magic/docs/camera/basics/detectors#pictures-and-text) has the rules; on Android text needs `magic_camera.text=true`.

## Your own widgets on the same camera

A `CameraSession` opens the camera, `CameraView` shows it and `CameraFrame` draws a cut-out. Nothing opens before `start`.

```dart
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  static const CameraWindow _window = CameraWindow.fraction(width: 0.8, height: 0.3);
  static const CodeDetector _codes = CodeDetector(readWindow: _window);

  final CameraSession _session = CameraSession(detect: <CameraDetector>[_codes]);

  @override
  void initState() {
    super.initState();
    unawaited(_session.start());
  }

  @override
  void dispose() {
    unawaited(_session.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CameraView(
    session: _session,
    builder: (BuildContext context, CameraState state) => Stack(
      fit: StackFit.expand,
      children: <Widget>[
        CameraFrame(session: _session, window: _window, detector: _codes),
        Align(
          alignment: Alignment.bottomCenter,
          child: Text(state.of(_codes).codes.map((CameraCode code) => code.value).join(', ')),
        ),
      ],
    ),
  );
}
```

## Replace one part of the page

Every part of `CameraPage` is a builder that gets the state and the actions of the page. Give one, the rest stays:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

const CameraPage page = CameraPage(
  shutterBuilder: _shutter,
  titleBuilder: CameraPage.removed,
  texts: CameraTexts(hint: 'Fit the label in the frame'),
);

Widget _shutter(BuildContext context, CameraPageScope scope) => GestureDetector(
  onTap: scope.capture,
  child: const Text('Snap'),
);
```

The slots are `closeBuilder`, `torchBuilder`, `flashBuilder`, `switchBuilder`, `shutterBuilder`, `recordBuilder`, `titleBuilder`, `hintBuilder` and `frameBuilder`; `builder` replaces the whole layout. Colours, sizes and icons are in `CameraPageStyle`, every word in `CameraTexts`. The [screen page](https://anilcancakir.com/magic/docs/camera/basics/screen) covers them.

## Optional libraries on Android

The code scanner, the classifiers and the text recogniser of Android are ML Kit libraries, the object detector uses LiteRT, and none ships until the app turns it on in its `android/gradle.properties`, for example with `magic_camera.codes=true`:

| Property | Default | Brings |
|---|---|---|
| `magic_camera.codes` | `false` | `CodeDetector`: bar codes and QR codes |
| `magic_camera.labels` | `false` | `LabelDetector`, `LabelDetector.food()` |
| `magic_camera.model` | `false` | `ModelDetector` with your `.tflite` |
| `magic_camera.objects` | `false` | `ObjectDetector` with your `.tflite` (LiteRT) |
| `magic_camera.text` | `false` | `CameraSession.readText`: Latin script |

A detector whose library is off answers `DetectorIssue.missingLibrary`. A release APK measured 44.3 MB with all three off and 92.3 MB with all three on (all ABIs), about 16 MB and 36 MB for arm64 alone. `magic_camera.objects` alone added about 20 MB: 43.6 to 64.0 MB with all ABIs, 16.1 to 36.5 MB for arm64. `magic_camera.text` alone added about 31 MB with all ABIs, 44.1 to 75.6 MB.

## Permissions

| Permission | When |
|---|---|
| `CAMERA` | Merged in from the package |
| `ACCESS_NETWORK_STATE` | Merged in by the CameraX libraries, whatever the switches say |
| `INTERNET` | Merged in by ML Kit once a switch is on |
| `RECORD_AUDIO` | Never declared by this package. An app that records sound adds its own, with `NSMicrophoneUsageDescription` on iOS and macOS and the `com.apple.security.device.audio-input` entitlement on macOS |

## Platforms

| Platform | What reads the picture | Own classifier | Own detection model |
|---|---|---|---|
| iOS, macOS | The system's Vision and Core ML. Nothing extra ships | `.mlmodel` asset | `.mlmodel` or `.mlpackage.tar` asset |
| Android | ML Kit and LiteRT, as switched above | `.tflite` asset | `.tflite` asset |
| Web | The browser's `BarcodeDetector` or `zxing-wasm`; MediaPipe for labels and models | `.tflite` URL | None |

[Platforms](https://anilcancakir.com/magic/docs/camera/guides/platforms) lists what each one does and does not do.

### Web

A browser needs HTTPS or `localhost`. Codes need no set-up: the browser's `BarcodeDetector` reads them where it covers the asked formats, else a bundled `zxing-wasm` does. Its file (about 1 MB) is in every web build and fetched only when needed. `LabelDetector` and `ModelDetector` need the MediaPipe engine and the default model in `web/magic_camera/`, and answer `DetectorIssue.missingLibrary` without them:

```bash
dart run magic:dowel install                      # once; a Magic app has done this already
dart run magic:dowel plugin:install magic_camera
dart run magic:dowel camera:web-vision            # about 11 MB of engine and 5 MB of model
```

## Test

`Camera.fake()` replaces the device; the test plays what the camera sees.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

void main() {
  tearDown(Camera.unfake);

  testWidgets('a code is heard', (WidgetTester tester) async {
    final FakeCamera camera = Camera.fake();
    const CodeDetector codes = CodeDetector();
    final CameraSession session = CameraSession(detect: <CameraDetector>[codes]);
    final List<String> seen = <String>[];
    session.events.listen((CameraEvent event) {
      if (event is CodeEntered) seen.add(event.code.value);
    });
    await session.start();

    camera.seeCode('4006381333931', format: CodeFormat.ean13);
    await tester.pump();

    expect(seen, <String>['4006381333931']);
    await session.dispose();
  });
}
```

See the [testing guide](https://anilcancakir.com/magic/docs/camera/guides/testing).

## For AI coding agents

Rules for an agent writing code against this package.

| Do | Because |
|----|---------|
| Import only `package:magic_camera/magic_camera.dart` | Everything under `src/` is private |
| Add `NSCameraUsageDescription` on iOS and macOS, and the camera entitlement on macOS, before the first run | The system ends an app that asks without the string, and the sandbox keeps the camera from an app without the entitlement |
| Call `session.start()`, and `session.dispose()` in `dispose` | Nothing opens by itself, and a session holds the one camera until it is let go |
| Read `state.value.phase` after `start` | `start` throws nothing for a refused or missing camera; the phase says why |
| Show `state.value.of(detector).issue` | A detector that cannot run is not the same as one that sees nothing |
| Keep the detector object you passed in | Status, `mute` and `AutoCapture` tell detectors apart by identity |
| Before recording with sound, call `Camera.permission(kind: CameraPermissionKind.microphone, ask: true)` | On Android `startRecording` does not ask, it throws `microphoneDenied` |
| Give a `CameraPage` scanner a `shutterBuilder: CameraPage.removed` when you push it on your own typed route | The shutter would pop the route with a `MagicFile`, which a `Route<String>` cannot take |
| Use `Camera.fake()` and `Camera.unfake()` in tests | It runs the same rules as the device |

## Dependencies

`magic`, for `MagicFile` (every photo and video) and `MagicPlatform.isTvOS`. `dowel`, to run the installer and `camera:web-vision`. `crypto`, to check what that command downloads. `web`, for the browser camera. The native camera is the package's own code over CameraX and AVFoundation.

## Links

- [Documentation](https://anilcancakir.com/magic/docs/camera/getting-started/installation): installation, sessions, detectors, screens, testing and platforms
- [API reference](https://pub.dev/documentation/magic_camera/latest/)
- [llms.txt](llms.txt) and the [agent skill](skills/magic-camera/SKILL.md) for AI coding agents: `npx skills add anilcancakir/magic_camera`
- [Changelog](CHANGELOG.md)
- [Report an issue](https://github.com/anilcancakir/magic_camera/issues)
- [Security policy](SECURITY.md)

## License

MIT, see [LICENSE](LICENSE). Built by [Anılcan Çakır](https://anilcancakir.com).
