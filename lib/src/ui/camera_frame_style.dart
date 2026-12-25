import 'package:flutter/widgets.dart';

enum CameraFrameShape {
  /// A rectangle with [CameraFrameStyle.radius] corners.
  rectangle,

  /// An ellipse that fills the cut-out, a circle when it is square. It has no
  /// corners, so it always has a full border.
  oval,
}

enum CameraFrameBorder {
  /// A mark at each corner.
  corners,

  /// A line all round.
  full,
}

/// The look of a `CameraFrame`. A transparent colour hides its part.
@immutable
class CameraFrameStyle {
  const CameraFrameStyle({
    this.shape = CameraFrameShape.rectangle,
    this.border = CameraFrameBorder.corners,
    this.radius = 16,
    this.cornerLength = 28,
    this.strokeWidth = 4,
    this.idleColor = const Color(0xFFFFFFFF),
    this.activeColor = const Color(0xFF4ADE80),
    this.scrimColor = const Color(0x99000000),
    this.duration = const Duration(milliseconds: 200),
    this.curve = Curves.easeInOut,
  });

  final CameraFrameShape shape;
  final CameraFrameBorder border;

  /// Of the corners of a [CameraFrameShape.rectangle].
  final double radius;

  /// Of each arm of a corner mark.
  final double cornerLength;

  final double strokeWidth;

  /// The line while nothing is there.
  final Color idleColor;

  /// The line while something is there.
  final Color activeColor;

  /// Over everything outside the cut-out.
  final Color scrimColor;

  /// Of the change between the two colours.
  final Duration duration;

  final Curve curve;
}
