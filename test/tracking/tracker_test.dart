import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/tracking/assignment.dart';
import 'package:magic_camera/src/tracking/carry.dart';
import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/tracker.dart';

import 'drawn_scene.dart';

/// A grid of spots that moved by ([right], [down]) of the picture, of 10 times
/// [rows] points.
PointLink shift(double right, double down, {int rows = 10}) => PointLink(
  Float32List.fromList(<double>[
    for (int x = 0; x < 10; x++)
      for (int y = 0; y < rows; y++) ...<double>[
        x / 10,
        y / 10,
        x / 10 + right,
        y / 10 + down,
      ],
  ]),
);

LinkedFrame frame(
  int number,
  List<Detection> detections, {
  Map<int, PointLink> links = const <int, PointLink>{},
  int? dropped,
  bool? isKey,
}) => LinkedFrame(
  frame: number,
  dropped: dropped,
  isKey: isKey ?? number % 3 == 0,
  size: DrawnScene.size,
  at: Duration(milliseconds: 500 * number),
  detections: detections,
  links: links,
);

const Detection cup = Detection(TrackBox(0.4, 0.4, 0.6, 0.5), 0.9, 0);

Tracker tracker() {
  int id = 0;

  return Tracker(nextId: () => ++id);
}

/// The joins after the cup got a second id, next to a thing that is never
/// confirmed, and then one key frame laid the box of the first id into the
/// second once along each of [votes], in that order.
List<Join> joinsAfter(List<PointLink> votes) {
  const Detection other = Detection(TrackBox(0.7, 0.4, 0.9, 0.5), 0.3, 0);
  final Tracker rules = tracker();
  // 1. The first id, over one key frame a vote.
  for (int i = 0; i < votes.length; i++) {
    rules.hear(
      frame(
        i,
        const <Detection>[cup],
        links: <int, PointLink>{if (i > 0) i - 1: shift(0, 0)},
        isKey: true,
      ),
    );
  }
  // 2. The second one: nothing links it to those frames.
  for (int i = 100; i < 103; i++) {
    rules.hear(
      frame(
        i,
        const <Detection>[cup, other],
        links: <int, PointLink>{i - 1: shift(0, 0)},
      ),
    );
  }
  // 3. The frame that sees both again.
  rules.hear(
    frame(
      103,
      const <Detection>[cup, other],
      links: <int, PointLink>{102: shift(0, 0), ...votes.asMap()},
      isKey: true,
    ),
  );
  rules.joinAll();

  return rules.takeJoins();
}

