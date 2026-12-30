import 'dart:collection';
import 'dart:math';

import 'assignment.dart';
import 'carry.dart';
import 'point_link.dart';
import 'track_box.dart';

/// One box a detector found in a frame.
class Detection {
  const Detection(this.box, this.score, this.index, [this.data]);

  /// Whatever the caller wants back with a track.
  final Object? data;

  final TrackBox box;

  /// From 0 to 1.
  final double score;

  /// The class in the model's list.
  final int index;
}

/// One analysed frame with its links to earlier ones.
class LinkedFrame {
  const LinkedFrame({
    required this.frame,
    required this.isKey,
    required this.size,
    required this.at,
    required this.detections,
    required this.links,
    this.dropped,
  });

  /// The number the native half gave it, never used twice.
  final int frame;

  /// Whether the native half keeps it to find things again.
  final bool isKey;

  final FrameSize size;

  /// When the camera took it, on the camera's clock.
  final Duration at;

  final List<Detection> detections;

  /// From an earlier frame, by its number, to this one.
  final Map<int, PointLink> links;

  /// The key frame the native half let go of with this one, null for none.
  final int? dropped;

  /// This frame with no more points a link than the rules work on.
  LinkedFrame get thinned => LinkedFrame(
    frame: frame,
    isKey: isKey,
    size: size,
    at: at,
    detections: detections,
    links: <int, PointLink>{
      for (final MapEntry<int, PointLink> link in links.entries)
        link.key: link.value.thinned,
    },
    dropped: dropped,
  );
}

/// One thing over time.
class Track {
  Track._(this.id);

  final int id;

  /// Where it is in the frame analysed last.
  TrackBox get box => _shown;

  /// What was found of it last.
  Detection get detection => _detection;

  bool get isConfirmed => _isConfirmed;

  /// Whether it is in the picture.
  bool get isInView => _isInView;

  /// Its place in [LinkedFrame.detections] of the frame heard last, null when
  /// that one did not find it.
  int? get found => _found;

  /// How often it was found with a score that a new one may begin on.
  int get sightings => _sightings;

  /// The highest score it was found with.
  double get bestScore => _best;

  late TrackBox _shown;
  late Detection _detection;
  int? _found;
  bool _isConfirmed = false;
  bool _isInView = true;

  /// The count of the frame it was found in last.
  int _last = 0;

  /// That frame's number and size.
  late int _lastFrame;
  late FrameSize _lastSize;

  int _sightings = 0;
  Duration? _firstSeen;
  Duration _lastSeen = Duration.zero;
  double _best = 0;
}

/// Two ids that turned out to be one thing.
typedef Join = ({int kept, int gone});

/// What a frame left behind for later ones: its boxes and whose they were.
class _Record {
  _Record(this.size);

  final FrameSize size;

  /// The box of each track, under the id it had then.
  final Map<int, TrackBox> on = <int, TrackBox>{};
}

const double _leastScore = 0.15;
const double _startScore = 0.2;
const int _mostFramesUnseen = 3;
const int _nearKeys = 6;
const int _leastShared = 14;
// A pair keeps the votes of the links with the most points. More of them give
// the median more to stand on, so that a few bad links do not settle it.
const int _mostVotes = 9;
const int _leastVotes = 2;
const double _leastJoinLikeness = 0.35;
const double _leastSameShare = 0.6;

/// Gives every thing an id that stays while the camera moves, and the same one
/// when it comes back.
///
/// [hear] is called for every analysed frame. Finding out that two ids are one
/// thing is work for later: [work] does a portion of it, [joinAll] all of it.
class Tracker {
  Tracker({
    required this.nextId,
    this.confirmSightings = 3,
    this.confirmAfter = const Duration(seconds: 1),
    this.confirmScore = 0.35,
  });

  /// An id that was never used.
  final int Function() nextId;

  /// How often a thing has to be found, over at least [confirmAfter] and once
  /// with [confirmScore], to be confirmed.
  final int confirmSightings;
  final Duration confirmAfter;
  final double confirmScore;

  final Map<int, Track> _tracks = <int, Track>{};
  final Map<int, _Record> _keys = <int, _Record>{};
  final Map<int, int> _joinedInto = <int, int>{};

  /// Ids that were two boxes side by side: never one thing.
  final Map<int, Set<int>> _apart = <int, Set<int>>{};

