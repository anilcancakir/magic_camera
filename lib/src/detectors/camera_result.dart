import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// The kinds of code that a `CodeDetector` can look for.
enum CodeFormat {
  qr,
  ean13,
  ean8,
  upcA,
  upcE,
  code128,
  code39,
  code93,
  itf,
  codabar,
  dataMatrix,
  pdf417,
  aztec,
}

/// A code in the picture.
///
/// Two are equal when format and value are: the place moves with every frame.
@immutable
class CameraCode {
  const CameraCode({
    required this.value,
    required this.format,
    this.bounds = const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5),
    this.corners = const <Offset>[],
  });

  final String value;
  final CodeFormat format;

  /// Where it is in the upright, unmirrored picture, from 0 to 1. A
  /// `CameraViewport` turns it into a place in the view.
  final Rect bounds;

  /// The corners in the same measure, empty where the platform names none.
  final List<Offset> corners;

  @override
  bool operator ==(Object other) =>
      other is CameraCode && other.value == value && other.format == format;

  @override
  int get hashCode => Object.hash(value, format);

  @override
  String toString() => 'CameraCode(${format.name}, $value)';
}

/// What a classifier says about the whole picture.
@immutable
class CameraLabel {
  const CameraLabel(this.name, this.confidence, {this.index});

  final String name;

  /// From 0 to 1. The scales of two platforms do not compare.
  final double confidence;

  /// The position in the model's own list, null where it has none.
  final int? index;

  @override
  String toString() => 'CameraLabel($name, $confidence)';
}

/// One thing that an `ObjectDetector` found in one frame.
///
/// Two frames share nothing: the same thing seen again is a new object.
@immutable
class CameraObject {
  const CameraObject({
    required this.label,
    required this.index,
    required this.confidence,
    required this.bounds,
  });

  /// From the detector's `labels`, empty where [index] is past their end.
  final String label;

  /// The class in the model's own list.
  final int index;

  /// From 0 to 1.
  final double confidence;

  /// Where it is in the upright, unmirrored picture, from 0 to 1, as
  /// [CameraCode.bounds].
  final Rect bounds;

  @override
  String toString() => 'CameraObject($label, $confidence, $bounds)';
}

/// One thing over time, from an `ObjectDetector` that follows.
///
/// Two are equal when everything they say is.
@immutable
class CameraTrack {
  const CameraTrack({
    required this.id,
    required this.object,
    required this.bounds,
    this.isConfirmed = true,
    this.isInView = true,
    this.sightings = 1,
    this.bestScore = 1,
    this.isFound = true,
  });

  /// Stays while the thing is followed, and is not used twice in a session.
  final int id;

  /// What the detector said of it last.
  final CameraObject object;

  /// Where it is in the frame analysed last, as [CameraObject.bounds]. For one
  /// that is out of view it is where it was seen last.
  final Rect bounds;

  /// Whether it was found often and surely enough to be taken for a thing.
  final bool isConfirmed;

  final bool isInView;

  /// How often the detector found it, with a score from 0.2 on.
  final int sightings;

  /// The highest score it was found with, from 0 to 1.
  final double bestScore;

  /// Whether the detector found it in the frame analysed last. Where it did
  /// not, [bounds] is a guess from what lies around it.
  final bool isFound;

  @override
  bool operator ==(Object other) =>
      other is CameraTrack &&
      other.id == id &&
      other.object == object &&
      other.bounds == bounds &&
      other.isConfirmed == isConfirmed &&
      other.isInView == isInView &&
      other.sightings == sightings &&
      other.bestScore == bestScore &&
      other.isFound == isFound;

  @override
  int get hashCode => Object.hash(
    id,
    object,
    bounds,
    isConfirmed,
    isInView,
    sightings,
    bestScore,
    isFound,
  );

  @override
  String toString() =>
      'CameraTrack($id, ${object.label}, $bounds'
      '${isConfirmed ? '' : ', unconfirmed'}${isInView ? '' : ', out of view'})';
}

/// One thing of one track, cut from the best frame of it.
@immutable
class CameraCutOut {
  const CameraCutOut({required this.bytes, required this.size});

  /// An upright, unmirrored JPEG.
  final Uint8List bytes;

  /// In pixels.
  final Size size;
}

/// One picture of several things, each with a number beside its outline.
@immutable
class CameraRegion {
  const CameraRegion({
    required this.bytes,
    required this.size,
    required this.marks,
  });

  /// An upright, unmirrored JPEG.
  final Uint8List bytes;

  /// In pixels.
  final Size size;

  final List<CameraMark> marks;
}

/// Which number of a [CameraRegion] is which track.
@immutable
class CameraMark {
  const CameraMark({
    required this.number,
    required this.id,
    required this.bounds,
  });

