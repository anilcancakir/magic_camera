import 'dart:math';

import 'point_link.dart';
import 'track_box.dart';

/// Which frames are worth keeping as the best views of things, what to cut of
/// one before it goes, and which of them show a set of things at once.
///
/// It holds no pixels: it names pictures by number, and whoever holds them is
/// told what to keep, cut and drop.

/// One thing as one frame shows it.
class Sighting {
  const Sighting(this.box, this.detail);

  /// In the upright, unmirrored picture, from 0 to 1.
  final TrackBox box;

  /// How much fine structure the pixels of the box hold, 0 or more without an
  /// upper limit, as the native half reads it under `boxSharpness`.
  final double detail;
}

/// A picture that is held: a whole frame, or a part that was cut of one.
class KeptPicture {
  KeptPicture._(
    this.id, {
    required this.area,
    required this.frameSize,
    required this.isFrame,
    required this.at,
    required this.on,
  });

  final int id;

  /// The part of the upright picture it shows.
  final TrackBox area;

  /// The whole picture in pixels, at the scale this one is held in.
  final FrameSize frameSize;

  /// Whether it is a whole frame, which counts towards [ViewBook.mostFrames].
  final bool isFrame;

  /// When the camera took it, on the camera's clock.
  final Duration at;

  /// The things in it, by id.
  final Map<int, Sighting> on;
}

/// Cut the [area] of the picture [from] as the new picture [as], with no side
/// longer than [maxSide] pixels.
class CutOrder {
  const CutOrder({
    required this.from,
    required this.as,
    required this.area,
    required this.maxSide,
  });

  final int from;
  final int as;
  final TrackBox area;
  final int maxSide;
}

/// What the holder of the pictures has to do, in this order: cut, drop, keep.
class ViewOrders {
  const ViewOrders({
    this.crops = const <CutOrder>[],
    this.drop = const <int>[],
    this.keep,
  });

  final List<CutOrder> crops;
  final List<int> drop;

  /// The number to keep the frame just seen under, null for not at all.
  final int? keep;
}

/// One picture with the things it is to show.
class Region {
  const Region(this.picture, this.area, this.ids);

  final KeptPicture picture;

  /// With the margin, in the upright picture.
  final TrackBox area;

  /// In the order they were asked for.
  final List<int> ids;
}

/// A view of a track: a picture, and how good the thing looks in it.
typedef _View = ({int picture, double score});

/// A view replaces another only when it is this much better: encoding a frame
/// costs, and frames of one second look alike.
const double _better = 1.1;

const Duration _alike = Duration(seconds: 1);

/// The margin a cut keeps around things, enough for a region of them.
const double _cutMargin = 0.25;

/// Cuts are held at the frame's own pixels up to this long side.
const int _cutSide = 2048;

/// The one cut of things that lie far apart, to show them together.
const int _wideSide = 1536;

/// Above this share of the frame, things that go together are cut one by one.
const double _wideShare = 0.5;

/// The views of the things of one session.
class ViewBook {
  ViewBook({this.mostFrames = 6});

  /// The most views that are held of one thing.
  static const int mostViews = 3;

  /// The most whole frames that are held at once.
  final int mostFrames;

  /// Of every book in the process: the native half holds one set of pictures.
  static int _lastPicture = 0;
  final Map<int, KeptPicture> _pictures = <int, KeptPicture>{};

  /// By track, the best first.
  final Map<int, List<_View>> _views = <int, List<_View>>{};
  final Set<int> _released = <int>{};

  /// How many whole frames are held.
  int get frames => _pictures.values.where((p) => p.isFrame).length;

  /// The pictures of [id], the best first, with how each shows it.
  List<(KeptPicture, Sighting)> viewsOf(int id) => <(KeptPicture, Sighting)>[
    for (final _View view in _views[id] ?? const <_View>[])
      (_pictures[view.picture]!, _pictures[view.picture]!.on[id]!),
  ];

