# Installation

Add `magic_camera` to a Flutter app, write the camera usage string of iOS and macOS, add the macOS entitlement and set up the web.

- [Install](#install)
- [Requirements](#requirements)
- [iOS](#ios)
- [macOS](#macos)
- [Android](#android)
- [Web](#web)
- [Video With Sound](#video-with-sound)
- [Verify](#verify)
- [Related Documentation](#related-documentation)

<a name="install"></a>
## Install

```bash
flutter pub add magic_camera
```

Import `package:magic_camera/magic_camera.dart`, the only barrel; everything under `src/` is private. `Camera` is a static facade: there is no provider to register and no config. Photos and videos are `MagicFile`, which comes from `magic`; to name the type, add `magic` to your own `pubspec.yaml`. In a Magic app you can also run the installer, which registers the package with dowel and prints the steps below:

```bash
dart run magic:dowel plugin:install magic_camera
```

<a name="requirements"></a>
## Requirements

| Requirement | Value |
|:------------|:------|
| Dart | `>=3.13.0` |
| Flutter | `>=3.47.0` |
| Android | 7.0 (API 24) and later |
| iOS | 15.0 and later |
| macOS | 12.0 and later |
| Web | A page over HTTPS or from `localhost`, in a JavaScript or WebAssembly build |
| Dependencies | `magic`, `dowel`, `crypto` and `web`, pulled in automatically. The app does not have to be a Magic app, but `magic` brings its own dependencies, such as `go_router`, `dio` and `flutter_secure_storage`, and their versions must fit the app's |
| CocoaPods | Works for this package, but `magic` brings `app_settings`, which has no podspec from 8.0.0 on. An app that builds with a `Podfile` adds `app_settings: ^7.0.0` to its own dependencies. Swift Package Manager needs nothing |
| Linux and Windows | The package answers "not supported" there. Through `magic`, a Linux build needs `libsecret-1-dev` and a Windows build the C++ ATL component |

<a name="ios"></a>
## iOS

Say in `ios/Runner/Info.plist` why the app uses the camera, in the app's own words:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

The system shows the text in its permission prompt, and ends an app that asks without it. The installer does not write it, because the words are the app's. An app in more than one language translates them in `InfoPlist.strings`.

<a name="macos"></a>
## macOS

Add the same usage string to `macos/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>The camera sees what you point it at.</string>
```

A sandboxed app, as `flutter create` makes it, also needs the camera entitlement, in both `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.device.camera</key>
<true/>
```

<a name="android"></a>
## Android

Nothing to do for the camera. The package's own `AndroidManifest.xml` carries `android.permission.CAMERA` and `android.hardware.camera.any` as not required, and Gradle merges them into the app.

Codes, labels and your own classifier each need an ML Kit library, a detection model needs LiteRT, and none ships by default. Turn on what the app uses in its `android/gradle.properties`:

```properties
magic_camera.codes=true
magic_camera.labels=true
magic_camera.model=true
magic_camera.objects=true
magic_camera.text=true
```

`magic_camera.objects` brings LiteRT 1.4.2 (`litert` and `litert-gpu`) for an `ObjectDetector`. It builds with the Kotlin plugin 2.2 or later that the package needs anyway, and its R8 rules come with the package. An app that already has another TensorFlow Lite library, such as `org.tensorflow:tensorflow-lite`, would ship the same classes twice.

`magic_camera.text` brings ML Kit text recognition for Latin script, with its model in the app, for [`readText`](../basics/detectors.md#pictures-and-text).

A detector whose library is off answers `DetectorIssue.missingLibrary`. See [Platforms](../guides/platforms.md#android) for what each one adds.

<a name="web"></a>
## Web

A browser needs HTTPS or `localhost`. Preview, photos, video and codes need nothing else; `ObjectDetector`, `SignalDetector` and `FlowDetector` do not run in a browser. `LabelDetector` and `ModelDetector` need an engine and a model in the app's `web/magic_camera/`:

```bash
dart run magic:dowel install
dart run magic:dowel plugin:install magic_camera
dart run magic:dowel camera:web-vision
```

The first command scaffolds dowel into the app (`bin/`, `lib/app/`) so that a plugin's commands are found; a Magic app that ran `magic:install` has it and skips it. `camera:web-vision` downloads about 11 MB of MediaPipe engine and 5 MB of model, checks each against a pinned SHA-256, and writes nothing when one fails. Commit the folder, or run the command before each web build. Without it those detectors answer `DetectorIssue.missingLibrary`.

<a name="video-with-sound"></a>
## Video With Sound

The package records no sound unless you ask and declares no audio permission. An app that records sound adds:

| Platform | Add |
|:---------|:----|
| Android | `<uses-permission android:name="android.permission.RECORD_AUDIO" />` in the app's manifest |
| iOS, macOS | `NSMicrophoneUsageDescription` in `Info.plist` |
| macOS | `com.apple.security.device.audio-input` in both entitlement files |

On Android, ask for the microphone before you record. See [Video](../basics/session.md#video).

<a name="verify"></a>
## Verify

```dart
import 'package:flutter/widgets.dart';
import 'package:magic_camera/magic_camera.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Camera.isSupported) debugPrint('${await Camera.cameras()}');
}
```

It prints the cameras of the device and asks for no permission. In a browser, the list is short of names until the camera was allowed.

<a name="related-documentation"></a>
## Related Documentation

- [Session](../basics/session.md): opening, the state, the controls, photos and video.
- [Detectors](../basics/detectors.md): codes, labels, your own model and frames.
- [Screen](../basics/screen.md): the ready page and your own widgets.
- [Platforms](../guides/platforms.md): what each platform does.
