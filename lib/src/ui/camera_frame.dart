import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../detectors/camera_detector.dart';
import '../session/camera_session.dart';
import '../window/camera_window.dart';
import 'camera_frame_style.dart';

/// A cut-out over the picture with a scrim around it. Visual only: pointers go
/// through it.
///
/// The cut-out lies where [window] does, or else around [child], and follows it
/// through scaled and moved parts of the tree. It needs a `CameraView` that
/// shows [session], and draws nothing while the window has no place.
///
/// Give a `CodeDetector` the same window to read only inside the cut-out:
///
/// ```dart
/// final GlobalKey hole = GlobalKey();
/// final codes = CodeDetector(readWindow: CameraWindow.of(hole));
///
/// CameraFrame(
///   session: session,
///   detector: codes,
///   child: SizedBox(key: hole, width: 280, height: 160),
/// )
/// ```
class CameraFrame extends StatefulWidget {
  const CameraFrame({
    super.key,
    required this.session,
    this.window,
    this.child,
    this.alignment = Alignment.center,
    this.detector,
    this.isActive = false,
    this.style = const CameraFrameStyle(),
  }) : assert(
         (window == null) != (child == null),
         'CameraFrame takes a window or a child, not both.',
       );

  final CameraSession session;

  final CameraWindow? window;

  /// The size of the cut-out, and what is drawn inside it.
  final Widget? child;

  /// Where [child] lies in the frame.
  final AlignmentGeometry alignment;

  /// The frame takes its active colour while this one has something present.
  final CameraDetector? detector;

  /// Takes the active colour whatever [detector] says.
  final bool isActive;

  final CameraFrameStyle style;

  @override
  State<CameraFrame> createState() => _CameraFrameState();
}

class _CameraFrameState extends State<CameraFrame>
    with SingleTickerProviderStateMixin {
  final GlobalKey _area = GlobalKey();
  final GlobalKey _child = GlobalKey();

  late final AnimationController _lit;
  late bool _wasActive;

  bool get _isActive {
    final CameraDetector? detector = widget.detector;

    return widget.isActive ||
        (detector != null && widget.session.state.value.of(detector).isPresent);
  }

  @override
  void initState() {
    super.initState();
    _wasActive = _isActive;
    _lit = AnimationController(
      vsync: this,
      duration: widget.style.duration,
      value: _wasActive ? 1 : 0,
    );
    widget.session.state.addListener(_follow);
  }

  @override
  void didUpdateWidget(CameraFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.state.removeListener(_follow);
      widget.session.state.addListener(_follow);
    }
    _lit.duration = widget.style.duration;
    _follow();
  }

  @override
  void dispose() {
    widget.session.state.removeListener(_follow);
    _lit.dispose();
    super.dispose();
  }

  void _follow() {
    final bool isActive = _isActive;
    if (isActive == _wasActive) return;

    _wasActive = isActive;
    _lit.animateTo(isActive ? 1 : 0);
  }

  /// The cut-out in the coordinates of the frame, which is [size] large. Both
  /// places come from the session, so the two are measured alike.
  Rect? _holeIn(Size size) {
    final Rect? area = widget.session.placeInView(CameraWindow.of(_area));
    final Rect? hole = widget.session.placeInView(
      widget.window ?? CameraWindow.of(_child),
    );
    if (area == null || hole == null || area.isEmpty) return null;

    final double x = size.width / area.width;
    final double y = size.height / area.height;

    return Rect.fromLTRB(
      (hole.left - area.left) * x,
      (hole.top - area.top) * y,
      (hole.right - area.left) * x,
      (hole.bottom - area.top) * y,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget? child = widget.child;

    return IgnorePointer(
      child: CustomPaint(
        key: _area,
        painter: _FramePainter(
          holeIn: _holeIn,
          lit: _lit,
          style: widget.style,
          repaint: Listenable.merge(<Listenable>[_lit, widget.session.state]),
        ),
        child: child == null
            ? const SizedBox.expand()
            : Align(
                alignment: widget.alignment,
                child: KeyedSubtree(key: _child, child: child),
              ),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter({
    required this.holeIn,
    required this.lit,
    required this.style,
    required Listenable repaint,
  }) : super(repaint: repaint);

  /// Asked while painting, when every widget has its place.
  final Rect? Function(Size size) holeIn;

  final Animation<double> lit;
  final CameraFrameStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect? hole = holeIn(size);
    if (hole == null) return;

    final Path cut = Path();
    switch (style.shape) {
      case CameraFrameShape.rectangle:
        cut.addRRect(
          RRect.fromRectAndRadius(hole, Radius.circular(style.radius)),
        );
      case CameraFrameShape.oval:
        cut.addOval(hole);
    }
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        cut,
      ),
      Paint()..color = style.scrimColor,
    );

    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.strokeWidth
      ..color = Color.lerp(
        style.idleColor,
        style.activeColor,
        style.curve.transform(lit.value),
      )!;

    canvas.save();
    if (style.shape == CameraFrameShape.rectangle &&
        style.border == CameraFrameBorder.corners) {
      canvas.clipPath(_cornersOf(hole));
    }
    canvas.drawPath(cut, line);
    canvas.restore();
  }

  /// The squares at the corners of [hole] that keep a full line to its marks.
  Path _cornersOf(Rect hole) {
    final Rect outer = hole.inflate(style.strokeWidth / 2);
    final Size mark = Size.square(
      math.max(style.cornerLength, style.radius) + style.strokeWidth / 2,
    );
    final Path corners = Path();
    for (final Alignment corner in const <Alignment>[
      Alignment.topLeft,
      Alignment.topRight,
      Alignment.bottomLeft,
      Alignment.bottomRight,
    ]) {
      corners.addRect(corner.inscribe(mark, outer));
    }

    return corners;
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) => true;
}
