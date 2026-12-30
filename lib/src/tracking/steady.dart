import 'dart:math';
import 'dart:typed_data';

import 'point_link.dart';
import 'track_box.dart';

/// What the native half read from one picture between two looks.
class PictureReport {
  const PictureReport({
    required this.at,
    required this.numbers,
    required this.points,
    required this.turns,
    required this.focal,
  });

  /// When the camera took it, on the camera's clock.
  final Duration at;

  /// A number for each point, the same as long as it is followed and never
  /// used twice.
  final List<int> numbers;

  /// Two numbers a point, x and y from 0 to 1 in the upright picture.
  final List<double> points;

  /// Every sample of the turning since the last report, four numbers each: ms
  /// on the clock of [at], then rad/s about the axes of the upright picture (x
  /// right, y down, z into the scene). They may be newer than the picture.
  /// Empty without a sensor.
  final List<double> turns;

  /// The focal length in parts of the picture's width and height, null when
  /// nobody knows it. The turning is left out then.
  final ({double x, double y})? focal;
}

/// One thing after a look: its box in the picture of the look, whether the
/// detector found it there (or its place is only a guess), and whether it is to
/// have a frame on the screen.
typedef LookedThing = ({int id, TrackBox box, bool isFound, bool isShown});

/// A frame on the screen, from 0 (not seen) to 1 strong.
typedef SteadyFrame = ({TrackBox box, double strength});

/// The fits are done in pixels of a picture this wide, whatever its real size.
const double _wide = 360;

/// How long pictures, turning samples and looks are kept, in s.
const double _kept = 3;

/// Points off the movement of the others by more px than the last one count for
/// nothing. The limit narrows, so that what moves by itself drops out.
const List<double> _offWhole = <double>[12, 8, 4, 4, 4];
const List<double> _offLocal = <double>[4, 2.5, 1.5, 1.5];

/// Fewer points than this alive since the look: the moves from picture to
/// picture are chained instead.
const int _leastWhole = 25;

/// A box's own movement counts n / (n + this) beside that of the whole picture,
/// n being the points that agree. Its growth needs more: px² around their
/// middle.
const double _prior = 1.5;
const double _priorGrowth = 1500;

/// Points up to this many half sides (and a margin in px) from the middle of a
/// box count, those outside of it less and less.
const double _reach = 1.8;
const double _margin = 4;

/// Over how many pictures the speed is read that carries the frames ahead.
const int _speedOver = 2;

/// Over how many s the turning is read that goes on after the last sample.
const double _rateOver = 0.02;

/// How quickly a rest is taken back: Hz where it is small, and Hz more for each
/// part of the box's size it is off.
const double _calm = 0.6;
const double _eager = 12;

/// Under this share of its points, against that of the whole picture, something
/// is in front of a thing. It takes so many points in the box to tell.
const double _covered = 0.35;
const int _leastPoints = 4;

/// Under this share of all points the picture is lost, and how long the turning
/// is believed alone, in s.
const double _lost = 0.15;
const double _blind = 0.35;

/// From nothing to full and back, in s.
const double _fade = 0.12;

/// Keeps the frames of things on their things between two looks.
///
/// A box goes straight from the picture it was found in to the newest one: by
/// the turning of the phone, then by what the whole picture did beside it, then
/// by what the points in the box did. Points born later have no say, so a hand
/// that comes in front takes nothing along. What a new look says otherwise is
/// taken back slowly where it is small and quickly where it is large, and that
/// alone is filtered, never the movement.
///
/// [hear] takes every picture, [look] every look, and [show] says where the
/// frames are at the moment of the display. One is for one opening of the
/// camera and one shape of the picture.
class SteadyFrames {
  SteadyFrames(FrameSize size) : _high = _wide * size.height / size.width;

  final double _high;

  /// In the order of time: those of the last [_kept] seconds, and the older
  /// ones that a frame still starts from.
  final List<_Picture> _pictures = <_Picture>[];
  final _Turns _turns = _Turns();

