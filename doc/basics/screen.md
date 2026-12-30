# Screen

Show a camera: the ready full screen page with replaceable parts, or `CameraView`, `CameraFrame` and `CameraTracks` under your own widgets.

- [Basic Usage](#basic-usage)
- [Quick Reference](#quick-reference)
- [Camera Page](#camera-page)
- [Slots](#slots)
- [Style and Texts](#style-and-texts)
- [Camera View](#camera-view)
- [Camera Frame](#camera-frame)
- [Camera Tracks](#camera-tracks)
- [Windows](#windows)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="basic-usage"></a>
## Basic Usage

```dart
import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;
import 'package:magic_camera/magic_camera.dart';

Future<MagicFile?> takePhoto(BuildContext context) => Camera.open(context);
```

`Camera.open` pushes `CameraPage` on the nearest navigator with a fade and answers the photo or video, or `null` when the person closed it. The widgets need no Material app.

<a name="quick-reference"></a>
## Quick Reference

| Name | Role |
|:-----|:-----|
| `Camera.open(context, page: CameraPage(...))` | Full screen camera, answers a file |
| `CameraPage` | The page itself, to push or embed |
| `CameraView(session, fit, mirrored, builder)` | The live picture of a session |
| `CameraFrame(session, window or child, detector, style)` | A cut-out with a scrim |
| `CameraWindow` | A part of the view |
| `CameraViewport` | Picture places to view places and back |

<a name="camera-page"></a>
## Camera Page

Without a `session` the page makes one from `detect`, `lens`, `cameraId`, `resolution`, `video`, `audio`, `autoCapture`, `cropWindow`, `followLifecycle` and `keepScreenOn`, starts it and disposes it. With your `session` it shows and drives it, and neither starts nor disposes it: call `start` and `dispose` yourself.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> recordClip(BuildContext context) async {
  await Camera.open(
    context,
    page: const CameraPage(
      video: true,
      maxDuration: Duration(seconds: 15),
      texts: CameraTexts(title: 'Record a clip'),
    ),
  );
}
```

| Parameter | Default | Meaning |
|:----------|:--------|:--------|
| `crop` | `window` if the session has a `cropWindow`, else `none` | What the shutter keeps |
| `maxSide`, `quality` | none, 90 | As in `capture` |
| `flash` | `CameraFlash.off` | How the flash fires until the person changes it |
| `maxDuration` | none | The longest video |
| `fit`, `mirrored` | `BoxFit.cover`, null | As in `CameraView` |
| `focusOnTap`, `zoomOnPinch` | true | Gestures over the picture |
| `onCapture`, `onClose` | null | Answer there instead of popping the route |
| `onEvent` | null | Every event of the session, before the page acts on it |
| `onError` | null | Every failure of a button, gesture, start or automatic photo. Null reports it to `FlutterError.reportError` |

A photo from the shutter or `AutoCapture`, and a video that ends (an interruption too), go to `onCapture`, or pop the route with the file. A detector never closes the page. A tall page has its buttons at the bottom, a wide one at the side.

A denied, unavailable or interrupted camera shows the message of `CameraTexts` with a `retry` button that calls `session.start()`; a platform without a camera gets no button. The default buttons take the focus and answer Space and Enter.

<a name="slots"></a>
## Slots

A slot is `Widget Function(BuildContext context, CameraPageScope page)`. `page` holds `session`, `state`, `flash` and the actions `close`, `toggleTorch`, `cycleFlash`, `switchCamera`, `capture` and `toggleRecording`; an action is null while it cannot be taken. `capture` is null while a video is recorded.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

const CameraPage page = CameraPage(
  shutterBuilder: _shutter,
  titleBuilder: CameraPage.removed,
);

Widget _shutter(BuildContext context, CameraPageScope scope) => GestureDetector(
  onTap: scope.capture,
  child: const Text('Snap'),
);
```

| Slot | Shown |
|:-----|:------|
| `closeBuilder` | Always |
| `torchBuilder`, `flashBuilder`, `switchBuilder` | Where the camera has the ability |
| `shutterBuilder` | Always |
| `recordBuilder` | With `video: true` and a camera that records |
| `titleBuilder`, `hintBuilder` | Always; the default shows the text, or nothing |
| `frameBuilder` | Fills the view. The default frame is there only when the session has a `cropWindow`, a code `readWindow` or a detector that is not a `FrameSampler` |
| `builder` | Replaces the whole layout; put a `CameraView` of `page.session` in it |

`CameraPage.removed` leaves a slot out.

<a name="style-and-texts"></a>
## Style and Texts

`CameraPageStyle` sets `backgroundColor`, `foregroundColor`, `buttonColor`, `recordColor`, `buttonSize` (48), `iconSize` (24), `shutterSize` (72), `spacing` (16), `padding`, `textStyle`, `titleStyle`, `frame` and the icons `closeIcon`, `torchOnIcon`, `torchOffIcon`, `flashOffIcon`, `flashOnIcon`, `flashAutoIcon`, `switchIcon`, `recordIcon` and `stopIcon`.

`CameraTexts` holds every word the page shows or says to a screen reader, in English by default: `title`, `hint`, `denied`, `settingsHint`, `unavailable`, `interrupted`, `retry` ('Try again'), `close`, `torchOn`, `torchOff`, `flashOff`, `flashOn`, `flashAuto`, `switchCamera`, `shutter`, `startRecording`, `stopRecording`, `present`, `recordingStarted` and `recordingStopped`. A null one is left out.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

const CameraPage styled = CameraPage(
  style: CameraPageStyle(
    recordColor: Color(0xFFB91C1C),
    frame: CameraFrameStyle(shape: CameraFrameShape.oval),
  ),
  texts: CameraTexts(shutter: 'Fotoğraf çek', hint: 'Yüzünüzü ortalayın'),
);
```

<a name="camera-view"></a>
## Camera View

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

class Preview extends StatelessWidget {
  const Preview({super.key, required this.session});

  final CameraSession session;

  @override
  Widget build(BuildContext context) => CameraView(
    session: session,
    builder: (BuildContext context, CameraState state) =>
        Center(child: state.isLive ? const SizedBox() : const Text('Starting')),
  );
}
```

`CameraView` has no look of its own and neither starts nor stops the session. It takes all the room it is given, so that room must be bounded. It cuts off what reaches over its edges with `BoxFit.cover`, and mirrors the front camera unless `mirrored` says otherwise; the photo is not affected. `builder` runs also while there is no picture.

Several views may show one session, as a camera page over a screen does. The one attached last decides the viewport, which `crop: CameraCrop.preview`, `focusOn` and windows use; once it is gone, the one before it counts again.

A `CameraViewport` places a code in the view:

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Rect? placeOf(CameraSession session, CameraCode code) =>
    session.viewport?.toView(code.bounds);
```

<a name="camera-frame"></a>
## Camera Frame

Give a frame a `window` or a `child`, not both. It takes the colour `activeColor` while `detector` has something present, or `isActive` is true. Pointers pass through it.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

class Scanner extends StatefulWidget {
  const Scanner({super.key});

  @override
  State<Scanner> createState() => _ScannerState();
}

class _ScannerState extends State<Scanner> {
  final GlobalKey _hole = GlobalKey();
  late final CodeDetector _codes = CodeDetector(readWindow: CameraWindow.of(_hole));
  late final CameraSession _session = CameraSession(detect: <CameraDetector>[_codes]);

  @override
  void initState() {
    super.initState();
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
      detector: _codes,
      child: SizedBox(key: _hole, width: 280, height: 160),
    ),
  );
}
```

`CameraFrameStyle` sets `shape` (`rectangle`, `oval`), `border` (`corners`, `full`), `radius` (16), `cornerLength` (28), `strokeWidth` (4), `idleColor`, `activeColor`, `scrimColor`, `duration` (200 ms) and `curve`. An oval always has a full border.

<a name="camera-tracks"></a>
## Camera Tracks

Puts a widget of yours on every [tracked thing](detectors.md#tracks), at its place and size, and moves it with the picture.

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Widget namedThings(CameraSession session, ObjectDetector things) => CameraView(
  session: session,
  builder: (BuildContext context, CameraState state) => CameraTracks(
    session: session,
    detector: things,
    builder: (BuildContext context, CameraTrack track) =>
        track.isConfirmed ? Text('${track.id} ${track.object.label}') : const SizedBox.shrink(),
  ),
);
```

- Put it in the `builder` of the `CameraView` of the same session, so that it covers exactly the view. `detector` is one with `follow: true`.
- `builder` gets the box of the track as its size and runs when the tracks change, not for every shown frame. Only tracks in view are built. Without a `builder`, each confirmed track gets a thin rounded frame.
- `shows` says which tracks get a frame. `shows: (track) => track.isConfirmed || track.sightings >= 2` shows a thing from its second sighting.
- What moves the places depends on the session:

| In the session | The places |
|:---------------|:-----------|
| `FlowDetector` | Each stays on its own thing on every shown frame, also while the phone turns. A widget fades in, and fades out when its thing is covered or gone |
| `SignalDetector` only | All move together with the picture |
| Neither | They jump with each frame of the object detector |

A `FlowDetector` that stops reporting hands over to the next row. It works on every frame of the camera, so judge it in a profile or release build: a debug build on Apple is far too slow for it.

<a name="windows"></a>
## Windows

| Window | Is |
|:-------|:---|
| `CameraWindow.fraction(width:, height:, alignment:)` | A share of the view, from 0 to 1; without a view a share of the picture |
| `CameraWindow.rect(rect)` | Logical pixels from the top left of the view |
| `CameraWindow.of(key, inflate:)` | What the widget with `key` covers, `inflate` pixels larger |

A window is placed each time it is needed, so it follows a widget that moves or scales. It limits codes as `CodeDetector.readWindow`, and a photo as `CameraSession.cropWindow` with `crop: CameraCrop.window`. It does not limit a video.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:--------|:----|
| `CameraView` inside an unbounded `Column` | Give it bounded room, for example with `Expanded` |
| Passing a `session` to `CameraPage` without starting it | Call `session.start()` |
| Popping the route of a `Camera.open` with a value that is not a `MagicFile` | Its route answers `MagicFile`; pop it without a value and keep your own |
| A scanner on your own `Route<String>` with the default shutter | The shutter pops the route with a `MagicFile`. Use `shutterBuilder: CameraPage.removed` or give `onCapture` |
| Expecting the default frame with no detector and no window | There is nothing to aim at, so there is none |
| `CameraTracks` shows nothing | The detector needs `follow: true`, and the default frame waits for a confirmed track |
| `CameraTracks` widgets lag behind on a phone | Add `const FlowDetector()` to the session's `detect` |

<a name="related-documentation"></a>
## Related Documentation

- [Session](session.md): what the widgets show.
- [Detectors](detectors.md): read windows and labels.
- [Testing](../guides/testing.md): testing a page.
