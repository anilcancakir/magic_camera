import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/views.dart';

const FrameSize _frame = (width: 2000, height: 4000);
const TrackBox _small = TrackBox(0.4, 0.4, 0.5, 0.5);
const TrackBox _large = TrackBox(0.3, 0.3, 0.6, 0.6);
const TrackBox _cut = TrackBox(0, 0.3, 0.3, 0.6);

void main() {
  late ViewBook book;

  setUp(() => book = ViewBook());

  ViewOrders see(int second, Map<int, Sighting> seen) => book.see(
    seen: seen,
    frameSize: _frame,
    at: Duration(seconds: second),
  );

  List<double> widths(int id) => <double>[
    for (final (_, Sighting one) in book.viewsOf(id)) one.box.width,
  ];

  group('which frames are kept', () {
    test('a thing that ends a rounding past the edge keeps its view', () {
      final ViewBook book = ViewBook(mostFrames: 1);
      // As 0.6 and 0.4 come to Dart from two 32 bit numbers.
      const TrackBox atEdge = TrackBox(0.6000000238, 0.3, 1.0000000298, 0.6);
      for (final int id in <int>[1, 2]) {
        book.see(
          seen: <int, Sighting>{id: const Sighting(atEdge, 0.5)},
          frameSize: _frame,
          at: Duration(seconds: id),
        );
      }

      expect(book.viewsOf(1), hasLength(1));
    });

    test('a thing that the edge cuts counts as any other of its size', () {
      const TrackBox area = TrackBox(0.125, 0, 0.875, 1);
      book.see(
        seen: <int, Sighting>{
          1: const Sighting(TrackBox(0.125, 0.3, 0.425, 0.6), 0.5),
        },
        frameSize: _frame,
        area: area,
        at: Duration.zero,
      );
      // As large and as detailed, but whole: not better.
      final ViewOrders orders = see(0, <int, Sighting>{
        1: const Sighting(_large, 0.5),
      });

      expect(orders.keep, isNull);
      expect(book.viewsOf(1).single.$1.area, area);
    });

    test('a region stays within what the frame covers', () {
      const TrackBox area = TrackBox(0.125, 0, 0.875, 1);
      book.see(
        seen: <int, Sighting>{
          1: const Sighting(TrackBox(0.13, 0.3, 0.33, 0.6), 0.5),
        },
        frameSize: _frame,
        area: area,
        at: Duration.zero,
      );

      final Region region = book.plan(<int>[1], margin: 0.25).single;

      expect(region.area.left, 0.125);
    });

    test('the first sight of a track', () {
      final ViewOrders orders = see(0, <int, Sighting>{
        1: const Sighting(_small, 0.5),
      });

      expect(orders.keep, isNotNull);
      expect(book.viewsOf(1), hasLength(1));
    });

    test('a better one within a second replaces the last', () {
      see(0, <int, Sighting>{1: const Sighting(_small, 0.5)});
      final ViewOrders orders = see(0, <int, Sighting>{
        1: const Sighting(_large, 0.5),
      });

      expect(orders.keep, isNotNull);
      expect(orders.drop, hasLength(1));
      expect(widths(1), <Object>[closeTo(0.3, 1e-9)]);
    });

    test('one hardly better is not', () {
      see(0, <int, Sighting>{1: const Sighting(_large, 100)});

      expect(
        see(3, <int, Sighting>{1: const Sighting(_large, 100)}).keep,
        isNotNull,
        reason: 'a second view of a track that has room for three',
      );
      see(6, <int, Sighting>{1: const Sighting(_large, 100)});
      // The root of 1.15 is 1.07, which is under 1.1.
      expect(
        see(9, <int, Sighting>{1: const Sighting(_large, 115)}).keep,
        isNull,
      );
      // The root of 1.3 is 1.14, which is over.
      expect(
        see(12, <int, Sighting>{1: const Sighting(_large, 130)}).keep,
        isNotNull,
      );
    });

    test('a view is its side times the root of its detail', () {
      // Three times the side against eight times the detail: the large one is
      // better, as the root of 8 is under 3.
      see(0, <int, Sighting>{1: const Sighting(_small, 800)});
      see(2, <int, Sighting>{1: const Sighting(_large, 100)});

      expect(widths(1).first, closeTo(0.3, 1e-9));

      // Against ten times the detail the small one is.
      see(4, <int, Sighting>{1: const Sighting(_small, 1000)});
      expect(widths(1).first, closeTo(0.1, 1e-9));
    });

    test('the three best, large and detailed first', () {
      see(0, <int, Sighting>{1: const Sighting(_cut, 900)});
      see(2, <int, Sighting>{1: const Sighting(_large, 100)});
      see(4, <int, Sighting>{1: const Sighting(_large, 800)});
      see(6, <int, Sighting>{1: const Sighting(_small, 800)});

      expect(book.viewsOf(1), hasLength(3));
      expect(
        <double>[for (final (_, Sighting one) in book.viewsOf(1)) one.detail],
        <double>[900, 800, 100],
      );
    });

    test('a frame serves every track in it', () {
      see(0, <int, Sighting>{
        1: const Sighting(_small, 0.5),
        2: const Sighting(_large, 0.5),
      });

      expect(book.viewsOf(1).single.$1.id, book.viewsOf(2).single.$1.id);
    });
  });

  group('at most six frames', () {
    test('a hundred tracks never hold more', () {
      for (int i = 0; i < 100; i++) {
        final double left = (i % 8) / 10;
        see(i * 2, <int, Sighting>{
          i: Sighting(TrackBox(left, 0.4, left + 0.1, 0.5), 0.5),
        });
        expect(book.frames, lessThanOrEqualTo(6), reason: 'after track $i');
      }
      // Every track still has a picture, the older ones a cut of theirs.
      for (int i = 0; i < 100; i++) {
        expect(book.viewsOf(i), isNotEmpty, reason: 'track $i');
      }
    });

    test('the cuts come before the frame goes', () {
      for (int i = 0; i < 6; i++) {
        see(i * 2, <int, Sighting>{i: const Sighting(_small, 0.5)});
      }
      final ViewOrders orders = see(30, <int, Sighting>{
        6: const Sighting(_small, 0.5),
      });

      expect(orders.crops, hasLength(1));
      expect(orders.drop, <int>[orders.crops.single.from]);
      expect(orders.crops.single.area.left, closeTo(0.375, 1e-9));
      expect(orders.crops.single.area.right, closeTo(0.525, 1e-9));
    });

    test('things seen together stay together in the cuts', () {
      see(0, <int, Sighting>{
        1: const Sighting(TrackBox(0.1, 0.1, 0.2, 0.2), 0.5),
        2: const Sighting(TrackBox(0.8, 0.8, 0.9, 0.9), 0.5),
      });
      for (int i = 0; i < 6; i++) {
        // Two each and sharper, so that the first frame is missed least.
        see(2 + i * 2, <int, Sighting>{
          10 + i: const Sighting(_large, 0.9),
          50 + i: const Sighting(_large, 0.9),
        });
      }

      expect(book.plan(<int>[1, 2], margin: 0.25), hasLength(1));
      // And each has a cut of its own, at the full size.
      expect(book.viewsOf(1).first.$1.area.width, lessThan(0.2));
    });

    test('a view of a thing that has others is cut out, not lost', () {
      final ViewBook book = ViewBook(mostFrames: 2);
      ViewOrders see(int second, Map<int, Sighting> seen) => book.see(
        seen: seen,
        frameSize: _frame,
        at: Duration(seconds: second),
      );
      const Sighting faint = Sighting(_small, 100);
      const Sighting clear = Sighting(_large, 900);
      // Thing 1 has a view in each of the first two frames. The first holds
      // thing 2 as well, which the second frame does not show.
      see(0, <int, Sighting>{1: faint, 2: faint});
      see(2, <int, Sighting>{1: clear, 3: clear});
      final ViewOrders orders = see(4, <int, Sighting>{4: clear});

      // Thing 1 keeps both of its views: the one of the first frame as a cut.
      expect(book.viewsOf(1), hasLength(2));
      expect(book.viewsOf(2), hasLength(1));
      expect(orders.crops, hasLength(2));
      expect(<int>{
        for (final CutOrder cut in orders.crops) cut.from,
      }, orders.drop.toSet());
      for (final CutOrder cut in orders.crops) {
        expect(cut.area.width, closeTo(0.15, 1e-9));
        expect(cut.maxSide, 2048);
      }
      expect(book.frames, 2);
      expect(
        <KeptPicture>[
          for (final (KeptPicture picture, _) in book.viewsOf(1)) picture,
        ].where((KeptPicture one) => !one.isFrame),
        hasLength(1),
      );
    });

    test('things that lie far apart and have other views are cut one by one', () {
      final ViewBook book = ViewBook(mostFrames: 1);
      ViewOrders see(int second, Map<int, Sighting> seen) => book.see(
        seen: seen,
        frameSize: _frame,
        at: Duration(seconds: second),
      );
      see(0, <int, Sighting>{
        1: const Sighting(TrackBox(0.05, 0.05, 0.15, 0.15), 100),
        2: const Sighting(TrackBox(0.85, 0.85, 0.95, 0.95), 100),
      });
      final ViewOrders orders = see(2, <int, Sighting>{
        1: const Sighting(_large, 900),
        2: const Sighting(TrackBox(0.6, 0.1, 0.9, 0.4), 900),
      });

      // Each has its new view in the newest frame, so neither is alone: no wide
      // cut of both, one of its own for each.
      expect(orders.crops, hasLength(2));
      expect(book.viewsOf(1), hasLength(2));
      expect(book.viewsOf(2), hasLength(2));
    });
  });

  group('release, join and forget', () {
    test('a released track has no views and is asked for no more', () {
      see(0, <int, Sighting>{1: const Sighting(_small, 0.5)});

      expect(book.release(1), hasLength(1));
      expect(book.viewsOf(1), isEmpty);
      expect(
        see(2, <int, Sighting>{1: const Sighting(_large, 1)}).keep,
        isNull,
      );
    });

    test('joined tracks share their three best', () {
      see(0, <int, Sighting>{1: const Sighting(_small, 0.5)});
      see(2, <int, Sighting>{2: const Sighting(_large, 0.5)});
      see(4, <int, Sighting>{2: const Sighting(_small, 0.9)});
      see(6, <int, Sighting>{1: const Sighting(_large, 0.9)});

      book.join(1, 2);

      expect(book.viewsOf(1), hasLength(3));
      expect(book.viewsOf(2), isEmpty);
      expect(book.viewsOf(1).first.$2.detail, 0.9);
    });

    test('forgetting answers every picture', () {
      see(0, <int, Sighting>{1: const Sighting(_small, 0.5)});
      see(2, <int, Sighting>{2: const Sighting(_small, 0.5)});

      expect(book.clear(), hasLength(2));
      expect(book.viewsOf(1), isEmpty);
    });
  });

  group('regions', () {
    test('the fewest that show them all', () {
      see(0, <int, Sighting>{
        1: const Sighting(TrackBox(0.1, 0.1, 0.2, 0.2), 0.5),
        2: const Sighting(TrackBox(0.3, 0.1, 0.4, 0.2), 0.5),
      });
      see(2, <int, Sighting>{
        3: const Sighting(TrackBox(0.6, 0.6, 0.7, 0.7), 0.5),
        4: const Sighting(TrackBox(0.8, 0.6, 0.9, 0.7), 0.5),
      });
      see(4, <int, Sighting>{
        2: const Sighting(TrackBox(0.3, 0.3, 0.4, 0.4), 0.9),
        3: const Sighting(TrackBox(0.5, 0.3, 0.6, 0.4), 0.9),
      });

      final List<Region> regions = book.plan(<int>[1, 2, 3, 4], margin: 0.25);

      expect(regions, hasLength(2));
      expect(
        <List<int>>[for (final Region region in regions) region.ids]
          ..sort((a, b) => a.first.compareTo(b.first)),
        <List<int>>[
          <int>[1, 2],
          <int>[3, 4],
        ],
      );
    });

    test('the smallest area with the margin, inside the picture', () {
      see(0, <int, Sighting>{
        1: const Sighting(TrackBox(0.02, 0.4, 0.22, 0.5), 0.5),
      });

      final Region region = book.plan(<int>[1], margin: 0.25).single;

      expect(region.area.left, 0);
      expect(region.area.right, closeTo(0.27, 1e-9));
      expect(region.area.top, closeTo(0.375, 1e-9));
      expect(region.area.bottom, closeTo(0.525, 1e-9));
    });

    test('unknown ids are left out', () {
      see(0, <int, Sighting>{1: const Sighting(_small, 0.5)});

      expect(book.plan(<int>[7], margin: 0.25), isEmpty);
      expect(book.plan(<int>[7, 1], margin: 0.25).single.ids, <int>[1]);
    });
  });
}
