# Magic Camera Plugin

A camera plugin for Flutter on Android, iOS, macOS and the web: one `CameraSession` that reads codes, recognises labels or the app's own model, finds objects and reads picture signals, takes photos, records video and hands out frames, `CameraView` and `CameraFrame` for an app's own screen, a ready `CameraPage`, and `FakeCamera` for tests. It depends on `magic` for `MagicFile` and `MagicPlatform.isTvOS` only (no provider, no Magic boot), and on `dowel` for the installer. No Material, Cupertino or wind_kit import: the widgets work in any app.

**Version:** 1.1.0 · **Dart:** >=3.13.0 · **Flutter:** >=3.47.0 · The invariant every change keeps: an app that adds the package gets no `RECORD_AUDIO` permission.

## Commands

| Command | Description |
|---------|-------------|
| `flutter test --coverage`, `flutter analyze --no-fatal-infos`, `dart format .`, `flutter pub publish --dry-run` | Tests, static analysis, format, pre-publish check |
| `python3 tool/check-docs.py` | Docs gate; run it after any `doc/` change |
| `node tool/web/run.mjs` | The browser half in a real Chrome with files as the camera's picture, in JavaScript and WebAssembly; `--only <word>` for a part. Run it after a change to `lib/src/web/` or `assets/web/` |

After a change under `android/` or `darwin/`, build an app that depends on the package by path (`flutter build apk --debug`, `flutter build ios --no-codesign --debug`, `flutter build macos --debug`). The `swiftc` programs in `test/darwin/` test `Geometry`, `FrameGate`, `Picture`, `ModelStore`, `Detector`, `ObjectAnalyser`, `Signals`, `Flow`, links, `Composer`, `Tar` and `MovieWriter`; `ci.yml` has the commands. Nothing tests a live camera, so try a change to a session on a device or an emulator, on Android in a release build too.

## Architecture

```
lib/
├── magic_camera.dart            # Barrel export, the only public runtime API
├── cli.dart                     # Flutter-free barrel: the dowel provider only
└── src/
    ├── facades/                 # camera.dart (static facade, Camera.read), fake_camera.dart
    ├── session/                 # camera_session.dart (rules of a session), camera_hub.dart (the one camera: ids, reset, serialised close), detector_runner.dart (rules of one detector), heat_rule.dart (how often objects are looked for on a warm device), track_views.dart (the pictures and text of tracks), text_lines.dart, state, phases, events, auto_capture.dart
    ├── detectors/               # camera_detector.dart (every detector, thresholds and label names per platform), presence.dart (there or gone), camera_result.dart
    ├── tracking/                # Ids and surfaces from point links, without Flutter (tool/replay runs it): tracker.dart, carry.dart, steady.dart (frames held on their things between two looks), assignment.dart, surface.dart, object_rules.dart (finds that go before tracking), views.dart (which frames are kept of a track), region_layout.dart (where outlines and number plates lie); session/object_follower.dart wires it in
    ├── window/                  # camera_viewport.dart (view to picture and back), camera_window.dart
    ├── ui/                      # camera_view.dart, camera_frame.dart, camera_tracks.dart (one render object for all tracks), camera_page.dart (what the page does) with camera_page_layout.dart (how it looks, one method per slot), the styles, texts and default buttons
    ├── platform/                # camera_platform.dart (interface), native_event.dart, channel_camera_platform.dart, web_camera_platform.dart; default_camera_platform.dart picks `_io` or `_web`
    ├── web/                     # The browser half: web_session.dart (one opening), code_reader.dart and vision_reader.dart (one worker each), web_controls.dart, web_recording.dart; reached through `web_camera_platform.dart` only
    ├── camera_device.dart, camera_failure.dart, camera_picture.dart
    └── cli/                     # MagicCameraDowelProvider and `camera:web-vision` (pinned downloads into the app's `web/magic_camera/`); imports `dart:`, the dowel barrel and `package:crypto` only
assets/web/                      # The two workers and an unchanged zxing-wasm; in web builds only, fetched when a detector needs them
android/                         # Kotlin: MagicCameraPlugin (channel), CameraSession (one opening, CameraX), Detectors, Readers (kept for the life of the process), one reader class per optional ML Kit or LiteRT library (ObjectReader), ObjectMath, Signals, Flow, Features, Linking and FrameMemory (pure), Senses, Device (heat, host), ScreenHold, VideoRecording; the pictures of tracks: RawFrame and Nv21 (the one raw frame), PictureStore, Pictures, Composer (pure), TextReader; the manifest with CAMERA; JVM tests in `src/test/`, run with `./gradlew :magic_camera:testDebugUnitTest` in an app
darwin/                          # iOS and macOS Swift: MagicCameraPlugin (channel), CameraSession (one opening), CaptureCamera (AVFoundation), FramePipeline, Detector, ObjectAnalyser with ObjectMath, SignalAnalyser with Signals, FlowAnalyser with Flow (pure), Features, Linking and FrameMemory, Tar, Senses, ScreenHold, MovieWriter, RawFrame, Pictures, Composer (pure) and TextReading; Package.swift and the podspec
install.yaml                     # Post-install message only
tool/make_*_fixtures.py          # The signal, link and region pictures and tiny detection models in test/fixtures, shared by the Swift and Kotlin tests; make_picture_fixtures.py is the reference of how a region is drawn
tool/replay/                     # A movie and detections through the linking, id and view rules, to ids, regions and text lines, on a Mac; ci.yml runs it on a fixture
example/                         # One screen per way to use the camera; `flutter create` adds the platform folders
doc/                             # User docs, published by the docs site: getting-started/, basics/, guides/
skills/magic-camera/             # Agent skill, installed with `npx skills add anilcancakir/magic_camera`
```

