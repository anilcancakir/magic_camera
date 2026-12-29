import 'dart:typed_data';
import 'dart:ui';

import 'package:magic/magic.dart' show MagicFile;

import '../detectors/camera_result.dart';
import '../session/camera_phase.dart';
import '../tracking/steady.dart';

/// What a platform reports by itself. [id] is the opening it is about, as the
/// session that opened it named it.
sealed class NativeEvent {
  const NativeEvent(this.id);

  final int id;
}

/// The picture turned or changed its size.
class NativePicture extends NativeEvent {
  const NativePicture(
    super.id, {
    required this.size,
    required this.quarterTurns,
    required this.mirrored,
    this.analysisSize,
  });

  final Size size;
  final int quarterTurns;
  final bool mirrored;

  /// As `CameraPicture.analysisSize`.
  final Size? analysisSize;
}

/// One analysed frame. Reported for empty ones too: the rules for "it left"
/// live in Dart and count them.
class NativeResult extends NativeEvent {
  const NativeResult(super.id, this.reading);

  final NativeReading reading;
}

/// What the detector named [detector] found, before any threshold.
class NativeReading {
  const NativeReading(
    this.detector, {
    this.codes = const <CameraCode>[],
    this.labels = const <CameraLabel>[],
    this.objects = const <CameraObject>[],
    this.took,
    this.unit,
    this.signals,
    this.points,
    this.issue,
    this.at,
    this.link,
    this.scripted,
  });

  /// The key of the `DetectorRequest`.
  final String detector;

  final List<CameraCode> codes;
  final List<CameraLabel> labels;

  /// Without names: the model knows places of its classes only.
  final List<CameraObject> objects;

  /// How long the model ran, and on what.
  final Duration? took;
  final ProcessingUnit? unit;

  final CameraSignals? signals;

  /// What a `FlowDetector` followed.
  final PictureReport? points;

  /// When the camera took the frame, on the camera's own clock.
  final Duration? at;

  /// How the frame links to earlier ones, for objects that are tracked.
  final NativeLink? link;

  /// Tracks as a test says them, which only `FakeCamera` reports.
  final ScriptedTracks? scripted;

  /// Why the detector could not look at a stored picture. A running camera
  /// reports that with [NativeDetectorIssue] instead.
  final DetectorIssue? issue;
}

/// The links of one analysed frame.
class NativeLink {
  const NativeLink({
    required this.frame,
    required this.isKey,
    required this.size,
    required this.took,
    this.links = const <int, Float32List>{},
    this.dropped,
    Size? fullSize,
    this.sharpness,
    this.area = const Rect.fromLTWH(0, 0, 1, 1),
  }) : fullSize = fullSize ?? size;

  /// The key frame that is not kept any more from this one on, null for none.
  final int? dropped;

  /// The number of the frame, never used twice.
  final int frame;

  /// Whether it is kept to find things again.
  final bool isKey;

  /// Of the upright picture at the scale the points were found at, in pixels.
  final Size size;

  /// How long reading and linking took.
  final Duration took;

  /// The upright picture in pixels at the scale of the frame that is held.
  final Size fullSize;

  /// The part of the upright picture that the held frame covers.
  final Rect area;

  /// The detail of each object's box alone, in the order of the objects: the
  /// 90th percentile of the variance of the Laplacian in tiles of 32 pixels, 0
  /// or more, unlike `CameraSignals.sharpness`.
  final Float32List? sharpness;

  /// From an earlier frame, by its number, to this one: x, y there and x, y
  /// here for every point.
  final Map<int, Float32List> links;
}

/// What `FakeCamera.seeTracks` and `joinTracks` say.
class ScriptedTracks {
  const ScriptedTracks(this.tracks, {this.joins = const <(int, int)>[]});

  final List<CameraTrack> tracks;

  /// As `(kept, gone)`.
  final List<(int, int)> joins;
}

/// A marked surface as a test says it, which only `FakeCamera` reports: null
/// [points] when it is lost.
class NativeSurface extends NativeEvent {
  const NativeSurface(
    super.id, {
    required this.surface,
    this.points,
    this.confidence = 1,
  });

  final int surface;
  final List<Offset>? points;
  final double confidence;
}

class NativeFrame extends NativeEvent {
  const NativeFrame(
    super.id, {
    required this.detector,
    required this.bytes,
    required this.size,
  });

  final String detector;

  /// An upright JPEG.
  final Uint8List bytes;

  final Size size;
}

/// Why a detector stopped running, null when it runs again.
class NativeDetectorIssue extends NativeEvent {
  const NativeDetectorIssue(super.id, this.detector, this.issue);

  final String detector;
  final DetectorIssue? issue;
}

/// The camera closed by itself. It is released already, and a recording that
/// ran was reported before with [NativeRecorded].
class NativeInterrupted extends NativeEvent {
  const NativeInterrupted(super.id, this.reason);

  final CameraInterruption reason;
}

/// The cause of the last interruption is gone.
class NativeResumable extends NativeEvent {
  const NativeResumable(super.id);
}

/// A recording ended by itself.
class NativeRecorded extends NativeEvent {
  const NativeRecorded(
    super.id, {
    required this.file,
    required this.isInterrupted,
  });

  /// Null when no playable file was left.
  final MagicFile? file;

  /// False when the longest duration was reached.
  final bool isInterrupted;
}

/// How warm the device is, at the opening and with every change. Reported only
/// where the platform knows it.
class NativeHeat extends NativeEvent {
  const NativeHeat(super.id, this.heat, {this.headroom});

  final CameraHeat heat;

  /// Android's thermal headroom: from 1 on the device slows itself down hard.
  final double? headroom;
}
