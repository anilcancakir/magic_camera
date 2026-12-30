import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/src/tracking/steady.dart';
import 'package:magic_camera/src/tracking/track_box.dart';

/// What the camera does up to a time in seconds: where a place of the first
/// picture lies then, in pixels of a 360 wide picture.
typedef Movement = (double, double) Function(double at, double x, double y);

const double _wide = 360;
const double _high = 640;
const double _focal = 470;
const TrackBox _tin = TrackBox(200, 300, 260, 400);

/// Growing, turning and sliding around the middle of the picture.
(double, double) _swept(double at, double x, double y) {
  final double grown = 1 + 0.12 * at;
  final double turn = 0.05 * at;
  final double fromX = x - _wide / 2;
  final double fromY = y - _high / 2;

  return (
    _wide / 2 + grown * (cos(turn) * fromX - sin(turn) * fromY) - 45 * at,
    _high / 2 + grown * (sin(turn) * fromX + cos(turn) * fromY) + 25 * at,
  );
}

(double, double) _still(double at, double x, double y) => (x, y);

/// How far a shaking hand has turned the phone to the right, in radians, and
/// how fast it does.
double _shake(double at) => 0.06 * sin(9 * at);
double _shaking(double at) => 0.54 * cos(9 * at);

/// The picture of a phone that only turns about its upright axis.
(double, double) _shaken(double at, double x, double y) {
  final double aheadX = (x - _wide / 2) / _focal;
  final double turn = -_shake(at);
  final double depth = cos(turn) - sin(turn) * aheadX;

  return (
    _wide / 2 + _focal * (cos(turn) * aheadX + sin(turn)) / depth,
    _high / 2 + (y - _high / 2) / depth,
  );
}

/// A box of the first picture as it lies at a time: its middle goes along, and
/// its sides grow as the picture does there.
TrackBox _moved(TrackBox box, Movement movement, double at) {
  final double x = box.centerX;
  final double y = box.centerY;
  final (double, double) middle = movement(at, x, y);
  final (double, double) right = movement(at, x + 1, y);
  final (double, double) down = movement(at, x, y + 1);
  final double grown = sqrt(
    ((right.$1 - middle.$1) * (down.$2 - middle.$2) -
            (right.$2 - middle.$2) * (down.$1 - middle.$1))
        .abs(),
  );

  return TrackBox(
    middle.$1 - box.width / 2 * grown,
    middle.$2 - box.height / 2 * grown,
    middle.$1 + box.width / 2 * grown,
    middle.$2 + box.height / 2 * grown,
  );
}

TrackBox _inParts(TrackBox box) => TrackBox(
  box.left / _wide,
  box.top / _high,
  box.right / _wide,
  box.bottom / _high,
);

Duration _time(double seconds) =>
    Duration(microseconds: (seconds * 1000000).round());

/// The most that a side of [found] lies off, in pixels of a 360 wide picture.
double _off(SteadyFrame? found, TrackBox wanted) => <double>[
  (found!.box.left * _wide - wanted.left).abs(),
  (found.box.top * _high - wanted.top).abs(),
  (found.box.right * _wide - wanted.right).abs(),
  (found.box.bottom * _high - wanted.bottom).abs(),
].reduce(max);

/// Spots over the whole scene, followed 30 times a second, and a screen that
/// shows each picture 50 ms after the newest one that was read.
class _Scene {
  _Scene(
    this.movement, {
    this.hasSensor = false,
    this.bare,
    this.hand,
    this.lives,
    this.blurred = double.infinity,
  }) {
    final Random chance = Random(4);
    for (double x = -300; x < 700; x += 22) {
      for (double y = -300; y < 1000; y += 22) {
        _spots.add((
          x + chance.nextDouble() * 18,
          y + chance.nextDouble() * 18,
        ));
      }
    }
  }

  static const double late = 0.05;

  final Movement movement;
  final bool hasSensor;

  /// A place without any spot.
  final TrackBox? bare;

  /// What lies in front of the scene at a time, with spots of its own.
  final TrackBox? Function(double at)? hand;

  /// After how many seconds a spot is lost and found anew, null for never.
  final double? lives;

  /// From when on no point is found any more, in seconds.
  final double blurred;

  final List<(double, double)> _spots = <(double, double)>[];
  final SteadyFrames frames = SteadyFrames((width: 1080, height: 1920));
  double _heard = -0.1;