  /// As written on the plate, from 1 on over all regions of one call.
  final int number;

  /// The [CameraTrack.id].
  final int id;

  /// Where the thing is in the region's picture, from 0 to 1.
  final Rect bounds;

  @override
  String toString() => 'CameraMark($number, track $id, $bounds)';
}

/// A line of text read on a track, from its best views.
@immutable
class CameraTextLine {
  const CameraTextLine(
    this.text, {
    this.bounds = const Rect.fromLTWH(0, 0, 1, 1),
    this.confidence = 1,
    this.count = 1,
  });

  /// As the surest reading of it had it.
  final String text;

  /// Where it was read, from 0 to 1 in the cut of the view it was read on. That
  /// is the thing's `CameraCutOut` only where this was its best view.
  final Rect bounds;

  /// Of the surest reading, from 0 to 1. The scales of two platforms do not
  /// compare.
  final double confidence;

  /// How often it was read over the views, case and accents aside.
  final int count;

  @override
  String toString() => 'CameraTextLine($text, $confidence, $count)';
}

/// A flat surface in the picture that `CameraSession.follow` is to find again.
@immutable
class SurfaceMark {
  const SurfaceMark(this.points);

  /// Three or more corners around it, from 0 to 1 in the upright, unmirrored
  /// picture.
  final List<Offset> points;
}

/// What a model of an `ObjectDetector` runs on. It is what the platform was
/// asked to use: single operations of a model may still run elsewhere.
enum ProcessingUnit { neural, graphics, processor }

/// How warm the device says it is.
enum CameraHeat { normal, light, serious, critical }

/// How the picture's content moved since the frame analysed before.
@immutable
class CameraMotion {
  const CameraMotion({
    this.sideways = 0,
    this.up = 0,
    this.scale = 1,
    this.confidence = 0,
  });

  /// To the right, as a share of the upright picture's width.
  final double sideways;

  /// Upwards, as a share of the upright picture's height.
  final double up;

  /// How much larger things became, around the middle of the picture: 1 for
  /// no change.
  final double scale;

  /// From 0 to 1, the share of the picture that agrees. 0 where nothing could
  /// be followed, as on a first frame or a covered lens; the rest says "no
  /// motion" then.
  final double confidence;

  /// Where [bounds] of the frame before lies now.
  Rect move(Rect bounds) => Rect.fromCenter(
    center: Offset(
      0.5 + (bounds.center.dx - 0.5) * scale + sideways,
      0.5 + (bounds.center.dy - 0.5) * scale - up,
    ),
    width: bounds.width * scale,
    height: bounds.height * scale,
  );
}

/// The direction of the earth's pull, a unit vector in the axes of the upright
/// picture: [x] to its right, [y] down it and [z] into it, away from the
/// person who holds a back camera. An upright phone has about (0, 1, 0), one
/// that looks at a table (0, 0, 1).
@immutable
class CameraGravity {
  const CameraGravity(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  @override
  String toString() => 'CameraGravity($x, $y, $z)';
}

/// What a `SignalDetector` says about one analysed frame.
@immutable
class CameraSignals {
  const CameraSignals({
    this.sharpness = 1,
    this.brightness = 0.5,
    this.motion = const CameraMotion(),
    this.gravity,
    this.lensAngle,
    this.frames = 0,
  });

  /// Under this [brightness] the picture is too dark to judge: the lens is
  /// covered or the room unlit.
  static const double darkLimit = 0.12;

  /// Under this [sharpness] the picture is blurred, at a `side` of 160. A
  /// larger `side` keeps more of the blur and reads lower.
  static const double blurLimit = 0.4;

  /// Over this `sideways` or `up` between two analysed frames 100 ms apart the
  /// picture moves too fast to be read.
  static const double fastLimit = 0.08;

  /// From 0 to 1: how much of the fine detail a blur would take away. It says
  /// nothing under [darkLimit], where noise looks like detail.
  final double sharpness;

  /// The mean from 0 to 1.
  final double brightness;

  final CameraMotion motion;

  /// Null where the device has no sensor, as a Mac.
  final CameraGravity? gravity;

  /// The angle across the upright picture's width, in degrees at the current
  /// zoom. Null where the platform does not tell.
  final double? lensAngle;

  /// How many frames the camera delivered since it opened, analysed or not.
  final int frames;
}

/// Why a detector does not run. "Not supported" is never "nothing there".
enum DetectorIssue {
  /// There is no such detector on this platform.
  unsupportedPlatform,

  /// The app was built without the library it needs.
  missingLibrary,

  /// The model could not be loaded. It is tried again at the next start only.
  modelFailed,

  /// The device cannot analyse and record at once. It comes back by itself.
  pausedWhileRecording,
}