void main() {
  group('assign', () {
    test('takes the best sum, not the best pair first', () {
      expect(
        assign(<List<double>>[
          <double>[0.9, 0.8],
          <double>[0.8, 0],
        ])..sort((a, b) => a.$1.compareTo(b.$1)),
        <(int, int)>[(0, 1), (1, 0)],
      );
    });

    test('leaves a pair without gain alone, also with more rows', () {
      expect(
        assign(<List<double>>[
          <double>[0],
          <double>[0.5],
          <double>[0.4],
        ]),
        <(int, int)>[(1, 0)],
      );
    });

    test('agrees with trying every way', () {
      final Random chance = Random(5);
      for (int round = 0; round < 200; round++) {
        final int rows = 1 + chance.nextInt(5);
        final int columns = 1 + chance.nextInt(5);
        final List<List<double>> gain = <List<double>>[
          for (int r = 0; r < rows; r++)
            <double>[
              for (int c = 0; c < columns; c++)
                chance.nextBool() ? chance.nextDouble() : 0,
            ],
        ];
        double best(int row, Set<int> taken) => row == rows
            ? 0
            : <double>[
                best(row + 1, taken),
                for (int c = 0; c < columns; c++)
                  if (!taken.contains(c))
                    gain[row][c] + best(row + 1, <int>{...taken, c}),
              ].reduce(max);

        expect(
          assign(gain).fold<double>(0, (all, p) => all + gain[p.$1][p.$2]),
          closeTo(best(0, <int>{}), 1e-9),
        );
      }
    });
  });

  group('carryBox', () {
    test('moves a box as its surroundings moved', () {
      final TrackBox at = carryBox(
        cup.box,
        shift(0.1, -0.05),
        DrawnScene.size,
        DrawnScene.size,
      )!;

      expect(at.left, closeTo(0.5, 0.005));
      expect(at.top, closeTo(0.35, 0.005));
      expect(at.width, closeTo(0.2, 0.005));
    });

    test('knows nothing with fewer than 10 points', () {
      final PointLink few = PointLink(
        Float32List.fromList(<double>[for (int i = 0; i < 36; i++) 0.5]),
      );

      expect(carryBox(cup.box, few, DrawnScene.size, DrawnScene.size), isNull);
    });
  });

  test('a link is thinned evenly, and its pairs stay whole', () {
    final PointLink link = PointLink(
      Float32List.fromList(<double>[
        for (int i = 0; i < 600; i++) ...<double>[i + 0.0, 1, i + 0.0, 2],
      ]),
    );

    final PointLink thin = link.reversed.thinned;

    expect(thin.length, PointLink.most);
    expect((thin.fromX(1), thin.fromY(1), thin.toY(1)), (3, 2, 1));
  });

  group('Tracker', () {
    test('keeps an id while the thing moves', () {
      final Tracker rules = tracker();
      rules.hear(frame(0, const <Detection>[cup]));
      rules.hear(
        frame(
          1,
          const <Detection>[Detection(TrackBox(0.5, 0.4, 0.7, 0.5), 0.9, 0)],
          links: <int, PointLink>{0: shift(0.1, 0)},
        ),
      );

      expect(rules.tracks.single.id, 1);
      expect(rules.tracks.single.box.left, 0.5);
    });

    test('confirms after three sightings over a second', () {
      final Tracker rules = tracker();
      for (int i = 0; i < 3; i++) {
        rules.hear(
          frame(
            i,
            const <Detection>[cup],
            links: <int, PointLink>{if (i > 0) i - 1: shift(0, 0)},
          ),
        );
        expect(rules.tracks.single.isConfirmed, i == 2, reason: 'frame $i');
      }
    });

    test('begins no id on a frame without links or one not to be trusted', () {
      final Tracker rules = tracker();
      rules.hear(frame(0, const <Detection>[]));
      rules.hear(frame(1, const <Detection>[cup]));
      expect(rules.tracks, isEmpty);

      rules.hear(
        frame(
          2,
          const <Detection>[cup],
          links: <int, PointLink>{1: shift(0, 0)},
        ),
        mayStart: false,
      );
      expect(rules.tracks, isEmpty);
    });

    test('forgets a key frame the native half dropped', () {
      for (final int? dropped in <int?>[null, 0]) {
        final Tracker rules = tracker();
        rules.hear(frame(0, const <Detection>[cup]));
        for (int i = 1; i <= 5; i++) {
          rules.hear(
            frame(
              i,
              const <Detection>[],
              links: <int, PointLink>{i - 1: shift(0, 0)},
              dropped: i == 5 ? dropped : null,
            ),
          );
        }

        rules.hear(
          frame(
            6,
            const <Detection>[cup],
            links: <int, PointLink>{0: shift(0, 0)},
          ),
        );

        // The id comes back only through a key frame that is still known.
        expect(
          rules.tracks.where((track) => track.isInView).single.id,
          dropped == null ? 1 : 2,
        );
      }
    });

    test('a carried thing out of the picture is out of view', () {
      final Tracker rules = tracker();
      rules.hear(frame(0, const <Detection>[cup]));
      rules.hear(
        frame(
          1,
          const <Detection>[],
          links: <int, PointLink>{0: shift(0.6, 0)},
        ),
      );

      expect(rules.tracks.single.isInView, isFalse);
    });

    test('a box laid beside every known thing gives no vote', () {
      expect(
        joinsAfter(<PointLink>[
          shift(0, 0),
          shift(0, 0),
          shift(0, 0.3),
          shift(0, 0.3),
          shift(0, 0.3),
        ]),
        <Join>[(kept: 1, gone: 2)],
      );
    });

    test('keeps 9 votes, those of the links with the most points', () {
      // Strong votes on the other thing, then weaker ones on the second id.
      List<Join> after(int against, int inFavour) => joinsAfter(<PointLink>[
        for (int i = 0; i < against; i++) shift(0.3, 0),
        for (int i = 0; i < inFavour; i++) shift(0, 0, rows: 8),
      ]);

      expect(after(4, 5), <Join>[(kept: 1, gone: 2)]);
      expect(after(5, 6), isEmpty);
    });

    test('20 things, away and back, with noise and missing boxes', () {
      final DrawnScene scene = DrawnScene();
      final Tracker rules = tracker();
      // Which thing each id was on, frame by frame.
      final Map<int, List<int>> on = <int, List<int>>{};

      // 48 seconds: across to the other screen, back, and across again.
      double atX(int i) {
        final double t = (i % 72) / 72;

        return 420 * (t < 0.5 ? 2 * t : 2 - 2 * t);
      }

      for (int i = 0; i < 144; i++) {
        final LinkedFrame shot = scene.shoot(atX(i));
        rules.hear(shot);
        rules.work(1 << 20);
        final List<int> ids = <int>[];
        for (final Track track in rules.tracks) {
          final int? found = track.found;
          if (found == null) continue;
          ids.add(track.id);
          (on[track.id] ??= <int>[]).add(scene.truth[found]);
        }
        expect(ids.toSet().length, ids.length);
      }
      rules.joinAll();
      for (final Join join in rules.takeJoins()) {
        (on[rules.idOf(join.gone)] ??= <int>[]).addAll(
          on.remove(join.gone) ?? const <int>[],
        );
      }

      final Map<int, Set<int>> idsOf = <int, Set<int>>{};
      for (final Track track in rules.tracks.where((t) => t.isConfirmed)) {
        final Set<int> truths = on[track.id]!.toSet();
        expect(truths, hasLength(1), reason: 'id ${track.id} on $truths');
        (idsOf[truths.single] ??= <int>{}).add(track.id);
      }
      final int ids = idsOf.values.fold(0, (all, one) => all + one.length);
      expect(idsOf.keys, hasLength(20));
      expect(idsOf, isNot(contains(-1)));
      expect(ids / idsOf.length, lessThanOrEqualTo(1.1));
    });
  });
}