  /// Takes in one frame with the things in it, and says what to do with it.
  /// [area] is the part of the upright picture that the frame covers.
  ViewOrders see({
    required Map<int, Sighting> seen,
    required FrameSize frameSize,
    required Duration at,
    TrackBox area = const TrackBox(0, 0, 1, 1),
  }) {
    // A box that comes as 32 bit numbers can end a rounding past the edge, and
    // a cut, which stays inside, would then not hold its thing.
    final Map<int, Sighting> wanted = <int, Sighting>{
      for (final MapEntry<int, Sighting> one in seen.entries)
        if (!_released.contains(one.key))
          one.key: Sighting(one.value.box.within(area), one.value.detail),
    };
    // 1. Which things this frame shows better than what is held of them.
    final Map<int, (int, double)> taken = <int, (int, double)>{};
    for (final MapEntry<int, Sighting> one in wanted.entries) {
      final double score = _score(one.value, frameSize);
      final int? place = _placeFor(one.key, score, at);
      if (place != null) taken[one.key] = (place, score);
    }
    if (taken.isEmpty) return const ViewOrders();

    // 2. It takes their places.
    final KeptPicture picture = KeptPicture._(
      ++_lastPicture,
      area: area,
      frameSize: frameSize,
      isFrame: true,
      at: at,
      on: wanted,
    );
    _pictures[picture.id] = picture;
    for (final MapEntry<int, (int, double)> one in taken.entries) {
      final List<_View> views = _views[one.key] ??= <_View>[];
      final (int place, double score) = one.value;
      final _View view = (picture: picture.id, score: score);
      place < views.length ? views[place] = view : views.add(view);
      views.sort((a, b) => b.score.compareTo(a.score));
    }
    final List<int> drop = _dropUnused();

    // 3. Over the limit, the frame that is missed least goes, every view in it
    // cut out of it first.
    final List<CutOrder> crops = <CutOrder>[];
    while (frames > mostFrames) {
      final KeptPicture victim = _leastMissed(picture.id);
      crops.addAll(_cutUp(victim));
      _pictures.remove(victim.id);
      drop.add(victim.id);
    }

    return ViewOrders(crops: crops, drop: drop, keep: picture.id);
  }

  /// Stops wanting [id], and answers the pictures that nothing else needs.
  List<int> release(int id) {
    _released.add(id);
    _views.remove(id);
    for (final KeptPicture picture in _pictures.values) {
      picture.on.remove(id);
    }

    return _dropUnused();
  }

  /// [gone] is [kept] from now on. Answers the pictures that are not needed
  /// any more.
  List<int> join(int kept, int gone) {
    if (_released.contains(kept)) return release(gone);

    for (final KeptPicture picture in _pictures.values) {
      final Sighting? other = picture.on.remove(gone);
      if (other == null) continue;

      final Sighting? own = picture.on[kept];
      if (own == null ||
          _score(other, picture.frameSize) > _score(own, picture.frameSize)) {
        picture.on[kept] = other;
      }
    }
    final Map<int, double> best = <int, double>{};
    for (final _View view in <_View>[
      ...?_views[kept],
      ...?_views.remove(gone),
    ]) {
      best[view.picture] = max(view.score, best[view.picture] ?? 0);
    }
    if (best.isEmpty) return const <int>[];

    final List<_View> views = <_View>[
      for (final MapEntry<int, double> one in best.entries)
        (picture: one.key, score: one.value),
    ]..sort((a, b) => b.score.compareTo(a.score));
    _views[kept] = views.take(mostViews).toList();

    return _dropUnused();
  }

  /// The picture [id] is not held after all.
  void lose(int id) {
    _pictures.remove(id);
    for (final List<_View> views in _views.values) {
      views.removeWhere((_View view) => view.picture == id);
    }
  }

  /// Forgets everything, and answers every picture that was held.
  List<int> clear() {
    final List<int> all = _pictures.keys.toList();
    _pictures.clear();
    _views.clear();
    _released.clear();

    return all;
  }

  /// The fewest pictures that together show every thing of [ids] that any
  /// picture shows, each with the smallest area around the ones it shows.
  List<Region> plan(Iterable<int> ids, {required double margin}) {
    final List<int> asked = <int>[
      for (final int id in <int>{...ids})
        if (_pictures.values.any((p) => p.on.containsKey(id))) id,
    ];
    if (asked.isEmpty) return const <Region>[];

    final List<KeptPicture> cover = _cover(asked.toSet());
    final Map<int, List<int>> shown = <int, List<int>>{};
    for (final int id in asked) {
      // Where it looks best, among the pictures that are used anyway.
      final KeptPicture picture = cover
          .where((p) => p.on.containsKey(id))
          .reduce((a, b) => _quality(a, id) >= _quality(b, id) ? a : b);
      (shown[picture.id] ??= <int>[]).add(id);
    }

    return <Region>[
      for (final KeptPicture picture in cover)
        if (shown[picture.id] case final List<int> here)
          Region(
            picture,
            _around(
              <TrackBox>[for (final int id in here) picture.on[id]!.box],
              margin,
              picture.area,
            ),
            here,
          ),
    ];
  }

