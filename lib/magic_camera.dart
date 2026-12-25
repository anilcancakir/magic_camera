/// One camera session for Flutter on Android, iOS and macOS: a live picture
/// that reads codes, recognises things, takes photos, records video and hands
/// out frames, with `FakeCamera` for tests.
library;

export 'src/camera_device.dart';
export 'src/camera_failure.dart';
export 'src/camera_picture.dart';
export 'src/detectors/camera_detector.dart';
export 'src/detectors/camera_result.dart';
export 'src/facades/camera.dart';
export 'src/facades/fake_camera.dart';
export 'src/platform/camera_platform.dart' show CaptureRequest, DetectorKind;
export 'src/session/auto_capture.dart';
export 'src/session/camera_event.dart';
export 'src/session/camera_phase.dart';
export 'src/session/camera_session.dart';
export 'src/session/camera_state.dart';
export 'src/window/camera_viewport.dart';
export 'src/window/camera_window.dart';
