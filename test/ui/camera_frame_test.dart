import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

import 'ui_harness.dart';

/// Where the cut-out lies, and what it counts.
void main() {
  late FakeCamera camera;

  setUp(() => camera = Camera.fake());
  tearDown(Camera.unfake);

  const Color idle = Color(0xFFFFFFFF);
  const Color active = Color(0xFF4ADE80);
  const Color scrim = Color(0x99000000);

  /// A view of 400 by 800, in which the picture of the fake is 450 by 800 and
  /// starts 25 to the left of it.
  Future<void> show(
    WidgetTester tester,
    CameraSession session,
    Widget Function(BuildContext context) over,
  ) async {
    useScreen(tester, const Size(400, 800));
    await session.start();
    await tester.pumpWidget(
      app(
        CameraView(
          session: session,
          builder: (BuildContext context, CameraState state) => over(context),
        ),
      ),
    );
  }

  /// A code whose centre is at [y] of the picture, in the middle across.
  Rect codeAt(double y) =>
      Rect.fromCenter(center: Offset(0.5, y), width: 0.1, height: 0.02);

  testWidgets('follows its child inside a scaled subtree', (
    WidgetTester tester,
  ) async {
    final GlobalKey hole = GlobalKey();
    final CodeDetector codes = CodeDetector(readWindow: CameraWindow.of(hole));
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await show(
      tester,
      session,
      (BuildContext context) => Transform.scale(
        scale: 0.5,
        child: CameraFrame(
          session: session,
          child: SizedBox(key: hole, width: 200, height: 100),
        ),
      ),
    );

    expect(
      session.placeInView(CameraWindow.of(hole)),
      rectMoreOrLessEquals(
        const Rect.fromLTWH(150, 375, 100, 50),
        epsilon: 0.01,
      ),
    );
    // Drawn in the frame's own measure, which the scale halves again.
    expect(
      find.byType(CameraFrame),
      paints..path(
        color: scrim,
        includes: const <Offset>[Offset(20, 20), Offset(90, 400)],
        excludes: const <Offset>[Offset(120, 370), Offset(280, 430)],
      ),
    );

    // At 0.54 of the picture a code is inside the cut-out as it would be
    // without the scale, and outside it as it is.
    camera.seeCode('outside', bounds: codeAt(0.54));
    expect(session.state.value.of(codes).codes, isEmpty);
    camera.seeCode('inside', bounds: codeAt(0.5));
    expect(session.state.value.of(codes).codes.single.value, 'inside');

    await session.dispose();
  });

  testWidgets('follows its child through a FittedBox that moves', (
    WidgetTester tester,
  ) async {
    final GlobalKey hole = GlobalKey();
    final CodeDetector codes = CodeDetector(readWindow: CameraWindow.of(hole));
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    final ValueNotifier<double> top = ValueNotifier<double>(0);
    await show(
      tester,
      session,
      (BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: top,
        builder: (BuildContext context, double top, Widget? _) => Stack(
          children: <Widget>[
            Positioned(
              left: 0,
              top: top,
              width: 200,
              height: 400,
              child: FittedBox(
                child: SizedBox(
                  width: 800,
                  height: 1600,
                  child: CameraFrame(
                    session: session,
                    child: SizedBox(key: hole, width: 400, height: 200),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    expect(
      session.placeInView(CameraWindow.of(hole)),
      rectMoreOrLessEquals(
        const Rect.fromLTWH(50, 175, 100, 50),
        epsilon: 0.01,
      ),
    );
    camera.seeCode('before', bounds: codeAt(0.5));
    expect(session.state.value.of(codes).codes, isEmpty);

    top.value = 200;
    await tester.pump();
    expect(
      session.placeInView(CameraWindow.of(hole)),
      rectMoreOrLessEquals(
        const Rect.fromLTWH(50, 375, 100, 50),
        epsilon: 0.01,
      ),
    );
    camera.seeCode('after', bounds: Rect.fromLTWH(0.22, 0.49, 0.08, 0.02));
    expect(session.state.value.of(codes).codes.single.value, 'after');

    top.dispose();
    await session.dispose();
  });

  testWidgets('cuts out a window of the view wherever the frame lies', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    await show(
      tester,
      session,
      (BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 50),
        child: CameraFrame(
          session: session,
          window: const CameraWindow.rect(Rect.fromLTWH(100, 100, 200, 100)),
        ),
      ),
    );

    expect(
      find.byType(CameraFrame),
      paints..path(
        includes: const <Offset>[Offset(200, 40), Offset(200, 160)],
        excludes: const <Offset>[Offset(200, 100), Offset(120, 70)],
      ),
    );

    await session.dispose();
  });

  testWidgets('takes the active colour while the detector has something', (
    WidgetTester tester,
  ) async {
    const CodeDetector codes = CodeDetector(
      leaveAfter: Duration(milliseconds: 200),
    );
    final CameraSession session = CameraSession(
      detect: <CameraDetector>[codes],
    );
    await show(
      tester,
      session,
      (BuildContext context) => CameraFrame(
        session: session,
        detector: codes,
        window: const CameraWindow.fraction(width: 0.5, height: 0.25),
      ),
    );
    PaintPattern line(Color color) => paints
      ..path(color: scrim)
      ..path(color: color);

    expect(find.byType(CameraFrame), line(idle));
    camera.seeCode('A');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CameraFrame), line(active));

    camera.seeNothing();
    await tester.pump(const Duration(milliseconds: 250));
    camera.seeNothing();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CameraFrame), line(idle));

    await session.dispose();
  });

  testWidgets('takes the active colour when the app says so', (
    WidgetTester tester,
  ) async {
    final CameraSession session = CameraSession();
    final ValueNotifier<bool> isActive = ValueNotifier<bool>(false);
    await show(
      tester,
      session,
      (BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: isActive,
        builder: (BuildContext context, bool value, Widget? _) => CameraFrame(
          session: session,
          isActive: value,
          window: const CameraWindow.fraction(width: 0.5, height: 0.25),
        ),
      ),
    );

    isActive.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byType(CameraFrame),
      paints
        ..path(color: scrim)
        ..path(color: active),
    );

    isActive.dispose();
    await session.dispose();
  });

  testWidgets('lets pointers through', (WidgetTester tester) async {
    final CameraSession session = CameraSession();
    int taps = 0;
    await show(
      tester,
      session,
      (BuildContext context) => Stack(
        fit: StackFit.expand,
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
          ),
          CameraFrame(
            session: session,
            child: const SizedBox(width: 200, height: 200),
          ),
        ],
      ),
    );

    await tester.tapAt(const Offset(200, 400));
    await tester.tapAt(const Offset(10, 10));
    expect(taps, 2);

    await session.dispose();
  });
}