  /// The looks that no [show] has seen yet.
  final List<({double at, List<LookedThing> things})> _looks =
      <({double at, List<LookedThing> things})>[];
  final Map<int, _Frame> _frames = <int, _Frame>{};

  /// The newest picture of the last [show], and the ways that lead there.
  _Picture? _heard;
  final Map<_Picture, _Passage> _passages = <_Picture, _Passage>{};

  double? _shownAt;

  /// Since when the points of the whole picture are lost.
  double? _lostSince;

  /// Takes in the points of the next picture.
  void hear(PictureReport report) {
    // 1. How far the phone had turned by each picture, once a sample tells.
    final _Picture picture = _Picture(report, _high);
    _turns.add(report.turns);
    for (final _Picture one in _pictures.followedBy(<_Picture>[picture])) {
      if (one.way == null && _turns.reaches(one.at)) {
        one.way = _turns.wayAt(one.at);
      }
    }

    // 2. The step from the picture before, for when few points live longer.
    if (_pictures.isNotEmpty) {
      final _Passage step = _straight(_pictures.last, picture);
      picture
        ..step = step.warp
        ..held = step.held;
    }
    _pictures.add(picture);

    // 3. What no look can ask for any more. The step over a picture that goes
    // is kept in the one after it.
    final double since = picture.at - _kept;
    _looks.removeWhere((look) => look.at < since);
    final Set<_Picture> tied = <_Picture>{
      for (final _Frame frame in _frames.values) frame.picture,
    };
    int i = 0;
    while (_pictures[i].at < since) {
      if (tied.contains(_pictures[i])) {
        i++;
        continue;
      }
      final _Picture gone = _pictures.removeAt(i);
      _pictures[i]
        ..step = _pictures[i].step * gone.step
        ..held = min(_pictures[i].held, gone.held);
    }
  }

  /// Takes in what is known after a look at the picture of [at], which may be
  /// up to 3 s old. A thing that is not in it, or not to be shown, fades.
  void look(Duration at, List<LookedThing> things) =>
      _looks.add((at: _seconds(at), things: things));

  /// The frames at the moment [at] of the display, on the camera's clock, by
  /// the id of their thing. [at] never goes back.
  Map<int, SteadyFrame> show(Duration at) {
    final double now = _seconds(at);
    final int newest = _pictures.lastIndexWhere((_Picture p) => p.at <= now);
    if (newest < 0) return const <int, SteadyFrame>{};

    final _Picture heard = _pictures[newest];
    if (!identical(heard, _heard)) _passages.clear();
    _heard = heard;
    final double since = now - (_shownAt ?? now);
    _shownAt = now;

    // 1. The frames are tied to what the looks since the last call found.
    for (final (at: double at, things: List<LookedThing> things) in _looks) {
      _takeIn(_nearest(at), things);
    }
    _looks.clear();
    if (_frames.isEmpty) return const <int, SteadyFrame>{};

    // 2. A part of what they are off is taken back, more of it where it is
    // much.
    for (final _Frame frame in _frames.values) {
      final _Rest off = frame.off;
      final double most = <double>[
        off.x.abs(),
        off.y.abs(),
        off.wide.abs(),
        off.high.abs(),
      ].reduce(max);
      final double left = exp(-2 * pi * (_calm + _eager * most) * since);
      frame.off = (
        x: off.x * left,
        y: off.y * left,
        wide: off.wide * left,
        high: off.high * left,
      );
    }

    // 3. To the newest picture, and ahead to the display.
    final Map<int, TrackBox> boxes = <int, TrackBox>{
      for (final MapEntry<int, _Frame> one in _frames.entries)
        one.key: _placeOf(one.value),
    };
    _fadeAll(boxes, now, since);
    final TrackBox Function(TrackBox) ahead = _ahead(newest, now);
    final Map<int, SteadyFrame> shown = <int, SteadyFrame>{
      for (final MapEntry<int, _Frame> one in _frames.entries)
        one.key: (
          box: _inParts(ahead(boxes[one.key]!)),
          strength: one.value.strength,
        ),
    };
    _frames.removeWhere((_, _Frame one) => one.isGone && one.strength == 0);

    return shown;
  }

