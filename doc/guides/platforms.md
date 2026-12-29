# Platforms

What Android, iOS, macOS and the web do and do not do, the picture sizes, the permissions and the web set-up.

- [Support](#support)
- [Sizes](#sizes)
- [Android](#android)
- [iOS and macOS](#apple)
- [Web](#web)
- [Permissions](#permissions)
- [Related Documentation](#related-documentation)

<a name="support"></a>
## Support

| | Android | iOS | macOS | Web |
|:--|:--|:--|:--|:--|
| Versions | 7.0 (API 24)+ | 15.0+ | 12.0+ | HTTPS or `localhost` |
| Codes | ML Kit | Vision | Vision | `BarcodeDetector` or `zxing-wasm` |
| Labels | ML Kit | Vision | Vision | MediaPipe |
| Own classifier | `.tflite` | `.mlmodel` | `.mlmodel` | `.tflite` |
| Own detection model | LiteRT, `.tflite` | Core ML | Core ML | None |
| Signals | Yes | Yes | No gravity or lens angle | None |
| Heat | Android 10+ | Yes | Yes | None |
| Torch, zoom, exposure, focus | Where the camera has them | Where the camera has them | No zoom or exposure | Where the browser offers them for the camera |
| Photo flash | Where the camera has a flash unit | Where the camera has one | macOS 13+, where the camera has one | None |
| Video | MP4, H.264 | MP4, H.264 | MP4, H.264 | MP4 or WebM, what the browser records |

tvOS, Windows and Linux answer `Camera.isSupported` false, and a session there is `CameraUnavailable(unsupportedPlatform)`. A detector that has no way to run on a platform says so in its issue: "not supported" is never "nothing there".

A `ModelDetector` is a classifier of the whole picture; an `ObjectDetector` gives places, see [Detectors](../basics/detectors.md#objects). Its [tracks](../basics/detectors.md#tracks) and [surfaces](../basics/detectors.md#surfaces) are on Android, iOS and macOS, with code of the package itself: they add no library.

<a name="sizes"></a>
## Sizes

A `CameraResolution` asks for a size, and the device answers with the closest it has.

| | `medium` | `high` (default) | `max` |
|:--|:--|:--|:--|
| Android preview and analysis (4:3) | 960x720 | 1440x1080 | 1440x1080 |
| Android photo | about 1920x1440 | about 4000x3000 | The largest |
| Android video | HD | Full HD | Full HD |
| iOS, macOS picture | 1280x720 | 1920x1080 | 4K with video, else the camera's photo size |
| iOS 16+, macOS 13+ photo | The largest up to 4300 px wide | The same | The largest |
| Web picture and photo | 1280x720 | 1920x1080 | 3840x2160 |

On the web the photo is a frame of the picture. `maxSide` of `capture` scales a photo down after the crop.

<a name="android"></a>
## Android

ML Kit and LiteRT are optional and switched per app in `android/gradle.properties`:

| Property | Default | Brings |
|:---------|:--------|:-------|
| `magic_camera.codes` | `false` | `CodeDetector` |
| `magic_camera.labels` | `false` | `LabelDetector` |
| `magic_camera.model` | `false` | `ModelDetector` |
| `magic_camera.objects` | `false` | `ObjectDetector` (LiteRT, on the graphics chip or the processor) |
| `magic_camera.text` | `false` | `CameraSession.readText` (ML Kit, Latin script) |

A detector whose library is off answers `DetectorIssue.missingLibrary`. A release APK measured 44.3 MB with all three off and 92.3 MB with all three on (all ABIs), about 16 MB and 36 MB for arm64 alone. `magic_camera.objects` alone added about 20 MB: 43.6 to 64.0 MB with all ABIs, 16.1 to 36.5 MB for arm64. `magic_camera.text` alone added about 31 MB with all ABIs, 44.1 to 75.6 MB.

What a detector loads on its first use stays in memory until the app's process ends: ML Kit can crash an app when one of its models closes while another one reads.

- Where a device cannot analyse, preview, take photos and record at once, detectors answer `pausedWhileRecording` during a recording and come back after it. Some such devices also take no photo while they record: `capture` throws `unsupported`.
- The app in the background closes the camera. A lost camera is reported as `inUse`, `disconnected` or `failed`.
- `startRecording(audio: true)` needs the microphone permission already granted: ask with `Camera.permission` first.

<a name="apple"></a>
## iOS and macOS

Vision, Core ML and AVFoundation are the system's: nothing extra ships with the app, and there is no switch to set.

- A Mac has no zoom or exposure control. Its built-in camera is listed as `front`, so its preview is mirrored; the photo is not.
- On an iPhone with an ultra-wide lens the back camera zooms out to it, `minZoom` 0.5. The lens changes with the zoom only: something near or dark does not switch it, so 1 is the main one. The telephoto lens is not part of it; open it by its `cameraId`. For `CameraResolution.max` without video, and where the two lenses together do not give the asked size of the frames, the main one is opened alone and `minZoom` is 1.
- On iPad, multitasking camera access is enabled where the system supports it (iOS 16+), else the session is `CameraInterrupted(multitasking)`.
- An own `.mlmodel` or `.mlpackage.tar` is compiled once on the device and cached by its content.
- Gravity comes from Core Motion's device motion, which needs no `NSMotionUsageDescription`.

<a name="web"></a>
## Web

The camera needs HTTPS or `localhost`, in JavaScript and WebAssembly builds. Preview, photos, video, codes and frames need no set-up.

- Codes: the browser's `BarcodeDetector` reads them where it knows every format asked for, else a bundled `zxing-wasm` does. Its file, about 1 MB, is in every web build and fetched only when needed.
- Labels and own model: opt-in, run `dart run magic:dowel camera:web-vision`, see [Installation](../getting-started/installation.md#web). Without it the detectors answer `missingLibrary`.
- A photo with `flash: CameraFlash.on` throws `unsupported`.
- A `MagicFile` from the browser has no `path`; read its bytes.
- `Camera.cameras()` names the cameras only once the person has allowed the camera.
- No browser tells when another program lets go of the camera: after an `inUse` interruption, call `start` again.

<a name="permissions"></a>
## Permissions

| Permission | Where it comes from |
|:-----------|:--------------------|
| `CAMERA` | The package's manifest, merged in |
| `ACCESS_NETWORK_STATE` | The CameraX libraries, also with every switch off |
| `INTERNET` | ML Kit, once a switch is on |
| `RECORD_AUDIO` | Never from this package. An app that records sound adds its own |

iOS and macOS need `NSCameraUsageDescription`, a sandboxed macOS app the camera entitlement, and sound needs the microphone string and entitlement, see [Installation](../getting-started/installation.md). A browser asks itself.

<a name="related-documentation"></a>
## Related Documentation

- [Installation](../getting-started/installation.md): the steps per platform.
- [Detectors](../basics/detectors.md): what reads the picture.
- [Session](../basics/session.md): controls, photos and video.