## Post-Change Checklist

Sync **before committing**; a change is not done while one of these is stale:

1. **`CHANGELOG.md`**: Add entry under `[Unreleased]` section
2. **`README.md`, `llms.txt` and the `doc/` pages**: Update if features, API, or usage changes
3. **`skills/magic-camera/SKILL.md`**: Update when the API, a rule or a gotcha changes; its `version:` moves with the release
4. **`CLAUDE.md`**: Update the architecture tree when files move, and `.claude/rules/native-contract.md` with the channel
5. **`example/`**: Keep `lib/main.dart` calling the real API

## Development Flow (TDD)

Red, green, refactor: write a failing test, the minimum code to pass it, then clean up with the tests green. The tests, `flutter analyze` and `dart format .` stay clean after every change.

## Testing

- `test/support/fake_camera_channel.dart` stands in for both native halves: it holds an answer back with `gates`, fails with `errors`, and reports with any id. Rules of time and place are tested on `Camera.fake()`, as an app would
- Every rule of time is a `Timer`, so `testWidgets` and `pump` move it. End each test with `session.dispose()`
- `test/cli/camera_dowel_provider_test.dart` holds the CLI tree to `dart:`, the dowel barrel and `package:crypto`, and `install.yaml` to the camera steps

## Key Gotchas

| Mistake | Fix |
|---------|-----|
| Importing Flutter or the runtime barrel from `lib/src/cli/` | The dowel dispatcher is pure Dart; only `dart:`, the dowel barrel and `package:crypto` |
| Raising MediaPipe in `web_vision_command.dart` to 1.0.0 or later | From there on the engine sends usage metrics to Google; 0.10.35 is the last that does not |
| Making or closing an ML Kit client outside of `Readers.kt` | One that starts or closes while another reads can crash the process (googlesamples/mlkit#1083); `Readers.shared` keeps one per kind of work |
| Declaring `RECORD_AUDIO` or writing a usage string through `install.yaml` | The app that records sound adds its own; `install.yaml` only lists the steps |
| `getTransformTo` between two branches of the render tree | It multiplies in the wrong order once one is scaled; go through the screen as `camera_window.dart` does |
| Relative paths in `pubspec_overrides.yaml` | Use absolute ones; the file is never committed |

## Release

1. Open a `release:` PR that bumps `pubspec.yaml`, `darwin/magic_camera.podspec`, `android/build.gradle.kts`, `skills/magic-camera/SKILL.md`, the version placeholder in `.github/ISSUE_TEMPLATE/bug_report.yml` and the `Version:` line above, and promotes `[Unreleased]` in `CHANGELOG.md`.
2. After it merges, tag the merge commit with the bare version (no `v`). `publish.yml` runs from the tag; the pub.dev Admin tab holds repository `anilcancakir/magic_camera`, tag pattern `{{version}}` and push events only.
3. A failed `validate` is fixed forward: delete the tag, fix it on a PR and tag the new merge commit. If only `github-release` fails after pub.dev accepted the version, "Re-run failed jobs", or `gh release create <tag> --title <tag> --latest --verify-tag --notes-file <file>`.
4. The first publish (1.0.0) is a manual `flutter pub publish`, since tag-triggered OIDC cannot create a package.

## CI

- `ci.yml`: analyze, format and tests; `Build android`, `Build ios`, `Build macos` and `Build web` build a `flutter create` app with `example/lib/main.dart` against the package by path, the Apple jobs through both `Package.swift` and the podspec, the web job in JavaScript and WebAssembly. The two Apple jobs run on `master` only, because GitHub's macOS runners are often full: run their steps from `ci.yml` on a Mac before a pull request is merged and write the result into it
- `changelog.yml`: a PR that changes `lib/`, `android/`, `darwin/` or `install.yaml` must change `CHANGELOG.md` (Dependabot, `release:` and `skip-changelog` are exempt)
- `docs-link-check.yml`: `tool/check-docs.py` and lychee. `publish.yml`: version stamps, checks, pana 160/160, OIDC publish, GitHub Release, registry sync