  _Picture _nearest(double at) => _pictures.reduce(
    (_Picture a, _Picture b) => (b.at - at).abs() < (a.at - at).abs() ? b : a,
  );

  void _takeIn(_Picture picture, List<LookedThing> things) {
    final Map<int, LookedThing> shown = <int, LookedThing>{
      for (final LookedThing one in things)
        if (one.isShown) one.id: one,
    };
    for (final MapEntry<int, _Frame> one in _frames.entries) {
      one.value.isGone = !shown.containsKey(one.key);
    }

    for (final LookedThing one in shown.values) {
      final TrackBox box = _inPixels(one.box);
      final _Frame? frame = _frames[one.id];
      if (frame == null) {
        _frames[one.id] = _Frame(box, picture);
      } else if (one.isFound) {
        // The place on the screen stays, and is counted from the new box.
        final TrackBox before = _placeOf(frame);
        frame
          ..box = box
          ..picture = picture
          ..off = _between(_carried(box, _passage(picture)), before);
      }
      // One that was only guessed goes on from where it was found last: that
      // way is known picture by picture.
    }
  }

  /// Where a frame is in the newest picture, with what it is still off.
  TrackBox _placeOf(_Frame frame) =>
      _shifted(_carried(frame.box, _passage(frame.picture)), frame.off);

  void _fadeAll(Map<int, TrackBox> boxes, double now, double since) {
    // 1. Whether the picture as a whole can still be followed.
    final _Picture latest = _frames.values
        .map((_Frame one) => one.picture)
        .reduce((_Picture a, _Picture b) => b.at > a.at ? b : a);
    if (_passage(latest).livingShare >= _lost) {
      _lostSince = null;
    } else {
      _lostSince ??= now;
    }
    final double? lostSince = _lostSince;
    final bool isBlind = lostSince != null && now - lostSince > _blind;

    // 2. What is let go, covered or out of the picture goes.
    for (final MapEntry<int, _Frame> one in _frames.entries) {
      final _Frame frame = one.value;
      final TrackBox box = boxes[one.key]!;
      final bool isOut =
          box.right < 0 ||
          box.bottom < 0 ||
          box.left > _wide ||
          box.top > _high;
      final bool goes =
          frame.isGone ||
          isBlind ||
          isOut ||
          (lostSince == null && _isCovered(frame));
      final double step = since / _fade;
      frame.strength = (frame.strength + (goes ? -step : step)).clamp(0, 1);
    }
  }

  /// Whether the points of a frame died while those of the picture live.
  bool _isCovered(_Frame frame) {
    final _Passage passage = _passage(frame.picture);
    final int atFirst = _inside(frame.box, frame.picture.x, frame.picture.y);
    if (atFirst < _leastPoints) return false;

    final int still = _inside(frame.box, passage.fromX, passage.fromY);

    return still / atFirst / max(passage.livingShare, 1e-6) < _covered;
  }

  // ---------------------------------------------------------------------------
  // From picture to picture
  // ---------------------------------------------------------------------------

  /// How the picture moves when the phone turns from [start] to [end].
  _Warp _turned(_Picture start, _Way end) {
    final ({double x, double y})? focal = start.focal;
    if (focal == null || _turns.isEmpty) return _Warp.same;

    final _Way from = _wayOf(start);
    final double fx = focal.x * _wide;
    final double fy = focal.y * _high;
    const double cx = _wide / 2;
    final double cy = _high / 2;

    return _Warp(<double>[fx, 0, cx, 0, fy, cy, 0, 0, 1]) *
        // The scene turns against the camera.
        _Warp.turning(from.x - end.x, from.y - end.y, from.z - end.z) *
        _Warp(<double>[1 / fx, 0, -cx / fx, 0, 1 / fy, -cy / fy, 0, 0, 1]);
  }

