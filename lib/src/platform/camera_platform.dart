import 'package:flutter/widgets.dart';
import 'package:magic/magic.dart' show MagicFile;

import '../camera_device.dart';
import '../camera_picture.dart';
import '../detectors/camera_result.dart';
import 'native_event.dart';

/// What stands between the rules of a session and a real camera.
///
/// An implementation opens one camera, analyses frames, writes files and
/// reports raw results; it decides nothing. Every call that fails throws a
/// `CameraException`. It reports nothing about an id that is not the open one.
/// The session calls [reset] first, and never opens before the last close
/// answered.
abstract interface class CameraPlatform {
  /// Whether this platform has a camera half at all. Asks nothing.
  bool get isSupported;

  /// Everything the platform reports by itself, in the order it happened.
  Stream<NativeEvent> get events;

  /// Closes what an earlier Dart side left open, and deletes its unfinished
  /// recordings.
  Future<void> reset();

  /// Asks for no permission.
  Future<List<CameraDevice>> cameras();

  /// Asks for no permission.
  Future<CameraHost> host();

  /// [ask] shows the system's question if the person was not asked yet.
  Future<CameraPermission> permission(
    CameraPermissionKind kind, {
    required bool ask,
  });

  /// Answers once the first frame is there. Asks for the camera permission
  /// itself.
  Future<CameraPicture> open(OpenRequest request);

  /// Answers once the camera is released, also for an [id] that is not open. A
  /// recording that still runs is deleted, and a call that waits fails with
  /// `CameraFailure.interrupted`.
  Future<void> close(int id);

  /// Changes the detectors while the picture runs; one whose key stays keeps
  /// running.
  Future<void> setDetectors(int id, List<DetectorRequest> detectors);

  /// Has the frame memory [follow] keep [frames] and link every new frame to
  /// them, until the next call for it.
  Future<void> pin(int id, int follow, List<int> frames);

  /// Changes what is not null. [focus] is a point of the upright, unmirrored
  /// picture, from 0 to 1.
  Future<void> set(
    int id, {
    bool? torch,
    double? zoom,
    double? exposure,
    Offset? focus,
    bool? focusLocked,
  });

  /// Answers with an upright JPEG.
  Future<MagicFile> capture(int id, CaptureRequest request);

  /// Answers once it writes. It ends with [stopRecording], or by itself, which
  /// a [NativeRecorded] reports.
  Future<void> startRecording(
    int id, {
    required bool audio,
    Duration? maxDuration,
  });

  Future<MagicFile> stopRecording(int id);

  /// Analyses a stored picture, with or without an open camera. [file] has a
  /// path or bytes.
  Future<List<NativeReading>> read(
    MagicFile file,
    List<DetectorRequest> detectors,
  );

  /// The picture of the opening [id], upright and filling its box: the caller
  /// gives the box the picture's proportions. Not mirrored beyond what
  /// [CameraPicture.mirrored] says.
  Widget buildPreview(int id, CameraPicture picture);
}

class OpenRequest {
  const OpenRequest({
    required this.id,
    required this.lens,
    required this.resolution,
    this.cameraId,
    this.detectors = const <DetectorRequest>[],
    this.video = false,
    this.audio = false,
  });

  final int id;

  /// Wins over [lens].
  final String? cameraId;

  final CameraLens lens;
  final CameraResolution resolution;
  final List<DetectorRequest> detectors;

  /// Whether a recording may follow.
  final bool video;

  final bool audio;
}

/// One photo as the session asks for it, which a test reads from
/// `FakeCamera.captures`.
class CaptureRequest {
  const CaptureRequest({
    this.crop,
    this.maxSide,
    this.quality = 90,
    this.flash = CameraFlash.off,
    this.mirror = false,
  });

  /// The part to keep of the upright, unmirrored picture, from 0 to 1.
  final Rect? crop;

  /// The longest side in pixels, after the crop.
  final int? maxSide;

  /// The JPEG quality from 1 to 100.
  final int quality;

  final CameraFlash flash;
  final bool mirror;
}

/// The kinds of detector, one for each detector class.
enum DetectorKind { codes, labels, model, frames, objects, signals }

class DetectorRequest {
  const DetectorRequest({
    required this.key,
    required this.kind,
    required this.every,
    this.formats,
    this.asset,
    this.maxSide,
    this.quality,
    this.follow,
  });

  /// Names the detector in every report.
  final String key;

  final DetectorKind kind;

  /// The shortest time between two analysed frames.
  final Duration every;

  final Set<CodeFormat>? formats;

  /// The model: a Flutter asset key, on the web a URL.
  final String? asset;

  /// Of a frame for the app, or of the grey copy that signals are read from.
  final int? maxSide;
  final int? quality;

  /// For objects that are tracked: the number of the frame memory that links
  /// the frames. It stays over openings, and another one starts anew.
  final int? follow;

  /// The same detector run at another interval.
  DetectorRequest withEvery(Duration every) => _with(every: every);

  DetectorRequest following(int memory) => _with(follow: memory);

  DetectorRequest _with({Duration? every, int? follow}) => DetectorRequest(
    key: key,
    kind: kind,
    every: every ?? this.every,
    formats: formats,
    asset: asset,
    maxSide: maxSide,
    quality: quality,
    follow: follow ?? this.follow,
  );
}
