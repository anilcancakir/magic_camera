/// One camera session for Flutter on Android, iOS, macOS and in the browser: a
/// live picture that reads codes, recognises things, takes photos, records
/// video and hands out frames, with `FakeCamera` for tests.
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
export 'src/tracking/object_rules.dart' show ObjectRules;
export 'src/ui/camera_frame.dart';
export 'src/ui/camera_frame_style.dart';
export 'src/ui/camera_page.dart';
export 'src/ui/camera_page_scope.dart';
export 'src/ui/camera_page_style.dart';
export 'src/ui/camera_texts.dart';
export 'src/ui/camera_tracks.dart';
export 'src/ui/camera_view.dart';
export 'src/window/camera_viewport.dart';
export 'src/window/camera_window.dart';