  _Way _wayOf(_Picture picture) => picture.way ?? _turns.wayAt(picture.at);

  /// By the points that live in both pictures: the turning, and then what most
  /// of them did beside it.
  _Passage _straight(_Picture old, _Picture now) {
    final List<int> pairs = <int>[];
    for (int i = 0; i < old.numbers.length; i++) {
      final int? j = now.places[old.numbers[i]];
      if (j != null) pairs.addAll(<int>[i, j]);
    }
    final int count = pairs.length ~/ 2;
    final Float64List fromX = Float64List(count);
    final Float64List fromY = Float64List(count);
    final Float64List toX = Float64List(count);
    final Float64List toY = Float64List(count);
    final Float64List laidX = Float64List(count);
    final Float64List laidY = Float64List(count);
    final _Warp coarse = _turns.isEmpty
        ? _Warp.same
        : _turned(old, _wayOf(now));
    for (int k = 0; k < count; k++) {
      fromX[k] = old.x[pairs[2 * k]];
      fromY[k] = old.y[pairs[2 * k]];
      toX[k] = now.x[pairs[2 * k + 1]];
      toY[k] = now.y[pairs[2 * k + 1]];
      final (double x, double y) = coarse.place(fromX[k], fromY[k]);
      laidX[k] = x;
      laidY[k] = y;
    }
    final (_Warp rest, int held) = _whole(laidX, laidY, toX, toY);

    return _Passage(
      fromX,
      fromY,
      toX,
      toY,
      rest * coarse,
      held,
      count / max(1, old.numbers.length),
    );
  }

  /// From [old] to the newest picture.
  _Passage _passage(_Picture old) => _passages[old] ??= _found(old, _heard!);

  _Passage _found(_Picture old, _Picture heard) {
    final _Passage straight = _straight(old, heard);
    if (identical(old, heard)) return straight.by(_Warp.same);
    if (straight.held >= _leastWhole) return straight;

    _Warp chained = _Warp.same;
    final int last = _pictures.indexOf(heard);
    for (int i = _pictures.indexOf(old) + 1; i <= last; i++) {
      chained = _pictures[i].step * chained;
    }

    return straight.by(chained);
  }

  /// Leads boxes of the newest picture, by its place in [_pictures], to the
  /// moment [now]: the turning is felt nearly up to then, and only what else
  /// moved the whole picture goes on as it was.
  TrackBox Function(TrackBox) _ahead(int newest, double now) {
    final _Picture heard = _pictures[newest];
    final _Picture old = _pictures[max(0, newest - _speedOver)];
    final double time = now - heard.at;
    if (time <= 0 || identical(old, heard)) return (TrackBox box) => box;

    final double share = time / (heard.at - old.at);
    final _Warp base = _passage(old).warp;
    final _Warp back = base.inverse;
    final bool isTurning = !_turns.isEmpty;
    final _Warp coarse = isTurning ? _turned(old, _wayOf(heard)) : _Warp.same;
    final _Warp felt = isTurning
        ? _turned(heard, _turns.wayAt(now))
        : _Warp.same;

    return (TrackBox box) {
      final TrackBox started = _laid(box, back);
      final TrackBox before = _laid(started, base);
      final TrackBox turned = _laid(started, coarse);
      final TrackBox to = _laid(box, felt);

      return TrackBox(
        to.left + (before.left - turned.left) * share,
        to.top + (before.top - turned.top) * share,
        to.right + (before.right - turned.right) * share,
        to.bottom + (before.bottom - turned.bottom) * share,
      );
    };
  }

  TrackBox _inPixels(TrackBox box) => TrackBox(
    box.left * _wide,
    box.top * _high,
    box.right * _wide,
    box.bottom * _high,
  );

  TrackBox _inParts(TrackBox box) => TrackBox(
    box.left / _wide,
    box.top / _high,
    box.right / _wide,
    box.bottom / _high,
  );
}

double _seconds(Duration time) => time.inMicroseconds / 1000000;

