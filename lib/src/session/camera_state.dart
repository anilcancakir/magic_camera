import 'package:flutter/widgets.dart';

import '../camera_picture.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import 'camera_phase.dart';

/// What the app has set on the open camera. Every opening starts from these
/// values.
@immutable
class CameraControls {
  const CameraControls({
    this.torch = false,
    this.zoom = 1,
    this.exposure = 0,
    this.focusLocked = false,
  });

  final bool torch;
  final double zoom;

  /// The exposure correction in EV.
  final double exposure;

  final bool focusLocked;
}

/// How one detector stands.
@immutable
class DetectorStatus {
  const DetectorStatus({
    this.issue,
    this.isMuted = false,
    this.codes = const <CameraCode>[],
    this.label,
    this.objects = const <CameraObject>[],
    this.took,
    this.unit,
    this.signals,
    this.tracks = const <CameraTrack>[],
  });

  /// Why it does not run, null when it does.
  final DetectorIssue? issue;

  final bool isMuted;

  /// The codes that entered and have not left, placed as they were seen last.
  final List<CameraCode> codes;

  /// The label that is present, null for none.
  final CameraLabel? label;

  /// What an `ObjectDetector` found in the frame it analysed last.
  final List<CameraObject> objects;

  /// How long its model ran for that frame, and on what. Null before the first.
  final Duration? took;
  final ProcessingUnit? unit;

  /// What a `SignalDetector` read last, null before the first frame.
  final CameraSignals? signals;

  /// Of an `ObjectDetector` that follows: every track in view, and the
  /// confirmed ones out of view.
  final List<CameraTrack> tracks;

  /// Whether a code or a label is there. Objects have no presence.
  bool get isPresent => codes.isNotEmpty || label != null;
}

/// A recording that is being written.
@immutable
class RecordingState {
  const RecordingState({this.elapsed = Duration.zero, this.maxDuration});

  /// Grows in steps of a fifth of a second.
  final Duration elapsed;

  final Duration? maxDuration;
}

/// How a session stands.
@immutable
class CameraState {
  const CameraState({
    this.phase = const CameraIdle(),
    this.picture,
    this.controls = const CameraControls(),
    this.recording,
    this.isCapturing = false,
    this.heat = CameraHeat.normal,
    this._detectors = const <CameraDetector, DetectorStatus>{},
  });

  final CameraPhase phase;

  /// Null unless the picture is live.
  final CameraPicture? picture;

  final CameraControls controls;

  /// Null unless a video is being written.
  final RecordingState? recording;

  final bool isCapturing;

  /// How warm the device is, [CameraHeat.normal] where it does not tell.
  final CameraHeat heat;

  final Map<CameraDetector, DetectorStatus> _detectors;

  bool get isLive => phase is CameraLive;

  CameraAbilities get abilities =>
      picture?.abilities ?? const CameraAbilities();

  /// The status of [detector]. One the session does not have is seen as one
  /// that sees nothing.
  DetectorStatus of(CameraDetector detector) =>
      _detectors[detector] ?? const DetectorStatus();
}
