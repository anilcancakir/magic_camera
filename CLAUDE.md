# Magic Camera Plugin

A camera plugin for Flutter on Android, iOS and macOS. Today it is a scaffold: the native plugin answers `reset`, the library exports nothing and there is no camera API. It depends on `magic`, which nothing imports yet, and on `dowel` for the installer.

**Version:** 1.0.0 · **Dart:** >=3.13.0 · **Flutter:** >=3.47.0 · The invariant every change keeps: an app that adds the package gets no `RECORD_AUDIO` permission.

## Commands

| Command | Description |
|---------|-------------|
| `flutter test --coverage`, `flutter analyze --no-fatal-infos`, `dart format .`, `flutter pub publish --dry-run` | Tests, static analysis, format, pre-publish check |
| `python3 tool/check-docs.py` | Docs gate; run it after any `doc/` change |

After a change under `android/` or `darwin/`, build an app that depends on the package by path (`flutter build apk --debug`, `flutter build ios --no-codesign --debug`, `flutter build macos --debug`). The `swiftc` programs in `test/darwin/` test `Geometry`, `FrameGate`, `Picture`, `ModelStore`, `Detector` and `MovieWriter`; `ci.yml` has the commands. Nothing tests a live camera, so try a change to a session on a device or an emulator, on Android in a release build too.

## Architecture

```
lib/
├── magic_camera.dart            # Barrel export, the only public runtime API; exports nothing yet
├── cli.dart                     # Flutter-free barrel: the dowel provider only
└── src/
    └── cli/                     # MagicCameraDowelProvider; imports `dart:` and the dowel barrel only
android/                         # Kotlin: MagicCameraPlugin, and the manifest with CAMERA
darwin/                          # iOS and macOS Swift: MagicCameraPlugin (channel), CameraSession (one opening), CaptureCamera (AVFoundation), FramePipeline, Detector, MovieWriter; Package.swift and the podspec
install.yaml                     # Post-install message only
example/                         # One page; `flutter create` adds the platform folders
doc/                             # User docs, published by the docs site: getting-started/
skills/magic-camera/             # Agent skill, installed with `npx skills add anilcancakir/magic_camera`
```

## Native Contract

One `MethodChannel`, `magic_camera`. Every other method answers "not implemented".

| Direction | Method | Arguments | Answer |
|-----------|--------|-----------|--------|
| Dart to native | `reset` | none | null |

## Post-Change Checklist

Sync **before committing**; a change is not done while one of these is stale:

1. **`CHANGELOG.md`**: Add entry under `[Unreleased]` section
2. **`README.md`, `llms.txt` and the `doc/` pages**: Update if features, API, or usage changes
3. **`skills/magic-camera/SKILL.md`**: Update when the API, a rule or a gotcha changes; its `version:` moves with the release
4. **`CLAUDE.md`**: Update the architecture tree when files move, and the Native Contract table with the channel
5. **`example/`**: Keep `lib/main.dart` calling the real API

## Development Flow (TDD)

Red, green, refactor: write a failing test, the minimum code to pass it, then clean up with the tests green. The tests, `flutter analyze` and `dart format .` stay clean after every change.

## Testing

- `test/cli/camera_dowel_provider_test.dart` holds the CLI tree to `dart:` and the dowel barrel, and `install.yaml` to the camera steps

## Key Gotchas

| Mistake | Fix |
|---------|-----|
| Importing Flutter or the runtime barrel from `lib/src/cli/` | The dowel dispatcher is pure Dart; only `dart:` and the dowel barrel |
| Declaring `RECORD_AUDIO` or writing a usage string through `install.yaml` | The app that records sound adds its own; `install.yaml` only lists the steps |
| Relative paths in `pubspec_overrides.yaml` | Use absolute ones; the file is never committed |

## Release

1. Open a `release:` PR that bumps `pubspec.yaml`, `darwin/magic_camera.podspec`, `android/build.gradle.kts`, `skills/magic-camera/SKILL.md`, the version placeholder in `.github/ISSUE_TEMPLATE/bug_report.yml` and the `Version:` line above, and promotes `[Unreleased]` in `CHANGELOG.md`.
2. After it merges, tag the merge commit with the bare version (no `v`). `publish.yml` runs from the tag; the pub.dev Admin tab holds repository `anilcancakir/magic_camera`, tag pattern `{{version}}` and push events only.
3. A failed `validate` is fixed forward: delete the tag, fix it on a PR and tag the new merge commit. If only `github-release` fails after pub.dev accepted the version, "Re-run failed jobs", or `gh release create <tag> --title <tag> --latest --verify-tag --notes-file <file>`.
4. The first publish (1.0.0) is a manual `flutter pub publish`, since tag-triggered OIDC cannot create a package.

## CI

- `ci.yml`: analyze, format and tests; `Build android`, `Build ios` and `Build macos` build a `flutter create` app with `example/lib/main.dart` against the package by path, the Apple jobs through both `Package.swift` and the podspec
- `changelog.yml`: a PR that changes `lib/`, `android/`, `darwin/` or `install.yaml` must change `CHANGELOG.md` (Dependabot, `release:` and `skip-changelog` are exempt)
- `docs-link-check.yml`: `tool/check-docs.py` and lychee. `publish.yml`: version stamps, checks, pana 160/160, OIDC publish, GitHub Release, registry sync
