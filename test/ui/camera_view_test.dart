import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

import 'ui_harness.dart';

/// Where the view puts the picture, on the fake camera.
void main() {
  late FakeCamera camera;

  setUp(() => camera = Camera.fake());
  tearDown(Camera.unfake);

  final Finder picture = find.descendant(
    of: find.byType(CameraView),
    matching: find.byType(ColoredBox),
  );

  Future<CameraSession> show(
    WidgetTester tester, {
    BoxFit fit = BoxFit.cover,
    bool? mirrored,
    CameraLens lens = CameraLens.back,
  }) async {
    useScreen(tester, const Size(300, 300));
    final CameraSession session = CameraSession(lens: lens);
    await session.start();
    await tester.pumpWidget(
      app(CameraView(session: session, fit: fit, mirrored: mirrored)),
    );

    return session;
  }

  bool isFlipped(WidgetTester tester) =>
      tester.getTopLeft(picture).dx > tester.getTopRight(picture).dx;

  testWidgets('cover fills the view and cuts off the rest', (
    WidgetTester tester,
  ) async {
    final CameraSession session = await show(tester);

    // 1080 by 1920 at the width of the view, centred.
    final Rect expected = Rect.fromLTWH(0, -350 / 3, 300, 1600 / 3);
    expect(
      tester.getRect(picture),
      rectMoreOrLessEquals(expected, epsilon: 0.01),
    );
    expect(
      session.viewport!.pictureInView,
      rectMoreOrLessEquals(expected, epsilon: 0.01),
    );
    expect(find.byType(FittedBox), findsOneWidget);

    await session.dispose();
  });

  testWidgets('contain shows the whole picture', (WidgetTester tester) async {
    final CameraSession session = await show(tester, fit: BoxFit.contain);

    expect(
      tester.getRect(picture),
      rectMoreOrLessEquals(
        const Rect.fromLTWH(65.625, 0, 168.75, 300),
        epsilon: 0.01,
      ),
    );
    expect(session.viewport!.fit, BoxFit.contain);

    await session.dispose();
  });

  testWidgets('mirrors the front camera only, unless told otherwise', (
    WidgetTester tester,
  ) async {
    CameraSession session = await show(tester);
    expect(isFlipped(tester), isFalse);
    expect(session.viewport!.mirrored, isFalse);

    await tester.pumpWidget(app(CameraView(session: session, mirrored: true)));
    expect(isFlipped(tester), isTrue);
    expect(session.viewport!.mirrored, isTrue);
    await session.dispose();

    session = await show(tester, lens: CameraLens.front);
    expect(isFlipped(tester), isTrue);
    expect(session.viewport!.mirrored, isTrue);

    await tester.pumpWidget(app(CameraView(session: session, mirrored: false)));
    expect(isFlipped(tester), isFalse);
    expect(session.viewport!.mirrored, isFalse);
    await session.dispose();
  });

  testWidgets('draws every phase, with an empty box where no picture is', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    final List<CameraPhase> built = <CameraPhase>[];
    await tester.pumpWidget(
      app(
        CameraView(
          session: session,
          builder: (BuildContext context, CameraState state) {
            built.add(state.phase);

            return const SizedBox.expand();
          },
        ),
      ),
    );
    expect(built.last, isA<CameraIdle>());
    expect(picture, findsNothing);
    camera.assertClosed();

    await session.start();
    await tester.pump();
    expect(built.last, isA<CameraLive>());
    expect(picture, findsOneWidget);

    await session.dispose();
  });

  testWidgets('lets go of the session when it leaves the tree', (
    WidgetTester tester,
  ) async {
    final CameraSession session = await show(tester);
    expect(session.viewport, isNotNull);

    await tester.pumpWidget(app(const SizedBox()));
    expect(session.viewport, isNull);
    camera.assertOpen();

    await session.dispose();
  });
}
