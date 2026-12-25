import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../camera_device.dart';
import '../camera_picture.dart';
import '../session/camera_session.dart';
import '../session/camera_state.dart';

/// The live picture of [session], with whatever [builder] draws over it.
///
/// It has no look of its own, and neither starts nor stops the session. It tells
/// the session where the picture lies, which `CameraWindow`, `focusOn` and
/// `CameraCrop.preview` need. It takes all the room it is given, so that room
/// has to be bounded.
///
/// While there is no picture the box is empty and [builder] still runs, so that
/// the app can draw every phase.
///
/// ```dart
/// CameraView(
///   session: session,
///   builder: (context, state) => CameraFrame(
///     session: session,
///     window: const CameraWindow.fraction(width: 0.8, height: 0.3),
///   ),
/// )
/// ```
class CameraView extends StatelessWidget {
  const CameraView({
    super.key,
    required this.session,
    this.fit = BoxFit.cover,
    this.mirrored,
    this.builder,
  });

  final CameraSession session;

  /// What reaches over the edges of the view is cut off.
  final BoxFit fit;

  /// Null mirrors the front camera and no other. The photo is not affected.
  final bool? mirrored;

  /// Drawn over the picture, filling the view.
  final Widget Function(BuildContext context, CameraState state)? builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<CameraState>(
    valueListenable: session.state,
    builder: (BuildContext context, CameraState state, Widget? _) {
      final CameraPicture? picture = state.picture;
      final bool isMirrored = mirrored ?? picture?.lens == CameraLens.front;

      return _ViewportBox(
        session: session,
        fit: fit,
        mirrored: isMirrored,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            _picture(picture, isMirrored),
            ?builder?.call(context, state),
          ],
        ),
      );
    },
  );

  Widget _picture(CameraPicture? picture, bool isMirrored) {
    final Widget? preview = session.buildPreview();
    if (picture == null || preview == null) return const SizedBox.expand();

    return FittedBox(
      fit: fit,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.fromSize(
        size: picture.size,
        child: Transform.flip(
          flipX: isMirrored != picture.mirrored,
          child: preview,
        ),
      ),
    );
  }
}

/// Names its own box to the session as the view of the picture.
class _ViewportBox extends SingleChildRenderObjectWidget {
  const _ViewportBox({
    required this.session,
    required this.fit,
    required this.mirrored,
    required super.child,
  });

  final CameraSession session;
  final BoxFit fit;
  final bool mirrored;

  @override
  _RenderViewportBox createRenderObject(BuildContext context) =>
      _RenderViewportBox(session, fit, mirrored);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderViewportBox renderObject,
  ) => renderObject.update(session, fit, mirrored);
}

class _RenderViewportBox extends RenderProxyBox {
  _RenderViewportBox(this._session, this._fit, this._mirrored);

  CameraSession _session;
  BoxFit _fit;
  bool _mirrored;

  void update(CameraSession session, BoxFit fit, bool mirrored) {
    final bool isNewSession = !identical(session, _session);
    if (!isNewSession && fit == _fit && mirrored == _mirrored) return;

    if (isNewSession) _session.detachView(this);
    _session = session;
    _fit = fit;
    _mirrored = mirrored;
    _report();
  }

  void _report() {
    if (attached && hasSize) {
      _session.attachView(this, fit: _fit, mirrored: _mirrored);
    }
  }

  @override
  void performLayout() {
    super.performLayout();
    _report();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _report();
  }

  @override
  void detach() {
    _session.detachView(this);
    super.detach();
  }
}