  // ---------------------------------------------------------------------------
  // What a view is worth
  // ---------------------------------------------------------------------------

  /// Large and full of detail: the side of the box in pixels times the root of
  /// its detail, which is a variance.
  static double _score(Sighting seen, FrameSize frame) =>
      sqrt(seen.box.area * frame.width * frame.height) * sqrt(seen.detail);

  static double _quality(KeptPicture picture, int id) =>
      _score(picture.on[id]!, picture.frameSize);

  /// The place in the views of [id] that a view of [score] takes, null for
  /// none.
  int? _placeFor(int id, double score, Duration at) {
    final List<_View> views = _views[id] ?? const <_View>[];
    final int near = views.indexWhere(
      (_View view) => (at - _pictures[view.picture]!.at).abs() < _alike,
    );
    if (near >= 0) {
      return score > views[near].score * _better ? near : null;
    }
    if (views.length < mostViews) return views.length;

    return score > views.last.score * _better ? views.length - 1 : null;
  }

  List<int> _dropUnused() {
    final Set<int> used = <int>{
      for (final List<_View> views in _views.values)
        for (final _View view in views) view.picture,
    };
    final List<int> unused = <int>[
      for (final int id in _pictures.keys)
        if (!used.contains(id)) id,
    ];
    unused.forEach(_pictures.remove);

    return unused;
  }

  // ---------------------------------------------------------------------------
  // Letting a frame go
  // ---------------------------------------------------------------------------

  /// The frame other than [newest] that the fewest things have no other view
  /// than, and among those the one whose views are the weakest.
  KeptPicture _leastMissed(int newest) {
    (int, double) worth(KeptPicture picture) {
      int alone = 0;
      double sum = 0;
      for (final List<_View> views in _views.values) {
        final Iterable<_View> here = views.where(
          (v) => v.picture == picture.id,
        );
        if (here.isEmpty) continue;

        sum += here.first.score;
        if (here.length == views.length) alone++;
      }

      return (alone, sum);
    }

    final List<(KeptPicture, (int, double))> all =
        <(KeptPicture, (int, double))>[
          for (final KeptPicture picture in _pictures.values)
            if (picture.isFrame && picture.id != newest)
              (picture, worth(picture)),
        ]..sort((a, b) {
          final int alone = a.$2.$1.compareTo(b.$2.$1);

          return alone != 0 ? alone : a.$2.$2.compareTo(b.$2.$2);
        });

    return all.first.$1;
  }

  /// Takes the views of [victim] away and cuts each of them out of it. A thing
  /// that has other views gets a cut of its own; things that have no other one
  /// share a cut where they lie close, else get one each and one that shows
  /// them all.
  List<CutOrder> _cutUp(KeptPicture victim) {
    final Map<int, double> alone = <int, double>{};
    final Map<int, double> others = <int, double>{};
    for (final MapEntry<int, List<_View>> entry in _views.entries) {
      final List<_View> views = entry.value;
      final Iterable<_View> here = views.where((v) => v.picture == victim.id);
      if (here.isEmpty) continue;

      (here.length == views.length ? alone : others)[entry.key] =
          here.first.score;
      views.removeWhere((v) => v.picture == victim.id);
    }
    final List<CutOrder> crops = <CutOrder>[
      for (final MapEntry<int, double> one in others.entries)
        _cutOne(victim, one.key, one.value),
    ];
    if (alone.isEmpty) return crops;

    final List<TrackBox> boxes = <TrackBox>[
      for (final int id in alone.keys) victim.on[id]!.box,
    ];
    final TrackBox together = _around(boxes, _cutMargin, victim.area);
    if (alone.length == 1 || together.area <= _wideShare * victim.area.area) {
      return crops..add(_cut(victim, together, _cutSide, alone));
    }

    return crops..addAll(<CutOrder>[
      for (final MapEntry<int, double> one in alone.entries)
        _cutOne(victim, one.key, one.value),
      _cut(victim, together, _wideSide, alone),
    ]);
  }

