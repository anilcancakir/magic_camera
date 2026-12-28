import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic_camera/magic_camera.dart';

import 'ui_harness.dart';

const ObjectDetector _things = ObjectDetector(
  apple: 'things.mlpackage.tar',
  android: 'things.tflite',
  labels: <String>['cup'],
  follow: true,
);
const SignalDetector _signals = SignalDetector();

void main() {
  late FakeCamera camera;
  late CameraSession session;
  int builds = 0;

  setUp(() {
    camera = Camera.fake();
    session = CameraSession(detect: <CameraDetector>[_things, _signals]);
    builds = 0;
  });
  tearDown(Camera.unfake);

  Future<void> show(WidgetTester tester, {bool isOwnBuilder = true}) async {
    useScreen(tester, const Size(400, 800));
    await session.start();
    await tester.pumpWidget(
      app(
        CameraView(
          session: session,
          builder: (BuildContext context, CameraState state) => CameraTracks(
            session: session,
            detector: _things,
            builder: isOwnBuilder
                ? (BuildContext context, CameraTrack track) {
                    builds++;

                    return SizedBox.expand(
                      key: ValueKey<String>('t${track.id}'),
                    );
                  }
                : null,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// The event reaches the widget, then the frame it asked for is drawn.
  Future<void> draw(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// A 1080 by 1920 picture covers the view 450 by 800, 25 cut off each side.
  double inView(double x) => x * 450 - 25;

  const CameraSignals panning = CameraSignals(
    motion: CameraMotion(sideways: 0.03, confidence: 1),
  );

  testWidgets('a frame stays with its thing during a pan', (
    WidgetTester tester,
  ) async {
    await show(tester);
    double at(int step) => 0.2 + 0.03 * step;

    camera.seeSignals(const CameraSignals());
    camera.seeTracks(<int, Rect>{1: Rect.fromLTWH(at(0), 0.4, 0.2, 0.1)});
    await tester.pump();

    for (int step = 1; step <= 12; step++) {
      camera.seeSignals(panning);
      // Every other step a detection arrives, of the frame one step old.
      if (step.isEven) {
        camera.seeTracks(<int, Rect>{
          1: Rect.fromLTWH(at(step - 1), 0.4, 0.2, 0.1),
        }, age: const Duration(milliseconds: 100));
      }
      await tester.pump();
      Rect frame = tester.getRect(find.byKey(const ValueKey<String>('t1')));
      expect(frame.left, closeTo(inView(at(step)), 400 * 0.05));
      expect(frame.width, closeTo(0.2 * 450, 1));

      // Between two signals it keeps moving, without a build.
      final int before = builds;
      await tester.pump(const Duration(milliseconds: 50));
      frame = tester.getRect(find.byKey(const ValueKey<String>('t1')));
      expect(frame.left, closeTo(inView(at(step) + 0.015), 400 * 0.05));
      expect(builds, before);
    }

    await tester.pumpAndSettle();
    await session.dispose();
  });

  testWidgets('builds no track that is out of view', (
    WidgetTester tester,
  ) async {
    await show(tester);
    camera.seeTracks(<int, Rect>{
      for (int i = 0; i < 40; i++)
        i + 1: Rect.fromLTWH(i % 8 * 0.1, i ~/ 8 * 0.1, 0.08, 0.08),
    });
    await draw(tester);
    expect(find.byType(SizedBox), findsAtLeast(40));

    camera.seeTracks(<int, Rect>{7: const Rect.fromLTWH(0.4, 0.4, 0.2, 0.2)});
    await draw(tester);
    expect(find.byKey(const ValueKey<String>('t7')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('t8')), findsNothing);

    await session.dispose();
  });

  testWidgets('frames a confirmed track by itself', (
    WidgetTester tester,
  ) async {
    await show(tester, isOwnBuilder: false);
    camera.seeTracks(
      <int, Rect>{
        1: const Rect.fromLTWH(0.2, 0.2, 0.2, 0.2),
        2: const Rect.fromLTWH(0.6, 0.6, 0.2, 0.2),
      },
      unconfirmed: <int>{2},
    );
    await draw(tester);

    expect(
      tester.getRect(find.byType(DecoratedBox)),
      Rect.fromLTWH(inView(0.2), 160, 90, 160),
    );

    await session.dispose();
  });
}