  /// For two ids, the lower first: how alike they were through the frames that
  /// share the most points, as `(points, likeness)`.
  final Map<(int, int), List<(int, double)>> _votes =
      <(int, int), List<(int, double)>>{};

  /// The pairs to judge, in turn: the set says which of the queue still are.
  final Queue<(int, int)> _due = Queue<(int, int)>();
  final Set<(int, int)> _unjudged = <(int, int)>{};
  final Queue<void Function()> _jobs = Queue<void Function()>();
  final List<Join> _joins = <Join>[];
  int _count = 0;

  Iterable<Track> get tracks => _tracks.values;

  /// Forgets everything, as for another camera.
  void reset() {
    _tracks.clear();
    _keys.clear();
    _joinedInto.clear();
    _apart.clear();
    _votes.clear();
    _due.clear();
    _unjudged.clear();
    _jobs.clear();
    _joins.clear();
    _count = 0;
  }

  /// Whether [work] has something to do.
  bool get hasWork => _jobs.isNotEmpty || _due.isNotEmpty;

  /// The id that [id] is known by now.
  int idOf(int id) {
    int now = id;
    while (_joinedInto[now] != null) {
      now = _joinedInto[now]!;
    }

    return now;
  }

  /// Takes one frame in. [mayStart] is false for a picture that is too blurred
  /// or moves too fast to begin a new id on; a frame without any link begins
  /// none either, unless it is the first.
  void hear(LinkedFrame heard, {bool mayStart = true}) {
    final LinkedFrame frame = heard.thinned;
    final int count = ++_count;
    final _Record record = _Record(frame.size);
    final Map<int, int> on = <int, int>{};
    final List<int> free = _free(frame.detections);
    for (final Track track in _tracks.values) {
      track._found = null;
    }

    // 1. The things of the frames before, moved with what lies around them.
    final Map<int, TrackBox> carried = <int, TrackBox>{};
    final Map<int, TrackBox> live = <int, TrackBox>{};
    for (final Track track in _tracks.values) {
      if (count - track._last > _mostFramesUnseen) continue;

      final PointLink? link = frame.links[track._lastFrame];
      if (link == null) continue;
      final TrackBox? place = carryBox(
        track._detection.box,
        link,
        track._lastSize,
        frame.size,
      );
      if (place == null) continue;

      carried[track.id] = place;
      if (place.isInPicture) live[track.id] = place;
    }
    _match(live, frame, free, on);

    // 2. A thing seen earlier, looked for through the key frames that show the
    // same place.
    if (free.isNotEmpty) _match(_askKeys(frame, on), frame, free, on);

    // 3. What is left is new, where the picture can be trusted.
    final bool isLinked =
        count == 1 || frame.links.values.any((PointLink l) => l.length >= 10);
    if (mayStart && isLinked) {
      for (final int d in free) {
        if (frame.detections[d].score < _startScore) continue;

        final Track track = Track._(nextId());
        _tracks[track.id] = track;
        on[track.id] = d;
      }
    }

    // 4. What was found, and where the others are.
    for (final MapEntry<int, int> entry in on.entries) {
      _see(_tracks[entry.key]!, entry.value, frame, count);
      record.on[entry.key] = frame.detections[entry.value].box;
    }
    for (final Track track in _tracks.values) {
      if (on.containsKey(track.id)) continue;

      final TrackBox? place = carried[track.id];
      if (count - track._last > _mostFramesUnseen) {
        track._isInView = false;
      } else if (place != null) {
        track
          .._shown = place
          .._isInView = place.isInPicture;
      }
    }

    // 5. What joining has to know.
    _keepApart(record);
    if (frame.isKey) {
      _keys[frame.frame] = record;
      _queueVotes(frame, record);
    }
    // No later frame links to it, so what it left behind is of no use.
    _keys.remove(frame.dropped);
  }

  /// The boxes to place. A part lying inside a bigger box of the same frame is
  /// left to that box.
  List<int> _free(List<Detection> all) => <int>[
    for (int d = 0; d < all.length; d++)
      if (all[d].score >= _leastScore && !_isPart(all, d)) d,
  ];

  bool _isPart(List<Detection> all, int part) {
    final TrackBox box = all[part].box;
    for (int e = 0; e < all.length; e++) {
      final TrackBox whole = all[e].box;
      if (e != part &&
          all[e].score >= _startScore &&
          box.insideShare(whole) > 0.85 &&
          box.area < 0.35 * whole.area &&
          whole.area < 0.2) {
        return true;
      }
    }

    return false;
  }

