import 'dart:math';

import 'point_link.dart';
import 'tracker.dart';

/// A place in the picture, from 0 to 1.
typedef Spot = ({double x, double y});

/// Where a marked surface is in one frame.
typedef SurfaceView = ({int id, List<Spot> points, double confidence});

const int _leastAgreeing = 18;
const double _leastShare = 0.25;
const double _smallest = 0.1;
const double _largest = 15;
const double _reach = 5;
const int _mostTries = 500;
const int _mostSeenKeys = 3;
const int _mostSeenRecent = 3;

/// One marked surface and the frames it is known in.
class _Surface {
  _Surface(this.markFrame, this.mark, this.area);

  final int markFrame;
  final List<Spot> mark;

  /// In pixels of the frame it was marked in.
  final double area;

  /// The key frames it was seen in, and the frames it was seen in last, with
  /// where it was there.
  final Map<int, List<Spot>> keys = <int, List<Spot>>{};
  final Map<int, List<Spot>> recent = <int, List<Spot>>{};

  bool isSeen = true;
}

/// Follows flat surfaces that were marked in a frame, through the point links
/// of later frames. Each is reported where it is, or as lost, never guessed.
class SurfaceFollower {
  final Map<int, _Surface> _surfaces = <int, _Surface>{};

  bool get isEmpty => _surfaces.isEmpty;

  /// The frames the native half has to keep for them.
  Set<int> get pins => <int>{
    for (final _Surface surface in _surfaces.values) ...<int>[
      surface.markFrame,
      ...surface.keys.keys,
    ],
  };

  /// Follows the polygon [points] of [frame], whose size is [size].
  void add(int id, int frame, FrameSize size, List<Spot> points) {
    _surfaces[id] = _Surface(frame, points, _area(points, size).abs());
  }

  void remove(int id) => _surfaces.remove(id);

  /// Forgets all, and answers the ones that were seen.
  List<int> clear() {
    final List<int> seen = hide();
    _surfaces.clear();

    return seen;
  }

  /// Nothing is in the picture: answers the ones that were seen.
  List<int> hide() {
    final List<int> seen = <int>[];
    for (final MapEntry<int, _Surface> entry in _surfaces.entries) {
      if (entry.value.isSeen) seen.add(entry.key);
      entry.value.isSeen = false;
    }

    return seen;
  }

  /// Notes what was said of a surface without a frame of it, as a test does.
  void say(int id, {required bool isSeen}) => _surfaces[id]?.isSeen = isSeen;

  /// Where the surfaces are in [frame]: the ones it shows, and the ids of
  /// those that the frame before showed and this one does not.
  ({List<SurfaceView> seen, List<int> lost}) hear(LinkedFrame frame) {
    final List<SurfaceView> seen = <SurfaceView>[];
    final List<int> lost = <int>[];

    for (final MapEntry<int, _Surface> entry in _surfaces.entries) {
      final _Surface surface = entry.value;
      final SurfaceView? view = _find(entry.key, surface, frame);
      if (view == null) {
        if (surface.isSeen) lost.add(entry.key);
        surface.isSeen = false;
        continue;
      }

      surface.isSeen = true;
      seen.add(view);
      surface.recent[frame.frame] = view.points;
      if (surface.recent.length > _mostSeenRecent) {
        surface.recent.remove(surface.recent.keys.first);
      }
      if (frame.isKey) {
        surface.keys[frame.frame] = view.points;
        if (surface.keys.length > _mostSeenKeys) {
          surface.keys.remove(surface.keys.keys.first);
        }
      }
    }

    return (seen: seen, lost: lost);
  }

  /// From the frame it was marked in where that still holds it, and else from
  /// the one among the others that the most points agree on.
  SurfaceView? _find(int id, _Surface surface, LinkedFrame frame) {
    final PointLink? toMark = frame.links[surface.markFrame];
    if (toMark != null) {
      final (List<Spot>, int, double)? found = _carry(
        surface,
        surface.mark,
        toMark,
        frame.size,
      );
      if (found != null) {
        return (id: id, points: found.$1, confidence: found.$3);
      }
    }

    (List<Spot>, int, double)? best;
    final Map<int, List<Spot>> known = <int, List<Spot>>{
      ...surface.keys,
      ...surface.recent,
    };
    for (final MapEntry<int, List<Spot>> one in known.entries) {
      final PointLink? link = frame.links[one.key];
      if (link == null) continue;
      final (List<Spot>, int, double)? found = _carry(
        surface,
        one.value,
        link,
        frame.size,
      );
      if (found != null && found.$2 > (best?.$2 ?? 0)) best = found;
    }

    return best == null ? null : (id: id, points: best.$1, confidence: best.$3);
  }

