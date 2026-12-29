import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../camera_picture.dart';
import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../session/camera_event.dart';
import '../session/camera_session.dart';
import '../session/motion_trail.dart';
import '../tracking/steady.dart';
import '../tracking/track_box.dart';
import '../window/camera_viewport.dart';

/// Puts what [builder] makes for each track of [detector] at its place in the
/// picture, at its size, and moves it along with the picture.
///
/// It goes into the builder of the `CameraView` of the same [session], or
/// anywhere that covers exactly that view. [detector] is one with
/// `follow: true`. With a `FlowDetector` in the session each place stays on its
/// own thing on every shown frame, and fades in and out. With a
/// `SignalDetector` alone the places move by the motion of the whole picture;
/// without either they jump with each frame of [detector].
///
/// [builder] runs when the tracks change, not for the frames in between, and
/// only for tracks in view. One that fades out keeps its last track until it is
/// gone. Without a [builder], each confirmed track gets a thin rounded frame.
///
/// ```dart
/// CameraView(
///   session: session,
///   builder: (context, state) => CameraTracks(
///     session: session,
///     detector: things,
///     builder: (context, track) => Text('${track.id}'),
///   ),
/// )
/// ```
class CameraTracks extends StatefulWidget {
  const CameraTracks({
    super.key,
    required this.session,
    required this.detector,
    this.shows,
    this.builder,
  });

  final CameraSession session;
  final ObjectDetector detector;

  /// Which tracks in view get a frame. Null is all of them with a [builder]
  /// and the confirmed ones without one.
  final bool Function(CameraTrack track)? shows;

  /// What stands for one track, given exactly the track's box. It may paint
  /// beyond it.
  final Widget Function(BuildContext context, CameraTrack track)? builder;

  @override
  State<CameraTracks> createState() => _CameraTracksState();
}

