import 'dart:math';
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

  /// How many points the rules work on: more cost time and say no more. Only a
  /// pinned frame's link carries more, for a mark that has few of them.
  static const int most = 200;

  /// The places of at most [most] out of [count], spread evenly.
  static Iterable<int> spread(int count) => <int>[
    for (int i = 0; i < min(count, most); i++) i * count ~/ min(count, most),
  ];

  /// This link with at most [most] of its points.
  PointLink get thinned => length <= most
      ? this
      : PointLink(
          Float32List.fromList(<double>[
            for (final int i in spread(length))
              ...points.getRange(4 * i, 4 * i + 4),
          ]),
          isReversed: isReversed,
        );

  PointLink get reversed => PointLink(points, isReversed: !isReversed);

  double fromX(int i) => points[4 * i + (isReversed ? 2 : 0)];
  double fromY(int i) => points[4 * i + (isReversed ? 3 : 1)];
  double toX(int i) => points[4 * i + (isReversed ? 0 : 2)];
  double toY(int i) => points[4 * i + (isReversed ? 1 : 3)];
}

/// The size in pixels of the upright picture at the scale the points were found
/// at, which gives distances their proportions.
typedef FrameSize = ({double width, double height});