  /// Gives each place at most one of the [free] boxes, the best fit over all.
  void _match(
    Map<int, TrackBox> places,
    LinkedFrame frame,
    List<int> free,
    Map<int, int> on,
  ) {
    if (places.isEmpty || free.isEmpty) return;

    final List<int> ids = places.keys.toList();
    final List<int> boxes = List<int>.of(free);
    final List<List<double>> gain = <List<double>>[
      for (final int id in ids)
        <double>[
          for (final int d in boxes)
            likeness(places[id]!, frame.detections[d].box),
        ],
    ];
    for (final (int row, int column) in assign(gain)) {
      on[ids[row]] = boxes[column];
      free.remove(boxes[column]);
    }
  }

  Map<int, TrackBox> _askKeys(LinkedFrame frame, Map<int, int> on) {
    final List<MapEntry<int, PointLink>> near =
        frame.links.entries.where((e) => _keys.containsKey(e.key)).toList()
          ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final Map<int, TrackBox> asked = <int, TrackBox>{};

    for (final MapEntry<int, PointLink> link in near.take(_nearKeys)) {
      if (link.value.length < _leastShared) break;

      final _Record key = _keys[link.key]!;
      for (final MapEntry<int, TrackBox> entry in key.on.entries) {
        final int id = idOf(entry.key);
        if (on.containsKey(id) || asked.containsKey(id)) continue;

        final TrackBox? place = carryBox(
          entry.value,
          link.value,
          key.size,
          frame.size,
        );
        if (place != null && place.isInPicture) asked[id] = place;
      }
    }

    return asked;
  }

  void _see(Track track, int d, LinkedFrame frame, int count) {
    final Detection found = frame.detections[d];
    track
      .._found = d
      .._detection = found
      .._shown = found.box
      .._isInView = true
      .._last = count
      .._lastFrame = frame.frame
      .._lastSize = frame.size
      .._best = max(track._best, found.score);
    if (found.score >= _startScore) {
      track
        .._sightings += 1
        .._firstSeen ??= frame.at
        .._lastSeen = frame.at;
    }
    _confirm(track);
  }

  void _confirm(Track track) {
    final Duration? first = track._firstSeen;
    if (track._isConfirmed ||
        first == null ||
        track._sightings < confirmSightings ||
        track._lastSeen - first < confirmAfter ||
        track._best < confirmScore) {
      return;
    }

    track._isConfirmed = true;
    _votes.keys
        .where((pair) => pair.$1 == track.id || pair.$2 == track.id)
        .forEach(_queue);
  }

  void _queue((int, int) pair) {
    if (_unjudged.add(pair)) _due.add(pair);
  }

