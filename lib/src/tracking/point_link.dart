import 'dart:typed_data';

/// Points of one analysed frame and the places of the same spots in another, as
/// the native half matched them: x, y in the one and x, y in the other, from 0
/// to 1.
class PointLink {
  const PointLink(this.points, {this.isReversed = false});

  /// Four numbers a point.
  final Float32List points;

  /// Whether the pairs of [points] are read the other way round.
  final bool isReversed;

  int get length => points.length ~/ 4;

  PointLink get reversed => PointLink(points, isReversed: !isReversed);

  double fromX(int i) => points[4 * i + (isReversed ? 2 : 0)];
  double fromY(int i) => points[4 * i + (isReversed ? 3 : 1)];
  double toX(int i) => points[4 * i + (isReversed ? 0 : 2)];
  double toY(int i) => points[4 * i + (isReversed ? 1 : 3)];
}

/// The size in pixels of the upright picture at the scale the points were found
/// at, which gives distances their proportions.
typedef FrameSize = ({double width, double height});
