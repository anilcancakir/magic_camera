import 'dart:typed_data';
import 'dart:ui';

import 'package:magic/magic.dart' show MagicFile;

import '../camera_failure.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import 'camera_phase.dart';

/// Something that happened in a session, each exactly once. The state says how
/// things stand, and may say the same thing again.
sealed class CameraEvent {
  const CameraEvent();
}

/// The session is in another phase now.
class PhaseChanged extends CameraEvent {
  const PhaseChanged(this.phase);

  final CameraPhase phase;
}

/// What took the camera away is gone. A session that follows the lifecycle
/// opens again by itself.
class CameraResumable extends CameraEvent {
  const CameraResumable();
}

/// A code came into the window. It comes again only after it left, or after the
/// detector or the camera was off in between.
class CodeEntered extends CameraEvent {
  const CodeEntered(this.detector, this.code);

  final CodeDetector detector;
  final CameraCode code;
}

/// A code was gone for the detector's `leaveAfter`. Nothing says so when the
/// detector or the camera went off instead.
class CodeLeft extends CameraEvent {
  const CodeLeft(this.detector, this.code);

  final CodeDetector detector;
  final CameraCode code;
}

/// A label was seen for the detector's `appearAfter`.
class LabelAppeared extends CameraEvent {
  const LabelAppeared(this.detector, this.label);

  final ClassifierDetector detector;
  final CameraLabel label;
}

/// The counterpart of [LabelAppeared], with the label as it was seen last.
class LabelLeft extends CameraEvent {
  const LabelLeft(this.detector, this.label);

  final ClassifierDetector detector;
  final CameraLabel label;
}

/// One frame analysed by an `ObjectDetector`, also one with nothing in it.
class ObjectsSeen extends CameraEvent {
  const ObjectsSeen(
    this.detector,
    this.objects, {
    required this.took,
    required this.unit,
  });

  final ObjectDetector detector;
  final List<CameraObject> objects;

  /// How long the model ran.
  final Duration took;

  final ProcessingUnit unit;
}

/// One frame analysed by a `SignalDetector`.
class SignalsRead extends CameraEvent {
  const SignalsRead(this.detector, this.signals);

  final SignalDetector detector;
  final CameraSignals signals;
}

/// The device is warmer or cooler than before.
class HeatChanged extends CameraEvent {
  const HeatChanged(this.heat);

  final CameraHeat heat;
}

/// One frame for the app, from a `FrameSampler`.
class FrameSampled extends CameraEvent {
  const FrameSampled(this.detector, this.bytes, this.size);

  final FrameSampler detector;

  /// An upright JPEG.
  final Uint8List bytes;

  /// In pixels.
  final Size size;
}

/// A detector stopped running, or runs again when [issue] is null.
class DetectorIssueChanged extends CameraEvent {
  const DetectorIssueChanged(this.detector, this.issue);

  final CameraDetector detector;
  final DetectorIssue? issue;
}

/// The automatic photo.
class AutoCaptured extends CameraEvent {
  const AutoCaptured(this.file);

  final MagicFile file;
}

/// The automatic photo failed. It fires again only after the thing left.
class AutoCaptureFailed extends CameraEvent {
  const AutoCaptureFailed(this.error);

  final CameraException error;
}

/// The camera writes a video now.
class RecordingStarted extends CameraEvent {
  const RecordingStarted();
}

/// The recording ended as asked, by `stopRecording` or by its longest duration.
class RecordingFinished extends CameraEvent {
  const RecordingFinished(this.file);

  final MagicFile file;
}

/// The recording ended because the camera went away.
class RecordingInterrupted extends CameraEvent {
  const RecordingInterrupted(this.file);

  /// Null when no playable video was left.
  final MagicFile? file;
}
