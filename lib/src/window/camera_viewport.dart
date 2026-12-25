import 'package:flutter/widgets.dart';

/// How the picture lies in a view, and the way from one to the other.
///
/// A place in the picture runs from 0 to 1 from the top left of the upright,
/// unmirrored picture. A place in the view is in logical pixels from its top
/// left, as it is shown.
@immutable
class CameraViewport {
  const CameraViewport({
    required this.view,
    required this.picture,
    this.fit = BoxFit.cover,
    this.mirrored = false,
  });

  final Size view;

  /// Only its proportions matter.
  final Size picture;

  final BoxFit fit;

  /// Whether the view shows the picture mirrored.
  final bool mirrored;

  /// Where the whole picture lies in the view. It reaches beyond the view where
  /// [fit] cuts it off.
  Rect get pictureInView {
    final FittedSizes fitted = applyBoxFit(fit, picture, view);
    final Size size = Size(
      picture.width * fitted.destination.width / fitted.source.width,
      picture.height * fitted.destination.height / fitted.source.height,
    );

    return Alignment.center.inscribe(size, Offset.zero & view);
  }

  /// The part of the picture the view shows.
  Rect get visible => toPicture(Offset.zero & view);

  /// The part of the picture under [area] of the view, cut off at the edges of
  /// the picture. Empty when the area lies beside it.
  Rect toPicture(Rect area) {
    final Rect whole = pictureInView;
    final Rect shown = area.intersect(whole);
    if (shown.isEmpty) return Rect.zero;

    final Offset from = pointToPicture(shown.topLeft);
    final Offset to = pointToPicture(shown.bottomRight);

    return Rect.fromPoints(from, to);
  }

  /// Where [area] of the picture lies in the view.
  Rect toView(Rect area) =>
      Rect.fromPoints(pointToView(area.topLeft), pointToView(area.bottomRight));

  /// The point of the picture under [point], the nearest one of the picture
  /// when it lies beside it.
  Offset pointToPicture(Offset point) {
    final Rect whole = pictureInView;
    final double x = ((point.dx - whole.left) / whole.width).clamp(0.0, 1.0);
    final double y = ((point.dy - whole.top) / whole.height).clamp(0.0, 1.0);

    return Offset(mirrored ? 1 - x : x, y);
  }

  Offset pointToView(Offset point) {
    final Rect whole = pictureInView;

    return Offset(
      whole.left + (mirrored ? 1 - point.dx : point.dx) * whole.width,
      whole.top + point.dy * whole.height,
    );
  }
}