/// What a frame is off from its box: the middle in parts of the size, and the
/// growth of the sides as logarithms.
typedef _Rest = ({double x, double y, double wide, double high});

/// One frame on the screen.
class _Frame {
  _Frame(this.box, this.picture);

  /// Where it was found last.
  TrackBox box;
  _Picture picture;

  _Rest off = (x: 0, y: 0, wide: 0, high: 0);
  double strength = 0;
  bool isGone = false;
}

/// [box] with [off] put on it.
TrackBox _shifted(TrackBox box, _Rest off) => _around(
  box.centerX + off.x * box.width,
  box.centerY + off.y * box.height,
  box.width / 2 * exp(off.wide),
  box.height / 2 * exp(off.high),
);

/// What [_shifted] needs to make [wanted] of [box].
_Rest _between(TrackBox box, TrackBox wanted) => (
  x: (wanted.centerX - box.centerX) / box.width,
  y: (wanted.centerY - box.centerY) / box.height,
  wide: log(wanted.width / box.width),
  high: log(wanted.height / box.height),
);

TrackBox _around(double x, double y, double halfX, double halfY) =>
    TrackBox(x - halfX, y - halfY, x + halfX, y + halfY);

/// One picture's points, in pixels of the [_wide] picture.
class _Picture {
  _Picture(PictureReport report, double high)
    : at = _seconds(report.at),
      focal = report.focal,
      numbers = report.numbers,
      x = Float64List(report.numbers.length),
      y = Float64List(report.numbers.length) {
    for (int i = 0; i < numbers.length; i++) {
      x[i] = report.points[2 * i] * _wide;
      y[i] = report.points[2 * i + 1] * high;
      places[numbers[i]] = i;
    }
  }

  /// In s.
  final double at;
  final ({double x, double y})? focal;
  final List<int> numbers;
  final Float64List x;
  final Float64List y;

  /// Where a number stands in [numbers].
  final Map<int, int> places = <int, int>{};

  /// How far the phone had turned by then, null until a sample reaches it.
  _Way? way;

  /// From the picture before it, and how many points agree on that.
  _Warp step = _Warp.same;
  int held = 0;
}

/// How the points went from one picture to another, and the whole picture with
/// them.
class _Passage {
  _Passage(
    this.fromX,
    this.fromY,
    this.toX,
    this.toY,
    this.warp,
    this.held,
    this.livingShare,
  );

  /// The points that live in both.
  final Float64List fromX;
  final Float64List fromY;
  final Float64List toX;
  final Float64List toY;

  final _Warp warp;

  /// How many of them agree on it.
  final int held;

  /// The share of the older picture's points that still live.
  final double livingShare;

  /// The same points, with the whole picture moved by [other].
  _Passage by(_Warp other) =>
      _Passage(fromX, fromY, toX, toY, other, held, livingShare);

  /// What each point did beside the whole picture, x and y.
  late final (Float64List, Float64List) rest = _rest();

  (Float64List, Float64List) _rest() {
    final Float64List restX = Float64List(fromX.length);
    final Float64List restY = Float64List(fromX.length);
    for (int i = 0; i < fromX.length; i++) {
      final (double x, double y) = warp.place(fromX[i], fromY[i]);
      restX[i] = toX[i] - x;
      restY[i] = toY[i] - y;
    }

    return (restX, restY);
  }
}

int _inside(TrackBox box, Float64List x, Float64List y) {
  int count = 0;
  for (int i = 0; i < x.length; i++) {
    if (x[i] >= box.left &&
        x[i] <= box.right &&
        y[i] >= box.top &&
        y[i] <= box.bottom) {
      count++;
    }
  }

  return count;
}

/// [box] moved by [warp] at its middle. It grows across and down alike.
TrackBox _laid(TrackBox box, _Warp warp) {
  final double x = box.centerX;
  final double y = box.centerY;
  final (double atX, double atY) = warp.place(x, y);
  final (double rightX, double rightY) = warp.place(x + 1, y);
  final (double downX, double downY) = warp.place(x, y + 1);
  final double grown = sqrt(
    ((rightX - atX) * (downY - atY) - (rightY - atY) * (downX - atX)).abs(),
  );

  return _around(atX, atY, box.width / 2 * grown, box.height / 2 * grown);
}

