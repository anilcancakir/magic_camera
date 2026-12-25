import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

/// A square view of a picture twice as high as wide.
CameraViewport viewport(BoxFit fit, {bool mirrored = false}) => CameraViewport(
  view: const Size(200, 200),
  picture: const Size(1000, 2000),
  fit: fit,
  mirrored: mirrored,
);

void main() {
  test('contain shows all of it between two bars', () {
    final CameraViewport contain = viewport(BoxFit.contain);

    expect(contain.pictureInView, const Rect.fromLTWH(50, 0, 100, 200));
    expect(contain.visible, const Rect.fromLTWH(0, 0, 1, 1));
    expect(
      contain.toPicture(const Rect.fromLTWH(0, 0, 100, 100)),
      const Rect.fromLTWH(0, 0, 0.5, 0.5),
    );
    expect(contain.toPicture(const Rect.fromLTWH(0, 0, 40, 200)), Rect.zero);
  });

  test('cover cuts off above and below', () {
    final CameraViewport cover = viewport(BoxFit.cover);

    expect(cover.pictureInView, const Rect.fromLTWH(0, -100, 200, 400));
    expect(cover.visible, const Rect.fromLTRB(0, 0.25, 1, 0.75));
    expect(
      cover.toView(const Rect.fromLTRB(0, 0.25, 0.5, 0.5)),
      const Rect.fromLTRB(0, 0, 100, 100),
    );
  });

  test('a mirrored view swaps left and right, both ways', () {
    final CameraViewport mirrored = viewport(BoxFit.cover, mirrored: true);
    const Rect left = Rect.fromLTRB(0, 0, 50, 100);
    const Rect inPicture = Rect.fromLTRB(0.75, 0.25, 1, 0.5);

    expect(mirrored.toPicture(left), inPicture);
    expect(mirrored.toView(inPicture), left);
    expect(
      mirrored.pointToPicture(const Offset(50, 0)),
      const Offset(0.75, 0.25),
    );
  });

  test('a point beside the picture is its nearest one', () {
    expect(
      viewport(BoxFit.contain).pointToPicture(const Offset(0, 100)),
      const Offset(0, 0.5),
    );
  });
}
