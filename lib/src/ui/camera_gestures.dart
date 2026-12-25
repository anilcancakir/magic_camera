import 'dart:async';

import 'package:flutter/widgets.dart';

import '../session/camera_session.dart';
import '../session/camera_state.dart';

/// Tap to focus and pinch to zoom, over a view it fills exactly.
class CameraGestures extends StatefulWidget {
  const CameraGestures({
    super.key,
    required this.session,
    required this.focusOnTap,
    required this.zoomOnPinch,
    required this.run,
  });

  final CameraSession session;
  final bool focusOnTap;
  final bool zoomOnPinch;

  /// Carries out a call on the camera and takes care of its failure.
  final Future<void> Function(Future<void> Function() action) run;

  @override
  State<CameraGestures> createState() => _CameraGesturesState();
}

class _CameraGesturesState extends State<CameraGestures> {
  double _zoomAtStart = 1;

  CameraState get _state => widget.session.state.value;

  void _focus(TapUpDetails details) {
    if (!_state.isLive || !_state.abilities.focusPoint) return;

    unawaited(widget.run(() => widget.session.focusOn(details.localPosition)));
  }

  void _zoom(ScaleUpdateDetails details) {
    // One finger that moves is no pinch.
    if (details.pointerCount < 2) return;
    if (!_state.isLive || !_state.abilities.zoom) return;

    unawaited(
      widget.run(() => widget.session.setZoom(_zoomAtStart * details.scale)),
    );
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapUp: widget.focusOnTap ? _focus : null,
    onScaleStart: widget.zoomOnPinch
        ? (ScaleStartDetails _) => _zoomAtStart = _state.controls.zoom
        : null,
    onScaleUpdate: widget.zoomOnPinch ? _zoom : null,
    child: const SizedBox.expand(),
  );
}
