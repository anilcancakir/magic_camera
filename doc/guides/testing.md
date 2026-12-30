# Testing

Test code that uses the camera without a device or a mocking library: `Camera.fake` replaces it, and the test plays what it sees.

- [A Session](#a-session)
- [Rules of Time](#rules-of-time)
- [A Camera Page](#a-camera-page)
- [What the Camera Is](#what-the-camera-is)
- [What Happens to the Camera](#what-happens-to-the-camera)
- [Assertions](#assertions)
- [Resetting the Static](#resetting-the-static)
- [Related Documentation](#related-documentation)

<a name="a-session"></a>
## A Session

Use `testWidgets`: a session follows the app's lifecycle, and `pump` moves its timers.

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
    camera.assertOpen();
    await session.dispose();
  });
}
```

Each `see` is one analysed frame, and only detectors of that kind hear it. It throws a `StateError` while no session has the camera open. Call `session.dispose()` at the end of every test.

| Member | What it plays |
|:-------|:--------------|
| `seeCode(value, format:, bounds:)` | One frame with one code, in the middle by default |
| `seeCodes(codes)` | One frame with several codes |
| `seeLabels(map)`, `seeClasses(map)` | One frame for label or model detectors, confidence by label |
| `seeFood()` | One frame `LabelDetector.food()` takes for food |
| `seeObjects(objects, took:, unit:, age:)` | One frame for the `ObjectDetector`s; an empty `label` is named by the detector |
| `seeTracks(boxes, label:, unconfirmed:, age:)` | One frame for the `ObjectDetector`s that follow: boxes by id. An id that is missing left, one named again came back |
| `joinTracks(kept, gone)` | Two ids turn out to be one thing |
| `seeSurface(id, points, confidence:)`, `loseSurface(id)` | A followed surface, `id` as `session.follow` answered |
| `seeSignals(signals)` | One frame for the `SignalDetector`s, 100 ms after the one before on the fake camera's clock; `age` counts back from it |
| `seePoints(points, after:)` | One frame for the `FlowDetector`, 33 ms after the one before: places by number. One that is left out is lost |
| `seeNothing()` | One empty frame for every detector but the signals and the points |
| `sendFrame(bytes, size:)` | A frame for the `FrameSampler`s |
| `setStored(codes:, labels:, objects:, issue:)` | What `Camera.read` finds |
| `prepared` | The model files `Camera.prepare` was asked for |
| `setTrackPicture(id, bytes)`, `setText(id, lines)` | What `cutOut`, `regions` and `readText` answer for a track |
| `viewDelay`, `viewFailure` | How long they take, and why they fail |
| `framesKept` | How many whole frames are held for them, at most 6 |

<a name="rules-of-time"></a>
## Rules of Time

A label is present after two frames that show it with `appearAfter` between them, and gone after two frames without it with `leaveAfter` between them.

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

void main() {
  tearDown(Camera.unfake);

  testWidgets('food appears and leaves', (WidgetTester tester) async {
    final FakeCamera camera = Camera.fake();
    const LabelDetector food = LabelDetector.food();
    final CameraSession session = CameraSession(detect: <CameraDetector>[food]);
    await session.start();

    camera.seeFood();
    await tester.pump(const Duration(milliseconds: 300));
    camera.seeFood();
    expect(session.state.value.of(food).isPresent, isTrue);

    camera.seeNothing();
    await tester.pump(const Duration(milliseconds: 600));
    camera.seeNothing();
    expect(session.state.value.of(food).isPresent, isFalse);

    await session.dispose();
  });
}
```

In a Flutter test the platform is Android, so the Android rule of a `LabelDetector` applies; `debugDefaultTargetPlatformOverride` tries another one.

<a name="a-camera-page"></a>
## A Camera Page

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

void main() {
  tearDown(Camera.unfake);

  testWidgets('the automatic photo closes the page', (WidgetTester tester) async {
    final FakeCamera camera = Camera.fake();
    const CodeDetector codes = CodeDetector();
    late BuildContext root;

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (BuildContext context, _, _) => builder(context),
        ),
        home: Builder(
          builder: (BuildContext context) {
            root = context;

            return const SizedBox.expand();
          },
        ),
      ),
    );
    final Future<Object?> result = Camera.open(
      root,
      page: const CameraPage(
        detect: <CameraDetector>[codes],
        autoCapture: AutoCapture(on: codes),
      ),
    );
    await tester.pumpAndSettle();

    for (int i = 0; i < 12; i++) {
      camera.seeCode('A');
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();

    expect(await result, isNotNull);
    camera.assertCaptured();
    camera.assertClosed();
  });
}
```

<a name="what-the-camera-is"></a>
## What the Camera Is

`Camera.fake` takes the answers, and the returned `FakeCamera` changes the rest.

| Argument or setter | Default | Answers |
|:-------------------|:--------|:--------|
| `supported` | `true` | `Camera.isSupported` |
| `permission` | `CameraPermission.granted` | A denied one makes `start` end in `CameraDenied` |
| `microphone` | `CameraPermission.granted` | A recording with sound throws `microphoneDenied` otherwise |
| `openingTime` | zero | How long a session stays in `CameraOpening` |
| `cameras` | a back and a front camera | `Camera.cameras` |
| `abilities` | everything | What the controls allow |
| `pictureSize` | 1080 by 1920 | The picture |
| `permission` | as given to `Camera.fake` | A new answer during the test, as after a visit to the settings |
| `openFailure`, `captureFailure` | none | A `CameraFailure` for every opening or capture from now on |
| `photo`, `video` | a small fake file | What a capture and a recording answer; `video` null is not playable |

<a name="what-happens-to-the-camera"></a>
## What Happens to the Camera

| Member | What it plays |
|:-------|:--------------|
| `interrupt(reason)` | The camera is taken away, a recording ending with it |
| `endInterruption()` | The cause is gone |
| `setIssue(kind, issue)` | The detectors of a `DetectorKind` stop for `issue`, or run again for null |
| `turn(size)` | The device turns |
| `setHeat(heat)` | The device says how warm it is |

<a name="assertions"></a>
## Assertions

| Member | Passes when |
|:-------|:------------|
| `assertOpen()`, `assertClosed()` | The camera is open, or not |
| `assertCaptured([times])` | That many photos were asked for, 1 by default |
| `assertNothingCaptured()` | No photo was asked for |

Each throws an `AssertionError`. `isOpen`, `isRecording`, `lens`, `timesOpened` and `captures` (each a `CaptureRequest`) are there to read.

<a name="resetting-the-static"></a>
## Resetting the Static

The fake is a static and stays until `Camera.unfake()`, so call that in `tearDown`. Install it before the session starts. A custom `photo` is a `MagicFile` of `magic`, so a test that sets one imports `package:magic/magic.dart`.

<a name="related-documentation"></a>
## Related Documentation

- [Session](../basics/session.md): what is under test.
- [Detectors](../basics/detectors.md): the rules the fake runs.
- [Screen](../basics/screen.md): the page under test.
