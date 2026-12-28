import 'dart:typed_data';
import 'dart:ui';

import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../platform/native_event.dart';
import '../tracking/point_link.dart';
import '../tracking/surface.dart';
import '../tracking/track_box.dart';
import '../tracking/tracker.dart';
import 'camera_event.dart';

/// What an `ObjectDetector` that follows knows over time: its tracks and the
/// surfaces marked in its frames.
class ObjectFollower {
  ObjectFollower(this.detector, {required int Function() nextId})
    : _tracker = Tracker(
        nextId: nextId,
        confirmSightings: detector.confirmSightings,
        confirmAfter: detector.confirmAfter,
        confirmScore: detector.confirmScore,
      );

  static int _lastMemory = 0;

  final ObjectDetector detector;
  final Tracker _tracker;
  final SurfaceFollower surfaces = SurfaceFollower();

  /// The number of the native frame memory.
  int get memory => _memory;
  int _memory = ++_lastMemory;

  /// The frame linked last, null before the first and after [hide] or
  /// [restart]: the picture moved on since, so no mark fits it.
  ({int frame, FrameSize size})? get lastFrame => _lastFrame;
  ({int frame, FrameSize size})? _lastFrame;

  /// Every track in view, and the confirmed ones out of view, by id.
  List<CameraTrack> get tracks => _tracks;
  List<CameraTrack> _tracks = const <CameraTrack>[];

  bool get hasWork => _tracker.hasWork;

  /// Takes in one frame that was linked to earlier ones, and answers what
  /// happened to tracks and surfaces.
  List<CameraEvent> hear(
    NativeReading reading, {
    required bool mayStart,
    required bool Function(Rect bounds) isInside,
  }) {
    final NativeLink link = reading.link!;
    final LinkedFrame frame = LinkedFrame(
      frame: link.frame,
      isKey: link.isKey,
      dropped: link.dropped,
      size: (width: link.size.width, height: link.size.height),
      at: reading.at ?? Duration.zero,
      detections: <Detection>[
        for (final CameraObject object in detector.followedIn(
          reading,
          isInside: isInside,
        ))
          Detection(
            TrackBox(
              object.bounds.left,
              object.bounds.top,
              object.bounds.right,
              object.bounds.bottom,
            ),
            object.confidence,
            object.index,
            object,
          ),
      ],
      links: <int, PointLink>{
        for (final MapEntry<int, Float32List> one in link.links.entries)
          one.key: PointLink(one.value),
      },
    );
    _lastFrame = (frame: frame.frame, size: frame.size);
    _tracker.hear(frame, mayStart: mayStart);
    final ({List<SurfaceView> seen, List<int> lost}) found = surfaces.hear(
      frame,
    );

    return <CameraEvent>[
      ..._changes(),
      for (final SurfaceView view in found.seen)
        SurfaceSeen(view.id, <Offset>[
          for (final Spot spot in view.points) Offset(spot.x, spot.y),
        ], view.confidence),
      for (final int id in found.lost) SurfaceLost(id),
    ];
  }

  /// Set once a test says the tracks, which the rules then leave alone.
  bool _isScripted = false;

  /// Tracks as a test says them.
  List<CameraEvent> play(ScriptedTracks scripted) {
    _isScripted = true;
    _lastFrame = (frame: 0, size: (width: 360, height: 640));

    return _report(scripted.tracks, scripted.joins);
  }

  /// Does a portion of the joining.
  List<CameraEvent> join(int steps) {
    _tracker.work(steps);

    return _changes();
  }

  /// Has every pair looked at once more.
  void judgeAgain() => _tracker.judgeAgain();

  List<CameraEvent> _changes() {
    final List<Join> joins = _tracker.takeJoins();
    if (_isScripted) return const <CameraEvent>[];

    return _report(
      <CameraTrack>[
        for (final Track track in _tracker.tracks)
          if (track.isInView || track.isConfirmed)
            CameraTrack(
              id: track.id,
              object: track.detection.data! as CameraObject,
              bounds: Rect.fromLTRB(
                track.box.left,
                track.box.top,
                track.box.right,
                track.box.bottom,
              ),
              isConfirmed: track.isConfirmed,
              isInView: track.isInView,
            ),
      ]..sort((a, b) => a.id.compareTo(b.id)),
      <(int, int)>[for (final Join one in joins) (one.kept, one.gone)],
    );
  }

  /// Joins first, so that an app moves what it knows before it hears more.
  List<CameraEvent> _report(List<CameraTrack> now, List<(int, int)> joins) {
    final Map<int, CameraTrack> before = <int, CameraTrack>{
      for (final CameraTrack track in _tracks) track.id: track,
    };
    final List<CameraEvent> events = <CameraEvent>[];
    for (final (int kept, int gone) in joins) {
      before.remove(gone);
      events.add(TracksJoined(detector, kept: kept, gone: gone));
    }

    final Set<int> here = <int>{for (final CameraTrack track in now) track.id};
    for (final CameraTrack track in now) {
      final CameraTrack? last = before[track.id];
      if (track.isConfirmed && !(last?.isConfirmed ?? false)) {
        events.add(TrackConfirmed(detector, track));
      }
      if (last != null &&
          last.isConfirmed &&
          last.isInView &&
          !track.isInView) {
        events.add(TrackLeft(detector, track));
      }
    }
    for (final CameraTrack track in before.values) {
      if (track.isConfirmed && track.isInView && !here.contains(track.id)) {
        events.add(TrackLeft(detector, track));
      }
    }
    _tracks = List<CameraTrack>.unmodifiable(now);

    return events;
  }

  /// Nothing is in view, without a word: nothing was seen leaving. What is
  /// known stays. Answers the surfaces that were seen.
  List<int> hide() {
    _lastFrame = null;
    _tracker.hide();
    _tracks = List<CameraTrack>.unmodifiable(<CameraTrack>[
      for (final CameraTrack track in _tracks)
        if (track.isConfirmed)
          CameraTrack(
            id: track.id,
            object: track.object,
            bounds: track.bounds,
            isInView: false,
          ),
    ]);

    return surfaces.hide();
  }

  /// Starts anew, as with another camera. Answers the surfaces that were seen
  /// and are forgotten now.
  List<int> restart() {
    _memory = ++_lastMemory;
    _lastFrame = null;
    _tracker.reset();
    _tracks = const <CameraTrack>[];

    return surfaces.clear();
  }
}