  /// [from] moved as the points inside it moved, with how many agree and their
  /// share.
  (List<Spot>, int, double)? _carry(
    _Surface surface,
    List<Spot> from,
    PointLink link,
    FrameSize size,
  ) {
    final List<int> inside = <int>[
      for (int i = 0; i < link.length; i++)
        if (_holds(from, link.fromX(i), link.fromY(i))) i,
    ];
    if (inside.length < _leastAgreeing) return null;

    // One scale for both axes, so that a distance stays one.
    final double unit = max(size.width, size.height) / 2;
    final List<_Pair> pairs = <_Pair>[
      for (final int i in <int>[
        for (final int n in PointLink.spread(inside.length)) inside[n],
      ])
        (
          x: link.fromX(i) * size.width / unit - 1,
          y: link.fromY(i) * size.height / unit - 1,
          u: link.toX(i) * size.width / unit - 1,
          v: link.toY(i) * size.height / unit - 1,
        ),
    ];
    final (List<double>, int)? found = _surfaceOf(pairs, _reach / unit);
    if (found == null) return null;

    final (List<double> h, int agreeing) = found;
    final double share = agreeing / pairs.length;
    if (agreeing < _leastAgreeing || share < _leastShare) return null;

    final List<Spot> moved = <Spot>[];
    for (final Spot spot in from) {
      final double x = spot.x * size.width / unit - 1;
      final double y = spot.y * size.height / unit - 1;
      final double w = h[6] * x + h[7] * y + 1;
      // Beyond the horizon of the surface.
      if (w <= 1e-6) return null;
      moved.add((
        x: ((h[0] * x + h[1] * y + h[2]) / w + 1) * unit / size.width,
        y: ((h[3] * x + h[4] * y + h[5]) / w + 1) * unit / size.height,
      ));
    }

    // Seen from behind, or far from the size it was marked at.
    final double before = _area(from, size);
    final double after = _area(moved, size);
    final double grown = after.abs() / max(surface.area, 1e-9);
    if (before * after <= 0 || grown < _smallest || grown > _largest) {
      return null;
    }

    return (moved, agreeing, share);
  }
}

double _area(List<Spot> points, FrameSize size) {
  double twice = 0;
  for (int i = 0; i < points.length; i++) {
    final Spot a = points[i];
    final Spot b = points[(i + 1) % points.length];
    twice += a.x * b.y - b.x * a.y;
  }

  return twice / 2 * size.width * size.height;
}

bool _holds(List<Spot> polygon, double x, double y) {
  bool isInside = false;
  for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final Spot a = polygon[i];
    final Spot b = polygon[j];
    if ((a.y > y) != (b.y > y) &&
        x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) {
      isInside = !isInside;
    }
  }

  return isInside;
}

typedef _Pair = ({double x, double y, double u, double v});

/// The homography most pairs agree with by RANSAC, and how many do. The random
/// source is seeded, so that the same points give the same answer.
(List<double>, int)? _surfaceOf(List<_Pair> pairs, double reach) {
  final Random chance = Random(1);
  List<_Pair> best = const <_Pair>[];
  int needed = _mostTries;

  List<_Pair> agreeing(List<double> h) => <_Pair>[
    for (final _Pair p in pairs)
      if (_fits(h, p, reach)) p,
  ];

  for (int attempt = 0; attempt < needed; attempt++) {
    final Set<int> sample = <int>{};
    while (sample.length < 4) {
      sample.add(chance.nextInt(pairs.length));
    }
    final List<double>? h = _solve(<_Pair>[
      for (final int i in sample) pairs[i],
    ]);
    if (h == null) continue;

    final List<_Pair> fitting = agreeing(h);
    if (fitting.length <= best.length) continue;

    best = fitting;
    final double share = best.length / pairs.length;
    if (share >= 1) break;
    final double all = log(1 - pow(share, 4));
    if (all < 0) needed = min(_mostTries, (log(0.005) / all).ceil());
  }

  // Once more from everything that agreed.
  if (best.length < 4) return null;
  final List<double>? h = _solve(best);

  return h == null ? null : (h, agreeing(h).length);
}

bool _fits(List<double> h, _Pair p, double reach) {
  final double w = h[6] * p.x + h[7] * p.y + 1;
  if (w <= 1e-6) return false;
  final double du = (h[0] * p.x + h[1] * p.y + h[2]) / w - p.u;
  final double dv = (h[3] * p.x + h[4] * p.y + h[5]) / w - p.v;

  return du * du + dv * dv <= reach * reach;
}

/// Least squares over the normal equations, exact for four pairs.
List<double>? _solve(List<_Pair> pairs) {
  final List<List<double>> system = <List<double>>[
    for (int i = 0; i < 8; i++) List<double>.filled(9, 0),
  ];
  void add(List<double> row, double value) {
    for (int i = 0; i < 8; i++) {
      if (row[i] == 0) continue;
      for (int j = 0; j < 8; j++) {
        system[i][j] += row[i] * row[j];
      }
      system[i][8] += row[i] * value;
    }
  }

  for (final _Pair p in pairs) {
    add(<double>[p.x, p.y, 1, 0, 0, 0, -p.u * p.x, -p.u * p.y], p.u);
    add(<double>[0, 0, 0, p.x, p.y, 1, -p.v * p.x, -p.v * p.y], p.v);
  }

  for (int column = 0; column < 8; column++) {
    int pivot = column;
    for (int row = column + 1; row < 8; row++) {
      if (system[row][column].abs() > system[pivot][column].abs()) pivot = row;
    }
    // Points on a line hold no surface.
    if (system[pivot][column].abs() < 1e-9) return null;
    final List<double> swapped = system[column];
    system[column] = system[pivot];
    system[pivot] = swapped;
    for (int row = 0; row < 8; row++) {
      if (row == column) continue;
      final double factor = system[row][column] / system[column][column];
      for (int j = column; j < 9; j++) {
        system[row][j] -= factor * system[column][j];
      }
    }
  }

  return <double>[for (int i = 0; i < 8; i++) system[i][8] / system[i][i]];
}
