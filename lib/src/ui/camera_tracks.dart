import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../detectors/camera_detector.dart';
import '../detectors/camera_result.dart';
import '../session/camera_event.dart';
import '../session/camera_session.dart';
import '../session/motion_trail.dart';
import '../window/camera_viewport.dart';

/// Puts what [builder] makes for each track of [detector] at its place in the
/// picture, at its size, and moves it along with the picture.
///
/// It goes into the builder of the `CameraView` of the same [session], or
/// anywhere that covers exactly that view. [detector] is one with
/// `follow: true`. With a `SignalDetector` in the session the places move on
/// every shown frame by the picture's motion; without one they jump with each
/// frame of [detector].
///
/// [builder] runs when the tracks change, not for the frames in between, and
/// only for tracks in view. Without one, each confirmed track gets a thin
/// rounded frame.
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
    this.builder,
  });

  final CameraSession session;
  final ObjectDetector detector;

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

  final _Moves _moves = _Moves();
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
    if (identical(old.session, widget.session)) return;

    _unlisten(old.session);
    _listen();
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
    widget.session.state.addListener(_rebuild);
  }

  void _unlisten(CameraSession session) {
    unawaited(_events.cancel());
    session.state.removeListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  void _hear(CameraEvent event) {
    switch (event) {
      case ObjectsSeen(:final ObjectDetector detector) ||
              TracksJoined(:final ObjectDetector detector)
          when identical(detector, widget.detector):
        _rebuild();
      case SignalsRead():
        // From these signals on, ahead counts from nothing again.
        _ticker.stop();
        _moves.moved(Duration.zero);
        if (event.signals.motion.confidence > 0) unawaited(_ticker.start());
      default:
    }
  }

  void _tick(Duration elapsed) {
    if (elapsed >= _mostAhead) _ticker.stop();
    _moves.moved(elapsed < _mostAhead ? elapsed : _mostAhead);
  }

  @override
  Widget build(BuildContext context) {
    final List<CameraTrack> tracks = <CameraTrack>[
      for (final CameraTrack track
          in widget.session.state.value.of(widget.detector).tracks)
        if (track.isInView) track,
    ];
    final Widget Function(BuildContext, CameraTrack) builder =
        widget.builder ?? _frame;

    return _TrackLayer(
      session: widget.session,
      detector: widget.detector,
      moves: _moves,
      places: <Rect>[for (final CameraTrack track in tracks) track.bounds],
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
      track.isConfirmed
      ? const DecoratedBox(
          decoration: BoxDecoration(
            border: Border.fromBorderSide(
              BorderSide(color: Color(0xCCFFFFFF), width: 1.5),
            ),
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
        )
      : const SizedBox.shrink();
}

/// Tells that the places moved, and how far ahead of the signals they are.
class _Moves extends ChangeNotifier {
  Duration ahead = Duration.zero;

  void moved(Duration ahead) {
    this.ahead = ahead;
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
    required this.places,
    required super.children,
  });

  final CameraSession session;
  final ObjectDetector detector;
  final _Moves moves;

  /// The box of each child, in the picture it was found in.
  final List<Rect> places;

  @override
  _RenderTrackLayer createRenderObject(BuildContext context) =>
      _RenderTrackLayer(session, detector, moves, places);

  @override
  void updateRenderObject(BuildContext context, _RenderTrackLayer layer) =>
      layer
        ..session = session
        ..detector = detector
        ..places = places
        ..markNeedsLayout();
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class _RenderTrackLayer extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  _RenderTrackLayer(this.session, this.detector, this.moves, this.places);

  CameraSession session;
  ObjectDetector detector;
  final _Moves moves;
  List<Rect> places;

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
    final Duration? taken = session.seenAt(detector);
    final PictureMove move = taken == null
        ? stillPicture
        : session.motionSince(taken, ahead: moves.ahead);

    RenderBox? child = firstChild;
    for (int i = 0; child != null; i++) {
      final _Slot slot = child.parentData! as _Slot;
      final Rect found = places[i];
      final Rect place = viewport == null
          ? Rect.zero
          : viewport.toView(
              Rect.fromLTWH(
                found.left * move.scale + move.shift.dx,
                found.top * move.scale + move.shift.dy,
                found.width * move.scale,
                found.height * move.scale,
              ),
            );
      child.layout(BoxConstraints.tight(place.size));
      slot.offset = place.topLeft;
      child = slot.nextSibling;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
