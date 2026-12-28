import 'dart:math';

import 'point_link.dart';
import 'track_box.dart';

/// The box of one frame in another, by the movement of what lies in and around
/// it: [link] leads from the frame of [box], of size [from], to the frame of the
/// answer, of size [to]. Null when nothing holds it.
TrackBox? carryBox(TrackBox box, PointLink link, FrameSize from, FrameSize to) {
  if (link.length < 10) return null;

  // 1. The points nearest the box, measured in its own half sides.
  final double halfX = box.width / 2;
  final double halfY = box.height / 2;
  final List<(double, int)> near = <(double, int)>[
    for (int i = 0; i < link.length; i++)
      (
        max(
          (link.fromX(i) - box.centerX).abs() / (halfX + 0.02),
          (link.fromY(i) - box.centerY).abs() / (halfY + 0.02),
        ),
        i,
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  int inside = 0;
  while (inside < near.length && near[inside].$1 < 1.3) {
    inside++;
  }
  if (near[5].$1 > 5) return null;

  final List<int> taken = <int>[
    for (final (_, int i) in near.take(min(max(6, inside), 40))) i,
  ];

  // 2. How they moved, turned and grew.
  final List<double> x = <double>[
    for (final int i in taken) link.fromX(i) * from.width,
  ];
  final List<double> y = <double>[
    for (final int i in taken) link.fromY(i) * from.height,
  ];
  final List<double> u = <double>[
    for (final int i in taken) link.toX(i) * to.width,
  ];
  final List<double> v = <double>[
    for (final int i in taken) link.toY(i) * to.height,
  ];
  final _Similarity? movement = _fit(x, y, u, v);
  final double centerX = box.centerX * from.width;
  final double centerY = box.centerY * from.height;
  final double scale = movement?.scale ?? 1;
  final bool isTrusted =
      movement != null && movement.inliers >= 5 && scale > 0.4 && scale < 2.5;

  // 3. Where no such movement fits, the middle shift of the points.
  final double atX = isTrusted
      ? movement.a * centerX - movement.b * centerY + movement.tx
      : centerX +
            _median(<double>[for (int i = 0; i < x.length; i++) u[i] - x[i]]);
  final double atY = isTrusted
      ? movement.b * centerX + movement.a * centerY + movement.ty
      : centerY +
            _median(<double>[for (int i = 0; i < y.length; i++) v[i] - y[i]]);
  final double grown = isTrusted ? scale : 1;
  final double nextX = halfX * from.width * grown / to.width;
  final double nextY = halfY * from.height * grown / to.height;

  return TrackBox(
    atX / to.width - nextX,
    atY / to.height - nextY,
    atX / to.width + nextX,
    atY / to.height + nextY,
  );
}

double _median(List<double> values) {
  values.sort();
  final int half = values.length ~/ 2;

  return values.length.isOdd
      ? values[half]
      : (values[half - 1] + values[half]) / 2;
}

/// Turn, growth and shift: `u = a x - b y + tx`, `v = b x + a y + ty`.
class _Similarity {
  const _Similarity(this.a, this.b, this.tx, this.ty, this.inliers);

  final double a;
  final double b;
  final double tx;
  final double ty;
  final int inliers;

  double get scale => sqrt(a * a + b * b);
}

const double _reach = 4;
const int _mostTries = 200;

/// RANSAC over pairs of points, then least squares over what agrees. The random
/// source is seeded, so that the same points give the same answer.
_Similarity? _fit(
  List<double> x,
  List<double> y,
  List<double> u,
  List<double> v,
) {
  final int count = x.length;
  final Random chance = Random(1);
  List<int> best = const <int>[];
  int tries = _mostTries;

  for (int attempt = 0; attempt < tries; attempt++) {
    final int i = chance.nextInt(count);
    final int j = (i + 1 + chance.nextInt(count - 1)) % count;
    final double dx = x[j] - x[i];
    final double dy = y[j] - y[i];
    final double length = dx * dx + dy * dy;
    if (length < 1e-6) continue;

    final double du = u[j] - u[i];
    final double dv = v[j] - v[i];
    final double a = (du * dx + dv * dy) / length;
    final double b = (dv * dx - du * dy) / length;
    final double tx = u[i] - (a * x[i] - b * y[i]);
    final double ty = v[i] - (b * x[i] + a * y[i]);
    final List<int> agreeing = <int>[
      for (int k = 0; k < count; k++)
        if (_distance(
              a * x[k] - b * y[k] + tx - u[k],
              b * x[k] + a * y[k] + ty - v[k],
            ) <=
            _reach * _reach)
          k,
    ];
    if (agreeing.length <= best.length) continue;

    best = agreeing;
    // Enough tries to have drawn two good points with 99 %.
    final double share = best.length / count;
    if (share >= 1) break;
    tries = min(_mostTries, (log(0.01) / log(1 - share * share)).ceil());
  }

  return best.length < 2 ? null : _leastSquares(x, y, u, v, best);
}

double _distance(double dx, double dy) => dx * dx + dy * dy;

_Similarity? _leastSquares(
  List<double> x,
  List<double> y,
  List<double> u,
  List<double> v,
  List<int> taken,
) {
  double meanX = 0;
  double meanY = 0;
  double meanU = 0;
  double meanV = 0;
  for (final int k in taken) {
    meanX += x[k];
    meanY += y[k];
    meanU += u[k];
    meanV += v[k];
  }
  meanX /= taken.length;
  meanY /= taken.length;
  meanU /= taken.length;
  meanV /= taken.length;

  double along = 0;
  double across = 0;
  double spread = 0;
  for (final int k in taken) {
    final double px = x[k] - meanX;
    final double py = y[k] - meanY;
    final double pu = u[k] - meanU;
    final double pv = v[k] - meanV;
    along += px * pu + py * pv;
    across += px * pv - py * pu;
    spread += px * px + py * py;
  }
  if (spread < 1e-6) return null;

  final double a = along / spread;
  final double b = across / spread;

  return _Similarity(
    a,
    b,
    meanU - (a * meanX - b * meanY),
    meanV - (b * meanX + a * meanY),
    taken.length,
  );
}