class _CameraTracksState extends State<CameraTracks>
    with SingleTickerProviderStateMixin {
  /// How far ahead of the last signals the places are carried at most.
  static const Duration _mostAhead = Duration(milliseconds: 150);

  /// The same for the last points.
  static const Duration _mostAheadOfPoints = Duration(milliseconds: 100);

  /// Without points for longer than this, the places move by the signals again.
  /// Shorter gaps hold them still, since to start anew loses the way back to
  /// the pictures of looks that are still to come.
  static const Duration _longestGap = Duration(milliseconds: 500);

  /// So long the frames that were there before the points are painted in full,
  /// while [SteadyFrames] lets them come from nothing.
  static const Duration _handOver = Duration(milliseconds: 200);

  final _Moves _moves = _Moves();

  /// Not null as long as points are reported.
  _SteadyRun? _run;

  /// The children of [_run] that can be seen, null before it is shown first.
  Set<int>? _seen;

  /// The reports still to come before a picture that turned has frames again.
  /// The first may be about a picture from before the turn.
  int _awaited = 0;

  /// Real time that stands still in a widget test until `pump` moves it.
  final Stopwatch _sinceReport = GestureBinding.instance.samplingClock
      .stopwatch();

  late final Ticker _ticker = createTicker(_tick);
  late StreamSubscription<CameraEvent> _events;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(CameraTracks old) {
    super.didUpdateWidget(old);
    if (!identical(old.session, widget.session)) {
      _unlisten(old.session);
      if (_run != null || _awaited > 0) _endRun();
      _listen();
    } else if (!identical(old.detector, widget.detector)) {
      _look();
    }
  }

  @override
  void dispose() {
    _unlisten(widget.session);
    _ticker.dispose();
    _moves.dispose();
    super.dispose();
  }

  void _listen() {
    _events = widget.session.events.listen(_hear);
    widget.session.state.addListener(_hearState);
    widget.session.points.addListener(_hearPoints);
  }

  void _unlisten(CameraSession session) {
    unawaited(_events.cancel());
    session.state.removeListener(_hearState);
    session.points.removeListener(_hearPoints);
  }

  void _rebuild() => setState(() {});

  void _hearState() {
    // A detector that stopped forgets its tracks, and no event tells.
    if (widget.session.seenAt(widget.detector) == null) _look();
    _rebuild();
  }

  void _hear(CameraEvent event) {
    switch (event) {
      case ObjectsSeen(:final ObjectDetector detector) ||
              TracksJoined(:final ObjectDetector detector)
          when identical(detector, widget.detector):
        _look();
        _rebuild();
      case SignalsRead() when _run == null && _awaited == 0:
        // From these signals on, ahead counts from nothing again.
        _ticker.stop();
        _moves.moved(Duration.zero);
        if (event.signals.motion.confidence > 0) unawaited(_ticker.start());
      default:
    }
  }

  void _hearPoints() {
    final PictureReport? report = widget.session.points.value;
    if (report == null) return _heardStop();

    _sinceReport
      ..reset()
      ..start();
    final bool isTurned = _awaited > 0;
    if (isTurned && --_awaited > 0) return;

    // The camera's clock can change, as when a recording brings the microphone.
    if (_run case final _SteadyRun run
        when report.at < run.newest.at ||
            report.at - run.newest.at > _longestGap) {
      _endRun();
    }
    final _SteadyRun? run = _run;
    if (run != null) {
      run.hear(report);
    } else {
      final _SteadyRun begun = _run = _SteadyRun(
        widget.session.state.value.picture!,
        report,
      );
      // What is on the screen goes on from where it is.
      if (!isTurned) {
        final PictureMove move = _moveSince(
          widget.session,
          widget.detector,
          _moves.ahead,
        );
        begun.handed.addAll(_tie(begun, report.at, move));
      }
    }
    if (!_ticker.isActive) unawaited(_ticker.start());
  }

  /// The points start anew, or there are no more.
  void _heardStop() {
    final CameraPicture? before = _run?.picture;
    final CameraPicture? now = widget.session.state.value.picture;
    final bool isTurned =
        _awaited > 0 ||
        before != null &&
            now != null &&
            (now.size != before.size ||
                now.quarterTurns != before.quarterTurns);
    _endRun();
    if (!isTurned) return;

    // The tracks are still those of the old picture.
    _awaited = 2;
    _sinceReport.reset();
    unawaited(_ticker.start());
  }

  void _endRun() {
    _run = null;
    _seen = null;
    _awaited = 0;
    _ticker.stop();
    _moves.moved(Duration.zero);
    _rebuild();
  }

  /// Hands what [CameraTracks.detector] knows now to the frames.
  void _look() {
    final _SteadyRun? run = _run;
    if (run == null) return;

    // One from before the first points would be laid on the wrong picture.
    final Duration at = widget.session.seenAt(widget.detector) ?? run.newest.at;
    if (at >= run.first) _tie(run, at, stillPicture);
  }

  /// Ties the frames of [run] to the tracks in the picture of [at], and answers
  /// the ids of those shown. Their boxes lie [move] away from there.
  List<int> _tie(_SteadyRun run, Duration at, PictureMove move) {
    final List<LookedThing> things = <LookedThing>[];
    for (final CameraTrack track in _tracksInView) {
      final Rect box = _movedBy(move, track.bounds);
      run.tracks[track.id] = track;
      things.add((
        id: track.id,
        box: TrackBox(box.left, box.top, box.right, box.bottom),
        isFound: track.isFound,
        isShown: _shows(track),
      ));
    }
    run.frames.look(at, things);

    return <int>[
      for (final LookedThing one in things)
        if (one.isShown) one.id,
    ];
  }

  void _tick(Duration elapsed) {
    final _SteadyRun? run = _run;
    if (run == null && _awaited == 0) {
      if (elapsed >= _mostAhead) _ticker.stop();
      return _moves.moved(elapsed < _mostAhead ? elapsed : _mostAhead);
    }

    final Duration silence = _sinceReport.elapsed;
    if (silence > _longestGap) return _endRun();
    if (run != null) _show(run, silence);
  }

  /// Places the frames for the picture that is on the screen now, [silence]
  /// after the points of the newest one came.
  void _show(_SteadyRun run, Duration silence) {
    // A picture is shown about when its points arrive. One that came early may
    // not take the time back.
    final Duration at =
        run.newest.at +
        (silence < _mostAheadOfPoints ? silence : _mostAheadOfPoints);
    if (at > run.shown) run.shown = at;

    final Map<int, SteadyFrame> frames = run.frames.show(run.shown);
    if (run.shown - run.first < _handOver) {
      for (final int id in run.handed) {
        if (frames[id] case final SteadyFrame frame) {
          frames[id] = (box: frame.box, strength: 1);
        }
      }
    }
    _moves.placed(frames);

    final Set<int> seen = <int>{
      for (final MapEntry<int, SteadyFrame> one in frames.entries)
        if (one.value.strength > 0) one.key,
    };
    if (setEquals(seen, _seen)) return;

    _seen = seen;
    run.tracks.removeWhere((int id, _) => !frames.containsKey(id));
    _rebuild();
  }

  Iterable<CameraTrack> get _tracksInView => widget.session.state.value
      .of(widget.detector)
      .tracks
      .where((CameraTrack track) => track.isInView);

  bool _shows(CameraTrack track) =>
      widget.shows?.call(track) ??
      (widget.builder != null || track.isConfirmed);

  @override
  Widget build(BuildContext context) {
    final List<CameraTrack> tracks = switch (_seen) {
      final Set<int> seen => <CameraTrack>[
        for (final int id in seen) _run!.tracks[id]!,
      ],
      null when _awaited > 0 => const <CameraTrack>[],
      null => _tracksInView.where(_shows).toList(),
    };
    final Widget Function(BuildContext, CameraTrack) builder =
        widget.builder ?? _frame;

    return _TrackLayer(
      session: widget.session,
      detector: widget.detector,
      moves: _moves,
      tracks: tracks,
      isFading: _seen != null,
      children: <Widget>[
        for (final CameraTrack track in tracks)
          KeyedSubtree(
            key: ValueKey<int>(track.id),
            child: builder(context, track),
          ),
      ],
    );
  }

  static Widget _frame(BuildContext context, CameraTrack track) =>
      const DecoratedBox(
        decoration: BoxDecoration(
          border: Border.fromBorderSide(
            BorderSide(color: Color(0xCCFFFFFF), width: 1.5),
          ),
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      );
}

/// The frames from the first points on until they start anew or stop.
class _SteadyRun {
  _SteadyRun(this.picture, this.newest)
    : first = newest.at,
      shown = newest.at,
      frames = SteadyFrames((
        width: picture.size.width,
        height: picture.size.height,
      ))..hear(newest);

  final CameraPicture picture;
  final SteadyFrames frames;

  /// When the first picture was taken.
  final Duration first;
  PictureReport newest;

  /// The moment of the display, on the camera's clock.
  Duration shown;

  /// The last track of each frame, also of one that fades out.
  final Map<int, CameraTrack> tracks = <int, CameraTrack>{};

  /// The ids that were on the screen before the first points.
  final Set<int> handed = <int>{};

  void hear(PictureReport report) {
    newest = report;
    frames.hear(report);
  }
}

/// How the picture moved since the tracks were found, by the signals.
PictureMove _moveSince(
  CameraSession session,
  ObjectDetector detector,
  Duration ahead,
) {
  final Duration? taken = session.seenAt(detector);

  return taken == null
      ? stillPicture
      : session.motionSince(taken, ahead: ahead);
}

Rect _movedBy(PictureMove move, Rect found) => Rect.fromLTWH(
  found.left * move.scale + move.shift.dx,
  found.top * move.scale + move.shift.dy,
  found.width * move.scale,
  found.height * move.scale,
);

/// Tells that the places moved: how far ahead of the signals they are, or by
/// the points where each is.
class _Moves extends ChangeNotifier {
  Duration ahead = Duration.zero;

  /// By the id of the track, null while the signals move the places.
  Map<int, SteadyFrame>? frames;

  void moved(Duration ahead) {
    this.ahead = ahead;
    frames = null;
    notifyListeners();
  }

  void placed(Map<int, SteadyFrame> frames) {
    this.frames = frames;
    notifyListeners();
  }
}

/// One layer that places every child, so that a frame of motion lays out and
/// builds nothing else.
class _TrackLayer extends MultiChildRenderObjectWidget {
  const _TrackLayer({
    required this.session,
    required this.detector,
    required this.moves,
    required this.tracks,
    required this.isFading,
    required super.children,
  });

  final CameraSession session;
  final ObjectDetector detector;
  final _Moves moves;

  /// The track of each child.
  final List<CameraTrack> tracks;

  /// Whether a child may be painted with an opacity.
  final bool isFading;

  @override
  _RenderTrackLayer createRenderObject(BuildContext context) =>
      _RenderTrackLayer(session, detector, moves, tracks, isFading);

  @override
  void updateRenderObject(BuildContext context, _RenderTrackLayer layer) =>
      layer
        ..session = session
        ..detector = detector
        ..tracks = tracks
        ..isFading = isFading
        ..markNeedsLayout();
}

class _Slot extends ContainerBoxParentData<RenderBox> {
  double strength = 1;
}

class _RenderTrackLayer extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  _RenderTrackLayer(
    this.session,
    this.detector,
    this.moves,
    this.tracks,
    this._isFading,
  );

  CameraSession session;
  ObjectDetector detector;
  final _Moves moves;
  List<CameraTrack> tracks;

  bool _isFading;
  set isFading(bool isFading) {
    if (isFading == _isFading) return;

    _isFading = isFading;
    markNeedsCompositingBitsUpdate();
  }

  @override
  bool get alwaysNeedsCompositing => _isFading;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    moves.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    moves.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final CameraViewport? viewport = session.viewportOf(size);
    final Map<int, SteadyFrame>? frames = moves.frames;
    final PictureMove move = _moveSince(session, detector, moves.ahead);

    RenderBox? child = firstChild;
    for (int i = 0; child != null; i++) {
      final _Slot slot = child.parentData! as _Slot;
      final SteadyFrame? frame = frames?[tracks[i].id];
      final Rect found = switch (frame?.box) {
        final TrackBox box => Rect.fromLTRB(
          box.left,
          box.top,
          box.right,
          box.bottom,
        ),
        null => _movedBy(move, tracks[i].bounds),
      };
      final Rect place = viewport?.toView(found) ?? Rect.zero;
      child.layout(BoxConstraints.tight(place.size));
      slot
        ..offset = place.topLeft
        ..strength = frame?.strength ?? 1;
      child = slot.nextSibling;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    RenderBox? child = firstChild;
    while (child != null) {
      final _Slot slot = child.parentData! as _Slot;
      final Offset place = offset + slot.offset;
      if (slot.strength == 1) {
        context.paintChild(child, place);
      } else {
        context.pushOpacity(
          place,
          (slot.strength * 255).round(),
          _painterOf(child),
        );
      }
      child = slot.nextSibling;
    }
  }

  static PaintingContextCallback _painterOf(RenderBox child) =>
      (PaintingContext context, Offset offset) =>
          context.paintChild(child, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