  void _keepApart(_Record record) {
    final List<MapEntry<int, TrackBox>> all = record.on.entries.toList();
    for (int a = 0; a < all.length; a++) {
      for (int b = a + 1; b < all.length; b++) {
        if (all[a].value.insideShare(all[b].value) >= _leastSameShare) continue;

        (_apart[all[a].key] ??= <int>{}).add(all[b].key);
        (_apart[all[b].key] ??= <int>{}).add(all[a].key);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Joining
  // ---------------------------------------------------------------------------

  /// For each key frame linked to [frame], a job for each of their boxes: how
  /// the box of the lower id, carried over, fits the boxes of the higher ids.
  void _queueVotes(LinkedFrame frame, _Record record) {
    for (final MapEntry<int, PointLink> entry in frame.links.entries) {
      final _Record? key = _keys[entry.key];
      final PointLink link = entry.value;
      if (key == null || link.length < _leastShared) continue;

      for (final int id in key.on.keys) {
        _jobs.add(() => _vote(id, key, record, link));
      }
      for (final int id in record.on.keys) {
        _jobs.add(() => _vote(id, record, key, link.reversed));
      }
    }
  }

  void _vote(int id, _Record from, _Record to, PointLink link) {
    final int lower = idOf(id);
    bool isHigher(int other) => idOf(other) > lower;
    if (!to.on.keys.any(isHigher)) return;

    final TrackBox? place = carryBox(from.on[id]!, link, from.size, to.size);
    if (place == null) return;
    // A box laid beside every known thing says that the points are poor there,
    // not that two things differ.
    if (!to.on.values.any((TrackBox box) => likeness(place, box) > 0)) return;

    for (final MapEntry<int, TrackBox> other in to.on.entries) {
      if (!isHigher(other.key)) continue;

      final (int, int) pair = (lower, idOf(other.key));
      final List<(int, double)> votes = _votes[pair] ??= <(int, double)>[];
      votes.add((link.length, likeness(place, other.value)));
      if (votes.length > _mostVotes) {
        votes.sort((a, b) => b.$1.compareTo(a.$1));
        votes.removeLast();
      }
      _queue(pair);
    }
  }

  /// Does [steps] small pieces of the joining.
  void work(int steps) {
    for (int step = 0; step < steps && hasWork; step++) {
      if (_jobs.isNotEmpty) {
        _jobs.removeFirst()();
      } else {
        final (int, int) pair = _due.removeFirst();
        if (_unjudged.remove(pair)) _judge(pair);
      }
    }
  }

  /// Has every pair looked at once more.
  void judgeAgain() => (_votes.keys.toList()..sort(_byIds)).forEach(_queue);

  /// Does all the joining that is left, and looks at every pair once more.
  void joinAll() {
    while (_jobs.isNotEmpty) {
      _jobs.removeFirst()();
    }
    judgeAgain();
    while (hasWork) {
      work(1);
    }
  }

  static int _byIds((int, int) a, (int, int) b) =>
      a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);

  /// The joins made since the last call.
  List<Join> takeJoins() {
    final List<Join> joins = List<Join>.of(_joins);
    _joins.clear();

    return joins;
  }

  void _judge((int, int) pair) {
    final Track? a = _tracks[pair.$1];
    final Track? b = _tracks[pair.$2];
    final List<(int, double)>? votes = _votes[pair];
    if (a == null || b == null || votes == null) return;
    if (!a.isConfirmed || !b.isConfirmed) return;
    if (votes.length < _leastVotes) return;
    if (_apart[a.id]?.contains(b.id) ?? false) return;

    final List<double> likes = <double>[for (final (_, double v) in votes) v]
      ..sort();
    final int half = likes.length ~/ 2;
    final double median = likes.length.isOdd
        ? likes[half]
        : (likes[half - 1] + likes[half]) / 2;
    if (median > _leastJoinLikeness) _join(a, b);
  }

  /// [gone] is [kept] from now on, with all that was known of it.
  void _join(Track kept, Track gone) {
    _tracks.remove(gone.id);
    _joinedInto[gone.id] = kept.id;
    _joins.add((kept: kept.id, gone: gone.id));

    if (gone._last > kept._last) {
      kept
        .._last = gone._last
        .._lastFrame = gone._lastFrame
        .._lastSize = gone._lastSize
        .._detection = gone._detection
        .._shown = gone._shown
        .._found = gone._found;
    }
    kept
      .._isInView = kept._isInView || gone._isInView
      .._sightings += gone._sightings
      .._best = max(kept._best, gone._best)
      .._lastSeen = kept._lastSeen > gone._lastSeen
          ? kept._lastSeen
          : gone._lastSeen;
    if (gone._firstSeen! < kept._firstSeen!) kept._firstSeen = gone._firstSeen;

    for (final int other in _apart.remove(gone.id) ?? const <int>{}) {
      _apart[other]!
        ..remove(gone.id)
        ..add(kept.id);
      (_apart[kept.id] ??= <int>{}).add(other);
    }

    final List<(int, int)> moved = _votes.keys
        .where((pair) => pair.$1 == gone.id || pair.$2 == gone.id)
        .toList();
    for (final (int, int) pair in moved) {
      final List<(int, double)> votes = _votes.remove(pair)!;
      _unjudged.remove(pair);
      final int other = pair.$1 == gone.id ? pair.$2 : pair.$1;
      if (other == kept.id) continue;

      final (int, int) next = (min(other, kept.id), max(other, kept.id));
      final List<(int, double)> all = (_votes[next] ??= <(int, double)>[])
        ..addAll(votes)
        ..sort((a, b) => b.$1.compareTo(a.$1));
      if (all.length > _mostVotes) all.length = _mostVotes;
      _queue(next);
    }
  }

  /// Nothing is in the picture, as while the camera is closed. What is known
  /// stays.
  void hide() {
    for (final Track track in _tracks.values) {
      track
        .._isInView = false
        .._found = null;
    }
  }
}