/// [box] moved with the whole picture, and then by what the points in and
/// around it did beside that.
TrackBox _carried(TrackBox box, _Passage passage) {
  final TrackBox laid = _laid(box, passage.warp);
  final int count = passage.fromX.length;
  final (Float64List restX, Float64List restY) = passage.rest;

  // 1. How much each point has to say: all of it inside.
  final double middleX = box.centerX;
  final double middleY = box.centerY;
  final Float64List weights = Float64List(count);
  final List<int> near = <int>[];
  double total = 0;
  for (int i = 0; i < count; i++) {
    final double far = max(
      (passage.fromX[i] - middleX).abs() / (box.width / 2 + _margin),
      (passage.fromY[i] - middleY).abs() / (box.height / 2 + _margin),
    );
    if (far > _reach) continue;
    weights[i] = far <= 1 ? 1 : 1 / (far * far * far * far);
    total += weights[i];
    near.add(i);
  }
  if (near.isEmpty) return laid;

  // 2. The shift that most of them agree on, of two depths the one that fills
  // more of the box, and from there the shift and growth of those close to it.
  double shiftX = _middle(restX, near, weights, total);
  double shiftY = _middle(restY, near, weights, total);
  double growth = 0;
  double agreeing = 0;
  for (final double limit in _offLocal) {
    double held = 0;
    double sumX = 0;
    double sumY = 0;
    double sumRestX = 0;
    double sumRestY = 0;
    double sumJoint = 0;
    double sumFar = 0;
    for (final int i in near) {
      final double awayX = passage.fromX[i] - middleX;
      final double awayY = passage.fromY[i] - middleY;
      final double offX = restX[i] - shiftX - growth * awayX;
      final double offY = restY[i] - shiftY - growth * awayY;
      final double weight =
          weights[i] * _trust(offX * offX + offY * offY, limit);
      if (weight == 0) continue;
      held += weight;
      sumX += weight * awayX;
      sumY += weight * awayY;
      sumRestX += weight * restX[i];
      sumRestY += weight * restY[i];
      sumJoint += weight * (awayX * restX[i] + awayY * restY[i]);
      sumFar += weight * (awayX * awayX + awayY * awayY);
    }
    agreeing = held;
    if (held == 0) {
      // Nothing near the middle shift: it is tried without one.
      shiftX = shiftY = growth = 0;
      continue;
    }

    // The sums around the middle of the points, from those around the box's.
    final double joint = sumJoint - (sumX * sumRestX + sumY * sumRestY) / held;
    final double spread = sumFar - (sumX * sumX + sumY * sumY) / held;
    growth = joint / (spread + _priorGrowth);
    shiftX = (sumRestX - growth * sumX) / held;
    shiftY = (sumRestY - growth * sumY) / held;
  }
  if (agreeing == 0) return laid;

  final double part = agreeing / (agreeing + _prior);

  return _around(
    laid.centerX + shiftX * part,
    laid.centerY + shiftY * part,
    laid.width / 2 * (1 + growth),
    laid.height / 2 * (1 + growth),
  );
}

/// How far a point is believed: 1 where it fits, 0 from [limit] px on.
double _trust(double squaredOff, double limit) {
  final double left = 1 - squaredOff / (limit * limit);

  return left <= 0 ? 0 : left * left;
}

/// The weighted median of the [values] at the places [taken], which are left in
/// their order.
double _middle(
  Float64List values,
  List<int> taken,
  Float64List weights,
  double total,
) {
  taken.sort((int a, int b) => values[a].compareTo(values[b]));
  double sum = 0;
  for (final int i in taken) {
    sum += weights[i];
    if (sum >= total / 2) return values[i];
  }

  return values[taken.last];
}

