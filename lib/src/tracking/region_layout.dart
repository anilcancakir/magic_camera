import 'dart:math';

import 'point_link.dart';
import 'track_box.dart';

/// Where everything of a region's picture lies, in its pixels: the part that is
/// cut, the outlines and the number plates.
///
/// The part is scaled down once and never enlarged. A plate is drawn beside its
/// thing; where there is no room, a strip is added above the part for it, so
/// that no plate ever covers a marked thing.

/// A rectangle in whole pixels.
typedef PixelRect = ({int left, int top, int right, int bottom});

/// The number plate of one mark: its top left corner, the size of one dot of
/// its digits and the number.
typedef Plate = ({int x, int y, int dot, int number});

class RegionLayout {
  const RegionLayout._({
    required this.width,
    required this.height,
    required this.partWidth,
    required this.partHeight,
    required this.pad,
    required this.line,
    required this.outlines,
    required this.plates,
    required this.marks,
  });

  /// Lays out the [area] of a picture of [frameSize] pixels with the things in
  /// [boxes], numbered from [firstNumber], with no side longer than [edge].
  /// Without [isMarked] no line and no plate is drawn.
  factory RegionLayout({
    required TrackBox area,
    required FrameSize frameSize,
    required List<TrackBox> boxes,
    required int edge,
    int firstNumber = 1,
    bool isMarked = true,
  }) {
    final double across = area.width * frameSize.width;
    final double down = area.height * frameSize.height;
    double scale = min(1, edge / max(across, down));
    RegionLayout layout = RegionLayout._at(
      area,
      boxes,
      (across * scale, down * scale),
      firstNumber,
      isMarked,
    );
    // A strip added for plates counts towards the longest side too. A narrower
    // part can need another row of it, so this is done until it fits, in steps
    // that never make the part small for the sake of a few plates.
    for (int i = 0; i < 8 && layout.height > edge; i++) {
      scale *= max(0.9, (edge - layout.pad) / layout.partHeight);
      layout = RegionLayout._at(
        area,
        boxes,
        (across * scale, down * scale),
        firstNumber,
        isMarked,
      );
    }

    return layout;
  }

  factory RegionLayout._at(
    TrackBox area,
    List<TrackBox> boxes,
    (double, double) size,
    int firstNumber,
    bool isMarked,
  ) {
    final int width = max(1, size.$1.round());
    final int height = max(1, size.$2.round());
    final int long = max(width, height);
    final int line = max(1, (long / 500).round());
    final int dot = max(2, (long / 300).round());
    final List<PixelRect> things = <PixelRect>[
      for (final TrackBox box in boxes)
        _inside(
          (
            left: ((box.left - area.left) / area.width * width).floor(),
            top: ((box.top - area.top) / area.height * height).floor(),
            right: ((box.right - area.left) / area.width * width).ceil(),
            bottom: ((box.bottom - area.top) / area.height * height).ceil(),
          ),
          width,
          height,
        ),
    ];
    final List<Plate> plates = <Plate>[];
    final List<PixelRect> placed = <PixelRect>[];
    final List<int> homeless = <int>[];
    if (isMarked) {
      for (int i = 0; i < things.length; i++) {
        final int number = firstNumber + i;
        final (int, int) plate = plateSize(number, dot);
        final PixelRect? spot = _beside(
          things[i],
          plate,
          4 * line,
          (width, height),
          things,
          placed,
        );
        if (spot == null) {
          homeless.add(i);
          continue;
        }

        placed.add(spot);
        plates.add((x: spot.left, y: spot.top, dot: dot, number: number));
      }
    }

    // The strip holds the plates that found no place, side by side.
    final int strip = plateSize(firstNumber, dot).$2;
    int rows = 0;
    int at = 0;
    final List<(int, int, int)> waiting = <(int, int, int)>[];
    for (final int i in homeless) {
      final int plate = plateSize(firstNumber + i, dot).$1;
      if (rows == 0 || at + plate > width) {
        rows++;
        at = 0;
      }
      waiting.add((i, at, rows - 1));
      at += plate + dot;
    }
    final int pad = rows * strip;
    PixelRect down(PixelRect rect) => (
      left: rect.left,
      top: rect.top + pad,
      right: rect.right,
      bottom: rect.bottom + pad,
    );

    return RegionLayout._(
      width: width,
      height: height + pad,
      partWidth: width,
      partHeight: height,
      pad: pad,
      line: line,
      outlines: isMarked
          ? <PixelRect>[for (final PixelRect thing in things) down(thing)]
          : const <PixelRect>[],
      plates: <Plate>[
        for (final Plate plate in plates)
          (x: plate.x, y: plate.y + pad, dot: plate.dot, number: plate.number),
        for (final (int i, int x, int row) in waiting)
          (x: x, y: row * strip, dot: dot, number: firstNumber + i),
      ],
      marks: <TrackBox>[
        for (final PixelRect thing in things)
          TrackBox(
            thing.left / width,
            (thing.top + pad) / (height + pad),
            thing.right / width,
            (thing.bottom + pad) / (height + pad),
          ),
      ],
    );
  }

  /// Of the whole picture.
  final int width;
  final int height;

  /// Of the part that is cut, which lies [pad] pixels below the top.
  final int partWidth;
  final int partHeight;
  final int pad;

  /// The thickness of an outline's dark edges; its light line is twice that.
  final int line;

  final List<PixelRect> outlines;
  final List<Plate> plates;

  /// Each thing as a part of the whole picture, in the order of the boxes.
  final List<TrackBox> marks;

  /// Digits are 5 by 7 dots with a dot between them and around them all.
  static (int, int) plateSize(int number, int dot) =>
      ((6 * '$number'.length + 1) * dot, 9 * dot);

  static PixelRect _inside(PixelRect rect, int width, int height) => (
    left: rect.left.clamp(0, width - 1),
    top: rect.top.clamp(0, height - 1),
    right: rect.right.clamp(1, width),
    bottom: rect.bottom.clamp(1, height),
  );

  static PixelRect _spot(int x, int y, (int, int) size) =>
      (left: x, top: y, right: x + size.$1, bottom: y + size.$2);

  static bool _meets(PixelRect a, PixelRect b) =>
      a.left < b.right &&
      b.left < a.right &&
      a.top < b.bottom &&
      b.top < a.bottom;

  /// A place for a plate beside [thing], outside its outline of [ring] pixels,
  /// that covers no thing and no other plate.
  static PixelRect? _beside(
    PixelRect thing,
    (int, int) plate,
    int ring,
    (int, int) size,
    List<PixelRect> things,
    List<PixelRect> placed,
  ) {
    final (int w, int h) = plate;
    final PixelRect outer = (
      left: thing.left - ring,
      top: thing.top - ring,
      right: thing.right + ring,
      bottom: thing.bottom + ring,
    );
    final List<PixelRect> spots = <PixelRect>[
      for (final (int x, int y) in <(int, int)>[
        (outer.left, outer.top - h),
        (outer.right - w, outer.top - h),
        (outer.left, outer.bottom),
        (outer.right - w, outer.bottom),
        (outer.left - w, outer.top),
        (outer.right, outer.top),
      ])
        _spot(max(0, min(x, size.$1 - w)), y, plate),
    ];
    bool isFree(PixelRect spot) =>
        spot.left >= 0 &&
        spot.top >= 0 &&
        spot.right <= size.$1 &&
        spot.bottom <= size.$2 &&
        !things.any((PixelRect other) => _meets(spot, other)) &&
        !placed.any((PixelRect other) => _meets(spot, other));

    return spots.where(isFree).firstOrNull;
  }
}