  /// A cut of [victim] around the thing [id] alone, at the frame's own pixels.
  CutOrder _cutOne(KeptPicture victim, int id, double score) => _cut(
    victim,
    _around(<TrackBox>[victim.on[id]!.box], _cutMargin, victim.area),
    _cutSide,
    <int, double>{id: score},
  );

  /// A new picture of [area] of [victim], which the things of [views] are seen
  /// in from now on.
  CutOrder _cut(
    KeptPicture victim,
    TrackBox area,
    int maxSide,
    Map<int, double> views,
  ) {
    final double long = max(
      area.width * victim.frameSize.width,
      area.height * victim.frameSize.height,
    );
    final double scale = min(1, maxSide / long);
    final KeptPicture picture = KeptPicture._(
      ++_lastPicture,
      area: area,
      frameSize: (
        width: victim.frameSize.width * scale,
        height: victim.frameSize.height * scale,
      ),
      isFrame: false,
      at: victim.at,
      on: <int, Sighting>{
        for (final MapEntry<int, Sighting> one in victim.on.entries)
          if (area.holds(one.value.box)) one.key: one.value,
      },
    );
    _pictures[picture.id] = picture;
    for (final MapEntry<int, double> one in views.entries) {
      _views[one.key]!
        ..add((picture: picture.id, score: one.value * scale))
        ..sort((a, b) => b.score.compareTo(a.score));
    }

    return CutOrder(
      from: victim.id,
      as: picture.id,
      area: area,
      maxSide: maxSide,
    );
  }

  // ---------------------------------------------------------------------------
  // Regions
  // ---------------------------------------------------------------------------

  /// The box around [boxes] with [margin] of its size on each side, inside
  /// [limit].
  static TrackBox _around(
    List<TrackBox> boxes,
    double margin,
    TrackBox limit,
  ) => boxes.reduce((a, b) => a.union(b)).grown(margin).within(limit);

  /// The fewest pictures that show all of [asked]. Among equally few, the one
  /// found first, which looks at the best pictures first.
  List<KeptPicture> _cover(Set<int> asked) {
    final Map<int, double> worth = <int, double>{
      for (final KeptPicture picture in _pictures.values)
        picture.id: <double>[
          for (final int id in picture.on.keys)
            if (asked.contains(id)) _quality(picture, id),
        ].fold(0, (double sum, double one) => sum + one),
    };
    final List<KeptPicture> pictures = _pictures.values.toList()
      ..sort((a, b) {
        final int here = b.on.keys
            .where(asked.contains)
            .length
            .compareTo(a.on.keys.where(asked.contains).length);

        return here != 0 ? here : worth[b.id]!.compareTo(worth[a.id]!);
      });

    // Greedy first: an answer to beat.
    final List<KeptPicture> greedy = <KeptPicture>[];
    final Set<int> left = <int>{...asked};
    while (left.isNotEmpty) {
      final KeptPicture next = pictures.reduce(
        (a, b) =>
            b.on.keys.where(left.contains).length >
                a.on.keys.where(left.contains).length
            ? b
            : a,
      );
      greedy.add(next);
      left.removeWhere(next.on.containsKey);
    }

    // Then every smaller one, branching on the thing that the fewest show.
    List<KeptPicture> best = greedy;
    int steps = 0;
    void search(List<KeptPicture> chosen, Set<int> open) {
      if (open.isEmpty) {
        best = List<KeptPicture>.of(chosen);
        return;
      }
      if (chosen.length + 1 >= best.length || ++steps > _mostSteps) return;

      int rarest = open.first;
      int shown = pictures.length + 1;
      for (final int id in open) {
        final int count = pictures.where((p) => p.on.containsKey(id)).length;
        if (count < shown) {
          rarest = id;
          shown = count;
        }
      }
      for (final KeptPicture picture in pictures) {
        if (!picture.on.containsKey(rarest)) continue;

        chosen.add(picture);
        search(chosen, open.difference(picture.on.keys.toSet()));
        chosen.removeLast();
      }
    }

    search(<KeptPicture>[], asked);

    return best;
  }

  /// Keeps the search for a smaller cover short on a phone.
  static const int _mostSteps = 5000;
}