  static bool _holds(TrackBox? box, double x, double y) =>
      box != null &&
      x > box.left &&
      x < box.right &&
      y > box.top &&
      y < box.bottom;

  void take(int picture) {
    final double at = picture / 30;
    final List<int> numbers = <int>[];
    final List<double> points = <double>[];
    void add(int number, double x, double y) {
      if (x < 2 || x > _wide - 2 || y < 2 || y > _high - 2) return;
      numbers.add(number);
      points.addAll(<double>[x / _wide, y / _high]);
    }

    final TrackBox? cover = hand?.call(at);
    for (int i = 0; at < blurred && i < _spots.length; i++) {
      final (double spotX, double spotY) = _spots[i];
      if (_holds(bare, spotX, spotY)) continue;
      final (double x, double y) = movement(at, spotX, spotY);
      if (_holds(cover, x, y)) continue;
      final int life = lives == null ? 0 : (at + i % 7 / 7) ~/ lives!;
      add(i + life * 10000, x, y);
    }
    if (cover != null) {
      for (int i = 0; i < 100; i++) {
        add(
          900000 + i,
          cover.left + (i % 10 + 0.5) * cover.width / 10,
          cover.top + (i ~/ 10 + 0.5) * cover.height / 10,
        );
      }
    }

    // The sensor is heard up to 10 ms before the picture is on the screen.
    final List<double> turns = <double>[];
    while (hasSensor && _heard + 0.01 <= at + late - 0.01 + 1e-9) {
      _heard += 0.01;
      turns.addAll(<double>[_heard * 1000, 0, _shaking(_heard), 0]);
    }
    frames.hear(
      PictureReport(
        at: _time(at),
        numbers: numbers,
        points: points,
        turns: turns,
        focal: hasSensor ? (x: _focal / _wide, y: _focal / _high) : null,
      ),
    );
  }

  void look(double at, Map<int, TrackBox> found) =>
      frames.look(_time(at), <LookedThing>[
        for (final MapEntry<int, TrackBox> one in found.entries)
          (id: one.key, box: _inParts(one.value), isFound: true, isShown: true),
      ]);

  /// The next picture, and what the screen shows with it.
  Map<int, SteadyFrame> show(int picture) {
    take(picture);

    return frames.show(_time(picture / 30 + late));
  }

  /// Where [box] of the first picture lies on the screen by then.
  TrackBox truth(TrackBox box, int picture) =>
      _moved(box, movement, picture / 30 + late);
}