/// The shift, growth and turn that most points agree on, and how many do.
(_Warp, int) _whole(
  Float64List fromX,
  Float64List fromY,
  Float64List toX,
  Float64List toY,
) {
  final int count = fromX.length;
  if (count < 6) return (_Warp.same, 0);

  // `u = a x - b y + shiftX`, `v = b x + a y + shiftY`.
  double a = 1;
  double b = 0;
  final Float64List moves = Float64List(count);
  for (int i = 0; i < count; i++) {
    moves[i] = toX[i] - fromX[i];
  }
  double shiftX = _median(moves);
  for (int i = 0; i < count; i++) {
    moves[i] = toY[i] - fromY[i];
  }
  double shiftY = _median(moves);
  int agreeing = 0;
  final Float64List weights = Float64List(count);

  for (final double limit in _offWhole) {
    double total = 0;
    double meanX = 0;
    double meanY = 0;
    double meanU = 0;
    double meanV = 0;
    agreeing = 0;
    for (int i = 0; i < count; i++) {
      final double offX = toX[i] - (a * fromX[i] - b * fromY[i] + shiftX);
      final double offY = toY[i] - (b * fromX[i] + a * fromY[i] + shiftY);
      final double weight = _trust(offX * offX + offY * offY, limit);
      weights[i] = weight;
      if (weight == 0) continue;
      agreeing++;
      total += weight;
      meanX += weight * fromX[i];
      meanY += weight * fromY[i];
      meanU += weight * toX[i];
      meanV += weight * toY[i];
    }
    if (total < 4) {
      agreeing = 0;
      break;
    }
    meanX /= total;
    meanY /= total;
    meanU /= total;
    meanV /= total;

    double along = 0;
    double across = 0;
    double spread = 0;
    for (int i = 0; i < count; i++) {
      final double weight = weights[i];
      if (weight == 0) continue;
      final double x = fromX[i] - meanX;
      final double y = fromY[i] - meanY;
      final double u = toX[i] - meanU;
      final double v = toY[i] - meanV;
      along += weight * (x * u + y * v);
      across += weight * (x * v - y * u);
      spread += weight * (x * x + y * y);
    }
    a = along / spread;
    b = across / spread;
    shiftX = meanU - (a * meanX - b * meanY);
    shiftY = meanV - (b * meanX + a * meanY);
  }

  return (_Warp(<double>[a, -b, shiftX, b, a, shiftY, 0, 0, 1]), agreeing);
}

/// Leaves [values] in another order. Only the side that holds the middle is
/// sorted on, since a whole sort took half the time of a picture.
double _median(Float64List values) {
  final int half = values.length ~/ 2;
  int low = 0;
  int high = values.length - 1;
  while (low < high) {
    final double pivot = values[(low + high) ~/ 2];
    int i = low;
    int j = high;
    while (i <= j) {
      while (values[i] < pivot) {
        i++;
      }
      while (values[j] > pivot) {
        j--;
      }
      if (i > j) break;
      final double swapped = values[i];
      values[i++] = values[j];
      values[j--] = swapped;
    }
    if (half <= j) {
      high = j;
    } else if (half >= i) {
      low = i;
    } else {
      break;
    }
  }
  if (values.length.isOdd) return values[half];

  // All before the middle are no greater than it by now.
  double below = values[0];
  for (int i = 1; i < half; i++) {
    below = max(below, values[i]);
  }

  return (below + values[half]) / 2;
}

/// A homography, its nine numbers row by row.
class _Warp {
  const _Warp(this.m);

  /// The turning by a vector, whose length is the angle in radians.
  factory _Warp.turning(double x, double y, double z) {
    final double angle = sqrt(x * x + y * y + z * z);
    if (angle < 1e-12) return same;

    final double s = sin(angle) / angle;
    final double c = (1 - cos(angle)) / (angle * angle);

    return _Warp(<double>[
      1 - c * (y * y + z * z),
      c * x * y - s * z,
      c * x * z + s * y,
      c * x * y + s * z,
      1 - c * (x * x + z * z),
      c * y * z - s * x,
      c * x * z - s * y,
      c * y * z + s * x,
      1 - c * (x * x + y * y),
    ]);
  }

