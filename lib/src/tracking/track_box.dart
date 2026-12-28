import 'dart:math';

/// A box in the upright, unmirrored picture, from 0 to 1.
///
/// The files of this folder import `dart:core`, `dart:math` and
/// `dart:typed_data` only, so that `tool/replay` runs the rules without Flutter.
class TrackBox {
  const TrackBox(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
  double get area => max(0, width) * max(0, height);

  /// Whether the centre lies in the picture.
  bool get isInPicture =>
      centerX > 0 && centerX < 1 && centerY > 0 && centerY < 1;

  double _common(TrackBox other) =>
      max(0.0, min(right, other.right) - max(left, other.left)) *
      max(0.0, min(bottom, other.bottom) - max(top, other.top));

  /// The shared area over the joint one, from 0 to 1.
  double unionShare(TrackBox other) {
    final double common = _common(other);

    return common / max(1e-9, area + other.area - common);
  }

  /// The shared area over the smaller box, from 0 to 1.
  double insideShare(TrackBox other) =>
      _common(other) / max(1e-9, min(area, other.area));

  @override
  String toString() => 'TrackBox($left, $top, $right, $bottom)';
}

const double _leastUnion = 0.45;
const double _mostApart = 0.15;
const double _leastSize = 0.4;

/// How well two boxes of one frame could be one thing, 0 for no.
double likeness(TrackBox a, TrackBox b) {
  final double union = a.unionShare(b);
  final double side = min(a.width + a.height, b.width + b.height) / 2;
  final double apart =
      sqrt(pow(a.centerX - b.centerX, 2) + pow(a.centerY - b.centerY, 2)) /
      side;
  final double size = min(a.area, b.area) / max(max(a.area, b.area), 1e-9);

  return max(
    union > _leastUnion && size > _leastSize - 0.1 ? union : 0,
    apart < _mostApart && size > _leastSize ? (0.6 - apart) * 0.6 : 0,
  );
}
