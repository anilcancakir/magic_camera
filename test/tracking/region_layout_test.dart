import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/region_layout.dart';
import 'package:magic_camera/src/tracking/track_box.dart';

const FrameSize _frame = (width: 2000, height: 4000);

void main() {
  bool meets(PixelRect a, PixelRect b) =>
      a.left < b.right &&
      b.left < a.right &&
      a.top < b.bottom &&
      b.top < a.bottom;

  PixelRect plateOf(Plate plate) {
    final (int width, int height) = RegionLayout.plateSize(
      plate.number,
      plate.dot,
    );

    return (
      left: plate.x,
      top: plate.y,
      right: plate.x + width,
      bottom: plate.y + height,
    );
  }

  test('a part is scaled down to the edge and keeps its proportions', () {
    final RegionLayout layout = RegionLayout(
      area: const TrackBox(0, 0, 0.5, 1),
      frameSize: _frame,
      boxes: const <TrackBox>[TrackBox(0.1, 0.1, 0.2, 0.2)],
      edge: 400,
    );

    expect((layout.width, layout.height), (100, 400));
    expect(layout.pad, 0);
  });

  test('it is never enlarged', () {
    final RegionLayout layout = RegionLayout(
      area: const TrackBox(0.1, 0.1, 0.2, 0.15),
      frameSize: _frame,
      boxes: const <TrackBox>[TrackBox(0.12, 0.11, 0.18, 0.14)],
      edge: 1024,
    );

    expect((layout.width, layout.height), (200, 200));
  });

  test('a plate covers no thing', () {
    final RegionLayout layout = RegionLayout(
      area: const TrackBox(0, 0, 1, 0.5),
      frameSize: _frame,
      boxes: const <TrackBox>[
        TrackBox(0.1, 0.1, 0.45, 0.4),
        TrackBox(0.5, 0.1, 0.9, 0.4),
      ],
      edge: 1000,
      firstNumber: 9,
    );

    expect(layout.plates.map((p) => p.number), <int>[9, 10]);
    for (final Plate plate in layout.plates) {
      for (final PixelRect thing in layout.outlines) {
        expect(meets(plateOf(plate), thing), isFalse);
      }
    }
    expect(
      meets(plateOf(layout.plates[0]), plateOf(layout.plates[1])),
      isFalse,
    );
  });

  test('a thing that fills the part gets its plate above it', () {
    final RegionLayout layout = RegionLayout(
      area: const TrackBox(0, 0, 1, 1),
      frameSize: _frame,
      boxes: const <TrackBox>[TrackBox(0, 0, 1, 1)],
      edge: 600,
    );

    expect(layout.pad, greaterThan(0));
    expect(layout.height, lessThanOrEqualTo(600));
    expect(layout.plates.single.y, 0);
    expect(plateOf(layout.plates.single).bottom, layout.outlines.single.top);
    expect(layout.marks.single.bottom, 1);
  });

  test('unmarked there is nothing to draw, and the marks stay', () {
    final RegionLayout layout = RegionLayout(
      area: const TrackBox(0, 0, 1, 1),
      frameSize: _frame,
      boxes: const <TrackBox>[TrackBox(0.25, 0.25, 0.5, 0.5)],
      edge: 400,
      isMarked: false,
    );

    expect(layout.outlines, isEmpty);
    expect(layout.plates, isEmpty);
    expect(layout.marks.single.left, closeTo(0.25, 0.01));
  });
}
