import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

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
    this.tracks = const <CameraTrack>[],
    this.linked,
  });

  final ObjectDetector detector;
  final List<CameraObject> objects;

  /// How long the model ran.
  final Duration took;

  final ProcessingUnit unit;

  /// The tracks as they stand after this frame, for a detector that follows.
  final List<CameraTrack> tracks;

  /// How long it took to link this frame to earlier ones, for a detector that
  /// follows.
  final Duration? linked;
}

/// A track of a detector that follows was found often and surely enough. Once
/// for each id.
class TrackConfirmed extends CameraEvent {
  const TrackConfirmed(this.detector, this.track);

  final ObjectDetector detector;
  final CameraTrack track;
}

/// A confirmed track went out of view. It keeps its id and may come back, which
/// only `isInView` says. Nothing says so when the detector or the camera went
/// off instead.
class TrackLeft extends CameraEvent {
  const TrackLeft(this.detector, this.track);

  final ObjectDetector detector;
  final CameraTrack track;
}

/// Two confirmed ids turned out to be one thing: [gone] is [kept] from now on,
/// and what an app knows of it has to move.
class TracksJoined extends CameraEvent {
  const TracksJoined(this.detector, {required this.kept, required this.gone});

  final ObjectDetector detector;
  final int kept;
  final int gone;
}

/// A marked surface is in the frame analysed last.
class SurfaceSeen extends CameraEvent {
  const SurfaceSeen(this.id, this.points, this.confidence);

  /// What `CameraSession.follow` answered.
  final int id;

  /// The corners of the mark, where they are now, as `SurfaceMark.points`.
  /// They may lie beside the picture.
  final List<Offset> points;

  /// The share of the matched points that agree, from 0 to 1.
  final double confidence;
}

/// A surface that was seen is not found any more. It may come back.
class SurfaceLost extends CameraEvent {
  const SurfaceLost(this.id);

  final int id;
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
