import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_failure.dart';
import '../camera_picture.dart';
import 'camera_platform.dart';
import 'native_event.dart';

/// The browser, which has no camera half yet: everything answers unsupported.
class WebCameraPlatform implements CameraPlatform {
  static const CameraException _unsupported = CameraException(
    CameraFailure.unsupported,
    'magic_camera has no camera on the web yet.',
  );

  @override
  bool get isSupported => false;

  @override
  Stream<NativeEvent> get events => const Stream<NativeEvent>.empty();

  @override
  Future<void> reset() async {}

  @override
  Future<List<CameraDevice>> cameras() async => throw _unsupported;

  @override
  Future<CameraPermission> permission(
    CameraPermissionKind kind, {
    required bool ask,
  }) async => throw _unsupported;

  @override
  Future<CameraPicture> open(OpenRequest request) async => throw _unsupported;

  @override
  Future<void> close(int id) async => throw _unsupported;

  @override
  Future<void> setDetectors(int id, List<DetectorRequest> detectors) async =>
      throw _unsupported;

  @override
  Future<void> set(
    int id, {
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  }) async => throw _unsupported;

  @override
  Future<MagicFile> capture(int id, CaptureRequest request) async =>
      throw _unsupported;

  @override
  Future<void> startRecording(
    int id, {
    required bool audio,
    Duration? maxDuration,
  }) async => throw _unsupported;

  @override
  Future<MagicFile> stopRecording(int id) async => throw _unsupported;

  @override
  Future<List<NativeReading>> read(
    MagicFile file,
    List<DetectorRequest> detectors,
  ) async => throw _unsupported;

  @override
  Widget buildPreview(int id, CameraPicture picture) => throw _unsupported;
}
