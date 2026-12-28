import 'dart:math';
import 'dart:typed_data';

import 'package:magic_camera/src/tracking/point_link.dart';
import 'package:magic_camera/src/tracking/track_box.dart';
import 'package:magic_camera/src/tracking/tracker.dart';

/// A wall with things and spots on it, filmed by a camera that sees one screen
/// of it at a time: the frames, the noisy boxes and the point links that the
/// native half would send.
class DrawnScene {
  DrawnScene({int seed = 3, this.rate = 3}) : _chance = Random(seed) {
    // Four columns and five rows, 20 things, in two screens of width.
    for (int i = 0; i < 20; i++) {
      final double left = 60 + (i % 10) * 70 + _chance.nextDouble() * 12;
      final double top = 120 + (i ~/ 10) * 230 + _chance.nextDouble() * 60;
      things.add(
        TrackBox(
          left,
          top,
          left + 45 + _chance.nextDouble() * 12,
          top + 70 + _chance.nextDouble() * 30,
        ),
      );
    }
    for (int i = 0; i < 2500; i++) {
      _spots.add((
        _chance.nextDouble() * 900 - 60,
        _chance.nextDouble() * 760 - 40,
      ));
    }
  }

  static const FrameSize size = (width: 360, height: 640);

  /// Frames a second.
  final int rate;

  final Random _chance;

  /// Their places on the wall, in pixels of the picture.
  final List<TrackBox> things = <TrackBox>[];
  final List<(double, double)> _spots = <(double, double)>[];

  final List<_Shot> _shots = <_Shot>[];
  final List<int> _keys = <int>[];

  /// Which thing each detection of the frame shot last is, -1 for none.
  List<int> truth = const <int>[];

  /// The next frame, with the camera's left edge at [atX] pixels of the wall.
  LinkedFrame shoot(double atX) {
    final int frame = _shots.length;
    final _Shot shot = _Shot(
      atX + _gauss(2),
      _gauss(2),
      1 + _gauss(0.01),
      <int, (double, double)>{},
    );
    for (int i = 0; i < _spots.length; i++) {
      final (double x, double y) = shot.place(_spots[i].$1, _spots[i].$2);
      if (x < 0 || x >= size.width || y < 0 || y >= size.height) continue;
      // A spot is not found again every time.
      if (_chance.nextDouble() < 0.25) continue;
      shot.seen[i] = (
        (x + _gauss(0.8)) / size.width,
        (y + _gauss(0.8)) / size.height,
      );
    }
    _shots.add(shot);

    final Map<int, PointLink> links = <int, PointLink>{};
    for (int back = 1; back <= 3 && frame - back >= 0; back++) {
      _link(links, frame - back, shot);
    }
    final List<(int, Map<int, PointLink>)> near =
        <(int, Map<int, PointLink>)>[];
    for (final int key in _keys) {
      final Map<int, PointLink> one = <int, PointLink>{};
      _link(one, key, shot);
      if (one.isNotEmpty) near.add((one[key]!.length, one));
    }
    near.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, Map<int, PointLink> one) in near.take(6)) {
      links.addAll(one);
    }
    final bool isKey = frame % 3 == 0;
    if (isKey) _keys.add(frame);

    return LinkedFrame(
      frame: frame,
      isKey: isKey,
      size: size,
      at: Duration(milliseconds: frame * 1000 ~/ rate),
      detections: _detect(shot),
      links: links,
    );
  }

  void _link(Map<int, PointLink> links, int from, _Shot to) {
    final List<double> numbers = <double>[];
    for (final MapEntry<int, (double, double)> spot
        in _shots[from].seen.entries) {
      final (double, double)? here = to.seen[spot.key];
      if (here == null) continue;
      // One match in twelve is wrong.
      final bool isWrong = _chance.nextInt(12) == 0;
      numbers.addAll(<double>[
        spot.value.$1,
        spot.value.$2,
        isWrong ? _chance.nextDouble() : here.$1,
        isWrong ? _chance.nextDouble() : here.$2,
      ]);
    }
    final int count = numbers.length ~/ 4;
    if (count < 10) return;

    final int kept = min(count, 200);
    links[from] = PointLink(
      Float32List.fromList(<double>[
        for (int i = 0; i < kept; i++)
          ...numbers.sublist(
            4 * (i * count ~/ kept),
            4 * (i * count ~/ kept) + 4,
          ),
      ]),
    );
  }

  List<Detection> _detect(_Shot shot) {
    final List<Detection> found = <Detection>[];
    final List<int> who = <int>[];
    for (int i = 0; i < things.length; i++) {
      final TrackBox thing = things[i];
      final (double left, double top) = shot.place(thing.left, thing.top);
      final (double right, double bottom) = shot.place(
        thing.right,
        thing.bottom,
      );
      if (left < 0 || right > size.width || top < 0 || bottom > size.height) {
        continue;
      }
      // One box in eight is missing.
      if (_chance.nextInt(8) == 0) continue;

      found.add(
        Detection(
          TrackBox(
            (left + _gauss(2)) / size.width,
            (top + _gauss(2)) / size.height,
            (right + _gauss(2)) / size.width,
            (bottom + _gauss(2)) / size.height,
          ),
          0.18 + _chance.nextDouble() * 0.75,
          0,
        ),
      );
      who.add(i);
      // Now and then a part of it is found as a thing of its own.
      if (_chance.nextInt(20) == 0) {
        found.add(
          Detection(
            TrackBox(
              left / size.width,
              top / size.height,
              (left + (right - left) / 2) / size.width,
              (top + (bottom - top) / 3) / size.height,
            ),
            0.4,
            0,
          ),
        );
        who.add(-1);
      }
    }
    truth = who;

    return found;
  }

  double _gauss(double deviation) =>
      deviation *
      sqrt(-2 * log(1 - _chance.nextDouble())) *
      cos(2 * pi * _chance.nextDouble());
}

class _Shot {
  _Shot(this.x, this.y, this.zoom, this.seen);

  final double x;
  final double y;
  final double zoom;

  /// The spots in it, by their number, from 0 to 1.
  final Map<int, (double, double)> seen;

  (double, double) place(double wallX, double wallY) => (
    (wallX - x - DrawnScene.size.width / 2) * zoom + DrawnScene.size.width / 2,
    (wallY - y - DrawnScene.size.height / 2) * zoom +
        DrawnScene.size.height / 2,
  );
}