void main() {
  test('a frame goes along with shift, growth and turn, without a sensor', () {
    final _Scene scene = _Scene(_swept);
    for (int i = 0; i < 60; i++) {
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
      final SteadyFrame? said = scene.show(i)[1];
      if (i < 6) {
        expect(said, isNull);
        continue;
      }
      expect(_off(said, scene.truth(_tin, i)), lessThan(1), reason: '$i');
      if (i >= 11) expect(said!.strength, 1);
    }
  });

  test('an answer that is very late lies right in the newest picture', () {
    final _Scene scene = _Scene(_swept);
    for (int i = 0; i < 45; i++) {
      scene.show(i);
    }
    // 10 ms beside the time of the picture it was found in.
    scene.look(0.51, <int, TrackBox>{1: _moved(_tin, _swept, 0.5)});
    expect(_off(scene.show(45)[1], scene.truth(_tin, 45)), lessThan(1));
  });

  test('the sensor tells a shake ahead, also for a thing without points', () {
    double worst(_Scene scene) {
      double most = 0;
      for (int i = 0; i < 60; i++) {
        if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
        final SteadyFrame? said = scene.show(i)[1];
        if (i >= 6) most = max(most, _off(said, scene.truth(_tin, i)));
      }

      return most;
    }

    expect(worst(_Scene(_shaken, hasSensor: true)), lessThan(1));
    expect(
      worst(_Scene(_shaken, hasSensor: true, bare: _tin.grown(1))),
      lessThan(1),
    );
    expect(worst(_Scene(_shaken)), greaterThan(3));
  });

  test('the turning alone holds a frame for a moment, then it fades', () {
    final _Scene scene = _Scene(_shaken, hasSensor: true, blurred: 1);
    for (int i = 0; i < 60; i++) {
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
      final SteadyFrame? said = scene.show(i)[1];
      if (i < 12) continue;
      if (i <= 40) expect(said!.strength, 1, reason: '$i');
      if (i >= 45) expect(said!.strength, 0, reason: '$i');
      expect(_off(said, scene.truth(_tin, i)), lessThan(1), reason: '$i');
    }
  });

  test('a hand in front makes a frame fade and does not take it along', () {
    const TrackBox beside = TrackBox(20, 100, 80, 180);
    final _Scene scene = _Scene(
      _still,
      hand: (double at) {
        if (at < 0.5) return null;
        final double left = max(_wide - 360 * (at - 0.5), 150);

        return TrackBox(left, 220, left + 150, 480);
      },
    );
    for (int i = 0; i < 60; i++) {
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin, 2: beside});
      final Map<int, SteadyFrame> said = scene.show(i);
      if (i < 12) continue;
      expect(_off(said[1], _tin), lessThan(1), reason: '$i');
      expect(_off(said[2], beside), lessThan(1), reason: '$i');
      expect(said[2]!.strength, 1);
      if (i == 14) expect(said[1]!.strength, 1);
      if (i >= 45) expect(said[1]!.strength, 0);
    }
  });

  test('a trembling detector is calmed, a large error is taken back soon', () {
    final _Scene scene = _Scene(_swept);
    TrackBox beside(double right, double at) {
      final TrackBox box = _moved(_tin, _swept, at);

      return TrackBox(box.left + right, box.top, box.right + right, box.bottom);
    }

    double before = 0;
    for (int i = 0; i < 90; i++) {
      // Every half second, 200 ms late, 2 px to the left and right in turns.
      if (i % 15 == 6) {
        final int look = i ~/ 15;
        scene.look(look / 2, <int, TrackBox>{
          1: beside(look.isEven ? 2 : -2, look / 2),
          2: beside(look == 1 ? 40 : 0, look / 2),
        });
      }
      final Map<int, SteadyFrame> said = scene.show(i);
      if (i < 6) continue;
      final TrackBox truth = scene.truth(_tin, i);
      final double off = said[1]!.box.centerX * _wide - truth.centerX;
      expect(off.abs(), lessThan(2.5));
      // The detector itself jumps by 4 px.
      if (i > 6) expect((off - before).abs(), lessThan(1.2), reason: '$i');
      before = off;

      final double large = said[2]!.box.centerX * _wide - truth.centerX;
      if (i == 35) expect(large, greaterThan(30));
      if (i == 50) expect(large, lessThan(6));
    }
  });

  test('a guess moves nothing, a thing that is let go fades and leaves', () {
    final _Scene scene = _Scene(_swept);
    for (int i = 0; i < 70; i++) {
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
      if (i == 21) {
        scene.frames.look(_time(0.5), <LookedThing>[
          (
            id: 1,
            box: const TrackBox(0, 0, 0.1, 0.1),
            isFound: false,
            isShown: true,
          ),
          (id: 2, box: _inParts(_tin), isFound: true, isShown: false),
        ]);
      }
      if (i == 50) scene.look(1.5, <int, TrackBox>{});
      final Map<int, SteadyFrame> said = scene.show(i);
      expect(said.containsKey(2), isFalse);
      if (i >= 6 && i <= 51) {
        expect(_off(said[1], scene.truth(_tin, i)), lessThan(1), reason: '$i');
      }
      if (i == 51) expect(said[1]!.strength, inExclusiveRange(0, 1));
      if (i >= 55) expect(said, isEmpty);
    }
  });

  test('a thing found long ago still lies right, over new points', () {
    (double, double) swayed(double at, double x, double y) =>
        (x + 30 * sin(at), y + 20 * sin(at / 2));
    final _Scene scene = _Scene(swayed, lives: 2);
    for (int i = 0; i < 300; i++) {
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
      final SteadyFrame? said = scene.show(i)[1];
      if (i < 6) continue;
      expect(_off(said, scene.truth(_tin, i)), lessThan(1), reason: '$i');
    }
  });

  test('a screen that shows an older picture gets the boxes of that one', () {
    final _Scene scene = _Scene(_swept);
    for (int i = 0; i < 40; i++) {
      scene.take(i);
      if (i == 6) scene.look(0, <int, TrackBox>{1: _tin});
      if (i < 9) continue;
      final double shown = (i - 3) / 30;
      final SteadyFrame? said = scene.frames.show(_time(shown))[1];
      expect(_off(said, _moved(_tin, _swept, shown)), lessThan(0.1));
    }
  });
}
