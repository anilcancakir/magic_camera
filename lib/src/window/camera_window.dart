import 'package:flutter/widgets.dart';

/// A part of the view: what a `CodeDetector` reads in, or what a photo is
/// cropped to.
///
/// It is placed each time it is needed, so it follows a view or a widget that
/// moves, turns or scales.
@immutable
sealed class CameraWindow {
  const CameraWindow();

  /// [rect] in logical pixels from the top left of the view.
  const factory CameraWindow.rect(Rect rect) = _RectWindow;

  /// A share of the view, from 0 to 1 each way. Without a view it is a share of
  /// the picture.
  const factory CameraWindow.fraction({
    double width,
    double height,
    Alignment alignment,
  }) = _FractionWindow;

  /// Whatever the widget with [key] covers, [inflate] logical pixels larger on
  /// every side. The widget may be anywhere on the screen.
  const factory CameraWindow.of(GlobalKey key, {double inflate}) =
      _WidgetWindow;

  /// Where it lies in a view of [size], null while it has no place. [box] is
  /// the view itself.
  Rect? resolve(Size size, {RenderBox? box});
}

class _RectWindow extends CameraWindow {
  const _RectWindow(this.rect);

  final Rect rect;

  @override
  Rect? resolve(Size size, {RenderBox? box}) => box == null ? null : rect;
}

class _FractionWindow extends CameraWindow {
  const _FractionWindow({
    this.width = 1,
    this.height = 1,
    this.alignment = Alignment.center,
  });

  final double width;
  final double height;
  final Alignment alignment;

  @override
  Rect? resolve(Size size, {RenderBox? box}) => alignment.inscribe(
    Size(size.width * width, size.height * height),
    Offset.zero & size,
  );
}

class _WidgetWindow extends CameraWindow {
  const _WidgetWindow(this.key, {this.inflate = 0});

  final GlobalKey key;
  final double inflate;

  @override
  Rect? resolve(Size size, {RenderBox? box}) {
    final RenderObject? widget = key.currentContext?.findRenderObject();
    if (box == null || widget is! RenderBox) return null;
    if (!widget.attached || !widget.hasSize) return null;

    // Through the screen, since getTransformTo between two branches of the tree
    // multiplies in the wrong order and goes astray once one of them is scaled.
    final Matrix4 toView = box.getTransformTo(null);
    if (toView.invert() == 0) return null;

    return MatrixUtils.transformRect(
      toView..multiply(widget.getTransformTo(null)),
      Offset.zero & widget.size,
    ).inflate(inflate);
  }
}