  static const _Warp same = _Warp(<double>[1, 0, 0, 0, 1, 0, 0, 0, 1]);

  final List<double> m;

  /// First [other], then this.
  _Warp operator *(_Warp other) => _Warp(<double>[
    for (int row = 0; row < 9; row += 3)
      for (int column = 0; column < 3; column++)
        m[row] * other.m[column] +
            m[row + 1] * other.m[column + 3] +
            m[row + 2] * other.m[column + 6],
  ]);

  /// Up to a factor, which [place] divides out.
  _Warp get inverse => _Warp(<double>[
    m[4] * m[8] - m[5] * m[7],
    m[2] * m[7] - m[1] * m[8],
    m[1] * m[5] - m[2] * m[4],
    m[5] * m[6] - m[3] * m[8],
    m[0] * m[8] - m[2] * m[6],
    m[2] * m[3] - m[0] * m[5],
    m[3] * m[7] - m[4] * m[6],
    m[1] * m[6] - m[0] * m[7],
    m[0] * m[4] - m[1] * m[3],
  ]);

  (double, double) place(double x, double y) {
    final double depth = m[6] * x + m[7] * y + m[8];

    return (
      (m[0] * x + m[1] * y + m[2]) / depth,
      (m[3] * x + m[4] * y + m[5]) / depth,
    );
  }
}

/// How far the phone has turned about each axis since the first sample, in
/// radians. Over the parts of a second that are asked for, the order of the
/// axes is no matter.
typedef _Way = ({double x, double y, double z});

/// One sample: when it was felt in s, how fast the phone turned in rad/s, and
/// how far it had turned by then.
typedef _Turn = ({double at, _Way rate, _Way way});

/// What the gyroscope said in the last seconds.
class _Turns {
  final List<_Turn> _all = <_Turn>[];

  bool get isEmpty => _all.isEmpty;

  /// Whether a sample is as new as [time].
  bool reaches(double time) => _all.isNotEmpty && _all.last.at >= time;

  void add(List<double> rows) {
    for (int i = 0; i < rows.length; i += 4) {
      final double at = rows[i] / 1000;
      final _Way rate = (x: rows[i + 1], y: rows[i + 2], z: rows[i + 3]);
      _Way way = (x: 0, y: 0, z: 0);
      if (_all.isNotEmpty) {
        final _Turn last = _all.last;
        final double half = (at - last.at) / 2;
        way = (
          x: last.way.x + (rate.x + last.rate.x) * half,
          y: last.way.y + (rate.y + last.rate.y) * half,
          z: last.way.z + (rate.z + last.rate.z) * half,
        );
      }
      _all.add((at: at, rate: rate, way: way));
    }
    if (_all.isEmpty) return;

    final double since = _all.last.at - _kept;
    _all.removeRange(0, _all.indexWhere((_Turn one) => one.at >= since));
  }

  /// How far the phone has turned by [time]. After the last sample the last
  /// turning goes on.
  _Way wayAt(double time) {
    final _Turn last = _all.last;
    if (time <= last.at) return _known(time);

    return _part(
      _known(last.at - _rateOver),
      last.way,
      1 + (time - last.at) / _rateOver,
    );
  }

  _Way _known(double time) {
    if (time <= _all.first.at) return _all.first.way;

    // The first sample that is not older.
    int low = 0;
    int high = _all.length - 1;
    while (high - low > 1) {
      final int half = (low + high) ~/ 2;
      _all[half].at < time ? low = half : high = half;
    }
    final _Turn before = _all[low];
    final _Turn after = _all[high];

    return _part(
      before.way,
      after.way,
      (time - before.at) / (after.at - before.at),
    );
  }

  static _Way _part(_Way from, _Way to, double part) => (
    x: from.x + (to.x - from.x) * part,
    y: from.y + (to.y - from.y) * part,
    z: from.z + (to.z - from.z) * part,
  );
}
