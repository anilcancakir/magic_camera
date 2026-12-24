# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Added

- The package scaffold, with no camera API yet. Requires Dart 3.13 and Flutter 3.47.
- A native plugin on the `magic_camera` channel for Android (API 24 and later), iOS 15.0 and later and macOS 12.0 and later, which answers `reset` and nothing else.
- The Android manifest entries (`CAMERA`, the camera as an optional feature), merged into the app by Gradle.
- `install.yaml` for `dart run magic:dowel plugin:install magic_camera`, which lists the usage string and the macOS entitlement the app has to add.
